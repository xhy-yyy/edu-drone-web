import 'dart:async';
import 'dart:convert';

import 'package:drone_edu_flutter/main.dart';
import 'package:drone_edu_flutter/workspace/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'disconnected controls are disabled and the UI switches languages',
    (tester) async {
      await tester.pumpWidget(
        DroneEduApp(editorBuilder: (_) => const SizedBox()),
      );
      expect(find.text('EDU 小飞机'), findsOneWidget);
      final run = find.widgetWithText(FilledButton, '开始运行');
      final stop = find.widgetWithText(OutlinedButton, '急停');
      expect(tester.widget<FilledButton>(run).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(stop).onPressed, isNull);

      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(find.text('EDU Drone'), findsOneWidget);
      expect(find.text('Run program'), findsOneWidget);
    },
  );

  testWidgets(
    'native bluetooth panel avoids Web Bluetooth hint and supports permission settings',
    (tester) async {
      late WorkspaceController captured;
      var openedSettings = false;

      await tester.pumpWidget(
        DroneEduApp(
          editorBuilder: (controller) {
            captured = controller;
            controller.openBluetoothSettings = () async {
              openedSettings = true;
            };
            return const SizedBox();
          },
        ),
      );

      await tester.tap(find.text('蓝牙 · 未连接'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Web Bluetooth'), findsNothing);
      expect(find.text('正在初始化积木编辑器，请稍候…'), findsOneWidget);

      captured.setBluetoothPermissionDenied(true);
      await tester.pumpAndSettle();

      final settingsButton = find.text('打开应用权限设置');
      expect(settingsButton, findsOneWidget);
      await tester.tap(settingsButton);
      await tester.pumpAndSettle();
      expect(openedSettings, isTrue);
    },
  );

  testWidgets(
    'compact landscape layout stays horizontal and can collapse/expand side panel',
    (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        DroneEduApp(
          editorBuilder: (_) => const SizedBox(key: ValueKey('landscape-ed')),
        ),
      );

      expect(find.text('飞行状态'), findsOneWidget);

      final editorRect = tester.getRect(find.byKey(const ValueKey('landscape-ed')));
      final stageRect = tester.getRect(find.text('飞行状态'));
      expect(editorRect.right, lessThanOrEqualTo(stageRect.left));

      await tester.tap(find.byTooltip('收起控制面板'));
      await tester.pumpAndSettle();
      expect(find.text('飞行状态'), findsNothing);

      await tester.tap(find.byTooltip('展开控制面板'));
      await tester.pumpAndSettle();
      expect(find.text('飞行状态'), findsOneWidget);
    },
  );

  testWidgets(
    'templates dialog, code preview modal, undo/redo, and offline simulation work end-to-end',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late WorkspaceController captured;
      final invoked = <(String, String?)>[];

      await tester.pumpWidget(
        DroneEduApp(
          editorBuilder: (controller) {
            captured = controller;
            controller.sender = (action, value) {
              invoked.add((action, value));
              if (action == 'previewCode') {
                controller.receive(
                  jsonEncode({
                    'event': 'codePreview',
                    'code': "await executeCommand('take_off', { HEIGHT: 100 });",
                  }),
                );
              }
            };
            return const SizedBox();
          },
        ),
      );

      // Simulate editor ready state with blocks and undo/redo enabled
      captured.receive(
        jsonEncode({
          'event': 'state',
          'compatible': true,
          'busy': false,
          'executing': false,
          'simulating': false,
          'blockCount': 4,
          'canUndo': true,
          'canRedo': true,
          'connected': null,
          'readings': {'voltage': 3.95, 'laserHeight': 0.0, 'gyroZ': 15},
          'sensors': [],
          'devices': [],
        }),
      );
      await tester.pumpAndSettle();

      // Open templates dialog and select Square Patrol
      await tester.tap(find.byTooltip('教学示例模板'));
      await tester.pumpAndSettle();
      expect(find.text('方形巡航（循环练习）'), findsOneWidget);
      await tester.tap(find.text('方形巡航（循环练习）'));
      await tester.pumpAndSettle();
      expect(invoked, contains(('template', 'square')));

      // Open Code Preview modal
      await tester.tap(find.byTooltip('查看生成代码'));
      await tester.pumpAndSettle();
      expect(find.text('生成的 JavaScript 代码'), findsOneWidget);
      expect(find.textContaining('take_off'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // Trigger Undo / Redo / Simulate
      await tester.tap(find.byTooltip('撤销 (Ctrl+Z)'));
      await tester.tap(find.byTooltip('重做 (Ctrl+Y)'));
      await tester.tap(find.text('模拟试飞（无需连接真机）'));
      await tester.pumpAndSettle();
      expect(invoked, contains(('undo', null)));
      expect(invoked, contains(('redo', null)));
      expect(invoked, contains(('simulate', null)));

      // Expand Fullscreen 3D Flight Arena modal, cycle camera & speed, verify log banner
      captured.receive(
        jsonEncode({
          'event': 'status',
          'message': '模拟起飞完成',
          'type': 'info',
        }),
      );
      await tester.tap(find.byTooltip('大屏 3D 试飞场'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('三维试飞场'), findsOneWidget);
      expect(find.text('模拟起飞完成'), findsWidgets);
      await tester.tap(find.text('3D 自由').last);
      await tester.pump();
      expect(find.text('跟随视角'), findsOneWidget);
      await tester.tap(find.text('1:1 真实').last);
      await tester.pump();
      expect(invoked, contains(('simTimeScale', '2.0')));
      await tester.tap(find.byTooltip('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Verify language switch translates 3D arena labels to English too
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(find.text('3D Orbit'), findsOneWidget);
      expect(find.byTooltip('Fullscreen 3D Arena'), findsOneWidget);
    },
  );

  testWidgets('editor failure state shows retry button and remounts editor', (
    tester,
  ) async {
    late WorkspaceController captured;
    var buildCount = 0;

    await tester.pumpWidget(
      DroneEduApp(
        editorBuilder: (controller) {
          captured = controller;
          buildCount++;
          return const SizedBox(key: ValueKey('mock-editor'));
        },
      ),
    );

    expect(buildCount, 1);
    captured.markFailure('WebView2 unavailable');
    await tester.pumpAndSettle();

    expect(find.text('WebView2 unavailable'), findsOneWidget);
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mock-editor')), findsOneWidget);
    expect(buildCount, 2);
  });

  testWidgets(
    'portrait layout works and accelerometer orientation suggestion toggles cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sensor = StreamController<String>.broadcast();
      addTearDown(sensor.close);

      await tester.pumpWidget(
        DroneEduApp(
          editorBuilder: (_) => const SizedBox(key: ValueKey('portrait-ed')),
          orientationStream: sensor.stream,
        ),
      );

      final editorRect = tester.getRect(find.byKey(const ValueKey('portrait-ed')));
      final stageRect = tester.getRect(find.text('飞行状态'));
      expect(editorRect.bottom, lessThanOrEqualTo(stageRect.top));

      // Tilt phone to landscape -> floating rotation suggestion appears in bottom-left
      sensor.add('landscapeLeft');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final rotateBtn = find.byTooltip('切换为横屏');
      expect(rotateBtn, findsOneWidget);
      await tester.tap(rotateBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Tilt back to portrait -> suggestion button offers switching back to portrait
      sensor.add('portraitUp');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byTooltip('切换为竖屏'), findsOneWidget);
    },
  );

  testWidgets(
    'projects manager, preflight check, BLE reconnect, virtual keys, debug controls, variables, 3D arenas, photo preview, and block guide work',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late WorkspaceController captured;
      final invoked = <(String, String?)>[];

      await tester.pumpWidget(
        DroneEduApp(
          editorBuilder: (controller) {
            captured = controller;
            controller.sender = (action, value) => invoked.add((action, value));
            return const SizedBox();
          },
        ),
      );

      captured.receive(
        jsonEncode({
          'event': 'state',
          'compatible': true,
          'busy': false,
          'executing': false,
          'simulating': true,
          'paused': false,
          'blockCount': 5,
          'canUndo': false,
          'canRedo': false,
          'connected': null,
          'lastDeviceName': 'PZ-108',
          'activeProjectId': 'p1',
          'activeProjectName': '测试航线',
          'projects': [
            {'id': 'p1', 'name': '测试航线', 'updatedAt': 1000, 'blockCount': 5},
            {'id': 'p2', 'name': '绕障任务', 'updatedAt': 900, 'blockCount': 8},
          ],
          'activeKeys': [' ', 'ArrowUp'],
          'variables': [
            {'name': 'count', 'value': '3'},
          ],
          'readings': {'voltage': 4.02, 'laserHeight': 1.0, 'opticalFlowY': 1.0},
          'sensors': [],
          'devices': [],
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Variable watch, virtual key bar, and pause/step controls visible
      expect(find.text('count = 3'), findsOneWidget);
      expect(find.text('暂停'), findsOneWidget);
      expect(find.text('单步执行'), findsOneWidget);
      await tester.tap(find.text('暂停'));
      await tester.tap(find.text('单步执行'));
      await tester.tap(find.text('空格'));
      expect(invoked, contains(('pause', null)));
      expect(invoked, contains(('step', null)));
      expect(invoked, contains(('keyPress', ' ')));

      // 3D arena preset switcher cycles cleanly
      expect(find.text('标准场地'), findsOneWidget);
      await tester.tap(find.text('标准场地'));
      await tester.pump();
      expect(find.text('起降标靶'), findsOneWidget);

      // Bluetooth last-device reconnect card
      await tester.tap(find.text('蓝牙 · 未连接'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('上次设备：PZ-108'), findsOneWidget);
      await tester.tap(find.text('一键重连'));
      expect(invoked, contains(('reconnectLast', null)));

      // Projects modal
      await tester.tap(find.byTooltip('我的项目列表'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('绕障任务'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Block parameter guide modal
      await tester.tap(find.byTooltip('积木参数手册'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('积木参数与安全范围手册'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Preflight safety check dialog & Run anyway
      captured.receive(
        jsonEncode({
          'event': 'preflightResult',
          'voltage': 3.40,
          'issues': [
            {'severity': 'error', 'message': '当前电池电压偏低（3.40V < 3.55V）'},
          ],
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('起飞前安全检查'), findsOneWidget);
      await tester.tap(find.text('仍要运行'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(invoked, contains(('run', null)));

      // Drone photo preview dialog
      captured.receive(
        jsonEncode({
          'event': 'photo',
          'filename': 'drone_photo_test.jpg',
          'bytes': 4,
          'dataUrl': 'data:image/jpeg;base64,/9j/4A==',
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('无人机拍照预览'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    },
  );

  testWidgets(
    'all modals fit cleanly with generous list area on 800x360 landscape phones',
    (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late WorkspaceController captured;
      await tester.pumpWidget(
        DroneEduApp(
          editorBuilder: (controller) {
            captured = controller;
            controller.sender = (action, _) {
              if (action == 'previewCode') {
                controller.receive(
                  jsonEncode({
                    'event': 'codePreview',
                    'code': "await executeCommand('take_off', { HEIGHT: 100 });",
                  }),
                );
              }
            };
            return const SizedBox();
          },
        ),
      );
      captured.receive(
        jsonEncode({
          'event': 'state',
          'compatible': true,
          'busy': false,
          'executing': false,
          'simulating': false,
          'blockCount': 3,
          'canUndo': false,
          'canRedo': false,
          'connected': null,
          'activeProjectId': 'p1',
          'activeProjectName': '项目A',
          'projects': [
            {'id': 'p1', 'name': '项目A', 'updatedAt': 1000, 'blockCount': 3},
            {'id': 'p2', 'name': '项目B', 'updatedAt': 900, 'blockCount': 6},
          ],
          'readings': {'voltage': 4.0},
          'sensors': [],
          'devices': [],
        }),
      );
      await tester.pumpAndSettle();

      // 1. Block Guide on 800x360 landscape phone: list gets >= 180dp height!
      await tester.tap(find.byTooltip('积木参数手册'));
      await tester.pumpAndSettle();
      final listSize = tester.getSize(find.byType(ListView).last);
      expect(listSize.height, greaterThanOrEqualTo(180));
      expect(find.text('无人机解锁怠速'), findsOneWidget);
      expect(find.text('起飞'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // 2. Projects dialog on 800x360 landscape phone: both projects visible
      await tester.tap(find.byTooltip('我的项目列表'));
      await tester.pumpAndSettle();
      expect(find.text('项目A'), findsOneWidget);
      expect(find.text('项目B'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // 3. Templates dialog on 800x360 landscape phone
      await tester.tap(find.byTooltip('教学示例模板'));
      await tester.pumpAndSettle();
      expect(find.text('入门起降悬停'), findsOneWidget);
      expect(find.text('方形巡航（循环练习）'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // 4. Code Preview dialog on 800x360 landscape phone
      await tester.tap(find.byTooltip('查看生成代码'));
      await tester.pumpAndSettle();
      expect(find.textContaining('take_off'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'draggable split handle resizes workspace and side panel in landscape and portrait',
    (tester) async {
      // Desktop / horizontal split test
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        DroneEduApp(
          editorBuilder: (_) => const SizedBox(key: ValueKey('split-ed')),
        ),
      );

      final splitter = find.byKey(const ValueKey('workspace-splitter'));
      expect(splitter, findsOneWidget);

      final beforeW = tester.getSize(find.byKey(const ValueKey('split-ed'))).width;
      // Drag splitter left by 100px -> editor shrinks, right panel widens
      await tester.drag(splitter, const Offset(-100, 0));
      await tester.pumpAndSettle();
      final afterLeftW = tester.getSize(find.byKey(const ValueKey('split-ed'))).width;
      expect(afterLeftW, lessThan(beforeW - 60));

      // Double-tap resets to default width
      await tester.tap(splitter);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(splitter);
      await tester.pumpAndSettle();
      final resetW = tester.getSize(find.byKey(const ValueKey('split-ed'))).width;
      expect((resetW - beforeW).abs(), lessThan(2));

      // Portrait / vertical split test
      tester.view.physicalSize = const Size(412, 860);
      await tester.pumpAndSettle();
      final beforeH = tester.getSize(find.byKey(const ValueKey('split-ed'))).height;
      // Drag splitter up by 80px -> editor shrinks vertically, bottom panel grows
      await tester.drag(splitter, const Offset(0, -80));
      await tester.pumpAndSettle();
      final afterUpH = tester.getSize(find.byKey(const ValueKey('split-ed'))).height;
      expect(afterUpH, lessThan(beforeH - 50));
    },
  );
}
