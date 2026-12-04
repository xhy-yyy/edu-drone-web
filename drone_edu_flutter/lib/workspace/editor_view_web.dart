import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'workspace.dart';

@JS('droneEduEditor')
external _EditorLibrary? get _library;

extension type _EditorLibrary(JSObject _) implements JSObject {
  external _EditorSession mount(web.HTMLElement element, JSFunction onEvent);
}

extension type _EditorSession(JSObject _) implements JSObject {
  external void invoke(JSString action, JSString? value);
  external void dispose();
}

class EditorView extends StatefulWidget {
  const EditorView({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  State<EditorView> createState() => _EditorViewState();
}

class _EditorViewState extends State<EditorView> {
  Timer? _waitForAttachment;
  _EditorSession? _editor;
  web.HTMLElement? _host;

  void _syncPointerEvents() {
    final host = _host;
    if (host == null) return;
    final blocked = widget.controller.modalOverlayOpen.value;
    final value = blocked ? 'none' : 'auto';
    host.classList.toggle('edu-pointer-blocked', blocked);
    web.document.body?.classList.toggle('edu-modal-open', blocked);
    host.style.pointerEvents = value;
    final parent = host.parentElement;
    if (parent != null && parent.isA<web.HTMLElement>()) {
      (parent as web.HTMLElement).style.pointerEvents = value;
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller.modalOverlayOpen.addListener(_syncPointerEvents);
  }

  void _attach(Object element) {
    final host = element as web.HTMLElement;
    _host = host;
    host
      ..id = 'edu-blockly-editor'
      ..style.width = '100%'
      ..style.height = '100%';
    _syncPointerEvents();
    _waitForAttachment = Timer.periodic(const Duration(milliseconds: 25), (
      timer,
    ) {
      if ((!host.isConnected || _library == null) && timer.tick < 240) return;
      timer.cancel();
      if (!mounted) return;
      try {
        final library = _library;
        if (!host.isConnected || library == null) {
          throw StateError(
            widget.controller.text(
              '积木编辑器加载失败，请刷新页面或点击重试。',
              'Blockly failed to load. Please refresh or retry.',
            ),
          );
        }
        final controller = widget.controller;
        final editor = library.mount(
          host,
          ((JSString data) {
            controller.receive(data.toDart);
          }).toJS,
        );
        _editor = editor;
        controller.sender = (action, value) =>
            editor.invoke(action.toJS, value?.toJS);
        if (!controller.zh) controller.invoke('language', controller.language);
        _syncPointerEvents();
      } catch (error) {
        widget.controller.markFailure(error.toString());
      }
    });
  }

  @override
  void dispose() {
    widget.controller.modalOverlayOpen.removeListener(_syncPointerEvents);
    web.document.body?.classList.remove('edu-modal-open');
    _waitForAttachment?.cancel();
    widget.controller.sender = null;
    _editor?.dispose();
    _host = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      HtmlElementView.fromTagName(tagName: 'div', onElementCreated: _attach);
}
