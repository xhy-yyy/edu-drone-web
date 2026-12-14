import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:drone_edu_flutter/main.dart';
import 'package:drone_edu_flutter/workspace/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('vision shows tag status and gates ground photo on telemetry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late WorkspaceController controller;
    final actions = <String>[];
    final selectedModes = <String?>[];
    final selectedTags = <String?>[];
    final selectedLab = <List<int>>[];
    await tester.pumpWidget(
      DroneEduApp(editorBuilder: (workspace) {
        controller = workspace;
        controller.sender = (action, value) {
          actions.add(action);
          if (action == 'setGroundCameraMode') selectedModes.add(value);
          if (action == 'setVisionDemoTag') selectedTags.add(value);
          if (action == 'setGroundLineLab') {
            selectedLab.add((jsonDecode(value!) as List).cast<int>());
          }
        };
        return const SizedBox();
      }),
    );
    void sendVision(
      Map<String, dynamic> vision, {
      bool armed = false,
      bool simulating = false,
      Map<String, num> readings = const {},
    }) {
      controller.receive(jsonEncode({
        'event': 'state',
        'connected': 'PZ-TEST',
        'armed': armed,
        'simulating': simulating,
        'readings': readings,
        'sensors': [],
        'devices': [],
        'vision': vision,
      }));
    }

    sendVision({'telemetry': 'waiting'});
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('OpenMV 视觉与拍照'));
    await tester.pumpAndSettle();
    final takePhoto = find.widgetWithText(FilledButton, 'OpenMV 拍照');
    final aprilMode = find.widgetWithText(OutlinedButton, 'AprilTag 模式');
    final lineMode = find.widgetWithText(OutlinedButton, '巡线模式');
    expect(find.text('已连接，等待首帧视觉遥测'), findsOneWidget);
    // Connected & disarmed enables photo capture immediately (including handheld testing)
    expect(tester.widget<FilledButton>(takePhoto).onPressed, isNotNull);

    sendVision({'telemetry': 'available'}, armed: true);
    await tester.pump();
    expect(find.text('已开始读取，暂未检测到标签'), findsOneWidget);
    expect(tester.widget<FilledButton>(takePhoto).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(aprilMode).onPressed, isNull);

    sendVision({
      'telemetry': 'available',
      'tagId': 0,
      'frontMode': 'color',
      'frontValue': 0,
      'groundReported': true,
    });
    await tester.pumpAndSettle();
    expect(find.text('已识别标签 #0'), findsOneWidget);
    expect(find.text('前视相机（选配）'), findsNothing);
    expect(find.text('前视色块计数'), findsNothing);
    expect(lineMode, findsNothing);
    await tester.tap(aprilMode);
    expect(selectedModes, ['downLine']);

    sendVision({'telemetry': 'waiting', 'modeSwitching': true});
    await tester.pumpAndSettle();
    expect(find.text('正在等待飞控确认相机设置'), findsOneWidget);
    expect(find.text('黑线地面测试'), findsNothing);
    expect(tester.widget<OutlinedButton>(aprilMode).onPressed, isNull);
    expect(lineMode, findsNothing);

    sendVision({'telemetry': 'waiting', 'modeError': '飞控确认超时'});
    await tester.pumpAndSettle();
    expect(find.text('相机设置未确认'), findsOneWidget);
    expect(find.text('飞控确认超时'), findsOneWidget);
    expect(find.text('黑线地面测试'), findsNothing);

    sendVision({'telemetry': 'available', 'downMode': 'line'});
    await tester.pumpAndSettle();
    expect(aprilMode, findsNothing);
    expect(find.text('巡线模式 · 飞控已确认'), findsOneWidget);
    expect(find.text('黑线地面测试'), findsOneWidget);
    expect(find.textContaining('OpenMV 板上的绿灯'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '巡线 LAB 阈值'));
    await tester.pumpAndSettle();
    final lMin = find.byType(TextFormField).first;
    final applyLab = find.widgetWithText(FilledButton, '应用');
    final lMax = find.byType(EditableText).at(1);
    expect(tester.widget<EditableText>(lMax).controller.text, '35');
    await tester.tap(find.text('原厂阈值'));
    await tester.pump();
    expect(tester.widget<EditableText>(lMax).controller.text, '4');
    await tester.tap(find.text('黑线预设'));
    await tester.pump();
    expect(tester.widget<EditableText>(lMax).controller.text, '35');
    expect(selectedLab, isEmpty);
    await tester.enterText(lMin, '36');
    await tester.pump();
    expect(tester.widget<FilledButton>(applyLab).onPressed, isNull);
    await tester.enterText(lMin, '1');
    await tester.pump();
    await tester.tap(applyLab);
    await tester.pumpAndSettle();
    expect(selectedLab, [[1, 35, -20, 20, -20, 20]]);
    sendVision({'telemetry': 'available', 'downMode': 'line', 'lineLab': selectedLab.single});
    await tester.pumpAndSettle();
    expect(find.textContaining('飞控已确认 · L 1–35'), findsOneWidget);
    await tester.tap(lineMode);
    expect(selectedModes, ['downLine', 'downTag']);

    sendVision({'telemetry': 'available', 'downMode': 'tag', 'lineLab': selectedLab.single});
    await tester.pumpAndSettle();
    expect(aprilMode, findsOneWidget);
    expect(find.text('AprilTag 模式 · 飞控已确认'), findsOneWidget);
    expect(find.text('黑线地面测试'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, '巡线 LAB 阈值'), findsNothing);
    expect(find.textContaining('飞控已确认 · L 1–35'), findsNothing);
    await tester.tap(takePhoto);
    expect(actions, contains('capturePhoto'));
    expect(find.textContaining('模拟识别 AprilTag'), findsNothing);
    expect(find.text('选择 AprilTag'), findsNothing);

    sendVision({
      'telemetry': 'stale',
      'photoStatus': 'receiving',
      'photoStage': 'transferring',
      'photoFragments': 2,
      'photoBytes': 256,
    });
    await tester.pump();
    expect(find.text('拍照期间暂停读取标签'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '拍照模式'), findsOneWidget);
    expect(find.text('正在回传照片 · 2 片 (0.3 KB)'), findsOneWidget);
    final cancelBtn = find.widgetWithText(OutlinedButton, '取消拍照');
    expect(cancelBtn, findsOneWidget);
    await tester.tap(cancelBtn);
    expect(actions, contains('cancelPhoto'));

    sendVision({
      'telemetry': 'waiting',
      'photoStatus': 'complete',
      'photoBytes': 2048,
      'photoDurationMs': 1500,
    });
    await tester.pumpAndSettle();
    expect(find.text('已连接，等待首帧视觉遥测'), findsOneWidget);
    expect(find.text('照片已接收 · 2.0 KB · 1.5s'), findsOneWidget);
    expect(tester.widget<FilledButton>(takePhoto).onPressed, isNotNull);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    final arenaLight = find.byKey(const ValueKey('arena-sim-led'));
    expect(arenaLight, findsNothing);
    sendVision({}, simulating: true, readings: {'ledR': 14, 'ledG': 165, 'ledB': 233});
    await tester.pump();
    // Top-left simulated LED & speed overlays are intentionally omitted during 3D simulation
    expect(arenaLight, findsNothing);
    expect(find.text('仿真机灯'), findsNothing);
    await tester.tap(find.text('选择 AprilTag'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final tagInput = find.byType(TextFormField);
    final applyTag = find.widgetWithText(FilledButton, '应用');
    expect(find.text('移除标签'), findsNothing);
    await tester.enterText(tagInput, '587');
    await tester.pump();
    expect(tester.widget<FilledButton>(applyTag).onPressed, isNull);
    await tester.enterText(tagInput, '0');
    await tester.pump();
    await tester.tap(applyTag);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selectedTags, ['0']);

    sendVision({'demoTagId': 0}, simulating: true, readings: {'ledR': 14, 'ledG': 165, 'ledB': 233});
    await tester.pump();
    await tester.tap(find.text('AprilTag #0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(tagInput, '586');
    await tester.pump();
    await tester.tap(applyTag);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selectedTags, ['0', '586']);

    sendVision({'demoTagId': 586}, simulating: true, readings: {'ledR': 14, 'ledG': 165, 'ledB': 233});
    await tester.pump();
    expect(find.text('AprilTag #586'), findsOneWidget);

    sendVision({'demoTagId': 4}, simulating: true, readings: {'ledR': 0, 'ledG': 255, 'ledB': 0});
    await tester.pump();
    expect(find.text('AprilTag #4'), findsOneWidget);
    expect(arenaLight, findsNothing);
    await tester.tap(find.text('AprilTag #4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('移除标签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selectedTags, ['0', '586', '-1']);

    sendVision({}, simulating: true, readings: {'ledR': 14, 'ledG': 165, 'ledB': 233});
    await tester.pump();
    expect(find.text('选择 AprilTag'), findsOneWidget);
    expect(arenaLight, findsNothing);
    // One-click OpenMV mode switcher must be hidden while simulating so it cannot conflict with running blocks
    expect(find.text('仿真 AprilTag 模式'), findsNothing);
    expect(find.text('仿真巡线模式'), findsNothing);
    sendVision({'simCameraMode': 'line'}, simulating: true, readings: {'simLineDetected': 1});
    await tester.pump();
    expect(find.text('仿真巡线模式'), findsNothing);
    expect(find.text('已识别线路'), findsOneWidget);
    await tester.tap(find.text('仿真 LAB'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('仿真地面测试线的 LAB 值'), findsOneWidget);
  });

  testWidgets('fullscreen tag editor accepts keyboard input and changes while idle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late WorkspaceController controller;
    final actions = <(String, String?)>[];
    await tester.pumpWidget(
      DroneEduApp(editorBuilder: (workspace) {
        controller = workspace;
        controller.sender = (action, value) => actions.add((action, value));
        return const SizedBox();
      }),
    );
    void sendSimulation(int id, {bool simulating = false}) {
      controller.receive(jsonEncode({
        'event': 'state',
        'connected': 'PZ-TEST',
        'simulating': simulating,
        'vision': {'demoTagId': id},
        'readings': <String, num>{},
        'sensors': [],
        'devices': [],
      }));
    }

    sendSimulation(4);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('大屏 3D 试飞场'));
    await tester.pumpAndSettle();
    expect(find.text('AprilTag #4'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    expect(actions, contains(('keyDown', '2')));

    await tester.tap(find.text('AprilTag #4'));
    await tester.pumpAndSettle();
    final input = find.byType(TextFormField);
    final editable = find.descendant(of: input, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
    expect(actions, isNot(contains(('keyDown', '7'))));
    await tester.enterText(input, '37');
    await tester.pump();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(actions, contains(('setVisionDemoTag', '37')));

    sendSimulation(37, simulating: true);
    await tester.pump();
    await tester.tap(find.text('AprilTag #37').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(input, '586');
    sendSimulation(37);
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(actions, contains(('setVisionDemoTag', '586')));
    sendSimulation(586);
    await tester.pumpAndSettle();
    expect(find.text('AprilTag #586'), findsOneWidget);
  });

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

      await tester.tap(find.byTooltip('教学示例模板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('传感器监测'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('巡线 LAB 空中识线'));
      await tester.pumpAndSettle();
      expect(invoked, contains(('template', 'vision_line_lab')));

      // Open Code Preview modal
      await tester.tap(find.byTooltip('查看生成代码'));
      await tester.pumpAndSettle();
      expect(find.text('生成的 JavaScript 代码'), findsOneWidget);
      expect(find.textContaining('take_off'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('OpenMV 视觉与拍照'));
      await tester.pumpAndSettle();
      expect(find.text('OpenMV 拍照'), findsOneWidget);
      expect(find.textContaining('模拟识别 AprilTag'), findsNothing);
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

      // 3D arena scene preset button has been removed for a cleaner toolbar
      expect(find.text('标准场地'), findsNothing);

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

  testWidgets(
    'keyboard RC HUD opens, maps WASD + Arrows in Mode 2 / Mode 1, and sends stop on release',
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
          'simulating': false,
          'blockCount': 1,
          'canUndo': false,
          'canRedo': false,
          'connected': null,
          'readings': {'voltage': 0, 'laserHeight': 0.0, 'gyroZ': 0},
          'sensors': [],
          'devices': [],
        }),
      );
      await tester.pumpAndSettle();

      // Open Keyboard RC HUD from toolbar
      await tester.tap(find.text('遥控'));
      await tester.pumpAndSettle();
      expect(find.text('3D 仿真遥控'), findsOneWidget);
      expect(invoked, contains(('setVirtualRcMode', 'true')));

      // Press Space -> takeoff action
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(invoked, contains(('rcAction', 'takeoff')));

      // Simultaneous W (up) + ArrowUp (fwd) in Mode 2 (美国手)
      invoked.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      final stickFrames = invoked
          .where((e) => e.$1 == 'rcStick')
          .map((e) => (jsonDecode(e.$2!) as Map).cast<String, dynamic>())
          .toList();
      expect(stickFrames, isNotEmpty);
      expect(stickFrames.last['active'], isTrue);
      expect(stickFrames.last['up'], 100);
      expect(stickFrames.last['fwd'], 100);

      // Releasing both keys immediately sends active=false hover stop
      invoked.clear();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      final stopFrames = invoked
          .where((e) => e.$1 == 'rcStick')
          .map((e) => (jsonDecode(e.$2!) as Map).cast<String, dynamic>())
          .toList();
      expect(stopFrames, isNotEmpty);
      expect(stopFrames.last['active'], isFalse);

      // Switch to Mode 1 (日本手): W -> fwd, ArrowUp -> up
      await tester.tap(find.text('日本手'));
      await tester.pumpAndSettle();
      invoked.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyW);
      await tester.pump();
      final m1 = (jsonDecode(
        invoked.lastWhere((e) => e.$1 == 'rcStick').$2!,
      ) as Map)
          .cast<String, dynamic>();
      expect(m1['fwd'], 100);
      expect(m1['up'], 0);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW);
      await tester.pump();

      // Close RC HUD
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.text('3D 仿真遥控'), findsNothing);
      expect(invoked, contains(('setVirtualRcMode', 'false')));
    },
  );
}
