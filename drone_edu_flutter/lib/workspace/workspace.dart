import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'drone_3d_arena.dart';

class WorkspaceController extends ChangeNotifier {
  void Function(String, String?)? sender;
  Future<void> Function()? openBluetoothSettings;
  void Function(String code)? onCodePreview;
  void Function(String message, String type)? onAlert;
  void Function(List<PreflightIssue> issues, double voltage)? onPreflightResult;
  void Function(DronePhoto photo)? onPhotoReceived;
  void Function(DeviceAuthPrompt prompt)? onAuthRequired;
  void Function(DeviceSecurityResult result)? onSecurityResult;

  bool ready = false;
  bool compatible = false;
  bool busy = false;
  bool armed = false;
  bool flightRunLocked = true;
  bool virtualRcOpen = false;
  bool executing = false;
  bool simulating = false;
  bool paused = false;
  String simCommand = '';
  double simTimeScale = 1.0;
  bool canUndo = false;
  bool canRedo = false;
  int blockCount = 0;
  bool filterLogs = true;
  bool bluetoothPermissionDenied = false;
  String language = 'zh-CN';
  String? connected;
  String? lastDeviceName;
  String? lastDeviceAlias;
  DeviceSecurityState deviceSecurity = const DeviceSecurityState();
  String? activeProjectId;
  String activeProjectName = '';
  String? failure;
  Map<String, num> readings = {};
  List<WorkspaceSensor> sensors = [];
  List<WorkspaceDevice> devices = [];
  List<WorkspaceProject> projects = [];
  List<String> activeKeys = [];
  String? waitingKey;
  List<WorkspaceVariable> variables = [];
  final List<DronePhoto> photoHistory = [];
  DronePhoto? get lastPhoto =>
      photoHistory.isEmpty ? null : photoHistory.first;
  WorkspaceVision vision = const WorkspaceVision();
  ArenaScenePreset arenaPreset = ArenaScenePreset.openGrid;
  FlightSummary? lastFlightSummary;

  final List<FlightPoint3D> flightTrail = [];
  final List<WorkspaceLog> _logs = [];
  final ValueNotifier<int> telemetryTick = ValueNotifier<int>(0);
  final ValueNotifier<bool> modalOverlayOpen = ValueNotifier<bool>(false);
  int _modalOverlayDepth = 0;

  // Live flight statistics tracker
  DateTime? _flightStart;
  double _flightDistanceM = 0;
  double _flightMaxAltM = 0;
  double? _lastTrackX;
  double? _lastTrackY;
  double? _lastTrackZ;
  final Set<int> _passedRings = {};
  int _collisions = 0;
  bool _inCollision = false;

  static final _rawLog = RegExp(r'(?:[0-9a-fA-F]{2}\s*){4,}|原始数据|raw.*data');

  void pushModalOverlay() {
    _modalOverlayDepth++;
    if (!modalOverlayOpen.value) {
      modalOverlayOpen.value = true;
      if (ready) invoke('dismissPopups');
    }
  }

  void popModalOverlay() {
    if (_modalOverlayDepth > 0) _modalOverlayDepth--;
    if (_modalOverlayDepth == 0 && modalOverlayOpen.value) {
      modalOverlayOpen.value = false;
    }
  }

  bool get zh => language == 'zh-CN';
  String text(String chinese, String english) => zh ? chinese : english;
  Iterable<WorkspaceLog> get logs =>
      filterLogs ? _logs.where((log) => !_rawLog.hasMatch(log.message)) : _logs;
  WorkspaceLog? get latestLog => logs.isEmpty ? null : logs.last;

  bool get canUseGroundCamera =>
      connected != null &&
      !busy &&
      !armed &&
      !executing &&
      !simulating &&
      !vision.modeSwitching &&
      vision.photoStatus != 'receiving';

  void invoke(String action, [String? value]) {
    if (action == 'clear' && connected == null) {
      flightTrail.clear();
      lastFlightSummary = null;
    }
    sender?.call(action, value);
  }

  void setLanguage(String value) {
    language = value;
    invoke('language', value);
    notifyListeners();
  }

  void setArenaPreset(ArenaScenePreset preset) {
    if (arenaPreset == preset) return;
    arenaPreset = preset;
    _passedRings.clear();
    _collisions = 0;
    _inCollision = false;
    telemetryTick.value++;
    notifyListeners();
  }

  void setFlightRunLocked(bool locked) {
    flightRunLocked = locked;
    invoke('setFlightRunLocked', locked ? 'true' : 'false');
    notifyListeners();
  }

  void toggleFlightRunLock() {
    setFlightRunLocked(!flightRunLocked);
  }

  bool get isRealRcReady =>
      connected != null && !flightRunLocked && !deviceSecurity.locked;

  void setVirtualRcOpen(bool open) {
    if (virtualRcOpen == open) return;
    virtualRcOpen = open;
    if (ready) {
      invoke('setVirtualRcMode', open ? 'true' : 'false');
    }
    notifyListeners();
  }

  void toggleVirtualRc() {
    setVirtualRcOpen(!virtualRcOpen);
  }

  void sendRcStick({
    required int fwd,
    required int left,
    required int up,
    required int yaw,
    required int maxXY,
    required int maxZ,
    required int maxYaw,
    required bool active,
    double dtSec = 0.055,
  }) {
    if (!ready) return;
    invoke(
      'rcStick',
      jsonEncode({
        'fwd': fwd,
        'left': left,
        'up': up,
        'yaw': yaw,
        'maxXY': maxXY,
        'maxZ': maxZ,
        'maxYaw': maxYaw,
        'active': active,
        'dtSec': dtSec,
      }),
    );
  }

  void triggerRcAction(String action) {
    if (!ready) return;
    invoke('rcAction', action);
  }

  void togglePause() {
    if (!executing && !simulating) return;
    invoke(paused ? 'resume' : 'pause');
  }

  void stepDebug() {
    if (!executing && !simulating) return;
    invoke('step');
  }

  String? get connectedDisplayName {
    final alias = deviceSecurity.alias;
    if (alias != null && alias.isNotEmpty) return alias;
    return connected;
  }

  void reconnectLastDevice() {
    invoke('reconnectLast');
  }

  void forgetLastDevice() {
    invoke('forgetLastDevice');
  }

  void unlockDevice(String pin) {
    invoke('deviceUnlock', pin);
  }

  void setDevicePin(String pin) {
    invoke('deviceSetPin', pin);
  }

  void renameDevice({
    String? localAlias,
    String? bleSuffix,
    bool updateBroadcast = false,
  }) {
    invoke(
      'deviceRename',
      jsonEncode({
        'localAlias': ?localAlias,
        'bleSuffix': ?bleSuffix,
        'updateBroadcast': updateBroadcast,
      }),
    );
  }

  void promptDeviceUnlock() {
    invoke('deviceAuthPrompt');
  }

  void clearLogs() {
    _logs.clear();
    notifyListeners();
  }

  void clearTrail() {
    flightTrail.clear();
    lastFlightSummary = null;
    _passedRings.clear();
    _collisions = 0;
    _inCollision = false;
    telemetryTick.value++;
    notifyListeners();
  }

  void resetSimulation() {
    flightTrail.clear();
    lastFlightSummary = null;
    _passedRings.clear();
    _collisions = 0;
    _inCollision = false;
    invoke('resetSim');
    telemetryTick.value++;
    notifyListeners();
  }

  void setSimTimeScale(double scale) {
    simTimeScale = scale;
    invoke('simTimeScale', scale.toString());
    notifyListeners();
  }

  void toggleLogFilter() {
    filterLogs = !filterLogs;
    notifyListeners();
  }

  void setBluetoothPermissionDenied(bool denied) {
    if (bluetoothPermissionDenied == denied) return;
    bluetoothPermissionDenied = denied;
    notifyListeners();
  }

  void markFailure(String message) {
    failure = message;
    notifyListeners();
  }

  void clearFailure() {
    if (failure == null) return;
    failure = null;
    notifyListeners();
  }

  void _resetFlightStats() {
    _flightStart = DateTime.now();
    _flightDistanceM = 0;
    _flightMaxAltM = 0;
    _lastTrackX = null;
    _lastTrackY = null;
    _lastTrackZ = null;
    _passedRings.clear();
    _collisions = 0;
    _inCollision = false;
    lastFlightSummary = null;
  }

  void _updateMissionSensors(double x, double y, double z) {
    if (arenaPreset == ArenaScenePreset.obstacleCourse) {
      // Ring 0 at (0, 1.0, 1.0) radius 0.45m; Ring 1 at (1.0, 1.0, 1.0) radius 0.45m
      const rings = [
        (0.0, 1.0, 1.0),
        (1.0, 1.0, 1.0),
      ];
      for (var i = 0; i < rings.length; i++) {
        if (_passedRings.contains(i)) continue;
        final (rx, ry, rz) = rings[i];
        final d = math.sqrt(
          math.pow(x - rx, 2) + math.pow(y - ry, 2) + math.pow(z - rz, 2),
        );
        if (d <= 0.46) {
          _passedRings.add(i);
          _logs.add(
            WorkspaceLog(
              text('成功穿越 ${i + 1} 号障碍环', 'Passed ring #${i + 1}'),
              'success',
            ),
          );
        }
      }
      // Central obstacle pillar at (0.5, 0.5), radius 0.22m, height 2.2m
      final pillarDist = math.sqrt(math.pow(x - 0.5, 2) + math.pow(y - 0.5, 2));
      final hit = z > 0.08 && z < 2.25 && pillarDist < 0.26;
      if (hit && !_inCollision) {
        _inCollision = true;
        _collisions++;
        final msg = text('注意：模拟机身碰触障碍柱 (0.5, 0.5)', 'Collision with obstacle pillar (0.5, 0.5)');
        _logs.add(WorkspaceLog(msg, 'warning'));
        onAlert?.call(msg, 'warning');
      } else if (!hit) {
        _inCollision = false;
      }
    }
  }

  void _finalizeFlightStats(double x, double y) {
    if (_flightStart == null) return;
    final dur =
        DateTime.now().difference(_flightStart!).inMilliseconds / 1000.0;
    if (_flightDistanceM < 0.04 && _flightMaxAltM < 0.04) {
      _flightStart = null;
      return;
    }
    final homeErr = math.sqrt(x * x + y * y);
    double? targetErr;
    if (arenaPreset == ArenaScenePreset.targetPad) {
      // Nearest pad between Home (0,0) and Target (1.5, 1.5)
      final dTarget = math.sqrt(math.pow(x - 1.5, 2) + math.pow(y - 1.5, 2));
      targetErr = math.min(homeErr, dTarget);
    } else if (arenaPreset == ArenaScenePreset.qrMatrix) {
      const pads = [(0.0, 0.0), (0.0, 1.5), (1.5, 1.5), (1.5, 0.0)];
      targetErr = pads
          .map((p) => math.sqrt(math.pow(x - p.$1, 2) + math.pow(y - p.$2, 2)))
          .reduce(math.min);
    }
    lastFlightSummary = FlightSummary(
      durationSec: dur,
      totalDistanceM: _flightDistanceM,
      maxAltitudeM: _flightMaxAltM,
      homeErrorM: homeErr,
      preset: arenaPreset,
      ringsPassed: _passedRings.length,
      totalRings: arenaPreset == ArenaScenePreset.obstacleCourse ? 2 : 0,
      collisions: _collisions,
      targetErrorM: targetErr,
    );
    _flightStart = null;
  }

  void _recordTrailPoint(bool wasActive, bool isActive) {
    final x = (readings['viewX'] ?? readings['opticalFlowX'] ?? 0).toDouble();
    final y = (readings['viewY'] ?? readings['opticalFlowY'] ?? 0).toDouble();
    final z =
        (readings['viewAlt'] ??
                readings['laserHeight'] ??
                readings['pressureAltitude'] ??
                0)
            .toDouble();

    if (!wasActive && isActive) {
      // 仅当飞机从原点地面开始新任务时清空旧轨迹；空中连续按键操作保留完整飞行轨迹
      if (z <= 0.05 && x.abs() < 0.05 && y.abs() < 0.05) {
        flightTrail.clear();
        _resetFlightStats();
      }
    }
    if (wasActive && !isActive) {
      _finalizeFlightStats(x, y);
      return;
    }
    if (!isActive) return;

    if (z > _flightMaxAltM) _flightMaxAltM = z;
    if (_lastTrackX != null && _lastTrackY != null && _lastTrackZ != null) {
      final step = math.sqrt(
        math.pow(x - _lastTrackX!, 2) +
            math.pow(y - _lastTrackY!, 2) +
            math.pow(z - _lastTrackZ!, 2),
      );
      if (step > 0.002 && step < 5.0) {
        _flightDistanceM += step;
      }
    }
    _lastTrackX = x;
    _lastTrackY = y;
    _lastTrackZ = z;
    if (simulating) {
      _updateMissionSensors(x, y, z);
    }

    if (flightTrail.isEmpty) {
      flightTrail.add(FlightPoint3D(x, y, z));
      return;
    }
    final last = flightTrail.last;
    final dist = math.sqrt(
      math.pow(x - last.x, 2) +
          math.pow(y - last.y, 2) +
          math.pow(z - last.z, 2),
    );
    if (dist >= 0.025) {
      flightTrail.add(FlightPoint3D(x, y, z));
      if (flightTrail.length > 640) {
        final split = 320;
        final kept = <FlightPoint3D>[flightTrail.first];
        for (var i = 2; i < split; i += 2) {
          kept.add(flightTrail[i]);
        }
        kept.addAll(flightTrail.sublist(split));
        flightTrail
          ..clear()
          ..addAll(kept);
      }
    }
  }

  void receive(String json) {
    final event = (jsonDecode(json) as Map).cast<String, dynamic>();
    switch (event['event']) {
      case 'telemetry':
        readings = (event['readings'] as Map).cast<String, num>();
        simCommand = (event['simCommand'] as String?) ?? simCommand;
        if (event.containsKey('waitingKey')) {
          waitingKey = event['waitingKey'] as String?;
        }
        if (event['variables'] is List) {
          variables = (event['variables'] as List)
              .map(WorkspaceVariable.from)
              .toList();
        }
        if (sensors.isNotEmpty) {
          sensors = [
            for (final s in sensors)
              WorkspaceSensor(s.key, s.name, readings[s.key] ?? s.value),
          ];
        }
        final rcOrRun = executing || simulating || virtualRcOpen;
        _recordTrailPoint(rcOrRun, rcOrRun);
        telemetryTick.value++;
        return;
      case 'state':
        final wasActive = executing || simulating || virtualRcOpen;
        ready = true;
        compatible = event['compatible'] == true;
        busy = event['busy'] == true;
        connected = event['connected'] as String?;
        if (event['vision'] is Map) {
          vision = WorkspaceVision.from(event['vision'] as Map);
        }
        armed = connected != null && event['armed'] == true;
        if (event.containsKey('flightRunLocked')) {
          flightRunLocked = event['flightRunLocked'] != false;
        }
        executing = event['executing'] == true;
        simulating = event['simulating'] == true;
        paused = event['paused'] == true;
        simCommand = (event['simCommand'] as String?) ?? '';
        simTimeScale =
            (event['simTimeScale'] as num?)?.toDouble() ?? simTimeScale;
        canUndo = event['canUndo'] == true;
        canRedo = event['canRedo'] == true;
        blockCount = (event['blockCount'] as num?)?.toInt() ?? 0;
        lastDeviceName = event['lastDeviceName'] as String? ?? lastDeviceName;
        if (event.containsKey('lastDeviceName')) {
          lastDeviceName = event['lastDeviceName'] as String?;
        }
        if (event.containsKey('lastDeviceAlias')) {
          lastDeviceAlias = event['lastDeviceAlias'] as String?;
        }
        if (event['deviceSecurity'] is Map) {
          deviceSecurity = DeviceSecurityState.from(
            (event['deviceSecurity'] as Map).cast<String, dynamic>(),
          );
        } else if (connected == null) {
          deviceSecurity = const DeviceSecurityState();
        }
        activeProjectId = event['activeProjectId'] as String? ?? activeProjectId;
        activeProjectName =
            (event['activeProjectName'] as String?) ?? activeProjectName;
        if (event['projects'] is List) {
          projects = (event['projects'] as List)
              .map(WorkspaceProject.from)
              .toList();
        }
        if (event['activeKeys'] is List) {
          activeKeys = (event['activeKeys'] as List)
              .map((e) => e.toString())
              .toList();
        }
        if (event.containsKey('waitingKey')) {
          waitingKey = event['waitingKey'] as String?;
        }
        if (event['variables'] is List) {
          variables = (event['variables'] as List)
              .map(WorkspaceVariable.from)
              .toList();
        }
        readings = (event['readings'] as Map).cast<String, num>();
        sensors = (event['sensors'] as List).map(WorkspaceSensor.from).toList();
        devices = (event['devices'] as List).map(WorkspaceDevice.from).toList();
        _recordTrailPoint(wasActive, executing || simulating || virtualRcOpen);
        telemetryTick.value++;
      case 'status':
        final msg = event['message'] as String;
        final type = event['type'] as String;
        _logs.add(WorkspaceLog(msg, type));
        if (_logs.length > 500) _logs.removeRange(0, _logs.length - 300);
        if (type == 'warning' || type == 'error') {
          onAlert?.call(msg, type);
        }
      case 'codePreview':
        onCodePreview?.call((event['code'] as String?) ?? '');
        return;
      case 'preflightResult':
        final issues = ((event['issues'] as List?) ?? const [])
            .map(PreflightIssue.from)
            .toList();
        final voltage = (event['voltage'] as num?)?.toDouble() ?? 0.0;
        onPreflightResult?.call(issues, voltage);
        return;
      case 'photo':
        final dataUrl = (event['dataUrl'] as String?) ?? '';
        final comma = dataUrl.indexOf(',');
        if (comma > 0) {
          try {
            final bytes = base64Decode(dataUrl.substring(comma + 1));
            final photo = DronePhoto(
              bytes: bytes,
              filename: (event['filename'] as String?) ?? 'drone_photo.jpg',
              byteLength: (event['bytes'] as num?)?.toInt() ?? bytes.length,
              receivedAt: DateTime.now(),
              fragments: (event['fragments'] as num?)?.toInt(),
              durationMs: (event['durationMs'] as num?)?.toInt(),
            );
            photoHistory.insert(0, photo);
            if (photoHistory.length > 20) {
              photoHistory.removeRange(20, photoHistory.length);
            }
            notifyListeners();
            onPhotoReceived?.call(photo);
          } catch (_) {}
        }
        return;
      case 'authRequired':
        onAuthRequired?.call(
          DeviceAuthPrompt(
            deviceId: (event['deviceId'] ?? '').toString(),
            deviceName: (event['deviceName'] ?? '').toString(),
            alias: event['alias'] as String?,
            reason: (event['reason'] ?? 'required').toString(),
          ),
        );
        return;
      case 'securityResult':
        onSecurityResult?.call(
          DeviceSecurityResult(
            action: (event['action'] ?? '').toString(),
            ok: event['ok'] == true,
            wrongPin: event['wrongPin'] == true,
            willDisconnect: event['willDisconnect'] == true,
            pinSet: event['pinSet'] == true,
            newName: event['newName'] as String?,
            message: (event['message'] ?? '').toString(),
          ),
        );
        return;
      case 'error':
        markFailure((event['message'] as String?) ?? 'Blockly mount error');
        return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    telemetryTick.dispose();
    modalOverlayOpen.dispose();
    super.dispose();
  }
}

class WorkspaceVision {
  const WorkspaceVision({
    this.telemetry = 'waiting',
    this.tagId,
    this.frontValue,
    this.downMode,
    this.frontMode,
    this.modeSwitching = false,
    this.modeError,
    this.groundReported = false,
    this.demoTagId = -1,
    this.lineLab,
    this.simLineLab,
    this.simCameraMode = 'tag',
    this.photoStatus = 'idle',
    this.photoStage = 'idle',
    this.photoFragments = 0,
    this.photoBytes = 0,
    this.photoRetries = 0,
    this.photoDurationMs,
    this.photoError,
  });

  factory WorkspaceVision.from(Map<dynamic, dynamic> data) => WorkspaceVision(
    telemetry: data['telemetry'] as String? ?? 'waiting',
    tagId: (data['tagId'] as num?)?.toInt(),
    frontValue: (data['frontValue'] as num?)?.toInt(),
    downMode: data['downMode'] as String?,
    frontMode: data['frontMode'] as String?,
    modeSwitching: data['modeSwitching'] == true,
    modeError: data['modeError'] as String?,
    groundReported: data['groundReported'] == true,
    demoTagId: (data['demoTagId'] as num?)?.toInt() ?? -1,
    lineLab: (data['lineLab'] as List?)?.cast<int>(),
    simLineLab: (data['simLineLab'] as List?)?.cast<int>(),
    simCameraMode: data['simCameraMode'] as String? ?? 'tag',
    photoStatus: data['photoStatus'] as String? ?? 'idle',
    photoStage: data['photoStage'] as String? ?? 'idle',
    photoFragments: (data['photoFragments'] as num?)?.toInt() ?? 0,
    photoBytes: (data['photoBytes'] as num?)?.toInt() ?? 0,
    photoRetries: (data['photoRetries'] as num?)?.toInt() ?? 0,
    photoDurationMs: (data['photoDurationMs'] as num?)?.toInt(),
    photoError: data['photoError'] as String?,
  );

  final String telemetry;
  final int? tagId;
  final int? frontValue;
  final String? downMode;
  final String? frontMode;
  final bool modeSwitching;
  final String? modeError;
  final bool groundReported;
  final int demoTagId;
  final List<int>? lineLab;
  final List<int>? simLineLab;
  final String simCameraMode;
  final String photoStatus;
  final String photoStage;
  final int photoFragments;
  final int photoBytes;
  final int photoRetries;
  final int? photoDurationMs;
  final String? photoError;
}

class WorkspaceSensor {
  WorkspaceSensor(this.key, this.name, this.value);

  factory WorkspaceSensor.from(dynamic record) => WorkspaceSensor(
    record['key'] as String,
    record['name'] as String,
    record['value'] as num,
  );

  final String key;
  final String name;
  final num value;

  String get unit => switch (key) {
    'voltage' => 'V',
    'pressureAltitude' || 'laserHeight' || 'obstacleLaser' => 'm',
    'accelX' || 'accelY' || 'accelZ' => 'm/s²',
    'gyroX' || 'gyroY' || 'gyroZ' => '°/s',
    _ => '',
  };
}

class WorkspaceDevice {
  WorkspaceDevice(this.id, this.name, this.connected, {this.alias});

  factory WorkspaceDevice.from(dynamic record) => WorkspaceDevice(
    record['id'] as String,
    record['name'] as String,
    record['connected'] == true,
    alias: record['alias'] as String?,
  );

  final String id;
  final String name;
  final bool connected;
  final String? alias;

  String get displayName =>
      (alias != null && alias!.isNotEmpty) ? alias! : name;
}

class DeviceSecurityState {
  const DeviceSecurityState({
    this.supported = false,
    this.checking = false,
    this.pinSet = false,
    this.authed = true,
    this.locked = false,
    this.customNameSet = false,
    this.rawName,
    this.alias,
  });

  factory DeviceSecurityState.from(Map<String, dynamic> map) =>
      DeviceSecurityState(
        supported: map['supported'] == true,
        checking: map['checking'] == true,
        pinSet: map['pinSet'] == true,
        authed: map['authed'] != false,
        locked: map['locked'] == true,
        customNameSet: map['customNameSet'] == true,
        rawName: map['rawName'] as String?,
        alias: map['alias'] as String?,
      );

  final bool supported;
  final bool checking;
  final bool pinSet;
  final bool authed;
  final bool locked;
  final bool customNameSet;
  final String? rawName;
  final String? alias;
}

class DeviceAuthPrompt {
  const DeviceAuthPrompt({
    required this.deviceId,
    required this.deviceName,
    required this.reason,
    this.alias,
  });

  final String deviceId;
  final String deviceName;
  final String reason;
  final String? alias;

  String get displayName =>
      (alias != null && alias!.isNotEmpty) ? '$alias ($deviceName)' : deviceName;
}

class DeviceSecurityResult {
  const DeviceSecurityResult({
    required this.action,
    required this.ok,
    required this.message,
    this.wrongPin = false,
    this.willDisconnect = false,
    this.pinSet = false,
    this.newName,
  });

  final String action;
  final bool ok;
  final bool wrongPin;
  final bool willDisconnect;
  final bool pinSet;
  final String? newName;
  final String message;
}

class WorkspaceProject {
  const WorkspaceProject({
    required this.id,
    required this.name,
    required this.updatedAtMs,
    required this.blockCount,
  });

  factory WorkspaceProject.from(dynamic record) => WorkspaceProject(
    id: (record['id'] ?? '').toString(),
    name: (record['name'] ?? '').toString(),
    updatedAtMs: (record['updatedAt'] as num?)?.toInt() ?? 0,
    blockCount: (record['blockCount'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String name;
  final int updatedAtMs;
  final int blockCount;
}

class WorkspaceVariable {
  const WorkspaceVariable(this.name, this.value);

  factory WorkspaceVariable.from(dynamic record) => WorkspaceVariable(
    (record['name'] ?? '').toString(),
    (record['value'] ?? '').toString(),
  );

  final String name;
  final String value;
}

class PreflightIssue {
  const PreflightIssue(this.severity, this.message);

  factory PreflightIssue.from(dynamic record) => PreflightIssue(
    (record['severity'] ?? 'warning').toString(),
    (record['message'] ?? '').toString(),
  );

  final String severity; // 'error' | 'warning'
  final String message;
}

class DronePhoto {
  const DronePhoto({
    required this.bytes,
    required this.filename,
    required this.byteLength,
    required this.receivedAt,
    this.fragments,
    this.durationMs,
  });

  final Uint8List bytes;
  final String filename;
  final int byteLength;
  final DateTime receivedAt;
  final int? fragments;
  final int? durationMs;
}

class FlightSummary {
  const FlightSummary({
    required this.durationSec,
    required this.totalDistanceM,
    required this.maxAltitudeM,
    required this.homeErrorM,
    required this.preset,
    required this.ringsPassed,
    required this.totalRings,
    required this.collisions,
    this.targetErrorM,
  });

  final double durationSec;
  final double totalDistanceM;
  final double maxAltitudeM;
  final double homeErrorM;
  final ArenaScenePreset preset;
  final int ringsPassed;
  final int totalRings;
  final int collisions;
  final double? targetErrorM;

  String formatBrief({required bool zh}) {
    final base = zh
        ? '耗时 ${durationSec.toStringAsFixed(1)}s · 航程 ${totalDistanceM.toStringAsFixed(2)}m · 最高 ${maxAltitudeM.toStringAsFixed(2)}m · 偏离原点 ${homeErrorM.toStringAsFixed(2)}m'
        : '${durationSec.toStringAsFixed(1)}s · Dist ${totalDistanceM.toStringAsFixed(2)}m · MaxH ${maxAltitudeM.toStringAsFixed(2)}m · Home ${homeErrorM.toStringAsFixed(2)}m';
    if (preset == ArenaScenePreset.obstacleCourse) {
      final extra = zh
          ? ' · 穿环 $ringsPassed/$totalRings${collisions > 0 ? ' · 碰撞 $collisions 次' : ''}'
          : ' · Rings $ringsPassed/$totalRings${collisions > 0 ? ' · Hits $collisions' : ''}';
      return '$base$extra';
    }
    if (targetErrorM != null) {
      final ok = targetErrorM! <= 0.35;
      final extra = zh
          ? ' · 落点误差 ${targetErrorM!.toStringAsFixed(2)}m (${ok ? '精准' : '偏差'})'
          : ' · Pad err ${targetErrorM!.toStringAsFixed(2)}m (${ok ? 'Accurate' : 'Off'})';
      return '$base$extra';
    }
    return base;
  }
}

class WorkspaceLog {
  WorkspaceLog(this.message, this.type);

  final String message;
  final String type;
}
