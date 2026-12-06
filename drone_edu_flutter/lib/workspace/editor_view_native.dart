import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Factory, kDebugMode;
import 'package:flutter/gestures.dart'
    show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'native_bluetooth.dart';
import 'workspace.dart';

class EditorView extends StatefulWidget {
  const EditorView({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  State<EditorView> createState() => _EditorViewState();
}

class _EditorViewState extends State<EditorView> {
  static const _page = 'web/editor/native.html';
  final _editor = Completer<WebViewEnvironment?>();
  InAppWebViewController? _webView;
  WebViewEnvironment? _environment;
  NativeBluetooth? _bluetooth;
  Widget? _cachedWebView;
  Timer? _startup;
  bool _bridgeReady = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid || Platform.isWindows) {
      widget.controller.openBluetoothSettings = () => _device.openAppSettings();
    }
    unawaited(_prepare());
  }

  Future<WebViewEnvironment> _createWindowsEnvironment() async {
    final availableVersion = await WebViewEnvironment.getAvailableVersion();
    if (availableVersion == null) {
      throw StateError(
        widget.controller.text(
          '未检测到 Microsoft Edge WebView2 运行时。\n'
              '请先安装 WebView2 Runtime 后点击下方重试：\n'
              'https://developer.microsoft.com/microsoft-edge/webview2/',
          'Microsoft Edge WebView2 Runtime was not found.\n'
              'Install WebView2 Runtime and click Retry:\n'
              'https://developer.microsoft.com/microsoft-edge/webview2/',
        ),
      );
    }

    final localData = Platform.environment['LOCALAPPDATA'];
    final candidates = <String>[
      if (localData != null && localData.isNotEmpty)
        '$localData\\EduDrone\\WebView2',
      '${Directory.systemTemp.path}\\EduDrone\\WebView2',
    ];
    Object? lastError;
    for (final folder in candidates) {
      try {
        return await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(userDataFolder: folder),
        );
      } catch (error) {
        lastError = error;
      }
    }
    throw StateError(
      widget.controller.text(
        'WebView2 初始化失败（缓存目录不可写或组件异常）：$lastError',
        'Failed to initialize WebView2 environment: $lastError',
      ),
    );
  }

  Future<void> _prepare() async {
    try {
      if (Platform.isWindows) {
        _environment = await _createWindowsEnvironment();
      }
      if (mounted) _editor.complete(_environment);
    } catch (error) {
      if (mounted) widget.controller.markFailure(error.toString());
    }
  }

  void _startStartupWatchdog([Duration timeout = const Duration(seconds: 15)]) {
    if (_bridgeReady) return;
    _startup?.cancel();
    _startup = Timer(timeout, () {
      if (mounted && !_bridgeReady) {
        widget.controller.markFailure(
          widget.controller.text(
            '积木编辑器加载超时，请点击下方重试。',
            'Blockly editor timed out while loading. Tap Retry.',
          ),
        );
      }
    });
  }

  void _onCreated(InAppWebViewController view) {
    _webView = view;
    _startStartupWatchdog(const Duration(seconds: 15));
    view.addJavaScriptHandler(
      handlerName: 'eduNative',
      callback: _handleNative,
    );
    view.addJavaScriptHandler(
      handlerName: 'eduEvent',
      callback: (arguments) {
        if (!mounted || arguments.isEmpty) return;
        final raw = arguments.first as String;
        if (!_bridgeReady) {
          _bridgeReady = true;
          _startup?.cancel();
          widget.controller.sender = (action, value) {
            unawaited(_invoke(action, value));
          };
          if (!widget.controller.zh) {
            unawaited(_invoke('language', widget.controller.language));
          }
        }
        widget.controller.receive(raw);
      },
    );
  }

  Future<void> _invoke(String action, String? value) async {
    try {
      await _webView?.evaluateJavascript(
        source:
            'window.droneEduHost.invoke(${jsonEncode(action)}, ${jsonEncode(value)})',
      );
    } catch (error) {
      if (mounted) widget.controller.markFailure(error.toString());
    }
  }

  Future<void> _sendToEditor(Map<String, Object> message) async {
    if (!mounted || !_bridgeReady) return;
    try {
      await _webView?.evaluateJavascript(
        source: 'window.droneEduHost.receive(${jsonEncode(message)})',
      );
    } catch (error) {
      if (mounted) debugPrint('EDU Bluetooth notification: $error');
    }
  }

  NativeBluetooth get _device => _bluetooth ??= NativeBluetooth(
    (message) {
      unawaited(_sendToEditor(message));
    },
    onPermissionChanged: (denied) {
      if (mounted) widget.controller.setBluetoothPermissionDenied(denied);
    },
  );

  Future<Map<String, Object?>> _handleNative(List<dynamic> arguments) async {
    try {
      if (!mounted || !_bridgeReady) throw StateError('Editor is unavailable.');
      final method = arguments.first as String;
      final value = arguments.length > 1 ? arguments[1] : null;
      Object? result;
      switch (method) {
        case 'scan':
          result = await _device.scan();
        case 'connect':
          await _device.connect(value as String);
        case 'disconnect':
          await _device.disconnect();
        case 'notifications':
          await _device.notifications(value as bool);
        case 'write':
          await _device.write(Uint8List.fromList((value as List).cast<int>()));
        case 'openFile':
          result = await _openFile();
        case 'saveFile':
          result = await _saveFile((value as Map).cast<String, String>());
        default:
          throw UnsupportedError('Unknown editor operation: $method');
      }
      return {'ok': true, 'value': result};
    } catch (error) {
      return {'ok': false, 'error': error.toString()};
    }
  }

  Future<String?> _openFile() async {
    // On Android SAF, custom `.json` MIME filtering often greys out `.json`
    // files saved by WeChat/QQ/Downloads as `application/octet-stream`.
    final file = Platform.isAndroid
        ? await FilePicker.pickFile(type: FileType.any)
        : await FilePicker.pickFile(
            type: FileType.custom,
            allowedExtensions: ['json'],
          );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    final String content;
    try {
      content = utf8.decode(bytes);
    } on FormatException {
      throw FormatException(
        widget.controller.text(
          '所选文件不是有效的 UTF-8 JSON 文件。',
          'The selected file is not valid UTF-8 JSON.',
        ),
      );
    }
    return content.startsWith('\uFEFF') ? content.substring(1) : content;
  }

  Future<bool> _saveFile(Map<String, String> payload) async {
    final fileName = payload['filename']!;
    final path = await FilePicker.saveFile(
      dialogTitle: widget.controller.text('保存文件', 'Save file'),
      fileName: fileName,
      mimeType: fileName.endsWith('.json') ? 'application/json' : 'image/jpeg',
      bytes: base64Decode(payload['base64']!),
    );
    return path != null;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<WebViewEnvironment?>(
    future: _editor.future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return Center(
          child: Text(widget.controller.text('正在加载积木区…', 'Loading blocks…')),
        );
      }
      return _cachedWebView ??= InAppWebView(
        webViewEnvironment: snapshot.data,
        initialFile: _page,
        // 积木区立即独占触控与拖拽手势，避免 Flutter 父手势竞技场导致长按/拖动迟滞
        gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          domStorageEnabled: true,
          useHybridComposition: true,
          useShouldOverrideUrlLoading: true,
          allowFileAccess: true,
          allowFileAccessFromFileURLs: true,
          allowUniversalAccessFromFileURLs: true,
          supportZoom: false,
          builtInZoomControls: false,
          displayZoomControls: false,
          overScrollMode: OverScrollMode.NEVER,
          mediaPlaybackRequiresUserGesture: false,
          isInspectable: kDebugMode,
          disableContextMenu: Platform.isAndroid || !kDebugMode,
        ),
        onWebViewCreated: _onCreated,
        shouldOverrideUrlLoading: (_, navigation) async {
          final url = navigation.request.url;
          return url?.scheme == 'file' && url!.path.endsWith('/$_page')
              ? NavigationActionPolicy.ALLOW
              : NavigationActionPolicy.CANCEL;
        },
        onLoadStop: (view, url) async {
          if (!mounted || _bridgeReady) return;
          _startStartupWatchdog(const Duration(seconds: 12));
          try {
            await view.evaluateJavascript(
              source: 'window.droneEduHost && window.droneEduHost.start()',
            );
          } catch (error) {
            if (mounted) widget.controller.markFailure(error.toString());
          }
        },
        onReceivedError: (_, request, error) {
          if (mounted && request.isForMainFrame == true) {
            widget.controller.markFailure(error.description);
          }
        },
        onRenderProcessGone: (_, detail) {
          if (mounted) {
            widget.controller.markFailure(
              widget.controller.text(
                'WebView 渲染进程已重置，请点击下方重试加载积木区。',
                'WebView renderer stopped unexpectedly. Tap Retry to reload blocks.',
              ),
            );
          }
        },
      );
    },
  );

  @override
  void dispose() {
    _startup?.cancel();
    widget.controller.sender = null;
    widget.controller.openBluetoothSettings = null;
    final bluetooth = _bluetooth;
    if (bluetooth != null) {
      unawaited(
        bluetooth.dispose().catchError((Object error) {
          debugPrint('EDU Bluetooth cleanup: $error');
        }),
      );
    }
    _webView = null;
    if (_environment != null) unawaited(_environment!.dispose());
    super.dispose();
  }
}
