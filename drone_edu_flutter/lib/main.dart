import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry, TargetPlatform,
        defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'workspace/april_tag.dart';
import 'workspace/block_guide.dart';
import 'workspace/drone_3d_arena.dart';
import 'workspace/drone_stage.dart';
import 'workspace/editor_view.dart';
import 'workspace/rc_controller_overlay.dart';
import 'workspace/workspace.dart';

const _orientationChannel = EventChannel(
  'com.edudrone.drone_edu_flutter/orientation_sensor',
);
const _blackLineLab = [0, 35, -20, 20, -20, 20];
const _factoryLineLab = [0, 4, -36, 15, -30, 5];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(['AprilTag'], aprilTag36h11License);
  });
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        systemNavigationBarColor: Color(0xFFDDF1FF),
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    );
  }
  runApp(const DroneEduApp());
}

Widget _buildEditor(WorkspaceController controller) =>
    EditorView(controller: controller);

class DroneEduApp extends StatelessWidget {
  const DroneEduApp({
    super.key,
    this.editorBuilder = _buildEditor,
    this.orientationStream,
  });

  final Widget Function(WorkspaceController) editorBuilder;
  final Stream<String>? orientationStream;

  @override
  Widget build(BuildContext context) {
    final isWindows =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final primaryFont = isWindows ? 'Microsoft YaHei UI' : null;
    const fontFallback = <String>[
      'Microsoft YaHei UI',
      'Microsoft YaHei',
      'PingFang SC',
      'Hiragino Sans GB',
      'Noto Sans CJK SC',
      'Noto Sans SC',
      'sans-serif',
    ];
    return MaterialApp(
      title: 'EDU 小飞机',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: primaryFont,
        fontFamilyFallback: fontFallback,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0284C7),
          primary: const Color(0xFF0284C7),
          secondary: const Color(0xFF14B8A6),
          error: const Color(0xFFDC2626),
          surface: const Color(0xFFF0F9FF),
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: Colors.transparent,
        textTheme: const TextTheme(
          titleLarge: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: Color(0xFF0F2942),
          ),
          titleMedium: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F2942),
          ),
          bodyMedium: TextStyle(fontSize: 13, color: Color(0xFF334155)),
          bodySmall: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
        ),
      ),
      home: WorkspacePage(
        editorBuilder: editorBuilder,
        orientationStream: orientationStream,
      ),
    );
  }
}

class WorkspacePage extends StatefulWidget {
  const WorkspacePage({
    super.key,
    required this.editorBuilder,
    this.orientationStream,
  });

  final Widget Function(WorkspaceController) editorBuilder;
  final Stream<String>? orientationStream;

  @override
  State<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends State<WorkspacePage> {
  final controller = WorkspaceController();
  bool showBluetooth = false;
  bool _authDialogOpen = false;
  void Function(DeviceSecurityResult result)? _securityResultListener;
  bool showCompactPanel = true;
  int _editorReloadKey = 0;
  double? _customSidePanelWidth;
  double? _customPortraitPanelHeight;
  bool _draggingSplitter = false;

  DeviceOrientation _lockedOrientation = DeviceOrientation.portraitUp;
  DeviceOrientation? _suggestedOrientation;
  StreamSubscription<dynamic>? _orientationSub;
  Timer? _rotateHintTimer;

  String text(String zh, String en) => controller.text(zh, en);
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    controller.addListener(_update);
    controller.onCodePreview = _showCodePreviewDialog;
    controller.onAlert = _showToast;
    controller.onPreflightResult = _handlePreflightResult;
    controller.onPhotoReceived = _showPhotoPreviewDialog;
    controller.onAuthRequired = _showDeviceAuthDialog;
    controller.onSecurityResult = _handleDeviceSecurityResult;
    if (!kIsWeb) {
      HardwareKeyboard.instance.addHandler(_onWorkspaceKey);
    }
    _initOrientationSensor();
  }

  void _initOrientationSensor() {
    final Stream<dynamic>? source = widget.orientationStream ??
        (_isAndroid ? _orientationChannel.receiveBroadcastStream() : null);
    if (source == null) return;
    _orientationSub = source.listen(
      (event) {
        final detected = _parseOrientation(event?.toString());
        if (detected == null || !mounted) return;
        if (detected == _lockedOrientation) {
          if (_suggestedOrientation != null) {
            _rotateHintTimer?.cancel();
            setState(() => _suggestedOrientation = null);
          }
          return;
        }
        _rotateHintTimer?.cancel();
        setState(() => _suggestedOrientation = detected);
        _rotateHintTimer = Timer(const Duration(seconds: 6), () {
          if (mounted && _suggestedOrientation != null) {
            setState(() => _suggestedOrientation = null);
          }
        });
      },
      onError: (_) {},
    );
  }

  DeviceOrientation? _parseOrientation(String? value) => switch (value) {
    'portraitUp' => DeviceOrientation.portraitUp,
    'landscapeLeft' => DeviceOrientation.landscapeLeft,
    'landscapeRight' => DeviceOrientation.landscapeRight,
    _ => null,
  };

  Future<void> _applySuggestedOrientation() async {
    final target = _suggestedOrientation;
    if (target == null) return;
    _rotateHintTimer?.cancel();
    setState(() {
      _lockedOrientation = target;
      _suggestedOrientation = null;
    });
    final isTargetLandscape =
        target == DeviceOrientation.landscapeLeft ||
        target == DeviceOrientation.landscapeRight;
    await SystemChrome.setPreferredOrientations([target]);
    if (_isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(
        isTargetLandscape
            ? SystemUiMode.immersiveSticky
            : SystemUiMode.edgeToEdge,
      );
      if (!isTargetLandscape) {
        SystemChrome.setSystemUIOverlayStyle(
          const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xFFDDF1FF),
            systemNavigationBarIconBrightness: Brightness.dark,
          ),
        );
      }
    }
  }

  void _showToast(String message, String type) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final isError = type == 'error';
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 2800),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          backgroundColor: isError
              ? const Color(0xFFDC2626)
              : const Color(0xFF0F2942),
          content: Row(
            children: [
              Icon(
                isError
                    ? Icons.error_outline_rounded
                    : Icons.info_outline_rounded,
                size: 18,
                color: isError ? Colors.white : const Color(0xFF38BDF8),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
  }

  void _update() {
    setState(() {});
  }

  @override
  void dispose() {
    if (!kIsWeb) {
      HardwareKeyboard.instance.removeHandler(_onWorkspaceKey);
    }
    if (_draggingSplitter) {
      _draggingSplitter = false;
      controller.popModalOverlay();
    }
    _rotateHintTimer?.cancel();
    _orientationSub?.cancel();
    controller.onSecurityResult = null;
    controller.onAuthRequired = null;
    controller.onPhotoReceived = null;
    controller.onPreflightResult = null;
    controller.onAlert = null;
    controller.onCodePreview = null;
    controller.removeListener(_update);
    controller.dispose();
    super.dispose();
  }

  void _handleDeviceSecurityResult(DeviceSecurityResult result) {
    final listener = _securityResultListener;
    if (listener != null) {
      listener(result);
      return;
    }
    if (result.message.isNotEmpty) {
      _showToast(result.message, result.ok ? 'info' : 'error');
    }
  }

  Future<void> _showDeviceAuthDialog(DeviceAuthPrompt prompt) async {
    if (!mounted || _authDialogOpen) return;
    _authDialogOpen = true;
    final pinCtrl = TextEditingController();
    var submitting = false;
    String? errorMsg;
    var unlocked = false;
    try {
      await _showOverlayDialog<void>(
        barrierDismissible: false,
        builder: (dialogCtx) {
          return StatefulBuilder(
            builder: (context, setModalState) {
              _securityResultListener = (res) {
                if (res.action != 'unlock') return;
                if (!context.mounted) return;
                if (res.ok) {
                  unlocked = true;
                  _securityResultListener = null;
                  Navigator.of(dialogCtx).pop();
                } else {
                  setModalState(() {
                    submitting = false;
                    errorMsg = res.message.isNotEmpty
                        ? res.message
                        : text('密码错误，请重新输入', 'Incorrect PIN. Try again.');
                  });
                }
              };

              void submit() {
                final val = pinCtrl.text.trim();
                if (!RegExp(r'^(\d{4,6}|0{10})$').hasMatch(val)) {
                  setModalState(() {
                    errorMsg = text(
                      '请输入 4–6 位数字密码',
                      'Enter a 4–6 digit numeric PIN',
                    );
                  });
                  return;
                }
                setModalState(() {
                  submitting = true;
                  errorMsg = null;
                });
                controller.unlockDevice(val);
              }

              final size = MediaQuery.sizeOf(context);
              final tight = size.height < 500 || size.width < 520;
              final modalW = (size.width * (tight ? 0.88 : 0.44))
                  .clamp(290.0, 410.0);

              return Dialog(
                backgroundColor: Colors.white,
                insetPadding: EdgeInsets.all(tight ? 12 : 24),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: modalW),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(tight ? 16 : 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          text('设备连接密码', 'Device Password'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          prompt.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          prompt.reason == 'changed'
                              ? text(
                                  '该飞机的连接密码已被修改，请输入新密码继续：',
                                  'This drone PIN was changed. Enter the new PIN:',
                                )
                              : text(
                                  '请输入 4–6 位数字密码（通过后本机自动记住）：',
                                  'Enter the 4–6 digit PIN for this drone:',
                                ),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF334155),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: pinCtrl,
                          autofocus: true,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          maxLength: 10,
                          enabled: !submitting,
                          onSubmitted: (_) => submit(),
                          decoration: InputDecoration(
                            isDense: true,
                            counterText: '',
                            hintText: text('输入 4–6 位数字密码', '4–6 digit PIN'),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: const BorderSide(
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: const BorderSide(
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: const BorderSide(
                                color: Color(0xFF0284C7),
                                width: 1.4,
                              ),
                            ),
                            errorText: errorMsg,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF475569),
                                side: const BorderSide(
                                  color: Color(0xFFCBD5E1),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: submitting
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(),
                              child: Text(
                                text('取消并断开', 'Cancel'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF0284C7),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: submitting ? null : submit,
                              child: submitting
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(text('验证解锁', 'Unlock')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
      if (!unlocked && controller.connected != null && controller.deviceSecurity.locked) {
        controller.invoke('disconnect', prompt.deviceId);
      }
    } finally {
      _securityResultListener = null;
      _authDialogOpen = false;
      pinCtrl.dispose();
    }
  }

  Future<void> _showDeviceSettingsDialog() async {
    if (!mounted || controller.connected == null) return;
    final sec = controller.deviceSecurity;
    final rawName = sec.rawName ?? controller.connected!;
    final initialSuffix = rawName.startsWith('PZ-') ? rawName.substring(3) : rawName;
    final aliasCtrl = TextEditingController(text: sec.alias ?? '');
    final bleSuffixCtrl = TextEditingController(
      text: initialSuffix.length <= 11 ? initialSuffix : '',
    );
    final pinCtrl = TextEditingController();
    final pinConfirmCtrl = TextEditingController();
    var working = false;
    String? feedbackMsg;
    var feedbackError = false;

    try {
      await _showOverlayDialog<void>(
        builder: (dialogCtx) {
          return StatefulBuilder(
            builder: (context, setModalState) {
              final curSec = controller.deviceSecurity;
              _securityResultListener = (res) {
                if (!context.mounted) return;
                setModalState(() {
                  working = false;
                  feedbackMsg = res.message;
                  feedbackError = !res.ok;
                  if (res.ok && res.action == 'setPin') {
                    pinCtrl.clear();
                    pinConfirmCtrl.clear();
                  }
                });
                if (res.ok && res.willDisconnect) {
                  _securityResultListener = null;
                  Navigator.of(dialogCtx).pop();
                  _showToast(res.message, 'info');
                }
              };

              final size = MediaQuery.sizeOf(context);
              final tight = size.height < 500 || size.width < 520;
              final modalW = (size.width * (tight ? 0.92 : 0.52))
                  .clamp(310.0, 490.0);
              final modalMaxH = (size.height * (tight ? 0.90 : 0.82))
                  .clamp(260.0, 620.0);

              void saveLocalAlias() {
                setModalState(() {
                  working = true;
                  feedbackMsg = null;
                });
                controller.renameDevice(
                  localAlias: aliasCtrl.text.trim(),
                  updateBroadcast: false,
                );
              }

              void saveBroadcastName({bool restoreDefault = false}) {
                final suffix = restoreDefault ? '' : bleSuffixCtrl.text.trim();
                if (!restoreDefault &&
                    !RegExp(r'^[A-Za-z0-9_-]{1,11}$').hasMatch(suffix)) {
                  setModalState(() {
                    feedbackError = true;
                    feedbackMsg = text(
                      '蓝牙广播名后缀仅支持 1–11 位英文字母、数字、- 或 _',
                      'BLE name suffix must be 1–11 ASCII letters, digits, - or _',
                    );
                  });
                  return;
                }
                setModalState(() {
                  working = true;
                  feedbackMsg = null;
                });
                controller.renameDevice(
                  localAlias: aliasCtrl.text.trim(),
                  bleSuffix: suffix,
                  updateBroadcast: true,
                );
              }

              void savePin({bool clear = false}) {
                if (!clear) {
                  final p1 = pinCtrl.text.trim();
                  final p2 = pinConfirmCtrl.text.trim();
                  if (!RegExp(r'^\d{4,6}$').hasMatch(p1)) {
                    setModalState(() {
                      feedbackError = true;
                      feedbackMsg = text(
                        '密码必须为 4–6 位数字',
                        'PIN must be 4–6 digits',
                      );
                    });
                    return;
                  }
                  if (p1 != p2) {
                    setModalState(() {
                      feedbackError = true;
                      feedbackMsg = text(
                        '两次输入的密码不一致',
                        'PIN confirmation does not match',
                      );
                    });
                    return;
                  }
                  setModalState(() {
                    working = true;
                    feedbackMsg = null;
                  });
                  controller.setDevicePin(p1);
                } else {
                  setModalState(() {
                    working = true;
                    feedbackMsg = null;
                  });
                  controller.setDevicePin('');
                }
              }

              InputDecoration flatField({
                String? hintText,
                String? prefixText,
                Widget? suffixIcon,
              }) => InputDecoration(
                isDense: true,
                counterText: '',
                hintText: hintText,
                hintStyle: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF94A3B8),
                ),
                prefixText: prefixText,
                prefixStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
                suffixIcon: suffixIcon,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
                disabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(
                    color: Color(0xFF0284C7),
                    width: 1.4,
                  ),
                ),
              );

              final primaryBtnStyle = FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              );
              final secondaryBtnStyle = OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF334155),
                side: const BorderSide(color: Color(0xFFCBD5E1)),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              );

              return Dialog(
                backgroundColor: Colors.white,
                insetPadding: EdgeInsets.all(tight ? 10 : 20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: modalW,
                    maxHeight: modalMaxH,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          tight ? 16 : 20,
                          tight ? 12 : 16,
                          tight ? 8 : 12,
                          12,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    text('设备名称与密码', 'Device Settings'),
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    rawName,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: working
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(),
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 20,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: Color(0xFFE2E8F0)),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.all(tight ? 16 : 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (feedbackMsg != null)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 14),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: feedbackError
                                        ? const Color(0xFFFEF2F2)
                                        : const Color(0xFFF0FDF4),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: feedbackError
                                          ? const Color(0xFFFECACA)
                                          : const Color(0xFFBBF7D0),
                                    ),
                                  ),
                                  child: Text(
                                    feedbackMsg!,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: feedbackError
                                          ? const Color(0xFFB91C1C)
                                          : const Color(0xFF15803D),
                                    ),
                                  ),
                                ),
                              // Section 1: Device Name
                              Text(
                                text('设备名称', 'Device Name'),
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                text('本机备注名（支持中文）', 'Local Nickname'),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF475569),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: aliasCtrl,
                                      maxLength: 20,
                                      enabled: !working,
                                      decoration: flatField(
                                        hintText: text('如：1号教学机', 'e.g. Drone #1'),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    style: secondaryBtnStyle,
                                    onPressed: working ? null : saveLocalAlias,
                                    child: Text(text('保存', 'Save')),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Text(
                                text(
                                  '蓝牙广播名（所有设备可见，1–11 位英文或数字）',
                                  'BLE Broadcast Name (1–11 ASCII)',
                                ),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF475569),
                                ),
                              ),
                              const SizedBox(height: 5),
                              TextField(
                                controller: bleSuffixCtrl,
                                maxLength: 11,
                                enabled: !working && curSec.supported,
                                decoration: flatField(
                                  prefixText: 'PZ-',
                                  hintText: 'MyDrone01',
                                ),
                              ),
                              const SizedBox(height: 10),
                              if (!curSec.supported)
                                Text(
                                  text(
                                    '当前固件仅支持本机备注名；刷入实验固件后可写入永久蓝牙名与密码。',
                                    'Stock firmware detected: local alias only. Flash experimental firmware for BLE rename & PIN.',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                )
                              else
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    FilledButton(
                                      style: primaryBtnStyle,
                                      onPressed: working
                                          ? null
                                          : () => saveBroadcastName(),
                                      child: Text(
                                        text('写入蓝牙名', 'Write BLE Name'),
                                      ),
                                    ),
                                    OutlinedButton(
                                      style: secondaryBtnStyle,
                                      onPressed: working
                                          ? null
                                          : () => saveBroadcastName(
                                              restoreDefault: true,
                                            ),
                                      child: Text(
                                        text('恢复出厂名', 'Restore Default'),
                                      ),
                                    ),
                                  ],
                                ),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Divider(
                                  height: 1,
                                  color: Color(0xFFE2E8F0),
                                ),
                              ),
                              // Section 2: Connection Password
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      text('连接密码', 'Connection Password'),
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: curSec.pinSet
                                              ? const Color(0xFF16A34A)
                                              : const Color(0xFF94A3B8),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        curSec.pinSet
                                            ? text('已加密', 'Protected')
                                            : text('未设密码', 'Open'),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: curSec.pinSet
                                              ? const Color(0xFF15803D)
                                              : const Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          text(
                                            curSec.pinSet
                                                ? '新密码（4–6 位数字）'
                                                : '密码（4–6 位数字）',
                                            'New PIN (4–6 digits)',
                                          ),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        TextField(
                                          controller: pinCtrl,
                                          obscureText: true,
                                          keyboardType: TextInputType.number,
                                          maxLength: 6,
                                          enabled:
                                              !working && curSec.supported,
                                          decoration: flatField(
                                            hintText: '••••',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          text('确认密码', 'Confirm PIN'),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        TextField(
                                          controller: pinConfirmCtrl,
                                          obscureText: true,
                                          keyboardType: TextInputType.number,
                                          maxLength: 6,
                                          enabled:
                                              !working && curSec.supported,
                                          decoration: flatField(
                                            hintText: '••••',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  FilledButton(
                                    style: primaryBtnStyle,
                                    onPressed: working || !curSec.supported
                                        ? null
                                        : () => savePin(),
                                    child: Text(
                                      curSec.pinSet
                                          ? text('修改密码', 'Update PIN')
                                          : text('设置密码', 'Set PIN'),
                                    ),
                                  ),
                                  if (curSec.pinSet && curSec.supported)
                                    OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: const Color(0xFFDC2626),
                                        side: const BorderSide(
                                          color: Color(0xFFEF4444),
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 9,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        textStyle: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      onPressed: working
                                          ? null
                                          : () => savePin(clear: true),
                                      child: Text(
                                        text('清除密码', 'Remove PIN'),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                text(
                                  '密码保存在飞控内，本机将自动记住。如忘记密码，可将未解锁飞机倒扣翻面并在解锁框输入 10 个 0 重置，或在地面站将 BleSec_PinSet 设为 0。',
                                  'PIN is saved on the drone and remembered here. If forgotten, flip the disarmed drone upside-down and enter ten 0s, or set BleSec_PinSet = 0 in Ground Station.',
                                ),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  height: 1.45,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      _securityResultListener = null;
      aliasCtrl.dispose();
      bleSuffixCtrl.dispose();
      pinCtrl.dispose();
      pinConfirmCtrl.dispose();
    }
  }

  void _handleRunPressed() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (controller.executing) {
      controller.invoke('run');
      return;
    }
    if (controller.flightRunLocked) {
      _showToast(
        text(
          '🔒 实机运行已锁定（仅仿真模式），请先点击「解锁实机」',
          'Real-flight is locked (simulation only). Unlock first.',
        ),
        'warning',
      );
      return;
    }
    controller.invoke('preflightCheck');
  }

  Future<void> _handlePreflightResult(
    List<PreflightIssue> issues,
    double voltage,
  ) async {
    if (!mounted) return;
    if (issues.isEmpty) {
      controller.invoke('run');
      return;
    }
    final hasError = issues.any((i) => i.severity == 'error');
    final proceed = await _showOverlayDialog<bool>(
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        final tight = size.height < 500 || size.width < 520;
        final modalW = (size.width * (tight ? 0.90 : 0.65)).clamp(300.0, 480.0);
        final modalMaxH = (size.height * (tight ? 0.88 : 0.72)).clamp(220.0, 460.0);
        return Dialog(
          backgroundColor: const Color(0xFFF8FCFF),
          insetPadding: EdgeInsets.all(tight ? 10 : 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: modalW, maxHeight: modalMaxH),
            child: Padding(
              padding: EdgeInsets.all(tight ? 12 : 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: hasError
                              ? const Color(0xFFFFF1F2)
                              : const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          hasError
                              ? Icons.error_outline_rounded
                              : Icons.shield_outlined,
                          size: 16,
                          color: hasError
                              ? const Color(0xFFE11D48)
                              : const Color(0xFFD97706),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          text('起飞前安全检查', 'Pre-flight Safety Check'),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F2942),
                          ),
                        ),
                      ),
                      if (voltage > 0)
                        Text(
                          '${voltage.toStringAsFixed(2)}V',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF475569),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final issue in issues)
                            Container(
                              margin: const EdgeInsets.only(bottom: 7),
                              padding: const EdgeInsets.all(9),
                              decoration: BoxDecoration(
                                color: issue.severity == 'error'
                                    ? const Color(0xFFFFF1F2)
                                    : const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: issue.severity == 'error'
                                      ? const Color(0xFFFECDD3)
                                      : const Color(0xFFFDE68A),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    issue.severity == 'error'
                                        ? Icons.cancel_outlined
                                        : Icons.warning_amber_rounded,
                                    size: 16,
                                    color: issue.severity == 'error'
                                        ? const Color(0xFFE11D48)
                                        : const Color(0xFFD97706),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      issue.message,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: issue.severity == 'error'
                                            ? const Color(0xFFBE123C)
                                            : const Color(0xFF92400E),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(text('返回修改', 'Back to edit')),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: hasError
                              ? const Color(0xFFDC2626)
                              : const Color(0xFF0EA5E9),
                        ),
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(text('仍要运行', 'Run anyway')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (mounted && proceed == true) {
      controller.invoke('run');
    }
  }

  Future<void> _showVisionDialog() async {
    await _showOverlayDialog<void>(
      builder: (context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final vision = controller.vision;
          final controlsEnabled = controller.canUseGroundCamera;
          final lineLab = vision.lineLab;
          final isReceivingPhoto = vision.photoStatus == 'receiving';
          final lineMode = vision.downMode == 'line';
          final modeError = vision.modeError;
          final modeLabel = isReceivingPhoto
              ? text('拍照模式', 'Photo mode')
              : lineMode
              ? text('巡线模式', 'Line mode')
              : text('AprilTag 模式', 'AprilTag mode');
          final cameraActive =
              controller.connected != null &&
              !controller.simulating &&
              !isReceivingPhoto;
          final modeFeedback = cameraActive
              ? switch (vision.downMode) {
                  _ when vision.modeSwitching => (
                    text(
                      '正在等待飞控确认相机设置',
                      'Waiting for the flight controller to confirm the camera settings',
                    ),
                    Icons.hourglass_top_rounded,
                    const Color(0xFF0369A1),
                    const Color(0xFFE0F2FE),
                  ),
                  _ when modeError != null => (
                    text('相机设置未确认', 'Camera settings unconfirmed'),
                    Icons.error_outline_rounded,
                    const Color(0xFF9F1239),
                    const Color(0xFFFFE4E6),
                  ),
                  'line' || 'tag' => (
                    '$modeLabel · ${text('飞控已确认', 'Confirmed by flight controller')}',
                    Icons.check_circle_outline_rounded,
                    const Color(0xFF065F46),
                    const Color(0xFFD1FAE5),
                  ),
                  _ => null,
                }
              : null;
          final showLineTest =
              controlsEnabled &&
              lineMode &&
              !vision.modeSwitching &&
              modeError == null;
          final tagStatus = switch (vision.telemetry) {
            _ when controller.connected == null => text(
              '连接飞机后自动读取识别结果',
              'Connect to read tag results automatically',
            ),
            _ when controller.simulating => text(
              '模拟运行中，暂停读取实机标签',
              'Reading aircraft tags is paused during simulation',
            ),
            _ when vision.photoStatus == 'receiving' => text(
              '拍照期间暂停读取标签',
              'Tag readings paused during photo capture',
            ),
            'available' when vision.tagId != null => text(
              '已识别标签 #${vision.tagId}',
              'Tag #${vision.tagId} detected',
            ),
            'available' => text(
              '已开始读取，暂未检测到标签',
              'Tag readings active, no tag detected',
            ),
            'unsupported' => text(
              '飞机遥测未提供标签结果',
              'Aircraft telemetry has no tag data',
            ),
            'stale' => text(
              '视觉遥测中断，等待恢复',
              'Vision telemetry interrupted, waiting to resume',
            ),
            _ => text(
              '已连接，等待首帧视觉遥测',
              'Connected, waiting for the first vision reading',
            ),
          };
          final photoKb = (vision.photoBytes / 1024).toStringAsFixed(1);
          final retryHint = vision.photoRetries > 0
              ? text(' · 自动重传 ${vision.photoRetries} 次', ' · ${vision.photoRetries} retries')
              : '';
          final photoStatus = switch (vision.photoStatus) {
            'receiving' when vision.photoFragments > 0 => text(
              '正在回传照片 · ${vision.photoFragments} 片 ($photoKb KB)$retryHint',
              'Receiving photo · ${vision.photoFragments} fragments ($photoKb KB)$retryHint',
            ),
            'receiving' when vision.photoStage == 'capturing' => text(
              '飞控已确认，等待下视 OpenMV 拍照压缩…',
              'Flight controller acknowledged, waiting for OpenMV JPEG…',
            ),
            'receiving' => text(
              '正在发送拍照指令 (0x2C)…$retryHint',
              'Sending photo request (0x2C)…$retryHint',
            ),
            'complete' => () {
              final sec = vision.photoDurationMs != null
                  ? ' · ${(vision.photoDurationMs! / 1000).toStringAsFixed(1)}s'
                  : '';
              final sizePart = vision.photoBytes > 0 ? ' · $photoKb KB' : '';
              return text('照片已接收$sizePart$sec', 'Photo received$sizePart$sec');
            }(),
            'error' => vision.photoError ?? text('拍照失败', 'Photo failed'),
            _ => null,
          };
          final laserAlt = (controller.readings['laserHeight'] ?? 0).toDouble();
          final lastPhoto = controller.lastPhoto;
          final photos = controller.photoHistory;
          return AlertDialog(
            scrollable: true,
            title: Row(
              children: [
                const Icon(Icons.photo_camera_outlined, size: 20, color: Color(0xFF0284C7)),
                const SizedBox(width: 8),
                Expanded(child: Text(text('OpenMV 视觉与拍照', 'OpenMV Vision & Photo'))),
              ],
            ),
            content: SizedBox(
              width: 390,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    text('下视相机 (OpenMV)', 'Downward-facing camera (OpenMV)'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (modeFeedback case (
                    final label,
                    final icon,
                    final ink,
                    final fill,
                  )) ...[
                    const SizedBox(height: 4),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: fill,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(icon, size: 17, color: ink),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                label,
                                style: TextStyle(
                                  color: ink,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (modeError != null) Text(modeError),
                  ],
                  if (!cameraActive ||
                      (!lineMode && !vision.modeSwitching && modeError == null)) ...[
                    Text(tagStatus, style: Theme.of(context).textTheme.titleSmall),
                    if (cameraActive &&
                        vision.telemetry == 'available' &&
                        vision.tagId == null)
                      Text(
                        text(
                          '将标签放到下视镜头的视野内。',
                          'Place the tag in view of the downward-facing camera.',
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Tooltip(
                        message: lineMode
                            ? text('切换到 AprilTag 模式', 'Switch to AprilTag mode')
                            : text('切换到巡线模式', 'Switch to line mode'),
                        child: OutlinedButton.icon(
                          onPressed: controlsEnabled
                              ? () => controller.invoke(
                                  'setGroundCameraMode',
                                  lineMode ? 'downTag' : 'downLine',
                                )
                              : null,
                          icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                          label: Text(modeLabel),
                        ),
                      ),
                      if (lineMode)
                        OutlinedButton(
                          onPressed: controlsEnabled ? _showLineLabDialog : null,
                          child: Text(text('巡线 LAB 阈值', 'Line LAB thresholds')),
                        ),
                    ],
                  ),
                  if (lineMode && lineLab != null)
                    Text(
                      '${text('飞控已确认', 'Flight controller confirmed')} · '
                      'L ${lineLab[0]}–${lineLab[1]} · A ${lineLab[2]}–${lineLab[3]} · B ${lineLab[4]}–${lineLab[5]}',
                    ),
                  if (showLineTest) ...[
                    const SizedBox(height: 10),
                    Text(
                      text('黑线地面测试', 'Ground test for black-line detection'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      text(
                        '保持飞机在地面且电机锁定，用浅色哑光板贴黑色胶带，来回移入和移出下视镜头中央。',
                        'Keep the drone on the ground and disarmed. Move a strip of black tape on a light matte board into and out of the camera’s central view.',
                      ),
                    ),
                    Text(
                      text(
                        '观察 OpenMV 板上的绿灯。识别到线时亮，移走黑线后应熄灭。网页收不到实机识线结果。',
                        'Watch the green LED on the OpenMV board. It lights when a line is detected and goes out when the line is removed. The Web app receives no line-detection results.',
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton.icon(
                        onPressed: controlsEnabled
                            ? () => controller.invoke('capturePhoto')
                            : null,
                        icon: isReceivingPhoto
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.photo_camera_outlined),
                        label: Text(
                          isReceivingPhoto
                              ? text('回传中…', 'Receiving…')
                              : text('OpenMV 拍照', 'Take Photo'),
                        ),
                      ),
                      if (isReceivingPhoto)
                        OutlinedButton.icon(
                          onPressed: () => controller.invoke('cancelPhoto'),
                          icon: const Icon(Icons.close_rounded, size: 16),
                          label: Text(text('取消拍照', 'Cancel')),
                        ),
                      if (lastPhoto != null && !isReceivingPhoto)
                        OutlinedButton.icon(
                          onPressed: () => _showPhotoPreviewDialog(lastPhoto),
                          icon: const Icon(Icons.fullscreen_rounded, size: 17),
                          label: Text(text('查看大图', 'View Photo')),
                        ),
                    ],
                  ),
                  if (isReceivingPhoto) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: const LinearProgressIndicator(minHeight: 5),
                    ),
                  ],
                  if (photoStatus != null) ...[
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: vision.photoStatus == 'error'
                            ? const Color(0xFFFEF2F2)
                            : vision.photoStatus == 'complete'
                            ? const Color(0xFFECFDF5)
                            : const Color(0xFFF0F9FF),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: vision.photoStatus == 'error'
                              ? const Color(0xFFFCA5A5)
                              : vision.photoStatus == 'complete'
                              ? const Color(0xFF6EE7B7)
                              : const Color(0xFFBAE6FD),
                        ),
                      ),
                      child: Text(
                        photoStatus,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: vision.photoStatus == 'error'
                              ? const Color(0xFFDC2626)
                              : vision.photoStatus == 'complete'
                              ? const Color(0xFF047857)
                              : const Color(0xFF0369A1),
                        ),
                      ),
                    ),
                  ],
                  if (lastPhoto != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: const Color(0xFFBAE6FD)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          GestureDetector(
                            onTap: () => _showPhotoPreviewDialog(lastPhoto),
                            child: SizedBox(
                              height: 148,
                              child: Image.memory(
                                lastPhoto.bytes,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Center(
                                  child: Text(
                                    text('图像解码失败', 'Unable to decode image'),
                                    style: const TextStyle(color: Colors.white70),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Container(
                            color: const Color(0xFFF8FCFF),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${(lastPhoto.byteLength / 1024).toStringAsFixed(1)} KB'
                                    '${lastPhoto.fragments != null ? ' · ${lastPhoto.fragments} 片' : ''}'
                                    '${lastPhoto.durationMs != null ? ' · ${(lastPhoto.durationMs! / 1000).toStringAsFixed(1)}s' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF334155),
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  ),
                                  onPressed: () => controller.invoke('savePhoto', lastPhoto.filename),
                                  icon: const Icon(Icons.download_rounded, size: 15),
                                  label: Text(text('保存', 'Save')),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (photos.length > 1) ...[
                      const SizedBox(height: 8),
                      Text(
                        text('本次拍摄记录 (${photos.length})', 'Session Captures (${photos.length})'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 5),
                      SizedBox(
                        height: 54,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: photos.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 6),
                          itemBuilder: (_, index) {
                            final item = photos[index];
                            return GestureDetector(
                              onTap: () => _showPhotoPreviewDialog(item),
                              child: Container(
                                width: 72,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: index == 0
                                        ? const Color(0xFF0284C7)
                                        : const Color(0xFFCBD5E1),
                                    width: index == 0 ? 1.8 : 1,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Image.memory(
                                  item.bytes,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const Icon(
                                    Icons.broken_image_outlined,
                                    color: Colors.white54,
                                    size: 18,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                  if (controller.connected != null &&
                      !controller.armed &&
                      laserAlt >= 0.08) ...[
                    const SizedBox(height: 6),
                    Text(
                      text(
                        '提示：当前激光高度 ${laserAlt.toStringAsFixed(2)} m，手持对准拍摄时请保持电机未解锁。',
                        'Note: Laser height is ${laserAlt.toStringAsFixed(2)} m. Keep motors disarmed while holding to aim.',
                      ),
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF0369A1)),
                    ),
                  ],
                  if (!controlsEnabled &&
                      !vision.modeSwitching &&
                      !isReceivingPhoto) ...[
                    const SizedBox(height: 6),
                    Text(
                      controller.connected == null
                          ? text(
                              '请先连接飞机蓝牙后再进行模式切换与拍照。',
                              'Connect Bluetooth to the drone before changing modes or taking photos.',
                            )
                          : text(
                              '飞行或程序执行期间禁止拍照与切模式，请降落且电机未解锁后再操作。',
                              'Disarm motors and stop flight programs before taking photos or changing camera modes.',
                            ),
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(text('关闭', 'Close')),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showSimulationTagDialog() async {
    final current = controller.vision.demoTagId;
    final initial = current >= 0 ? current : 4;
    int? draft = initial;
    final selected = await _showOverlayDialog<int>(
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final id = draft;
          final valid = id != null && id >= 0 && id <= aprilTag36h11MaxId;
          return AlertDialog(
            title: Text(text('仿真 AprilTag', 'Simulated AprilTag')),
            scrollable: true,
            content: SizedBox(
              width: 260,
              child: TextFormField(
                initialValue: '$initial',
                autofocus: true,
                selectAllOnFocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: text('标签编号', 'Tag ID'),
                  helperText: '0–$aprilTag36h11MaxId',
                  errorText: valid
                      ? null
                      : text('请输入有效的标签编号', 'Enter a valid tag ID'),
                ),
                onChanged: (value) => setState(() {
                  draft = int.tryParse(value.trim(), radix: 10);
                }),
                onFieldSubmitted: (_) {
                  if (valid) Navigator.pop(context, id);
                },
              ),
            ),
            actions: [
              if (current >= 0)
                TextButton(
                  onPressed: () => Navigator.pop(context, -1),
                  child: Text(text('移除标签', 'Remove tag')),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(text('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(context, id) : null,
                child: Text(text('应用', 'Apply')),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && selected != null) {
      controller.invoke('setVisionDemoTag', '$selected');
    }
  }

  Future<void> _showLineLabDialog({bool simulation = false}) async {
    final stored = simulation ? controller.vision.simLineLab : controller.vision.lineLab;
    final draft = <int?>[...stored ?? _blackLineLab];
    var presetRevision = 0;
    final minimum = text('最小', 'min');
    final maximum = text('最大', 'max');
    final labels = ['L $minimum', 'L $maximum', 'A $minimum', 'A $maximum', 'B $minimum', 'B $maximum'];
    final selected = await _showOverlayDialog<List<int>>(
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          void loadPreset(List<int> values) {
            setState(() {
              draft.setAll(0, values);
              presetRevision++;
            });
          }

          bool inRange(int index) {
            final value = draft[index];
            return value != null &&
                value >= (index < 2 ? 0 : -128) &&
                value <= (index < 2 ? 100 : 127);
          }

          final inBounds = List.generate(6, inRange).every((value) => value);
          final valid = inBounds && [0, 2, 4].every((index) => draft[index]! <= draft[index + 1]!);
          return AlertDialog(
            scrollable: true,
            title: Text(simulation
                ? text('仿真巡线 LAB 阈值', 'Simulated line LAB thresholds')
                : text('巡线 LAB 阈值', 'Line LAB thresholds')),
            content: SizedBox(
              width: 270,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => loadPreset(_blackLineLab),
                        child: Text(text('黑线预设', 'Black line preset')),
                      ),
                      TextButton(
                        onPressed: () => loadPreset(_factoryLineLab),
                        child: Text(text('原厂阈值', 'Factory thresholds')),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      for (var index = 0; index < labels.length; index++)
                        SizedBox(
                          width: 124,
                          child: TextFormField(
                            key: ValueKey((index, presetRevision)),
                            initialValue: '${draft[index] ?? ''}',
                            keyboardType: const TextInputType.numberWithOptions(signed: true),
                            decoration: InputDecoration(
                              labelText: labels[index],
                              errorText: inRange(index) ? null : (index < 2 ? '0–100' : '−128–127'),
                            ),
                            onChanged: (value) => setState(() {
                              draft[index] = int.tryParse(value.trim(), radix: 10);
                            }),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(inBounds && !valid
                      ? text('每组最小值须小于或等于最大值。', 'Each minimum must be at most its maximum.')
                      : simulation
                      ? text('仿真地面测试线的 LAB 值为 2、0、0。', 'The simulated test line has LAB values 2, 0, 0.')
                      : text('黑线预设适合浅色地面上的哑光黑胶带。应用后切到巡线模式，在地面观察 OpenMV 的绿色识别灯。',
                          'The black line preset is for matte black tape on a light surface. Apply it, select line mode and check the green OpenMV indicator on the ground.')),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(text('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(context, draft.cast<int>().toList()) : null,
                child: Text(text('应用', 'Apply')),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && selected != null) {
      controller.invoke(simulation ? 'setSimLineLab' : 'setGroundLineLab', jsonEncode(selected));
    }
  }

  Future<void> _editSimCameraTarget() => controller.vision.simCameraMode == 'line'
      ? _showLineLabDialog(simulation: true)
      : _showSimulationTagDialog();

  bool get _simVisualDetected => controller.vision.simCameraMode == 'line'
      ? controller.readings['simLineDetected'] == 1
      : (controller.readings['qrCodeId'] ?? -1) >= 0;

  Future<void> _showPhotoPreviewDialog(DronePhoto initialPhoto) async {
    if (!mounted) return;
    final history = controller.photoHistory.isNotEmpty
        ? List<DronePhoto>.from(controller.photoHistory)
        : <DronePhoto>[initialPhoto];
    var currentIndex = history.indexWhere((p) => p.filename == initialPhoto.filename);
    if (currentIndex < 0) {
      history.insert(0, initialPhoto);
      currentIndex = 0;
    }
    await _showOverlayDialog<void>(
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final photo = history[currentIndex];
            final kb = (photo.byteLength / 1024).toStringAsFixed(1);
            final metaParts = <String>[
              photo.filename,
              '$kb KB',
              if (photo.fragments != null)
                text('${photo.fragments} 片', '${photo.fragments} chunks'),
              if (photo.durationMs != null)
                '${(photo.durationMs! / 1000).toStringAsFixed(1)}s',
            ];
            final size = MediaQuery.sizeOf(context);
            final tight = size.height < 500 || size.width < 520;
            final modalW = (size.width * (tight ? 0.92 : 0.72)).clamp(300.0, 640.0);
            final modalH = (size.height * (tight ? 0.90 : 0.80)).clamp(240.0, 540.0);
            return Dialog(
              backgroundColor: const Color(0xFFF8FCFF),
              insetPadding: EdgeInsets.all(tight ? 8 : 20),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: SizedBox(
                width: modalW,
                height: modalH,
                child: Padding(
                  padding: EdgeInsets.all(tight ? 10 : 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0F2FE),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(
                              Icons.photo_camera_rounded,
                              size: 16,
                              color: Color(0xFF0284C7),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  history.length > 1
                                      ? '${text('无人机拍照预览', 'Drone Photo Preview')} (${currentIndex + 1}/${history.length})'
                                      : text('无人机拍照预览', 'Drone Photo Preview'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F2942),
                                  ),
                                ),
                                Text(
                                  metaParts.join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (history.length > 1) ...[
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.chevron_left_rounded),
                              tooltip: text('上一张', 'Previous'),
                              onPressed: currentIndex > 0
                                  ? () => setModalState(() => currentIndex--)
                                  : null,
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.chevron_right_rounded),
                              tooltip: text('下一张', 'Next'),
                              onPressed: currentIndex < history.length - 1
                                  ? () => setModalState(() => currentIndex++)
                                  : null,
                            ),
                          ],
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(Icons.download_rounded),
                            tooltip: text('保存照片', 'Save photo'),
                            onPressed: () =>
                                controller.invoke('savePhoto', photo.filename),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: Text(text('关闭', 'Close')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            color: const Color(0xFF0F172A),
                            child: InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 5.0,
                              child: Image.memory(
                                photo.bytes,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Text(
                                      text('图像解码失败', 'Unable to decode image'),
                                      style: const TextStyle(color: Colors.white70),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showBlockGuideDialog() async {
    if (!mounted) return;
    await _showOverlayDialog<void>(
      builder: (context) => BlockGuideDialog(zh: controller.zh),
    );
  }

  Future<String?> _promptProjectName({
    required String title,
    String initial = '',
  }) async {
    final textController = TextEditingController(text: initial);
    try {
      return await _showOverlayDialog<String>(
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFFF8FCFF),
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          titlePadding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          contentPadding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
          actionsPadding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: TextField(
              controller: textController,
              autofocus: true,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                hintText: text('输入项目名称', 'Enter project name'),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onSubmitted: (v) => Navigator.pop(context, v.trim()),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(text('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, textController.text.trim()),
              child: Text(text('确定', 'OK')),
            ),
          ],
        ),
      );
    } finally {
      textController.dispose();
    }
  }

  Future<void> _showProjectsDialog() async {
    if (!mounted) return;
    await _showOverlayDialog<void>(
      builder: (dialogContext) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final size = MediaQuery.sizeOf(context);
          final tight = size.height < 500 || size.width < 520;
          final modalW = (size.width * (tight ? 0.94 : 0.72)).clamp(300.0, 580.0);
          final modalH = (size.height * (tight ? 0.90 : 0.76)).clamp(240.0, 500.0);
          return Dialog(
            backgroundColor: const Color(0xFFF8FCFF),
            insetPadding: EdgeInsets.all(tight ? 8 : 20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: SizedBox(
              width: modalW,
              height: modalH,
              child: Padding(
                padding: EdgeInsets.all(tight ? 10 : 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE0F2FE),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.workspaces_outline,
                            size: 16,
                            color: Color(0xFF0284C7),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            text('我的项目', 'My Projects'),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F2942),
                            ),
                          ),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                          onPressed: () => Navigator.pop(dialogContext),
                          child: Text(text('完成', 'Done')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFE0F2FE),
                              foregroundColor: const Color(0xFF0369A1),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () async {
                              final name = await _promptProjectName(
                                title: text('新建空白项目', 'New Blank Project'),
                              );
                              if (name != null && name.isNotEmpty) {
                                controller.invoke('projectCreate', name);
                              }
                            },
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: Text(text('新建空白', 'New')),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0369A1),
                              side: const BorderSide(color: Color(0xFFBAE6FD)),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () async {
                              final name = await _promptProjectName(
                                title: text('另存当前为新项目', 'Save Current As'),
                                initial: '${controller.activeProjectName} 2',
                              );
                              if (name != null && name.isNotEmpty) {
                                controller.invoke('projectSaveAs', name);
                              }
                            },
                            icon: const Icon(Icons.copy_all_rounded, size: 15),
                            label: Text(text('另存为', 'Save As')),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF334155),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () {
                              Navigator.pop(dialogContext);
                              controller.invoke('open');
                            },
                            icon: const Icon(Icons.file_open_outlined, size: 15),
                            label: Text(text('导入 JSON', 'Import')),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF334155),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () {
                              Navigator.pop(dialogContext);
                              controller.invoke('save');
                            },
                            icon: const Icon(Icons.download_outlined, size: 15),
                            label: Text(text('导出 JSON', 'Export')),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: controller.projects.isEmpty
                          ? Center(
                              child: Text(
                                text('暂无保存的项目', 'No saved projects yet'),
                                style: const TextStyle(color: Color(0xFF64748B)),
                              ),
                            )
                          : ListView.separated(
                              itemCount: controller.projects.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (context, idx) {
                                final p = controller.projects[idx];
                                final isActive =
                                    p.id == controller.activeProjectId;
                                return Material(
                                  color: isActive
                                      ? const Color(0xFFE0F2FE)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(11),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(11),
                                    onTap: isActive
                                        ? null
                                        : () {
                                            controller.invoke(
                                              'projectOpen',
                                              p.id,
                                            );
                                            Navigator.pop(dialogContext);
                                          },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(
                                          color: isActive
                                              ? const Color(0xFF38BDF8)
                                              : const Color(0xFFD5ECF9),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            isActive
                                                ? Icons.folder_open_rounded
                                                : Icons.description_outlined,
                                            size: 18,
                                            color: isActive
                                                ? const Color(0xFF0284C7)
                                                : const Color(0xFF64748B),
                                          ),
                                          const SizedBox(width: 9),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Flexible(
                                                      child: Text(
                                                        p.name,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          fontSize: 13,
                                                          color: Color(
                                                            0xFF0F2942,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    if (isActive) ...[
                                                      const SizedBox(width: 6),
                                                      Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 5,
                                                              vertical: 1,
                                                            ),
                                                        decoration:
                                                            BoxDecoration(
                                                              color: const Color(
                                                                0xFF0284C7,
                                                              ),
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    4,
                                                                  ),
                                                            ),
                                                        child: Text(
                                                          text('当前', 'Active'),
                                                          style:
                                                              const TextStyle(
                                                                fontSize: 9.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: Colors
                                                                    .white,
                                                              ),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                                Text(
                                                  '${p.blockCount} ${text('块积木', 'blocks')}',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            tooltip: text('重命名', 'Rename'),
                                            onPressed: () async {
                                              final next =
                                                  await _promptProjectName(
                                                    title: text(
                                                      '重命名项目',
                                                      'Rename Project',
                                                    ),
                                                    initial: p.name,
                                                  );
                                              if (next != null &&
                                                  next.isNotEmpty) {
                                                controller.invoke(
                                                  'projectRename',
                                                  '{"id":"${p.id}","name":${_jsonString(next)}}',
                                                );
                                              }
                                            },
                                            icon: const Icon(
                                              Icons.edit_outlined,
                                              size: 16,
                                            ),
                                          ),
                                          IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            tooltip: text('复制', 'Duplicate'),
                                            onPressed: () => controller.invoke(
                                              'projectDuplicate',
                                              p.id,
                                            ),
                                            icon: const Icon(
                                              Icons.copy_rounded,
                                              size: 16,
                                            ),
                                          ),
                                          IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            tooltip: text('删除', 'Delete'),
                                            onPressed: () => controller.invoke(
                                              'projectDelete',
                                              p.id,
                                            ),
                                            icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 16,
                                              color: Color(0xFFDC2626),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  String _jsonString(String input) =>
      '"${input.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

  Future<T?> _showOverlayDialog<T>({
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) async {
    controller.pushModalOverlay();
    try {
      return await showDialog<T>(
        context: context,
        barrierDismissible: barrierDismissible,
        builder: builder,
      );
    } finally {
      controller.popModalOverlay();
    }
  }

  Future<void> _clear() async {
    if (controller.blockCount == 0) return;
    final confirmed = await _showOverlayDialog<bool>(
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFFF8FCFF),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(text('清空积木', 'Clear blocks')),
        content: Text(text('要清空当前工作区吗？', 'Clear the current workspace?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(text('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text('清空', 'Clear')),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) controller.invoke('clear');
  }

  Future<void> _showTemplatesDialog() async {
    final templates = [
      (
        id: 'hover',
        category: 'basic',
        tag: text('入门', 'Basics'),
        icon: Icons.flight_takeoff_rounded,
        accent: const Color(0xFF16A34A),
        title: text('入门起降悬停', 'Basic Takeoff & Hover'),
        desc: text(
          '解锁怠速 → 起飞至 100cm → 悬停 2 秒 → 平稳降落，适合第一节课熟悉完整流程。',
          'Arm idle, take off to 100cm, hover 2s, and land smoothly.',
        ),
      ),
      (
        id: 'elevator',
        category: 'basic',
        tag: text('高度控制', 'Altitude'),
        icon: Icons.height_rounded,
        accent: const Color(0xFF0EA5E9),
        title: text('阶梯升降练习', 'Step Climb & Descent'),
        desc: text(
          '起飞 60cm 后分两次爬升至 180cm 再逐级下降，练习垂直高度与速度配合。',
          'Climb in 60cm steps to 180cm and descend smoothly.',
        ),
      ),
      (
        id: 'lights',
        category: 'basic',
        tag: text('灯光+旋转', 'RGB + Yaw'),
        icon: Icons.light_mode_rounded,
        accent: const Color(0xFF9333EA),
        title: text('灯光秀与 360° 旋转', 'RGB Light Show & 360° Spin'),
        desc: text(
          '空中切换蓝/紫/绿机载 RGB 大灯并分段完成 360° 旋转演示。',
          'Cycle blue/purple/green RGB LEDs during a 360° mid-air spin.',
        ),
      ),
      (
        id: 'square',
        category: 'flight',
        tag: text('循环', 'Loop'),
        icon: Icons.crop_square_rounded,
        accent: const Color(0xFF0284C7),
        title: text('方形巡航（循环练习）', 'Square Patrol (Loop)'),
        desc: text(
          '使用重复 4 次循环完成正方形闭环航线，学习循环与 90° 转向。',
          'Fly a 4-sided square path using a repeat loop and 90° turns.',
        ),
      ),
      (
        id: 'triangle',
        category: 'flight',
        tag: text('几何 120°', 'Geometry'),
        icon: Icons.change_history_rounded,
        accent: const Color(0xFFD97706),
        title: text('正三角形航线（外角 120°）', 'Equilateral Triangle (120°)'),
        desc: text(
          '重复 3 次「前进 100cm + 右转 120°」，结合多边形外角和飞出正三角形。',
          'Repeat 3x forward 100cm + 120° turn to trace a triangle.',
        ),
      ),
      (
        id: 'hexagon',
        category: 'flight',
        tag: text('多边形 60°', 'Polygon'),
        icon: Icons.hexagon_outlined,
        accent: const Color(0xFF0891B2),
        title: text('正六边形巡航（高阶循环）', 'Hexagon Patrol (60° Loop)'),
        desc: text(
          '重复 6 次前飞与 60° 转向，演示正多边形外角公式 360° ÷ 边数。',
          '6-sided polygon patrol demonstrating 360° / N exterior angles.',
        ),
      ),
      (
        id: 'zigzag',
        category: 'flight',
        tag: text('绕桩', 'Slalom'),
        icon: Icons.route_rounded,
        accent: const Color(0xFF2563EB),
        title: text('S 形绕桩航线', 'S-Curve Slalom Path'),
        desc: text(
          '前进与左右横移交替并配合变色灯光，适合已知间距的绕桩航线演示。',
          'Alternating forward and lateral strafes with LED cues for slalom cones.',
        ),
      ),
      (
        id: 'stunt_circle_demo',
        category: 'stunt',
        tag: text('画圆+菱形', 'Circle+Dia'),
        icon: Icons.radio_button_unchecked_rounded,
        accent: const Color(0xFF8B5CF6),
        title: text('绕圆与空中菱形（平面特技）', 'Circle & Diamond (2D Stunts)'),
        desc: text(
          '起飞后顺时针画 60cm 半径圆并接 45° 空中菱形穿越，体验三轴联动平滑飞行。',
          'Fly a 60cm clockwise circle followed by a crisp 45° aerial diamond.',
        ),
      ),
      (
        id: 'stunt_wave_helix',
        category: 'stunt',
        tag: text('3D 立体', '3D Stunts'),
        icon: Icons.waves_rounded,
        accent: const Color(0xFF6366F1),
        title: text('波浪起伏与螺旋爬升（3D 特技）', 'Wave & 3D Helix Climb'),
        desc: text(
          '先做海豚式上下波浪起伏前飞，再执行 3D 螺旋上升并变色降落。',
          'Perform a vertical sine-wave forward flight followed by a 3D helix climb.',
        ),
      ),
      (
        id: 'stunt_show',
        category: 'stunt',
        tag: text('综合特技', 'Stunt Show'),
        icon: Icons.auto_awesome_rounded,
        accent: const Color(0xFF9333EA),
        title: text('特技飞行秀（画圆 + 8字 + 炫彩陀螺）', 'Stunt Show (Circle + Fig-8 + Spin)'),
        desc: text(
          '起飞后一键绕圆飞行、8 字绕飞并展示 2 圈炫彩陀螺秀，完整演示综合特技编排。',
          'Take off, fly a smooth circle, figure-8 loop, and a 2-turn rainbow spin show.',
        ),
      ),
      (
        id: 'stunt_key_stage',
        category: 'stunt',
        tag: text('1–7 键触发', 'Keys 1–7'),
        icon: Icons.sports_esports_rounded,
        accent: const Color(0xFFEC4899),
        title: text('键盘一键特技秀（1–7 键触发）', 'Keyboard Stunt Stage (Keys 1–7)'),
        desc: text(
          '空格起飞，按 1–7 分别一键表演绕圆、8 字、波浪、菱形、炫彩陀螺、螺旋上升与螺旋下降，按 A 降落。',
          'Space to take off, keys 1–7 trigger circle, fig-8, wave, diamond, spin, helix up/down, A to land.',
        ),
      ),
      (
        id: 'spiral',
        category: 'flight',
        tag: text('变量+调试', 'Vars + Debug'),
        icon: Icons.trending_up_rounded,
        accent: const Color(0xFF7C3AED),
        title: text('变量螺旋爬升（变量与调试）', 'Variable Spiral Climb'),
        desc: text(
          '用变量「前进距离」先设为 50cm，每圈自动增加 20cm 并盘旋上升，直观演示变量如何变化。',
          'Start with forward distance = 50cm and increase by 20cm each turn to fly a spiral climb.',
        ),
      ),
      (
        id: 'keyboard',
        category: 'logic',
        tag: text('连续遥控', 'Keyboard'),
        icon: Icons.keyboard_rounded,
        accent: const Color(0xFF4F46E5),
        title: text('键盘连续遥控（多事件入口）', 'Continuous Keyboard Control'),
        desc: text(
          '空格起飞后，方向键空中连续飞行、A 降落、B 急停，支持物理键盘与虚拟按键。',
          'Space takeoff, arrows fly continuously in mid-air, A land, B e-stop.',
        ),
      ),
      (
        id: 'step_key_mission',
        category: 'logic',
        tag: text('过程事件', 'In-Process'),
        icon: Icons.touch_app_rounded,
        accent: const Color(0xFFD97706),
        title: text('按键分段任务（过程中等待按键）', 'Step-by-Step Key Mission'),
        desc: text(
          '起飞后在程序中间用「等待按下 ↑ / → / A」分段触发每步动作，演示过程内事件。',
          'Hover mid-program waiting for Up / Right / A keys to advance each leg.',
        ),
      ),
      (
        id: 'interactive_loop',
        category: 'logic',
        tag: text('循环+按键', 'Loop + Key'),
        icon: Icons.repeat_on_rounded,
        accent: const Color(0xFF7C3AED),
        title: text('互动步进巡航（循环 + 过程事件）', 'Interactive Loop Patrol'),
        desc: text(
          '循环中每次按空格执行一条边并右转 90°，结合「按键被按下 C」切灯光，展示交互逻辑。',
          'Press Space per leg in a 4x loop with a live C-key condition check.',
        ),
      ),
      (
        id: 'safety_sensor',
        category: 'sensor',
        tag: text('条件判断', 'If / Else'),
        icon: Icons.radar_rounded,
        accent: const Color(0xFFDC2626),
        title: text('避障激光条件绕行（逻辑判断）', 'Obstacle Sensor Conditional Detour'),
        desc: text(
          '读取避障激光距离，小于 0.8m 亮红灯左移避让，否则亮绿灯直飞，演示条件分支。',
          'Check obstacle laser < 0.8m to strafe left (red) else fly forward (green).',
        ),
      ),
      (
        id: 'battery_guard',
        category: 'sensor',
        tag: text('电量保护', 'Battery'),
        icon: Icons.battery_charging_full_rounded,
        accent: const Color(0xFF16A34A),
        title: text('电量安全检测起降（条件判断）', 'Battery Safety Takeoff Check'),
        desc: text(
          '起飞前检测电池电压是否大于 3.7V：正常亮绿灯解锁起飞，低电亮红灯告警不强飞。',
          'Verify voltage > 3.7V before takeoff: green light to fly, red light warning if low.',
        ),
      ),
      (
        id: 'vision_tag',
        category: 'sensor',
        tag: 'AprilTag',
        icon: Icons.qr_code_2_rounded,
        accent: const Color(0xFF0D9488),
        title: text('AprilTag 识别点灯', 'AprilTag Light Demo'),
        desc: text(
          '模拟起飞到 1 米，在 4 号标签正上方悬停并根据识别结果点灯，最后降落。',
          'Take off to 1 m in simulation, hover over tag #4 and change the light when it is detected, then land.',
        ),
      ),
      (
        id: 'vision_line_lab',
        category: 'sensor',
        tag: text('仅仿真', 'Simulation'),
        icon: Icons.tune_rounded,
        accent: const Color(0xFF0D9488),
        title: text('巡线 LAB 空中识线', 'Airborne Line Detection with LAB'),
        desc: text(
          '起飞至 1 米，识别后沿黑线飞到终点再降落。飞行中可改仿真 LAB 观察丢线悬停和恢复。',
          'Take off to 1 m and follow the detected line to its end. Adjust simulated LAB to see the aircraft hover and resume.',
        ),
      ),
      (
        id: 'sensors',
        category: 'sensor',
        tag: text('常驻叠加', 'Telemetry'),
        icon: Icons.sensors_rounded,
        accent: const Color(0xFF0D9488),
        title: text('传感器实时监测面板', 'Live Sensor Monitor'),
        desc: text(
          '一键叠加电压、激光高度、气压高度、避障激光、光流与加速度监测积木（切换示例自动保留）。',
          'Overlay live usable sensor monitors (voltage, laser/baro height, obstacle, flow, accel).',
        ),
      ),
    ];

    final categories = [
      (id: 'all', label: text('全部', 'All')),
      (id: 'basic', label: text('入门基础', 'Basics')),
      (id: 'flight', label: text('航线图形', 'Paths')),
      (id: 'stunt', label: text('特技飞行', 'Stunts')),
      (id: 'logic', label: text('交互逻辑', 'Logic')),
      (id: 'sensor', label: text('传感器监测', 'Sensors')),
    ];

    final selected = await _showOverlayDialog<String>(
      builder: (context) {
        var activeCat = 'all';
        return StatefulBuilder(
          builder: (context, setModalState) {
            final size = MediaQuery.sizeOf(context);
            final isLandscapeTight = size.height < 500;
            final isNarrow = size.width < 520;
            final modalW =
                (size.width * (isLandscapeTight || isNarrow ? 0.94 : 0.78))
                    .clamp(300.0, 740.0);
            final modalMaxH = (size.height * (isLandscapeTight ? 0.92 : 0.82))
                .clamp(240.0, 600.0);
            final filtered = activeCat == 'all'
                ? templates
                : templates.where((t) => t.category == activeCat).toList();
            final useTwoCols = modalW >= 540;

            Widget buildTplCard(
              ({
                String id,
                String category,
                String tag,
                IconData icon,
                Color accent,
                String title,
                String desc,
              })
              tpl,
            ) => Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(11),
              child: InkWell(
                borderRadius: BorderRadius.circular(11),
                onTap: () => Navigator.pop(context, tpl.id),
                child: Container(
                  padding: EdgeInsets.all(isLandscapeTight ? 8 : 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: const Color(0xFFD5ECF9)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: tpl.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(tpl.icon, color: tpl.accent, size: 18),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    tpl.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5,
                                      color: Color(0xFF0F2942),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tpl.accent.withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    tpl.tag,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: tpl.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tpl.desc,
                              maxLines: isLandscapeTight ? 2 : 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                height: 1.32,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );

            return Dialog(
              backgroundColor: const Color(0xFFF8FCFF),
              insetPadding: EdgeInsets.all(
                isLandscapeTight || isNarrow ? 8 : 20,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: modalW,
                  maxHeight: modalMaxH,
                ),
                child: Padding(
                  padding: EdgeInsets.all(isLandscapeTight ? 10 : 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0F2FE),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(
                              Icons.menu_book_rounded,
                              size: 16,
                              color: Color(0xFF0284C7),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              text(
                                '教学示例模板（${filtered.length}）',
                                'Flight Templates (${filtered.length})',
                              ),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F2942),
                              ),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: Text(text('关闭', 'Close')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final cat in categories) ...[
                              ChoiceChip(
                                label: Text(cat.label),
                                selected: activeCat == cat.id,
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                labelStyle: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: activeCat == cat.id
                                      ? Colors.white
                                      : const Color(0xFF0F2942),
                                ),
                                selectedColor: const Color(0xFF0284C7),
                                backgroundColor: const Color(0xFFE0F2FE),
                                side: BorderSide.none,
                                onSelected: (_) =>
                                    setModalState(() => activeCat = cat.id),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                      if (controller.blockCount > 0) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.info_outline_rounded,
                                size: 14,
                                color: Color(0xFFD97706),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  text(
                                    '加载模板将替换当前画布上的积木（可点击撤销恢复）。',
                                    'Loading a template replaces current blocks (Undo supported).',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Flexible(
                        child: SingleChildScrollView(
                          child: useTwoCols
                              ? Column(
                                  children: [
                                    for (
                                      var i = 0;
                                      i < filtered.length;
                                      i += 2
                                    )
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 7,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Expanded(
                                              child: buildTplCard(filtered[i]),
                                            ),
                                            const SizedBox(width: 7),
                                            Expanded(
                                              child: i + 1 < filtered.length
                                                  ? buildTplCard(
                                                      filtered[i + 1],
                                                    )
                                                  : const SizedBox.shrink(),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                )
                              : Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final tpl in filtered)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 7,
                                        ),
                                        child: buildTplCard(tpl),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (mounted && selected != null) {
      controller.invoke('template', selected);
    }
  }

  Future<void> _showCodePreviewDialog(String code) async {
    if (!mounted) return;
    final displayCode = code.trim().isEmpty
        ? text('// 画布中暂无积木，拖入积木或加载示例模板后即可查看生成的 JavaScript 飞行代码。', '// No blocks yet. Drag blocks or load a template to preview generated JavaScript.')
        : code;
    await _showOverlayDialog<void>(
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        final tight = size.height < 500 || size.width < 520;
        final modalW = (size.width * (tight ? 0.94 : 0.72)).clamp(300.0, 620.0);
        final modalH = (size.height * (tight ? 0.90 : 0.72)).clamp(230.0, 460.0);
        return Dialog(
          backgroundColor: const Color(0xFFF8FCFF),
          insetPadding: EdgeInsets.all(tight ? 8 : 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: SizedBox(
            width: modalW,
            height: modalH,
            child: Padding(
              padding: EdgeInsets.all(tight ? 10 : 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0F2FE),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.code_rounded,
                          size: 16,
                          color: Color(0xFF0284C7),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          text('生成的 JavaScript 代码', 'Generated JavaScript'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F2942),
                          ),
                        ),
                      ),
                      if (code.trim().isNotEmpty) ...[
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: code));
                            if (context.mounted) Navigator.pop(context);
                          },
                          icon: const Icon(Icons.copy_rounded, size: 15),
                          label: Text(text('复制代码', 'Copy code')),
                        ),
                        const SizedBox(width: 6),
                      ],
                      FilledButton(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: Text(text('关闭', 'Close')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F2942),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF38BDF8)),
                      ),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          displayCode,
                          style: const TextStyle(
                            fontFamily: 'Consolas',
                            fontSize: 12.5,
                            height: 1.55,
                            color: Color(0xFFE0F2FE),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static final Map<LogicalKeyboardKey, String> _logicalKeyMap = {
    LogicalKeyboardKey.space: ' ',
    LogicalKeyboardKey.arrowUp: 'ArrowUp',
    LogicalKeyboardKey.arrowDown: 'ArrowDown',
    LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
    LogicalKeyboardKey.arrowRight: 'ArrowRight',
    LogicalKeyboardKey.enter: 'Enter',
    LogicalKeyboardKey.numpadEnter: 'Enter',
    LogicalKeyboardKey.escape: 'Escape',
    LogicalKeyboardKey.tab: 'Tab',
    LogicalKeyboardKey.backspace: 'Backspace',
    LogicalKeyboardKey.shiftLeft: 'Shift',
    LogicalKeyboardKey.shiftRight: 'Shift',
    LogicalKeyboardKey.f1: 'F1',
    LogicalKeyboardKey.f2: 'F2',
    LogicalKeyboardKey.f3: 'F3',
    LogicalKeyboardKey.f4: 'F4',
    LogicalKeyboardKey.f5: 'F5',
    LogicalKeyboardKey.f6: 'F6',
    LogicalKeyboardKey.f7: 'F7',
    LogicalKeyboardKey.f8: 'F8',
    LogicalKeyboardKey.f9: 'F9',
    LogicalKeyboardKey.f10: 'F10',
    LogicalKeyboardKey.f11: 'F11',
    LogicalKeyboardKey.f12: 'F12',
    LogicalKeyboardKey.digit0: '0',
    LogicalKeyboardKey.digit1: '1',
    LogicalKeyboardKey.digit2: '2',
    LogicalKeyboardKey.digit3: '3',
    LogicalKeyboardKey.digit4: '4',
    LogicalKeyboardKey.digit5: '5',
    LogicalKeyboardKey.digit6: '6',
    LogicalKeyboardKey.digit7: '7',
    LogicalKeyboardKey.digit8: '8',
    LogicalKeyboardKey.digit9: '9',
    LogicalKeyboardKey.numpad0: '0',
    LogicalKeyboardKey.numpad1: '1',
    LogicalKeyboardKey.numpad2: '2',
    LogicalKeyboardKey.numpad3: '3',
    LogicalKeyboardKey.numpad4: '4',
    LogicalKeyboardKey.numpad5: '5',
    LogicalKeyboardKey.numpad6: '6',
    LogicalKeyboardKey.numpad7: '7',
    LogicalKeyboardKey.numpad8: '8',
    LogicalKeyboardKey.numpad9: '9',
    LogicalKeyboardKey.keyA: 'a',
    LogicalKeyboardKey.keyB: 'b',
    LogicalKeyboardKey.keyC: 'c',
    LogicalKeyboardKey.keyD: 'd',
    LogicalKeyboardKey.keyE: 'e',
    LogicalKeyboardKey.keyF: 'f',
    LogicalKeyboardKey.keyG: 'g',
    LogicalKeyboardKey.keyH: 'h',
    LogicalKeyboardKey.keyI: 'i',
    LogicalKeyboardKey.keyJ: 'j',
    LogicalKeyboardKey.keyK: 'k',
    LogicalKeyboardKey.keyL: 'l',
    LogicalKeyboardKey.keyM: 'm',
    LogicalKeyboardKey.keyN: 'n',
    LogicalKeyboardKey.keyO: 'o',
    LogicalKeyboardKey.keyP: 'p',
    LogicalKeyboardKey.keyQ: 'q',
    LogicalKeyboardKey.keyR: 'r',
    LogicalKeyboardKey.keyS: 's',
    LogicalKeyboardKey.keyT: 't',
    LogicalKeyboardKey.keyU: 'u',
    LogicalKeyboardKey.keyV: 'v',
    LogicalKeyboardKey.keyW: 'w',
    LogicalKeyboardKey.keyX: 'x',
    LogicalKeyboardKey.keyY: 'y',
    LogicalKeyboardKey.keyZ: 'z',
  };

  static final Map<PhysicalKeyboardKey, String> _physicalKeyMap = {
    PhysicalKeyboardKey.space: ' ',
    PhysicalKeyboardKey.arrowUp: 'ArrowUp',
    PhysicalKeyboardKey.arrowDown: 'ArrowDown',
    PhysicalKeyboardKey.arrowLeft: 'ArrowLeft',
    PhysicalKeyboardKey.arrowRight: 'ArrowRight',
    PhysicalKeyboardKey.enter: 'Enter',
    PhysicalKeyboardKey.numpadEnter: 'Enter',
    PhysicalKeyboardKey.escape: 'Escape',
    PhysicalKeyboardKey.tab: 'Tab',
    PhysicalKeyboardKey.backspace: 'Backspace',
    PhysicalKeyboardKey.shiftLeft: 'Shift',
    PhysicalKeyboardKey.shiftRight: 'Shift',
    PhysicalKeyboardKey.f1: 'F1',
    PhysicalKeyboardKey.f2: 'F2',
    PhysicalKeyboardKey.f3: 'F3',
    PhysicalKeyboardKey.f4: 'F4',
    PhysicalKeyboardKey.f5: 'F5',
    PhysicalKeyboardKey.f6: 'F6',
    PhysicalKeyboardKey.f7: 'F7',
    PhysicalKeyboardKey.f8: 'F8',
    PhysicalKeyboardKey.f9: 'F9',
    PhysicalKeyboardKey.f10: 'F10',
    PhysicalKeyboardKey.f11: 'F11',
    PhysicalKeyboardKey.f12: 'F12',
    PhysicalKeyboardKey.digit0: '0',
    PhysicalKeyboardKey.digit1: '1',
    PhysicalKeyboardKey.digit2: '2',
    PhysicalKeyboardKey.digit3: '3',
    PhysicalKeyboardKey.digit4: '4',
    PhysicalKeyboardKey.digit5: '5',
    PhysicalKeyboardKey.digit6: '6',
    PhysicalKeyboardKey.digit7: '7',
    PhysicalKeyboardKey.digit8: '8',
    PhysicalKeyboardKey.digit9: '9',
    PhysicalKeyboardKey.numpad0: '0',
    PhysicalKeyboardKey.numpad1: '1',
    PhysicalKeyboardKey.numpad2: '2',
    PhysicalKeyboardKey.numpad3: '3',
    PhysicalKeyboardKey.numpad4: '4',
    PhysicalKeyboardKey.numpad5: '5',
    PhysicalKeyboardKey.numpad6: '6',
    PhysicalKeyboardKey.numpad7: '7',
    PhysicalKeyboardKey.numpad8: '8',
    PhysicalKeyboardKey.numpad9: '9',
    PhysicalKeyboardKey.keyA: 'a',
    PhysicalKeyboardKey.keyB: 'b',
    PhysicalKeyboardKey.keyC: 'c',
    PhysicalKeyboardKey.keyD: 'd',
    PhysicalKeyboardKey.keyE: 'e',
    PhysicalKeyboardKey.keyF: 'f',
    PhysicalKeyboardKey.keyG: 'g',
    PhysicalKeyboardKey.keyH: 'h',
    PhysicalKeyboardKey.keyI: 'i',
    PhysicalKeyboardKey.keyJ: 'j',
    PhysicalKeyboardKey.keyK: 'k',
    PhysicalKeyboardKey.keyL: 'l',
    PhysicalKeyboardKey.keyM: 'm',
    PhysicalKeyboardKey.keyN: 'n',
    PhysicalKeyboardKey.keyO: 'o',
    PhysicalKeyboardKey.keyP: 'p',
    PhysicalKeyboardKey.keyQ: 'q',
    PhysicalKeyboardKey.keyR: 'r',
    PhysicalKeyboardKey.keyS: 's',
    PhysicalKeyboardKey.keyT: 't',
    PhysicalKeyboardKey.keyU: 'u',
    PhysicalKeyboardKey.keyV: 'v',
    PhysicalKeyboardKey.keyW: 'w',
    PhysicalKeyboardKey.keyX: 'x',
    PhysicalKeyboardKey.keyY: 'y',
    PhysicalKeyboardKey.keyZ: 'z',
  };

  String? _mapBlocklyKey(KeyEvent event) {
    final fromLogical = _logicalKeyMap[event.logicalKey];
    if (fromLogical != null) return fromLogical;
    // 中文输入法激活时 logicalKey 可能变化，回退到物理键位
    final fromPhysical = _physicalKeyMap[event.physicalKey];
    if (fromPhysical != null) return fromPhysical;
    final label = event.logicalKey.keyLabel;
    if (label.length == 1) return label.toLowerCase();
    return null;
  }

  /// Windows / Android 等原生桌面端全局键盘监听：
  /// 点击“模拟试飞”或“运行”后焦点会停留在 Flutter 窗口而非 WebView2，
  /// 在此将按键直接转发给 Blockly 引擎，并阻止空格/方向键误触 Flutter 按钮。
  bool _onWorkspaceKey(KeyEvent event) {
    if (!mounted || !controller.ready) return false;
    if (controller.virtualRcOpen) return false;
    if (controller.modalOverlayOpen.value) return false;
    final focusWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusWidget is EditableText) return false;
    final mapped = _mapBlocklyKey(event);
    if (mapped == null) return false;
    final shouldCapture =
        controller.waitingKey != null ||
        controller.activeKeys.isNotEmpty ||
        ((controller.simulating || controller.executing) && mapped == ' ');
    if (!shouldCapture) return false;
    if (event is KeyDownEvent) {
      controller.invoke('keyDown', mapped);
    } else if (event is KeyUpEvent) {
      controller.invoke('keyUp', mapped);
    }
    return true;
  }

  Future<void> _showFullScreen3DArena() async {
    if (!mounted) return;
    ModalRoute<dynamic>? arenaRoute;
    bool onArenaKey(KeyEvent event) {
      if (controller.virtualRcOpen) return false;
      final mapped = _mapBlocklyKey(event);
      if (mapped == null) return false;
      final arenaIsCurrent = arenaRoute?.isCurrent == true;
      if (arenaIsCurrent && event is KeyDownEvent && controller.ready) {
        controller.invoke('keyDown', mapped);
      } else if (event is KeyUpEvent && controller.ready) {
        controller.invoke('keyUp', mapped);
      }
      // Keep arena shortcuts scoped to its route so a nested dialog can edit text.
      return arenaIsCurrent;
    }

    bool manualVirtualKeys = false;
    HardwareKeyboard.instance.addHandler(onArenaKey);
    try {
      await _showOverlayDialog<void>(
        builder: (dialogContext) {
          arenaRoute = ModalRoute.of(dialogContext);
          return StatefulBuilder(
          builder: (context, setModalState) => ListenableBuilder(
            listenable: Listenable.merge([controller, controller.telemetryTick]),
            builder: (context, _) {
              final connected = controller.connected != null;
              final showKeysBar =
                  manualVirtualKeys || controller.activeKeys.isNotEmpty;
          final x =
              (controller.readings['viewX'] ??
                      controller.readings['opticalFlowX'] ??
                      0)
                  .toDouble();
          final y =
              (controller.readings['viewY'] ??
                      controller.readings['opticalFlowY'] ??
                      0)
                  .toDouble();
          final heading =
              (controller.readings['viewYaw'] ??
                      controller.readings['gyroZ'] ??
                      0)
                  .toDouble();
          final alt =
              (controller.readings['viewAlt'] ??
                      controller.readings['laserHeight'] ??
                      controller.readings['pressureAltitude'] ??
                      0)
                  .toDouble();
          final pitch = (controller.readings['simPitch'] ?? 0).toDouble();
          final roll = (controller.readings['simRoll'] ?? 0).toDouble();
          final speedMs = (controller.readings['simSpeed'] ?? 0).toDouble();
          final ledColor = Color.fromARGB(
            255,
            (controller.readings['ledR'] ?? 14).toInt().clamp(0, 255),
            (controller.readings['ledG'] ?? 165).toInt().clamp(0, 255),
            (controller.readings['ledB'] ?? 233).toInt().clamp(0, 255),
          );
          final size = MediaQuery.sizeOf(context);
          final isTightModal = size.width < 880 || size.height < 480;
          final modalW = (size.width * (isTightModal ? 0.94 : 0.86))
              .clamp(320.0, 940.0);
          final modalH = (size.height * (isTightModal ? 0.92 : 0.84))
              .clamp(280.0, 620.0);

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: EdgeInsets.all(isTightModal ? 8 : 14),
            child: SizedBox(
              width: modalW,
              height: modalH,
              child: _GlassSurface(
                borderRadius: isTightModal ? 15 : 18,
                padding: EdgeInsets.all(isTightModal ? 9 : 12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          width: isTightModal ? 24 : 28,
                          height: isTightModal ? 24 : 28,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF0284C7), Color(0xFF14B8A6)],
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: BrandQuadcopterIcon(
                              size: isTightModal ? 14 : 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isTightModal
                                ? text('3D 试飞场', '3D View')
                                : text('三维试飞场', '3D Flight View'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: isTightModal ? 13.5 : 15,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF0F2942),
                            ),
                          ),
                        ),
                        if (controller.blockCount == 0 &&
                            controller.ready &&
                            !controller.executing) ...[
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFE0F2FE),
                              foregroundColor: const Color(0xFF0369A1),
                              padding: EdgeInsets.symmetric(
                                horizontal: isTightModal ? 9 : 11,
                                vertical: isTightModal ? 6 : 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () {
                              controller.invoke('template', 'square');
                            },
                            icon: const Icon(Icons.menu_book_rounded, size: 15),
                            label: Text(
                              isTightModal
                                  ? text('示例', 'Demo')
                                  : text('载入方形巡航示例', 'Load Square Demo'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: controller.simulating
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF0EA5E9),
                            foregroundColor: Colors.white,
                            padding: EdgeInsets.symmetric(
                              horizontal: isTightModal ? 10 : 14,
                              vertical: isTightModal ? 6 : 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: controller.ready && !controller.executing
                              ? () {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  controller.invoke('simulate');
                                }
                              : null,
                          icon: Icon(
                            controller.simulating
                                ? Icons.stop_rounded
                                : Icons.play_arrow_rounded,
                            size: 17,
                          ),
                          label: Text(
                            controller.simulating
                                ? text('停止', 'Stop')
                                : isTightModal
                                ? text('试飞', 'Sim')
                                : text('开始模拟试飞', 'Start Sim'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0369A1),
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.9,
                            ),
                            side: const BorderSide(color: Color(0xFFBAE6FD)),
                            padding: EdgeInsets.symmetric(
                              horizontal: isTightModal ? 9 : 12,
                              vertical: isTightModal ? 6 : 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: controller.ready && !controller.executing
                              ? controller.resetSimulation
                              : null,
                          icon: const Icon(Icons.home_rounded, size: 16),
                          label: Text(
                            text('归位', 'Reset'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        if (controller.simulating || controller.executing) ...[
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: controller.paused
                                ? text('继续', 'Resume')
                                : text('暂停', 'Pause'),
                            onPressed: controller.togglePause,
                            icon: Icon(
                              controller.paused
                                  ? Icons.play_circle_outline_rounded
                                  : Icons.pause_circle_outline_rounded,
                              color: const Color(0xFF0284C7),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: text('单步执行下一块积木', 'Step next block'),
                            onPressed: controller.stepDebug,
                            icon: const Icon(
                              Icons.skip_next_rounded,
                              color: Color(0xFF0284C7),
                            ),
                          ),
                        ],
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: text('键盘/双摇杆遥控器', 'Keyboard / Dual-Stick RC'),
                          onPressed: () {
                            FocusManager.instance.primaryFocus?.unfocus();
                            controller.toggleVirtualRc();
                          },
                          icon: Icon(
                            Icons.sports_esports_rounded,
                            size: 19,
                            color: controller.virtualRcOpen
                                ? const Color(0xFF0284C7)
                                : const Color(0xFF64748B),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: text('虚拟按键条', 'Virtual keypad'),
                          onPressed: () => setModalState(
                            () => manualVirtualKeys = !manualVirtualKeys,
                          ),
                          icon: Icon(
                            Icons.keyboard_alt_outlined,
                            size: 19,
                            color: showKeysBar
                                ? const Color(0xFF0284C7)
                                : const Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(width: 2),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: text('关闭', 'Close'),
                          onPressed: () => Navigator.pop(dialogContext),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    SizedBox(height: isTightModal ? 7 : 10),
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFBAE6FD)),
                        ),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Drone3DArena(
                                x: x,
                                y: y,
                                altitude: alt,
                                headingDeg: heading,
                                pitchDeg: pitch,
                                rollDeg: roll,
                                speedMs: speedMs,
                                connected: connected,
                                armed: controller.armed,
                                executing: controller.executing,
                                simulating: controller.simulating,
                                demoTagId: controller.vision.demoTagId,
                                onEditDemoTag: _editSimCameraTarget,
                                simCameraMode: controller.vision.simCameraMode,
                                simVisualDetected: _simVisualDetected,
                                allowIdleDemoTag: true,
                                ledColor: ledColor,
                                trail: controller.flightTrail,
                                timeScale: controller.simTimeScale,
                                onTimeScaleChanged: controller.setSimTimeScale,
                                scenePreset: controller.arenaPreset,
                                onScenePresetChanged: controller.setArenaPreset,
                                activeCommand: controller.simCommand,
                                zh: controller.zh,
                                statusLabel: controller.paused
                                    ? text('已暂停', 'Paused')
                                    : controller.simulating
                                    ? text('模拟中', 'Simulating')
                                    : (connected && alt > 0.06)
                                    ? text('飞行中', 'Flying')
                                    : (connected && controller.armed)
                                    ? text('已解锁', 'Armed')
                                    : controller.executing
                                    ? text('执行中', 'Running')
                                    : connected
                                    ? text('已连接', 'Connected')
                                    : text('待机', 'Ready'),
                                onClearTrail: controller.clearTrail,
                                onResetSim: controller.resetSimulation,
                              ),
                            ),
                            if (controller.virtualRcOpen)
                              RcControllerOverlay(
                                controller: controller,
                                onClose: () =>
                                    controller.setVirtualRcOpen(false),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (showKeysBar || controller.waitingKey != null) ...[
                      const SizedBox(height: 6),
                      _VirtualKeyBar(
                        zh: controller.zh,
                        highlightedKeys: controller.activeKeys,
                        waitingKey: controller.waitingKey,
                        onKeyTap: (k) {
                          if (controller.ready) controller.invoke('keyPress', k);
                        },
                      ),
                    ],
                    if (controller.lastFlightSummary != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFA7F3D0)),
                        ),
                        child: Text(
                          controller.lastFlightSummary!.formatBrief(
                            zh: controller.zh,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF047857),
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                    if (controller.latestLog != null &&
                        !(isTightModal &&
                            controller.lastFlightSummary != null)) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: controller.latestLog!.type == 'warning'
                              ? const Color(0xFFFFFBEB)
                              : controller.latestLog!.type == 'error'
                              ? const Color(0xFFFFF1F2)
                              : const Color(0xFFF0F9FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: controller.latestLog!.type == 'warning'
                                ? const Color(0xFFFDE68A)
                                : controller.latestLog!.type == 'error'
                                ? const Color(0xFFFECDD3)
                                : const Color(0xFFCFE8F8),
                          ),
                        ),
                        child: Text(
                          controller.latestLog!.message,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: controller.latestLog!.type == 'warning'
                                ? const Color(0xFF92400E)
                                : controller.latestLog!.type == 'error'
                                ? const Color(0xFFBE123C)
                                : const Color(0xFF0369A1),
                          ),
                        ),
                      ),
                    ],
                    SizedBox(height: isTightModal ? 7 : 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _TelemetryChip(
                            text('X 坐标', 'X'),
                            '${x.toStringAsFixed(2)} m',
                          ),
                          const SizedBox(width: 8),
                          _TelemetryChip(
                            text('Y 坐标', 'Y'),
                            '${y.toStringAsFixed(2)} m',
                          ),
                          const SizedBox(width: 8),
                          _TelemetryChip(
                            text('高度', 'Height'),
                            '${alt.toStringAsFixed(2)} m',
                          ),
                          const SizedBox(width: 8),
                          _TelemetryChip(
                            text('航向', 'Heading'),
                            '${heading.toStringAsFixed(0)}°',
                          ),
                          const SizedBox(width: 8),
                          _TelemetryChip(
                            text('俯仰', 'Pitch'),
                            '${pitch.toStringAsFixed(1)}°',
                          ),
                          const SizedBox(width: 8),
                          _TelemetryChip(
                            text('横滚', 'Roll'),
                            '${roll.toStringAsFixed(1)}°',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
            },
          ),
          );
        },
      );
    } finally {
      HardwareKeyboard.instance.removeHandler(onArenaKey);
    }
  }

  Future<void> _handleBackPressed() async {
    if (controller.virtualRcOpen) {
      controller.setVirtualRcOpen(false);
      return;
    }
    if (showBluetooth) {
      setState(() => showBluetooth = false);
      return;
    }
    final isConnectedOrRunning =
        controller.connected != null || controller.executing;
    final confirmed = await _showOverlayDialog<bool>(
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFFF8FCFF),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(text('退出应用', 'Exit app')),
        content: Text(
          isConnectedOrRunning
              ? text(
                  '当前无人机已连接或正在运行，退出将断开蓝牙连接，确定要退出吗？',
                  'A drone is connected or running. Exiting will disconnect Bluetooth. Exit anyway?',
                )
              : text('确定要退出 EDU 小飞机吗？', 'Exit EDU Drone?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(text('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text('退出', 'Exit')),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await SystemNavigator.pop();
    }
  }

  void _toggleBluetooth({required bool compact}) {
    setState(() {
      showBluetooth = !showBluetooth;
      if (compact && showBluetooth) {
        showCompactPanel = true;
      }
    });
  }

  Widget _toolbar(
    BuildContext context, {
    required bool compact,
    required bool compactLandscape,
  }) {
    final connected = controller.connected != null;
    final tight = compact || compactLandscape;

    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: tight ? 28 : 34,
          height: tight ? 28 : 34,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tight ? 8 : 10),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0284C7), Color(0xFF14B8A6)],
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0284C7).withValues(alpha: 0.24),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Center(child: BrandQuadcopterIcon(size: tight ? 16 : 20)),
        ),
        const SizedBox(width: 9),
        Text(
          text('EDU 小飞机', 'EDU Drone'),
          style: tight
              ? Theme.of(context).textTheme.titleMedium
              : Theme.of(context).textTheme.titleLarge,
        ),
      ],
    );

    final fileGroup = Container(
      padding: EdgeInsets.symmetric(horizontal: tight ? 3 : 4, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F9FF).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFBAE6FD)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _FileToolButton(
            icon: Icons.workspaces_outline,
            label: text('项目', 'Projects'),
            tooltip: text('我的项目列表', 'My projects'),
            compact: tight,
            highlighted: !tight,
            onPressed: controller.ready ? _showProjectsDialog : null,
          ),
          _FileToolButton(
            icon: Icons.folder_open_rounded,
            label: text('打开项目', 'Open'),
            tooltip: text('打开 JSON', 'Open JSON'),
            compact: tight,
            onPressed: controller.ready ? () => controller.invoke('open') : null,
          ),
          _FileToolButton(
            icon: Icons.save_outlined,
            label: text('保存', 'Save'),
            tooltip: text('保存 JSON (Ctrl+S)', 'Save JSON (Ctrl+S)'),
            compact: tight,
            onPressed: controller.ready ? () => controller.invoke('save') : null,
          ),
          _FileToolButton(
            icon: Icons.delete_sweep_outlined,
            label: text('清空', 'Clear'),
            tooltip: text('清空积木', 'Clear blocks'),
            compact: tight,
            onPressed: controller.ready && controller.blockCount > 0
                ? _clear
                : null,
          ),
        ],
      ),
    );

    final ideToolsGroup = Container(
      padding: EdgeInsets.symmetric(horizontal: tight ? 2 : 4, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F9FF).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFBAE6FD)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _FileToolButton(
            icon: Icons.undo_rounded,
            label: text('撤销', 'Undo'),
            tooltip: text('撤销 (Ctrl+Z)', 'Undo (Ctrl+Z)'),
            compact: true,
            onPressed: controller.ready && controller.canUndo
                ? () => controller.invoke('undo')
                : null,
          ),
          _FileToolButton(
            icon: Icons.redo_rounded,
            label: text('重做', 'Redo'),
            tooltip: text('重做 (Ctrl+Y)', 'Redo (Ctrl+Y)'),
            compact: true,
            onPressed: controller.ready && controller.canRedo
                ? () => controller.invoke('redo')
                : null,
          ),
          _FileToolButton(
            icon: Icons.format_align_left_rounded,
            label: text('整理', 'Tidy'),
            tooltip: text('整理并居中积木', 'Clean up & center blocks'),
            compact: true,
            onPressed: controller.ready && controller.blockCount > 0
                ? () => controller.invoke('cleanup')
                : null,
          ),
          _FileToolButton(
            icon: Icons.menu_book_rounded,
            label: text('示例', 'Templates'),
            tooltip: text('教学示例模板', 'Mission templates'),
            compact: tight,
            onPressed: controller.ready ? _showTemplatesDialog : null,
          ),
          _FileToolButton(
            icon: Icons.code_rounded,
            label: text('代码', 'Code'),
            tooltip: text('查看生成代码', 'Preview JavaScript'),
            compact: tight,
            onPressed: controller.ready
                ? () => controller.invoke('previewCode')
                : null,
          ),
          _FileToolButton(
            icon: Icons.help_outline_rounded,
            label: text('手册', 'Guide'),
            tooltip: text('积木参数手册', 'Block parameter guide'),
            compact: true,
            onPressed: _showBlockGuideDialog,
          ),
          _FileToolButton(
            icon: Icons.sports_esports_rounded,
            label: text('遥控', 'RC'),
            tooltip: text(
              '键盘 / 双摇杆模拟遥控器 (WASD + 方向键)',
              'Keyboard / Dual-Stick RC (WASD + Arrows)',
            ),
            compact: tight,
            highlighted: controller.virtualRcOpen,
            onPressed: controller.ready
                ? () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    final nextOpen = !controller.virtualRcOpen;
                    controller.setVirtualRcOpen(nextOpen);
                    if (nextOpen && !showCompactPanel) {
                      setState(() => showCompactPanel = true);
                    }
                  }
                : null,
          ),
        ],
      ),
    );

    final bluetoothButton = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: connected
            ? const LinearGradient(
                colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
              )
            : null,
        color: connected
            ? null
            : showBluetooth
            ? const Color(0xFFE0F2FE)
            : Colors.white.withValues(alpha: 0.88),
        border: connected
            ? null
            : Border.all(
                color: showBluetooth
                    ? const Color(0xFF0284C7)
                    : const Color(0xFF7DD3FC),
                width: showBluetooth ? 1.5 : 1.1,
              ),
        boxShadow: connected
            ? [
                BoxShadow(
                  color: const Color(0xFF0EA5E9).withValues(alpha: 0.28),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () => _toggleBluetooth(compact: tight),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tight ? 10 : 15,
              vertical: tight ? 6 : 8,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (connected)
                  controller.deviceSecurity.locked
                      ? const Padding(
                          padding: EdgeInsets.only(right: 5),
                          child: Icon(
                            Icons.lock_rounded,
                            size: 14,
                            color: Color(0xFFFEF08A),
                          ),
                        )
                      : controller.deviceSecurity.pinSet
                      ? const Padding(
                          padding: EdgeInsets.only(right: 5),
                          child: Icon(
                            Icons.verified_user_rounded,
                            size: 14,
                            color: Color(0xFFA7F3D0),
                          ),
                        )
                      : Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 7),
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFFA7F3D0),
                          ),
                        )
                else
                  Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: Icon(
                      Icons.bluetooth_rounded,
                      size: tight ? 15 : 17,
                      color: const Color(0xFF0284C7),
                    ),
                  ),
                Text(
                  controller.connected != null
                      ? compact
                            ? controller.connectedDisplayName!
                            : controller.deviceSecurity.locked
                            ? '${controller.connectedDisplayName} · ${text('待输密码', 'Locked')}'
                            : '${controller.connectedDisplayName} · ${text('已连接', 'Connected')}'
                      : compact
                      ? text('蓝牙', 'BLE')
                      : text('蓝牙 · 未连接', 'Bluetooth · Disconnected'),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: tight ? 12 : 12.5,
                    color: connected ? Colors.white : const Color(0xFF0369A1),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final langButton = TextButton(
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFF0F2942),
        backgroundColor: Colors.white.withValues(alpha: 0.88),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: const BorderSide(color: Color(0xFFBAE6FD)),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: tight ? 10 : 13,
          vertical: tight ? 5 : 8,
        ),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () =>
          controller.setLanguage(controller.zh ? 'en-US' : 'zh-CN'),
      child: Text(
        controller.zh ? 'English' : '中文',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: tight ? 11.5 : 12.5,
        ),
      ),
    );

    final panelToggleButton = tight
        ? IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() {
              showCompactPanel = !showCompactPanel;
              if (!showCompactPanel) showBluetooth = false;
            }),
            tooltip: showCompactPanel
                ? text('收起控制面板', 'Collapse control panel')
                : text('展开控制面板', 'Expand control panel'),
            icon: Icon(
              compactLandscape
                  ? (showCompactPanel
                        ? Icons.view_sidebar_rounded
                        : Icons.view_sidebar_outlined)
                  : (showCompactPanel
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_up_rounded),
              size: 20,
              color: const Color(0xFF0284C7),
            ),
          )
        : null;

    final rightControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (tight && connected && !showCompactPanel) ...[
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () {
              FocusManager.instance.primaryFocus?.unfocus();
              controller.invoke('run');
            },
            tooltip: controller.executing
                ? text('停止程序', 'Stop program')
                : text('开始运行', 'Run program'),
            icon: Icon(
              controller.executing
                  ? Icons.stop_circle_rounded
                  : Icons.play_circle_fill_rounded,
              color: const Color(0xFF0EA5E9),
              size: 22,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => controller.invoke('emergencyStop'),
            tooltip: text('急停', 'Emergency stop'),
            icon: const Icon(
              Icons.emergency_rounded,
              color: Color(0xFFEF4444),
              size: 20,
            ),
          ),
        ],
        bluetoothButton,
        if (panelToggleButton != null) ...[
          const SizedBox(width: 4),
          panelToggleButton,
        ],
        SizedBox(width: tight ? 6 : 10),
        langButton,
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        tight ? 8 : 12,
        tight ? 5 : 10,
        tight ? 8 : 12,
        0,
      ),
      child: _GlassSurface(
        borderRadius: tight ? 10 : 12,
        padding: EdgeInsets.symmetric(
          horizontal: tight ? 8 : 14,
          vertical: tight ? 4 : 7,
        ),
        child: compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      brand,
                      const Spacer(),
                      bluetoothButton,
                      const SizedBox(width: 4),
                      langButton,
                      ?panelToggleButton,
                    ],
                  ),
                  const SizedBox(height: 5),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        fileGroup,
                        const SizedBox(width: 6),
                        ideToolsGroup,
                      ],
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  brand,
                  SizedBox(width: tight ? 8 : 14),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          fileGroup,
                          SizedBox(width: tight ? 6 : 8),
                          ideToolsGroup,
                        ],
                      ),
                    ),
                  ),
                  SizedBox(width: tight ? 8 : 12),
                  rightControls,
                ],
              ),
      ),
    );
  }

  String _bluetoothUnavailableHint() {
    if (!controller.ready) {
      return text('正在初始化积木编辑器，请稍候…', 'Initializing Blockly editor…');
    }
    if (kIsWeb) {
      return text(
        '请在支持 Web Bluetooth 的 Chrome 或 Edge 中通过 localhost 或 HTTPS 打开。',
        'Open this app over localhost or HTTPS in Chrome or Edge with Web Bluetooth.',
      );
    }
    if (_isAndroid) {
      return text(
        '蓝牙通道暂不可用，请确认已开启手机蓝牙并授予附近设备权限。',
        'Bluetooth is unavailable. Turn on Bluetooth and grant Nearby Devices permission.',
      );
    }
    return text(
      '蓝牙通道暂不可用，请确认系统蓝牙已开启。',
      'Bluetooth is unavailable. Please make sure system Bluetooth is turned on.',
    );
  }

  Widget _bluetoothPanel(BuildContext context, {required bool tight}) {
    final available = controller.ready && controller.compatible;
    final openSettings = controller.openBluetoothSettings;
    return _GlassCard(
      icon: Icons.bluetooth_searching_rounded,
      accent: const Color(0xFF0284C7),
      heading: text('蓝牙设备', 'Bluetooth devices'),
      compact: tight,
      actions: [
        IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          tooltip: text('收起蓝牙面板', 'Close Bluetooth panel'),
          onPressed: () => setState(() => showBluetooth = false),
          icon: const Icon(
            Icons.close_rounded,
            size: 17,
            color: Color(0xFF64748B),
          ),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFE0F2FE),
              foregroundColor: const Color(0xFF0369A1),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: available && !controller.busy
                ? () => controller.invoke('scan')
                : null,
            icon: const Icon(Icons.radar_rounded, size: 18),
            label: Text(
              controller.busy
                  ? text('正在处理…', 'Working…')
                  : text('搜索 PZ 设备', 'Search for PZ devices'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (controller.connected == null &&
              controller.lastDeviceName != null)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F9FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBAE6FD)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.history_rounded,
                    size: 16,
                    color: Color(0xFF0284C7),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${text('上次设备：', 'Last: ')}${controller.lastDeviceAlias != null && controller.lastDeviceAlias!.isNotEmpty ? '${controller.lastDeviceAlias} (${controller.lastDeviceName!})' : controller.lastDeviceName!}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F2942),
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: available && !controller.busy
                        ? controller.reconnectLastDevice
                        : null,
                    child: Text(text('一键重连', 'Reconnect')),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 15,
                    tooltip: text('忘记设备', 'Forget'),
                    onPressed: controller.forgetLastDevice,
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
          if (!available)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _bluetoothUnavailableHint(),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (_isAndroid)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                text(
                  '提示：首次搜索请允许“附近设备”权限；Android 11 及以下需同时开启系统定位。',
                  'Tip: Allow Nearby Devices permission; Android 11 and below also require Location.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (openSettings != null &&
              (controller.bluetoothPermissionDenied ||
                  _isAndroid ||
                  _isWindows))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0369A1),
                  side: const BorderSide(color: Color(0xFFBAE6FD)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () => openSettings(),
                icon: const Icon(Icons.settings_outlined, size: 17),
                label: Text(
                  _isWindows
                      ? text('打开系统蓝牙设置', 'Open Bluetooth settings')
                      : text('打开应用权限设置', 'Open app permissions'),
                ),
              ),
            ),
          for (final device in controller.devices)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: device.connected
                    ? const Color(0xFFECFDF5)
                    : const Color(0xFFF8FCFF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: device.connected
                      ? const Color(0xFF6EE7B7)
                      : const Color(0xFFE0F2FE),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.flight_rounded,
                    size: 18,
                    color: device.connected
                        ? const Color(0xFF059669)
                        : const Color(0xFF0284C7),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                device.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            if (device.connected &&
                                (controller.deviceSecurity.locked ||
                                    controller.deviceSecurity.pinSet)) ...[
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: controller.deviceSecurity.locked
                                      ? const Color(0xFFFEF3C7)
                                      : const Color(0xFFD1FAE5),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  controller.deviceSecurity.locked
                                      ? text('待解锁', 'Locked')
                                      : text('已加密', 'PIN'),
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: controller.deviceSecurity.locked
                                        ? const Color(0xFFB45309)
                                        : const Color(0xFF047857),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (device.alias != null && device.alias!.isNotEmpty)
                          Text(
                            device.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF64748B),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (device.connected)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 7),
                        foregroundColor: controller.deviceSecurity.locked
                            ? const Color(0xFFD97706)
                            : const Color(0xFF0369A1),
                      ),
                      onPressed: controller.busy
                          ? null
                          : () {
                              if (controller.deviceSecurity.locked) {
                                controller.promptDeviceUnlock();
                              } else {
                                _showDeviceSettingsDialog();
                              }
                            },
                      icon: Icon(
                        controller.deviceSecurity.locked
                            ? Icons.key_rounded
                            : Icons.tune_rounded,
                        size: 15,
                      ),
                      label: Text(
                        controller.deviceSecurity.locked
                            ? text('输密码', 'Unlock')
                            : text('密码/改名', 'PIN/Name'),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed:
                        controller.busy ||
                            (controller.connected != null && !device.connected)
                        ? null
                        : () => controller.invoke(
                            device.connected ? 'disconnect' : 'connect',
                            device.id,
                          ),
                    child: Text(
                      device.connected
                          ? text('断开', 'Disconnect')
                          : text('连接', 'Connect'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _controlPanel(BuildContext context, {required bool tight}) {
    final connected = controller.connected != null;
    final colors = Theme.of(context).colorScheme;

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (showBluetooth) _bluetoothPanel(context, tight: tight),
        _GlassCard(
          icon: Icons.flight_rounded,
          accent: const Color(0xFF0284C7),
          heading: text('飞行状态', 'Flight View'),
          compact: tight,
          actions: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: text('OpenMV 视觉与拍照', 'OpenMV Vision & Photo'),
              onPressed: controller.ready ? _showVisionDialog : null,
              icon: controller.vision.photoStatus == 'receiving'
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF0284C7),
                      ),
                    )
                  : const Icon(
                      Icons.visibility_outlined,
                      size: 17,
                      color: Color(0xFF0284C7),
                    ),
            ),
            if (controller.lastPhoto != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: text('查看最近拍照', 'View last photo'),
                onPressed: () => _showPhotoPreviewDialog(controller.lastPhoto!),
                icon: const Icon(
                  Icons.photo_camera_rounded,
                  size: 17,
                  color: Color(0xFF0284C7),
                ),
              ),
            ValueListenableBuilder<int>(
              valueListenable: controller.telemetryTick,
              builder: (context, _, _) {
                final v = (controller.readings['voltage'] ?? 0).toDouble();
                final lowV = connected && v > 0 && v < 3.60;
                final pct = v > 0
                    ? (((v - 3.3) / (4.15 - 3.3)) * 100).clamp(0, 100).round()
                    : 0;
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: !connected && !controller.simulating
                        ? const Color(0xFFF1F5F9)
                        : lowV
                        ? const Color(0xFFFFF1F2)
                        : const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: !connected && !controller.simulating
                          ? const Color(0xFFCBD5E1)
                          : lowV
                          ? const Color(0xFFFDA4AF)
                          : const Color(0xFFBBF7D0),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        lowV
                            ? Icons.battery_alert_rounded
                            : Icons.bolt_rounded,
                        size: 13,
                        color: !connected && !controller.simulating
                            ? const Color(0xFF64748B)
                            : lowV
                            ? const Color(0xFFE11D48)
                            : const Color(0xFF15803D),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        connected || controller.simulating
                            ? '${v.toStringAsFixed(2)}V · $pct%'
                            : '${v.toStringAsFixed(2)}V',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: !connected && !controller.simulating
                              ? const Color(0xFF64748B)
                              : lowV
                              ? const Color(0xFFE11D48)
                              : const Color(0xFF15803D),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<int>(
                valueListenable: controller.telemetryTick,
                builder: (context, _, _) {
                  final lx =
                      (controller.readings['viewX'] ??
                              controller.readings['opticalFlowX'] ??
                              0)
                          .toDouble();
                  final ly =
                      (controller.readings['viewY'] ??
                              controller.readings['opticalFlowY'] ??
                              0)
                          .toDouble();
                  final lHeading =
                      (controller.readings['viewYaw'] ??
                              controller.readings['gyroZ'] ??
                              0)
                          .toDouble();
                  final lVoltage = (controller.readings['voltage'] ?? 0)
                      .toDouble();
                  final lAlt =
                      (controller.readings['viewAlt'] ??
                              controller.readings['laserHeight'] ??
                              controller.readings['pressureAltitude'] ??
                              0)
                          .toDouble();
                  final lPitch = (controller.readings['simPitch'] ?? 0)
                      .toDouble();
                  final lRoll = (controller.readings['simRoll'] ?? 0)
                      .toDouble();
                  final lSpeed = (controller.readings['simSpeed'] ?? 0)
                      .toDouble();
                  final lLed = Color.fromARGB(
                    255,
                    (controller.readings['ledR'] ?? 14).toInt().clamp(0, 255),
                    (controller.readings['ledG'] ?? 165).toInt().clamp(0, 255),
                    (controller.readings['ledB'] ?? 233).toInt().clamp(0, 255),
                  );
                  return DroneTelemetryStage(
                    connected: connected,
                    armed: controller.armed,
                    executing: controller.executing,
                    simulating: controller.simulating,
                    demoTagId: controller.vision.demoTagId,
                    onEditDemoTag: _editSimCameraTarget,
                    simCameraMode: controller.vision.simCameraMode,
                    simVisualDetected: _simVisualDetected,
                    deviceName: controller.connected,
                    disconnectedLabel: text('未连接', 'Disconnected'),
                    x: lx,
                    y: ly,
                    headingDeg: lHeading,
                    altitude: lAlt,
                    pitchDeg: lPitch,
                    rollDeg: lRoll,
                    speedMs: lSpeed,
                    ledColor: lLed,
                    trail: controller.flightTrail,
                    activeCommand: controller.simCommand,
                    timeScale: controller.simTimeScale,
                    onTimeScaleChanged: controller.setSimTimeScale,
                    scenePreset: controller.arenaPreset,
                    onScenePresetChanged: controller.setArenaPreset,
                    voltage: lVoltage,
                    headingLabel: text('航向', 'Heading'),
                    voltageLabel: text('电压', 'Batt'),
                    compact: tight,
                    zh: controller.zh,
                    onExpand3D: _showFullScreen3DArena,
                    onClearTrail: controller.clearTrail,
                    onResetSim: controller.resetSimulation,
                  );
                },
              ),
              SizedBox(height: tight ? 8 : 10),
              // 实机防误触安全锁切换栏（默认锁定：仅可仿真，连上蓝牙并开锁后才允许运行实机）
              Container(
                margin: const EdgeInsets.only(bottom: 7),
                padding: EdgeInsets.symmetric(
                  horizontal: tight ? 8 : 10,
                  vertical: tight ? 5 : 6,
                ),
                decoration: BoxDecoration(
                  color: !connected
                      ? const Color(0xFFF8FAFC)
                      : controller.flightRunLocked
                      ? const Color(0xFFFFFBEB)
                      : const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: !connected
                        ? const Color(0xFFCBD5E1)
                        : controller.flightRunLocked
                        ? const Color(0xFFFCD34D)
                        : const Color(0xFF6EE7B7),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      !connected || controller.flightRunLocked
                          ? Icons.lock_rounded
                          : Icons.lock_open_rounded,
                      size: tight ? 15 : 16,
                      color: !connected
                          ? const Color(0xFF64748B)
                          : controller.flightRunLocked
                          ? const Color(0xFFD97706)
                          : const Color(0xFF059669),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        !connected
                            ? (tight
                                  ? text('未连蓝牙 · 仅仿真', 'Offline · Sim only')
                                  : text('实机锁：未连蓝牙（仅仿真）', 'Flight Lock: Offline (Sim only)'))
                            : controller.flightRunLocked
                            ? (tight
                                  ? text('已锁定 · 仅仿真', 'Locked · Sim only')
                                  : text('实机锁：已锁定（仅仿真）', 'Flight Lock: Locked (Sim only)'))
                            : (tight
                                  ? text('已解锁 · 实机模式', 'Unlocked · Live')
                                  : text('实机锁：已解锁（可真机飞行）', 'Flight Lock: Unlocked (Live)')),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: tight ? 11 : 11.5,
                          fontWeight: FontWeight.w800,
                          color: !connected
                              ? const Color(0xFF475569)
                              : controller.flightRunLocked
                              ? const Color(0xFF92400E)
                              : const Color(0xFF047857),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: tight ? 26 : 28,
                      child: Tooltip(
                        message: !connected
                            ? text('请先连接蓝牙后再解锁实机', 'Connect Bluetooth first to unlock live flight')
                            : '',
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            backgroundColor: !connected
                                ? const Color(0xFFE2E8F0)
                                : controller.flightRunLocked
                                ? const Color(0xFFFEF3C7)
                                : const Color(0xFFD1FAE5),
                            foregroundColor: !connected
                                ? const Color(0xFF94A3B8)
                                : controller.flightRunLocked
                                ? const Color(0xFFB45309)
                                : const Color(0xFF047857),
                            padding: EdgeInsets.symmetric(
                              horizontal: tight ? 8 : 10,
                            ),
                            visualDensity: VisualDensity.compact,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: !connected || controller.executing
                              ? null
                              : controller.toggleFlightRunLock,
                          icon: Icon(
                            !connected || controller.flightRunLocked
                                ? Icons.lock_open_rounded
                                : Icons.lock_rounded,
                            size: 13.5,
                          ),
                          label: Text(
                            !connected || controller.flightRunLocked
                                ? text('解锁实机', 'Unlock')
                                : text('锁定实机', 'Lock'),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  Expanded(
                    flex: 13,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: controller.executing
                            ? const Color(0xFF0284C7)
                            : const Color(0xFF0EA5E9),
                        disabledBackgroundColor: const Color(0xFFCBD5E1),
                        foregroundColor: Colors.white,
                        elevation:
                            connected && !controller.flightRunLocked ? 2 : 0,
                        shadowColor: const Color(
                          0xFF0EA5E9,
                        ).withValues(alpha: 0.4),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                        padding: EdgeInsets.symmetric(
                          vertical: tight ? 9 : 11,
                        ),
                      ),
                      onPressed: connected &&
                              (controller.executing ||
                                  !controller.flightRunLocked)
                          ? _handleRunPressed
                          : null,
                      icon: Icon(
                        controller.executing
                            ? Icons.stop_rounded
                            : connected && controller.flightRunLocked
                            ? Icons.lock_rounded
                            : Icons.play_arrow_rounded,
                        size: tight ? 18 : 20,
                      ),
                      label: Text(
                        controller.executing
                            ? text('停止程序', 'Stop program')
                            : connected && controller.flightRunLocked
                            ? text('实机已锁定', 'Run locked')
                            : text('开始运行', 'Run program'),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: tight ? 12.5 : 13.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 9,
                    child: Builder(
                      builder: (context) {
                        final canEmergencyStop =
                            connected &&
                            (!controller.flightRunLocked ||
                                controller.executing ||
                                controller.armed);
                        return OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            backgroundColor: canEmergencyStop
                                ? const Color(0xFFEF4444)
                                : Colors.white.withValues(alpha: 0.7),
                            foregroundColor: canEmergencyStop
                                ? Colors.white
                                : const Color(0xFF94A3B8),
                            side: BorderSide(
                              color: canEmergencyStop
                                  ? const Color(0xFFEF4444)
                                  : const Color(0xFFE2E8F0),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                            padding: EdgeInsets.symmetric(
                              vertical: tight ? 9 : 11,
                            ),
                          ),
                          onPressed: canEmergencyStop
                              ? () => controller.invoke('emergencyStop')
                              : null,
                          icon: Icon(
                            connected && !canEmergencyStop
                                ? Icons.lock_rounded
                                : Icons.stop_circle_outlined,
                            size: tight ? 16 : 18,
                          ),
                          label: Text(
                            text('急停', 'E-Stop'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: tight ? 12.5 : 13.5,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Row(
                children: [
                  Expanded(
                    flex: 13,
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: controller.simulating
                            ? const Color(0xFFFEF3C7)
                            : const Color(0xFFE0F2FE),
                        foregroundColor: controller.simulating
                            ? const Color(0xFFB45309)
                            : const Color(0xFF0369A1),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: controller.simulating
                                ? const Color(0xFFFCD34D)
                                : const Color(0xFFBAE6FD),
                          ),
                        ),
                        padding: EdgeInsets.symmetric(
                          vertical: tight ? 8 : 10,
                        ),
                      ),
                      onPressed: controller.ready && !controller.executing
                          ? () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              controller.invoke('simulate');
                            }
                          : null,
                      icon: Icon(
                        controller.simulating
                            ? Icons.stop_rounded
                            : Icons.flight_takeoff_rounded,
                        size: 17,
                      ),
                      label: Text(
                        controller.simulating
                            ? text('停止模拟', 'Stop Sim')
                            : tight
                            ? text('3D 模拟试飞', 'Simulate')
                            : connected
                            ? text('3D 模拟试飞（不发真机指令）', 'Simulate (Dry Run)')
                            : text('模拟试飞（无需连接真机）', 'Simulate Flight'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: tight ? 11.5 : 12.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 6,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0369A1),
                        backgroundColor: Colors.white.withValues(alpha: 0.88),
                        side: const BorderSide(color: Color(0xFFBAE6FD)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: tight ? 8 : 10,
                        ),
                      ),
                      onPressed: controller.ready && !controller.executing
                          ? controller.resetSimulation
                          : null,
                      icon: const Icon(Icons.home_rounded, size: 17),
                      label: Text(
                        text('归位', 'Reset'),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: tight ? 11.5 : 12.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (controller.simulating || controller.executing) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF0369A1),
                          backgroundColor: Colors.white.withValues(alpha: 0.9),
                          side: const BorderSide(color: Color(0xFFBAE6FD)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                          padding: EdgeInsets.symmetric(
                            vertical: tight ? 6 : 8,
                          ),
                        ),
                        onPressed: controller.togglePause,
                        icon: Icon(
                          controller.paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                          size: 16,
                        ),
                        label: Text(
                          controller.paused
                              ? text('继续执行', 'Resume')
                              : text('暂停', 'Pause'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF0369A1),
                          backgroundColor: Colors.white.withValues(alpha: 0.9),
                          side: const BorderSide(color: Color(0xFFBAE6FD)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                          padding: EdgeInsets.symmetric(
                            vertical: tight ? 6 : 8,
                          ),
                        ),
                        onPressed: controller.stepDebug,
                        icon: const Icon(Icons.skip_next_rounded, size: 16),
                        label: Text(
                          text('单步执行', 'Step'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (controller.lastFlightSummary != null) ...[
                const SizedBox(height: 7),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Text(
                    controller.lastFlightSummary!.formatBrief(
                      zh: controller.zh,
                    ),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF047857),
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
              if (controller.activeKeys.isNotEmpty ||
                  controller.waitingKey != null) ...[
                const SizedBox(height: 7),
                _VirtualKeyBar(
                  zh: controller.zh,
                  highlightedKeys: controller.activeKeys,
                  waitingKey: controller.waitingKey,
                  onKeyTap: (k) {
                    if (controller.ready) controller.invoke('keyPress', k);
                  },
                ),
              ],
            ],
          ),
        ),
        _GlassCard(
          icon: Icons.sensors_rounded,
          accent: const Color(0xFF0891B2),
          heading: text('实时传感器', 'Live Sensors'),
          compact: tight,
          actions: [
            Text(
              text('实时', 'Live'),
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0284C7),
              ),
            ),
          ],
          body: ValueListenableBuilder<int>(
            valueListenable: controller.telemetryTick,
            builder: (context, _, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (controller.variables.isNotEmpty) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0F9FF),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: const Color(0xFFCFE8F8)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          text('变量监视', 'Variables'),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0369A1),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 5,
                          children: [
                            for (final v in controller.variables)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: const Color(0xFFBAE6FD),
                                  ),
                                ),
                                child: Text(
                                  '${v.name} = ${v.value.isEmpty ? '—' : v.value}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0F2942),
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                if (controller.sensors.isEmpty)
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: tight ? 10 : 14,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FCFF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE0F2FE)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.drag_indicator_rounded,
                          size: 17,
                          color: Color(0xFF0EA5E9),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            text(
                              '将传感器积木拖到编程区即可显示实时数据。',
                              'Drag a sensor block into the workspace.',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Column(
                    children: [
                      for (final sensor in controller.sensors)
                        SensorMetricTile(
                          sensorKey: sensor.key,
                          name: sensor.name,
                          value: sensor.value,
                          unit: sensor.unit,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        _GlassCard(
          icon: Icons.terminal_rounded,
          accent: const Color(0xFF0D9488),
          heading: text('运行日志', 'Console'),
          compact: tight,
          actions: [
            if (controller.blockCount > 0)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  '${controller.blockCount} ${text('块积木', 'blocks')}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
            IconButton(
              visualDensity: VisualDensity.compact,
              isSelected: controller.filterLogs,
              tooltip: text('过滤字节数据', 'Filter byte data'),
              onPressed: controller.toggleLogFilter,
              icon: const Icon(Icons.filter_list_off_rounded, size: 17),
              selectedIcon: const Icon(
                Icons.filter_list_rounded,
                size: 17,
                color: Color(0xFF0284C7),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: text('清空日志', 'Clear logs'),
              onPressed: controller.clearLogs,
              icon: const Icon(Icons.delete_outline_rounded, size: 17),
            ),
          ],
          body: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF4FAFE),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFD8ECFA)),
            ),
            child: controller.logs.isEmpty
                ? Text(
                    text('暂无运行日志', 'No log entries'),
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                : SizedBox(
                    height: tight ? 110 : 148,
                    child: ListView(
                      reverse: true,
                      children: [
                        for (final log in controller.logs.toList().reversed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  margin: const EdgeInsets.only(
                                    top: 5,
                                    right: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: switch (log.type) {
                                      'error' => colors.error,
                                      'success' => const Color(0xFF10B981),
                                      'warning' => const Color(0xFFF59E0B),
                                      _ => const Color(0xFF0EA5E9),
                                    },
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    log.message,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.4,
                                      color: log.type == 'error'
                                          ? colors.error
                                          : const Color(0xFF1E293B),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final isImmersiveLandscape =
        _isAndroid && screenSize.width > screenSize.height;
    final suggestLandscape =
        _suggestedOrientation == DeviceOrientation.landscapeLeft ||
        _suggestedOrientation == DeviceOrientation.landscapeRight;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackPressed();
      },
      child: _SkyBackdrop(
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: Colors.transparent,
          body: SafeArea(
            top: !isImmersiveLandscape,
            bottom: !isImmersiveLandscape,
            child: Stack(
              children: [
                LayoutBuilder(
                  builder: (context, viewport) {
                    final isLandscape = viewport.maxWidth > viewport.maxHeight;
                    final isWideDesktop =
                        viewport.maxWidth >= 960 && viewport.maxHeight >= 540;
                    final compactLandscape = isLandscape && !isWideDesktop;
                    final compactPortrait =
                        !isLandscape && viewport.maxWidth < 850;
                    final tight = compactLandscape || compactPortrait;

                    return Column(
                      children: [
                        Focus(
                          canRequestFocus: false,
                          descendantsAreFocusable: false,
                          child: SizedBox(
                            width: double.infinity,
                            child: _toolbar(
                              context,
                              compact: compactPortrait,
                              compactLandscape: compactLandscape,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              tight ? 8 : 12,
                              tight ? 6 : 10,
                              tight ? 8 : 12,
                              tight ? 6 : 12,
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final panelVisible = !tight || showCompactPanel;
                                final handleThickness =
                                    compactPortrait ? 14.0 : (tight ? 12.0 : 14.0);
                                final defaultSidePanelWidth = compactLandscape
                                    ? (constraints.maxWidth * 0.35).clamp(
                                        252.0,
                                        308.0,
                                      )
                                    : 344.0;
                                final minSideW = compactLandscape ? 210.0 : 250.0;
                                final maxSideW = math.max(
                                  minSideW,
                                  math.min(
                                    constraints.maxWidth * 0.64,
                                    constraints.maxWidth -
                                        handleThickness -
                                        (compactLandscape ? 220.0 : 340.0),
                                  ),
                                );
                                final sidePanelWidth =
                                    (_customSidePanelWidth ??
                                            defaultSidePanelWidth)
                                        .clamp(minSideW, maxSideW);

                                final defaultPortraitHeight =
                                    (constraints.maxHeight *
                                            (showBluetooth ? .54 : .40))
                                        .clamp(130.0, 360.0)
                                        .clamp(0.0, constraints.maxHeight * .65);
                                final minPortH = 120.0;
                                final maxPortH = math.max(
                                  minPortH,
                                  math.min(
                                    constraints.maxHeight * 0.72,
                                    constraints.maxHeight -
                                        handleThickness -
                                        150.0,
                                  ),
                                );
                                final portraitHeight =
                                    (_customPortraitPanelHeight ??
                                            defaultPortraitHeight)
                                        .clamp(minPortH, maxPortH);

                                return Flex(
                                  direction: compactPortrait
                                      ? Axis.vertical
                                      : Axis.horizontal,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      flex: 1,
                                      child: _GlassSurface(
                                        borderRadius: tight ? 10 : 12,
                                        padding: EdgeInsets.zero,
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            tight ? 9 : 11,
                                          ),
                                          child: Container(
                                            color: Colors.white,
                                            child: controller.failure == null
                                                ? KeyedSubtree(
                                                    key: ValueKey(
                                                      _editorReloadKey,
                                                    ),
                                                    child: widget.editorBuilder(
                                                      controller,
                                                    ),
                                                  )
                                                : Center(
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            20,
                                                          ),
                                                      child: ConstrainedBox(
                                                        constraints:
                                                            const BoxConstraints(
                                                              maxWidth: 460,
                                                            ),
                                                        child: Column(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons
                                                                  .error_outline,
                                                              size: 36,
                                                              color: Theme.of(
                                                                context,
                                                              ).colorScheme.error,
                                                            ),
                                                            const SizedBox(
                                                              height: 12,
                                                            ),
                                                            SelectableText(
                                                              controller
                                                                  .failure!,
                                                              textAlign:
                                                                  TextAlign
                                                                      .center,
                                                            ),
                                                            const SizedBox(
                                                              height: 14,
                                                            ),
                                                            FilledButton.tonalIcon(
                                                              onPressed: () {
                                                                setState(() {
                                                                  _editorReloadKey++;
                                                                });
                                                                controller
                                                                    .clearFailure();
                                                              },
                                                              icon: const Icon(
                                                                Icons.refresh,
                                                              ),
                                                              label: Text(
                                                                text(
                                                                  '重试加载',
                                                                  'Retry',
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (panelVisible) ...[
                                      _SplitResizeHandle(
                                        key: const ValueKey('workspace-splitter'),
                                        axis: compactPortrait
                                            ? Axis.vertical
                                            : Axis.horizontal,
                                        thickness: handleThickness,
                                        tooltip: text(
                                          '拖动调整模块大小（双击恢复默认）',
                                          'Drag to resize panels (double-tap to reset)',
                                        ),
                                        onDragStart: () {
                                          if (!_draggingSplitter) {
                                            _draggingSplitter = true;
                                            controller.pushModalOverlay();
                                          }
                                        },
                                        onDragUpdate: (delta) {
                                          setState(() {
                                            if (compactPortrait) {
                                              _customPortraitPanelHeight =
                                                  (portraitHeight - delta)
                                                      .clamp(minPortH, maxPortH);
                                            } else {
                                              _customSidePanelWidth =
                                                  (sidePanelWidth - delta)
                                                      .clamp(minSideW, maxSideW);
                                            }
                                          });
                                        },
                                        onDragEnd: () {
                                          if (_draggingSplitter) {
                                            _draggingSplitter = false;
                                            controller.popModalOverlay();
                                          }
                                        },
                                        onDoubleTap: () {
                                          setState(() {
                                            if (compactPortrait) {
                                              _customPortraitPanelHeight = null;
                                            } else {
                                              _customSidePanelWidth = null;
                                            }
                                          });
                                        },
                                      ),
                                      SizedBox(
                                        width: compactPortrait
                                            ? null
                                            : sidePanelWidth,
                                        height: compactPortrait
                                            ? portraitHeight
                                            : null,
                                        child: Focus(
                                          canRequestFocus: false,
                                          descendantsAreFocusable: false,
                                          child: _controlPanel(
                                            context,
                                            tight: tight,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                if (controller.virtualRcOpen &&
                    !controller.modalOverlayOpen.value)
                  RcControllerOverlay(
                    controller: controller,
                    onClose: () => controller.setVirtualRcOpen(false),
                  ),
                Positioned(
                  left: 14,
                  bottom: 16,
                  child: IgnorePointer(
                    ignoring: _suggestedOrientation == null,
                    child: AnimatedOpacity(
                      opacity: _suggestedOrientation == null ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      child: AnimatedScale(
                        scale: _suggestedOrientation == null ? 0.8 : 1.0,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: _RotateSuggestionButton(
                          toLandscape: suggestLandscape,
                          tooltip: suggestLandscape
                              ? text('切换为横屏', 'Switch to landscape')
                              : text('切换为竖屏', 'Switch to portrait'),
                          onTap: _applySuggestedOrientation,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Draggable split-pane divider between Blockly workspace and control panel.
/// Supports horizontal drag (desktop/landscape), vertical drag (portrait),
/// hover feedback, and double-tap to restore the default split proportion.
class _SplitResizeHandle extends StatefulWidget {
  const _SplitResizeHandle({
    super.key,
    required this.axis,
    required this.thickness,
    required this.tooltip,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDoubleTap,
  });

  final Axis axis;
  final double thickness;
  final String tooltip;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDoubleTap;

  @override
  State<_SplitResizeHandle> createState() => _SplitResizeHandleState();
}

class _SplitResizeHandleState extends State<_SplitResizeHandle> {
  bool _hovered = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final isHorizontalSplit = widget.axis == Axis.horizontal;
    final active = _hovered || _dragging;
    final pillW = isHorizontalSplit ? (active ? 4.5 : 3.5) : (active ? 54.0 : 40.0);
    final pillH = isHorizontalSplit ? (active ? 54.0 : 38.0) : (active ? 4.5 : 3.5);

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: isHorizontalSplit
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: widget.onDoubleTap,
          onHorizontalDragStart: isHorizontalSplit
              ? (_) {
                  setState(() => _dragging = true);
                  widget.onDragStart();
                }
              : null,
          onHorizontalDragUpdate: isHorizontalSplit
              ? (details) => widget.onDragUpdate(details.delta.dx)
              : null,
          onHorizontalDragEnd: isHorizontalSplit
              ? (_) {
                  setState(() => _dragging = false);
                  widget.onDragEnd();
                }
              : null,
          onHorizontalDragCancel: isHorizontalSplit
              ? () {
                  setState(() => _dragging = false);
                  widget.onDragEnd();
                }
              : null,
          onVerticalDragStart: !isHorizontalSplit
              ? (_) {
                  setState(() => _dragging = true);
                  widget.onDragStart();
                }
              : null,
          onVerticalDragUpdate: !isHorizontalSplit
              ? (details) => widget.onDragUpdate(details.delta.dy)
              : null,
          onVerticalDragEnd: !isHorizontalSplit
              ? (_) {
                  setState(() => _dragging = false);
                  widget.onDragEnd();
                }
              : null,
          onVerticalDragCancel: !isHorizontalSplit
              ? () {
                  setState(() => _dragging = false);
                  widget.onDragEnd();
                }
              : null,
          child: SizedBox(
            width: isHorizontalSplit ? widget.thickness : double.infinity,
            height: isHorizontalSplit ? double.infinity : widget.thickness,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                width: pillW,
                height: pillH,
                decoration: BoxDecoration(
                  color: _dragging
                      ? const Color(0xFF0284C7)
                      : _hovered
                      ? const Color(0xFF0EA5E9)
                      : const Color(0xFF7DD3FC).withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: const Color(0xFF0EA5E9).withValues(alpha: 0.35),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom-left floating rotation suggestion button driven by Android's
/// accelerometer sensor (matches native Android rotation button UX).
class _RotateSuggestionButton extends StatelessWidget {
  const _RotateSuggestionButton({
    required this.toLandscape,
    required this.tooltip,
    required this.onTap,
  });

  final bool toLandscape;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0xEB0E1116),
        shape: const CircleBorder(
          side: BorderSide(color: Color(0x28FFFFFF), width: 1),
        ),
        elevation: 6,
        shadowColor: const Color(0x55000000),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Center(
              child: CustomPaint(
                size: const Size.square(26),
                painter: _RotatePhoneIconPainter(toLandscape: toLandscape),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RotatePhoneIconPainter extends CustomPainter {
  const _RotatePhoneIconPainter({required this.toLandscape});

  final bool toLandscape;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final stroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Center phone outline (landscape or portrait matching target orientation)
    final w = toLandscape ? 14.0 : 8.5;
    final h = toLandscape ? 8.5 : 14.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy), width: w, height: h),
        const Radius.circular(2.2),
      ),
      stroke,
    );

    // Top curved rotation arrow (sweeping clockwise left -> right)
    final arcRect = Rect.fromCircle(center: Offset(cx, cy), radius: 10.2);
    const topStart = -math.pi * 0.74;
    const topSweep = math.pi * 0.48;
    canvas.drawArc(arcRect, topStart, topSweep, false, stroke);
    _drawArrowHead(canvas, cx, cy, 10.2, topStart + topSweep, true, stroke);

    // Bottom curved rotation arrow (sweeping clockwise right -> left)
    const botStart = math.pi * 0.26;
    const botSweep = math.pi * 0.48;
    canvas.drawArc(arcRect, botStart, botSweep, false, stroke);
    _drawArrowHead(canvas, cx, cy, 10.2, botStart + botSweep, true, stroke);
  }

  void _drawArrowHead(
    Canvas canvas,
    double cx,
    double cy,
    double r,
    double endAngle,
    bool clockwise,
    Paint stroke,
  ) {
    final tip = Offset(cx + r * math.cos(endAngle), cy + r * math.sin(endAngle));
    final tangent = endAngle + (clockwise ? math.pi / 2 : -math.pi / 2);
    const headLen = 3.2;
    const spread = 0.62;
    final p1 = Offset(
      tip.dx - headLen * math.cos(tangent - spread),
      tip.dy - headLen * math.sin(tangent - spread),
    );
    final p2 = Offset(
      tip.dx - headLen * math.cos(tangent + spread),
      tip.dy - headLen * math.sin(tangent + spread),
    );
    canvas.drawLine(tip, p1, stroke);
    canvas.drawLine(tip, p2, stroke);
  }

  @override
  bool shouldRepaint(covariant _RotatePhoneIconPainter oldDelegate) =>
      oldDelegate.toLandscape != toLandscape;
}

class _FileToolButton extends StatelessWidget {
  const _FileToolButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.compact,
    required this.onPressed,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final bool compact;
  final bool highlighted;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    if (compact) {
      return IconButton(
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        padding: const EdgeInsets.all(4),
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(
          icon,
          size: 17.5,
          color: enabled ? const Color(0xFF0F2942) : const Color(0xFF94A3B8),
        ),
      );
    }
    return Tooltip(
      message: tooltip,
      child: Material(
        color: highlighted ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        elevation: highlighted ? 0.5 : 0,
        shadowColor: const Color(0xFF0E74B8).withValues(alpha: 0.12),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: !enabled
                      ? const Color(0xFF94A3B8)
                      : highlighted
                      ? const Color(0xFF0284C7)
                      : const Color(0xFF334155),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: !enabled
                        ? const Color(0xFF94A3B8)
                        : highlighted
                        ? const Color(0xFF0284C7)
                        : const Color(0xFF334155),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Luminous sky-blue workspace backdrop.
class _SkyBackdrop extends StatelessWidget {
  const _SkyBackdrop({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: [0.0, 0.36, 0.68, 1.0],
              colors: [
                Color(0xFF8ED0FC),
                Color(0xFFBCE5FF),
                Color(0xFFDDF4FF),
                Color(0xFFCBF6EE),
              ],
            ),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(-0.76, -0.74),
              radius: 0.78,
              colors: [Color(0x9EFFFFFF), Color(0x00FFFFFF)],
            ),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0.75, 0.80),
              radius: 0.82,
              colors: [Color(0x9099F6E4), Color(0x0099F6E4)],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _GlassSurface extends StatelessWidget {
  const _GlassSurface({
    required this.child,
    this.borderRadius = 16,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.88),
            const Color(0xFFF4FAFF).withValues(alpha: 0.82),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.96),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0E74B8).withValues(alpha: 0.10),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class _GlassCard extends StatelessWidget {
  const _GlassCard({
    required this.icon,
    required this.accent,
    required this.heading,
    required this.body,
    this.actions = const [],
    this.compact = false,
  });

  final IconData icon;
  final Color accent;
  final String heading;
  final Widget body;
  final List<Widget> actions;
  final bool compact;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: compact ? 8 : 11),
    child: _GlassSurface(
      borderRadius: compact ? 13 : 16,
      padding: EdgeInsets.all(compact ? 10 : 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: compact ? 22 : 24,
                height: compact ? 22 : 24,
                decoration: BoxDecoration(
                  color: const Color(0xFFE0F2FE),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Icon(icon, size: compact ? 13.5 : 15, color: accent),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  heading,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontSize: compact ? 13 : 14,
                  ),
                ),
              ),
              ...actions,
            ],
          ),
          SizedBox(height: compact ? 7 : 9),
          body,
        ],
      ),
    ),
  );
}

class _TelemetryChip extends StatelessWidget {
  const _TelemetryChip(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xFFD6ECFA)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F2942),
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Touch-friendly virtual key bar for mobile/tablet users triggering Blockly
/// "when key pressed" & "wait until key" stacks (Space, Arrows, A, B, C).
class _VirtualKeyBar extends StatelessWidget {
  const _VirtualKeyBar({
    required this.zh,
    required this.highlightedKeys,
    required this.onKeyTap,
    this.waitingKey,
  });

  final bool zh;
  final List<String> highlightedKeys;
  final String? waitingKey;
  final ValueChanged<String> onKeyTap;

  String _labelForKey(String code) => switch (code) {
    ' ' => zh ? '空格' : 'Space',
    'ArrowUp' => zh ? '↑上箭头' : '↑',
    'ArrowDown' => zh ? '↓下箭头' : '↓',
    'ArrowLeft' => zh ? '←左箭头' : '←',
    'ArrowRight' => zh ? '→右箭头' : '→',
    'Enter' => 'Enter',
    'Escape' => 'Esc',
    'Backspace' => '⌫',
    _ => code.length == 1 ? code.toUpperCase() : code,
  };

  @override
  Widget build(BuildContext context) {
    final baseKeys = <(String, String)>[
      (' ', zh ? '空格' : 'Space'),
      ('ArrowUp', '↑'),
      ('ArrowDown', '↓'),
      ('ArrowLeft', '←'),
      ('ArrowRight', '→'),
      ('a', 'A'),
      ('b', 'B'),
      ('c', 'C'),
    ];
    final activeSet = highlightedKeys.toSet();
    final awaiting = waitingKey;
    // 把当前程序绑定/正在等待的按键（例如特技秀的 空格 / 1–7 / A）优先排在前面，并用 Wrap 自动换行，彻底避免右侧截断
    final orderedKeys = <(String, String)>[];
    final seen = <String>{};
    void addKey(String code) {
      if (code.isEmpty || !seen.add(code)) return;
      final base = baseKeys.where((e) => e.$1 == code).firstOrNull;
      orderedKeys.add(base ?? (code, _labelForKey(code)));
    }
    if (awaiting != null) addKey(awaiting);
    for (final bound in highlightedKeys) {
      addKey(bound);
    }
    for (final (code, _) in baseKeys) {
      addKey(code);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: awaiting != null
            ? const Color(0xFFFFFBEB)
            : const Color(0xFFF0F9FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: awaiting != null
              ? const Color(0xFFF59E0B)
              : const Color(0xFFBAE6FD),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (awaiting != null) ...[
            InkWell(
              borderRadius: BorderRadius.circular(7),
              onTap: () => onKeyTap(awaiting),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                margin: const EdgeInsets.only(bottom: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.touch_app_rounded,
                      size: 14,
                      color: Color(0xFFB45309),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        zh
                            ? '正在等待按下「${_labelForKey(awaiting)}」· 按键盘或点此继续'
                            : 'Waiting for "${_labelForKey(awaiting)}" · Press key or tap here',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          Wrap(
            spacing: 5,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                Icons.keyboard_alt_outlined,
                size: 15,
                color: awaiting != null
                    ? const Color(0xFFD97706)
                    : const Color(0xFF0284C7),
              ),
              for (final (code, label) in orderedKeys)
                Material(
                  color: awaiting == code
                      ? const Color(0xFFF59E0B)
                      : activeSet.contains(code)
                      ? const Color(0xFF0EA5E9)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(7),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(7),
                    onTap: () => onKeyTap(code),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8.5,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: awaiting == code
                              ? const Color(0xFFB45309)
                              : activeSet.contains(code)
                              ? const Color(0xFF0284C7)
                              : const Color(0xFFCFE8F8),
                        ),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: (awaiting == code || activeSet.contains(code))
                              ? Colors.white
                              : const Color(0xFF0F2942),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
