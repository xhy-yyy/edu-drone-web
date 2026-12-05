import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';

/// Camera mode for the 3D Flight Arena.
enum ArenaCameraMode {
  orbit, // Interactive 3D orbital camera tracking the drone (drag to rotate)
  chase, // Follows behind & above the drone's heading
  topDown, // High-angle tactical overview
}

/// Preset 3D classroom mission arenas.
enum ArenaScenePreset {
  openGrid, // Standard open grid
  targetPad, // Precision landing bullseye at (1.5m, 1.5m)
  obstacleCourse, // 2 flight rings + central pillar
  qrMatrix, // 4 ground QR positioning pads
}

/// 3D point recorded along the drone's live flight trajectory.
class FlightPoint3D {
  const FlightPoint3D(this.x, this.y, this.z);
  final double x; // Right (+X) in meters
  final double y; // Forward (+Y) in meters
  final double z; // Altitude (+Z) in meters
}

/// Mutable scene state shared between [Drone3DArena] and [_Drone3DArenaPainter]
/// so 60fps rotor rotation, hover bobbing, camera tracking, and pan-orbiting
/// repaint directly on the GPU canvas with ZERO Flutter widget rebuilds.
class _ArenaSceneState extends ChangeNotifier {
  double droneX = 0;
  double droneY = 0;
  double droneZ = 0;
  double headingDeg = 0;
  double pitchDeg = 0;
  double rollDeg = 0;
  double camAzimuth = -0.62;
  double camElevation = 0.44;
  double camDistance = 4.2;
  double smoothCamYaw = -0.62;
  double smoothTargetX = 0;
  double smoothTargetY = 0;
  double smoothTargetZ = 0.30;
  double rotorPhase = 0;
  double hoverTime = 0;
  bool airborne = false;
  bool armed = false;
  bool activeLink = false;
  Color ledColor = const Color(0xFF0EA5E9);
  List<FlightPoint3D> trail = const [];
  ArenaCameraMode mode = ArenaCameraMode.orbit;
  ArenaScenePreset preset = ArenaScenePreset.openGrid;

  void notifyRepaint() => notifyListeners();
}

/// Interactive 60fps Infinite-World 3D Flight Arena (1:1 飞控比例三维试飞环境).
/// Optimized for silky 60fps on Android & Windows:
/// - Zero per-frame widget rebuilds (`CustomPainter(repaint: _scene)`)
/// - Isolated GPU compositing via `RepaintBoundary`
/// - Batched 3D floor tile & grid paths (60x fewer GPU draw calls)
/// - Cached `TextPainter`s (zero per-frame HarfBuzz text layout)
class Drone3DArena extends StatefulWidget {
  const Drone3DArena({
    super.key,
    required this.x,
    required this.y,
    required this.altitude,
    required this.headingDeg,
    required this.pitchDeg,
    required this.rollDeg,
    this.speedMs = 0,
    required this.connected,
    this.armed = false,
    required this.executing,
    required this.simulating,
    required this.ledColor,
    required this.trail,
    this.timeScale = 1,
    this.onTimeScaleChanged,
    this.cameraMode = ArenaCameraMode.orbit,
    this.scenePreset = ArenaScenePreset.openGrid,
    this.onScenePresetChanged,
    this.compact = false,
    this.showControls = true,
    this.zh = true,
    this.onExpand,
    this.onClearTrail,
    this.onResetSim,
    this.statusLabel,
    this.activeCommand,
  });

  final double x;
  final double y;
  final double altitude;
  final double headingDeg;
  final double pitchDeg;
  final double rollDeg;
  final double speedMs;
  final bool connected;
  final bool armed;
  final bool executing;
  final bool simulating;
  final Color ledColor;
  final List<FlightPoint3D> trail;
  final double timeScale;
  final ValueChanged<double>? onTimeScaleChanged;
  final ArenaCameraMode cameraMode;
  final ArenaScenePreset scenePreset;
  final ValueChanged<ArenaScenePreset>? onScenePresetChanged;
  final bool compact;
  final bool showControls;
  final bool zh;
  final VoidCallback? onExpand;
  final VoidCallback? onClearTrail;
  final VoidCallback? onResetSim;
  final String? statusLabel;
  final String? activeCommand;

  @override
  State<Drone3DArena> createState() => _Drone3DArenaState();
}

class _Drone3DArenaState extends State<Drone3DArena>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ticker;
  final _scene = _ArenaSceneState();
  Duration _lastTick = Duration.zero;
  double _scaleStartDistance = 4.2;
  Offset _lastFocalPoint = Offset.zero;

  bool get _shouldAnimate =>
      widget.altitude > 0.04 ||
      widget.armed ||
      widget.executing ||
      widget.simulating;

  // Oblique rear-3/4 chase azimuth (-24 deg off tail) looking forward over nose.
  static const double _chaseRearOffsetRad = -0.42;
  static const double _chaseElevationRad = 0.42;

  double get _desiredChaseAzimuth =>
      -(_scene.headingDeg * math.pi / 180.0) + _chaseRearOffsetRad;

  void _syncPropsToScene({bool snapTarget = false}) {
    _scene.droneX = widget.x;
    _scene.droneY = widget.y;
    _scene.droneZ = widget.altitude;
    _scene.headingDeg = widget.headingDeg;
    _scene.pitchDeg = widget.pitchDeg;
    _scene.rollDeg = widget.rollDeg;
    _scene.airborne = widget.altitude > 0.04;
    _scene.armed = widget.armed;
    _scene.activeLink = widget.connected || widget.simulating;
    _scene.ledColor = widget.ledColor;
    _scene.trail = widget.trail;
    _scene.preset = widget.scenePreset;
    if (snapTarget || !_shouldAnimate) {
      _scene.smoothTargetX = widget.x;
      _scene.smoothTargetY = widget.y;
      _scene.smoothTargetZ = math.max(0.30, widget.altitude * 0.78);
      _scene.smoothCamYaw = _desiredChaseAzimuth;
    }
  }

  @override
  void initState() {
    super.initState();
    _scene.mode = widget.cameraMode;
    _syncPropsToScene(snapTarget: true);
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(days: 1),
    )..addListener(_onFrame);
    if (_shouldAnimate) {
      _ticker.forward();
    }
  }

  @override
  void didUpdateWidget(covariant Drone3DArena oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cameraMode != widget.cameraMode) {
      _scene.mode = widget.cameraMode;
    }
    _syncPropsToScene();
    if (_shouldAnimate && !_ticker.isAnimating) {
      _lastTick = _ticker.lastElapsedDuration ?? Duration.zero;
      _ticker.forward();
    } else if (!_shouldAnimate && _ticker.isAnimating) {
      _ticker.stop();
      _syncPropsToScene(snapTarget: true);
    }
    _scene.notifyRepaint();
  }

  void _onFrame() {
    final now = _ticker.lastElapsedDuration ?? Duration.zero;
    final dt = ((now - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastTick = now;

    final spinRate = _scene.airborne
        ? 34.0
        : (_scene.armed || widget.simulating)
        ? 14.0
        : 0.0;
    _scene.rotorPhase = (_scene.rotorPhase + spinRate * dt) % (math.pi * 200);
    _scene.hoverTime += dt;

    final targetZ = math.max(0.30, _scene.droneZ * 0.80);
    final alpha = 1.0 - math.exp(-8.5 * dt);
    _scene.smoothTargetX += (_scene.droneX - _scene.smoothTargetX) * alpha;
    _scene.smoothTargetY += (_scene.droneY - _scene.smoothTargetY) * alpha;
    _scene.smoothTargetZ += (targetZ - _scene.smoothTargetZ) * alpha;

    if (_scene.mode == ArenaCameraMode.chase) {
      final desiredAz = _desiredChaseAzimuth;
      var diff = desiredAz - _scene.smoothCamYaw;
      while (diff > math.pi) {
        diff -= math.pi * 2;
      }
      while (diff < -math.pi) {
        diff += math.pi * 2;
      }
      _scene.smoothCamYaw += diff * (1.0 - math.exp(-5.5 * dt));
    }
    // Repaint ONLY the CustomPaint GPU layer — ZERO Flutter widget rebuilds!
    _scene.notifyRepaint();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scene.dispose();
    super.dispose();
  }

  void _cycleCameraMode() {
    setState(() {
      _scene.mode = switch (_scene.mode) {
        ArenaCameraMode.orbit => ArenaCameraMode.chase,
        ArenaCameraMode.chase => ArenaCameraMode.topDown,
        ArenaCameraMode.topDown => ArenaCameraMode.orbit,
      };
      if (_scene.mode == ArenaCameraMode.chase) {
        _scene.smoothCamYaw = _desiredChaseAzimuth;
      }
    });
    _scene.notifyRepaint();
  }

  void _cycleTimeScale() {
    final onChanged = widget.onTimeScaleChanged;
    if (onChanged == null) return;
    final next = switch (widget.timeScale.round()) {
      1 => 2.0,
      2 => 5.0,
      5 => 10.0,
      _ => 1.0,
    };
    onChanged(next);
  }

  void _cycleScenePreset() {
    final onChanged = widget.onScenePresetChanged;
    if (onChanged == null) return;
    final next = switch (widget.scenePreset) {
      ArenaScenePreset.openGrid => ArenaScenePreset.targetPad,
      ArenaScenePreset.targetPad => ArenaScenePreset.obstacleCourse,
      ArenaScenePreset.obstacleCourse => ArenaScenePreset.qrMatrix,
      ArenaScenePreset.qrMatrix => ArenaScenePreset.openGrid,
    };
    onChanged(next);
  }

  String _sceneLabel() => switch (widget.scenePreset) {
    ArenaScenePreset.openGrid => _t('标准场地', 'Open Grid'),
    ArenaScenePreset.targetPad => _t('起降标靶', 'Target Pad'),
    ArenaScenePreset.obstacleCourse => _t('障碍穿环', 'Rings'),
    ArenaScenePreset.qrMatrix => _t('二维码点', 'QR Pads'),
  };

  String _t(String zh, String en) => widget.zh ? zh : en;

  String _cameraLabel() => switch (_scene.mode) {
    ArenaCameraMode.orbit => _t('3D 自由', '3D Orbit'),
    ArenaCameraMode.chase => _t('跟随视角', 'Chase'),
    ArenaCameraMode.topDown => _t('俯视全景', 'Top-Down'),
  };

  @override
  Widget build(BuildContext context) {
    final homeDist = math.sqrt(widget.x * widget.x + widget.y * widget.y);

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerSignal: (signal) {
              if (signal is PointerScrollEvent) {
                final factor = signal.scrollDelta.dy > 0 ? 1.14 : 0.88;
                _scene.camDistance =
                    (_scene.camDistance * factor).clamp(1.8, 55.0);
                _scene.notifyRepaint();
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (details) {
                _scaleStartDistance = _scene.camDistance;
                _lastFocalPoint = details.focalPoint;
              },
              onScaleUpdate: (details) {
                final delta = details.focalPoint - _lastFocalPoint;
                _lastFocalPoint = details.focalPoint;
                if (details.pointerCount >= 2 && details.scale > 0.01) {
                  _scene.camDistance =
                      (_scaleStartDistance / details.scale).clamp(1.8, 55.0);
                } else if (delta != Offset.zero) {
                  if (_scene.mode != ArenaCameraMode.orbit) {
                    _scene.camAzimuth = _scene.mode == ArenaCameraMode.chase
                        ? _scene.smoothCamYaw
                        : 0.0;
                    _scene.camElevation = _scene.mode == ArenaCameraMode.chase
                        ? _chaseElevationRad
                        : 1.38;
                    setState(() => _scene.mode = ArenaCameraMode.orbit);
                  }
                  _scene.camAzimuth -= delta.dx * 0.01;
                  _scene.camElevation =
                      (_scene.camElevation + delta.dy * 0.008)
                          .clamp(0.14, 1.44);
                }
                _scene.notifyRepaint();
              },
              onDoubleTap: () {
                _scene.camAzimuth = -0.62;
                _scene.camElevation = 0.44;
                _scene.camDistance = 4.2;
                if (_scene.mode != ArenaCameraMode.orbit) {
                  setState(() => _scene.mode = ArenaCameraMode.orbit);
                }
                _scene.notifyRepaint();
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  isComplex: true,
                  willChange: _shouldAnimate,
                  painter: _Drone3DArenaPainter(scene: _scene),
                ),
              ),
            ),
          ),
          // Top HUD bar: single non-overlapping Row for compact & wide screens
          Positioned(
            left: 8,
            right: 8,
            top: 7,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.90),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: const Color(0xFFCFE8F8)),
                    ),
                    child: Text(
                      widget.activeCommand != null &&
                              widget.activeCommand!.isNotEmpty
                          ? '${widget.activeCommand!} · ${widget.speedMs.toStringAsFixed(2)}m/s'
                          : widget.compact
                          ? '${_t('高度', 'Alt')} ${widget.altitude.toStringAsFixed(2)}m'
                          : '${_t('高度', 'Alt')} ${widget.altitude.toStringAsFixed(2)}m · ${_t('距原点', 'Home')} ${homeDist.toStringAsFixed(2)}m',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: widget.compact ? 9.5 : 10,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF0369A1),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.statusLabel != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: widget.simulating || widget.executing
                              ? const Color(0xFFE0F2FE).withValues(alpha: 0.94)
                              : widget.connected
                              ? const Color(0xFFECFDF5).withValues(alpha: 0.94)
                              : Colors.white.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: widget.simulating || widget.executing
                                ? const Color(0xFF7DD3FC)
                                : widget.connected
                                ? const Color(0xFFA7F3D0)
                                : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 5.5,
                              height: 5.5,
                              margin: const EdgeInsets.only(right: 4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.simulating || widget.executing
                                    ? const Color(0xFF0284C7)
                                    : widget.connected
                                    ? const Color(0xFF059669)
                                    : const Color(0xFF94A3B8),
                              ),
                            ),
                            Text(
                              widget.statusLabel!,
                              style: TextStyle(
                                fontSize: widget.compact ? 9.5 : 10,
                                fontWeight: FontWeight.w800,
                                color: widget.simulating || widget.executing
                                    ? const Color(0xFF0284C7)
                                    : widget.connected
                                    ? const Color(0xFF059669)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (widget.onExpand != null) ...[
                      const SizedBox(width: 5),
                      _MiniOverlayBtn(
                        icon: Icons.open_in_full_rounded,
                        tooltip: _t('大屏 3D 试飞场', 'Fullscreen 3D Arena'),
                        onTap: widget.onExpand!,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          // Bottom-left camera mode, 1:1 speed multiplier, zoom, reset & clear-trail controls
          if (widget.showControls)
            Positioned(
              left: 8,
              right: (widget.compact || widget.onExpand != null) ? 8 : 142,
              bottom: 7,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MiniOverlayPill(
                      icon: Icons.videocam_rounded,
                      label: _cameraLabel(),
                      onTap: _cycleCameraMode,
                    ),
                    if (widget.onScenePresetChanged != null) ...[
                      const SizedBox(width: 5),
                      _MiniOverlayPill(
                        icon: Icons.layers_rounded,
                        label: _sceneLabel(),
                        highlight: widget.scenePreset != ArenaScenePreset.openGrid,
                        onTap: _cycleScenePreset,
                      ),
                    ],
                    if (!widget.executing &&
                        widget.onTimeScaleChanged != null) ...[
                      const SizedBox(width: 5),
                      _MiniOverlayPill(
                        icon: Icons.speed_rounded,
                        label: widget.timeScale <= 1.05
                            ? _t('1:1 真实', '1:1 Real')
                            : '${widget.timeScale.round()}× ${_t('倍速', 'Speed')}',
                        highlight: widget.timeScale > 1.05,
                        onTap: _cycleTimeScale,
                      ),
                    ],
                    if (!widget.compact) ...[
                      const SizedBox(width: 5),
                      _MiniOverlayBtn(
                        icon: Icons.add_rounded,
                        tooltip: _t('拉近视角', 'Zoom in'),
                        onTap: () {
                          _scene.camDistance =
                              (_scene.camDistance * 0.78).clamp(1.8, 55.0);
                          _scene.notifyRepaint();
                        },
                      ),
                      const SizedBox(width: 4),
                      _MiniOverlayBtn(
                        icon: Icons.remove_rounded,
                        tooltip: _t('拉远视角', 'Zoom out'),
                        onTap: () {
                          _scene.camDistance =
                              (_scene.camDistance * 1.30).clamp(1.8, 55.0);
                          _scene.notifyRepaint();
                        },
                      ),
                    ],
                    if (!widget.executing &&
                        widget.onResetSim != null &&
                        (homeDist > 0.02 ||
                            widget.altitude > 0.02 ||
                            widget.trail.length > 1)) ...[
                      const SizedBox(width: 5),
                      _MiniOverlayPill(
                        icon: Icons.home_rounded,
                        label: _t('归位', 'Reset'),
                        onTap: () {
                          widget.onResetSim!();
                          _scene.smoothTargetX = 0;
                          _scene.smoothTargetY = 0;
                          _scene.smoothTargetZ = 0.30;
                          _scene.notifyRepaint();
                        },
                      ),
                    ],
                    if (widget.trail.length > 1 &&
                        widget.onClearTrail != null) ...[
                      const SizedBox(width: 5),
                      _MiniOverlayBtn(
                        icon: Icons.cleaning_services_rounded,
                        tooltip: _t('清除航迹', 'Clear trail'),
                        onTap: widget.onClearTrail!,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (widget.showControls && !widget.compact && widget.onExpand == null)
            Positioned(
              right: 8,
              bottom: 8,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    homeDist > 0.05
                        ? '${_t('距原点', 'Home')} ${homeDist.toStringAsFixed(2)}m · ${_t('拖动旋转', 'Drag')}'
                        : _t('拖动旋转 3D 视角', 'Drag to orbit 3D'),
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MiniOverlayBtn extends StatelessWidget {
  const _MiniOverlayBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(5.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFCFE8F8)),
            ),
            child: Icon(icon, size: 15, color: const Color(0xFF0369A1)),
          ),
        ),
      ),
    );
  }
}

class _MiniOverlayPill extends StatelessWidget {
  const _MiniOverlayPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlight
          ? const Color(0xFFFEF3C7).withValues(alpha: 0.94)
          : Colors.white.withValues(alpha: 0.88),
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: highlight
                  ? const Color(0xFFFCD34D)
                  : const Color(0xFFCFE8F8),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 12.5,
                color: highlight
                    ? const Color(0xFFD97706)
                    : const Color(0xFF0284C7),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: highlight
                      ? const Color(0xFF92400E)
                      : const Color(0xFF0F2942),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Vec3 {
  const _Vec3(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);

  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;
  _Vec3 cross(_Vec3 o) => _Vec3(
    y * o.z - z * o.y,
    z * o.x - x * o.z,
    x * o.y - y * o.x,
  );
  _Vec3 normalized() {
    final len = math.sqrt(x * x + y * y + z * z);
    if (len < 1e-6) return const _Vec3(0, 0, 1);
    return _Vec3(x / len, y / len, z / len);
  }
}

class _Projected {
  const _Projected(this.screen, this.depth, this.scale);
  final Offset screen;
  final double depth;
  final double scale;
}

class _Drone3DArenaPainter extends CustomPainter {
  _Drone3DArenaPainter({required this.scene}) : super(repaint: scene);

  final _ArenaSceneState scene;

  // Shared TextPainter cache to eliminate 1,500+ HarfBuzz layouts/sec on Android CPU
  static final Map<String, TextPainter> _labelCache = {};

  // Reusable Paint instances
  static final Paint _tileLightPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.62);
  static final Paint _tileAltPaint = Paint()
    ..color = const Color(0xFFD6EEFC).withValues(alpha: 0.44);
  static final Paint _minorGridPaint = Paint()
    ..color = const Color(0xFF0EA5E9).withValues(alpha: 0.17)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.9;
  static final Paint _axisXPaint = Paint()
    ..color = const Color(0xFF0284C7).withValues(alpha: 0.46)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.45;
  static final Paint _axisYPaint = Paint()
    ..color = const Color(0xFF0D9488).withValues(alpha: 0.46)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.45;

  late _Vec3 _camPos;
  late _Vec3 _camForward;
  late _Vec3 _camRight;
  late _Vec3 _camUp;
  late double _focal;
  late Offset _center;
  late double _curDroneZ;
  late double _curCamDist;
  late double _cosR, _sinR, _cosP, _sinP, _cosY, _sinY;

  void _setupCamera(Size size) {
    final activeAz = switch (scene.mode) {
      ArenaCameraMode.orbit => scene.camAzimuth,
      ArenaCameraMode.chase => scene.smoothCamYaw,
      ArenaCameraMode.topDown => 0.0,
    };
    final activeEl = switch (scene.mode) {
      ArenaCameraMode.orbit => scene.camElevation,
      ArenaCameraMode.chase => _Drone3DArenaState._chaseElevationRad,
      ArenaCameraMode.topDown => 1.38,
    };
    _curCamDist = switch (scene.mode) {
      ArenaCameraMode.orbit => scene.camDistance,
      ArenaCameraMode.chase => (scene.camDistance * 0.85).clamp(2.2, 24.0),
      ArenaCameraMode.topDown => (scene.camDistance * 1.45).clamp(4.0, 60.0),
    };
    final hoverBob =
        scene.droneZ > 0.05 ? math.sin(scene.hoverTime * 3.8) * 0.015 : 0.0;
    _curDroneZ = math.max(0.0, scene.droneZ + hoverBob);

    final target =
        _Vec3(scene.smoothTargetX, scene.smoothTargetY, scene.smoothTargetZ);
    final cosEl = math.cos(activeEl);
    _camPos = _Vec3(
      target.x + _curCamDist * cosEl * math.sin(activeAz),
      target.y - _curCamDist * cosEl * math.cos(activeAz),
      target.z + _curCamDist * math.sin(activeEl),
    );
    _camForward = (target - _camPos).normalized();
    _camRight = _camForward.cross(const _Vec3(0, 0, 1)).normalized();
    _camUp = _camRight.cross(_camForward).normalized();
    _focal = math.min(size.width, size.height) * 1.18;
    _center = Offset(size.width * 0.5, size.height * 0.54);

    // Precompute drone rotation trig once per frame instead of per vertex!
    final r = scene.rollDeg * math.pi / 180.0;
    final p = scene.pitchDeg * math.pi / 180.0;
    final yw = -scene.headingDeg * math.pi / 180.0;
    _cosR = math.cos(r);
    _sinR = math.sin(r);
    _cosP = math.cos(p);
    _sinP = math.sin(p);
    _cosY = math.cos(yw);
    _sinY = math.sin(yw);
  }

  _Projected? _project(_Vec3 world) {
    final dx = world.x - _camPos.x;
    final dy = world.y - _camPos.y;
    final dz = world.z - _camPos.z;
    final depth =
        dx * _camForward.x + dy * _camForward.y + dz * _camForward.z;
    if (depth < 0.15) return null;
    final px = dx * _camRight.x + dy * _camRight.y + dz * _camRight.z;
    final py = dx * _camUp.x + dy * _camUp.y + dz * _camUp.z;
    final s = _focal / depth;
    return _Projected(
      Offset(_center.dx + px * s, _center.dy - py * s),
      depth,
      s,
    );
  }

  _Vec3 _droneToWorld(_Vec3 local) {
    final x1 = local.x * _cosR + local.z * _sinR;
    final y1 = local.y;
    final z1 = -local.x * _sinR + local.z * _cosR;

    final y2 = y1 * _cosP - z1 * _sinP;
    final z2 = y1 * _sinP + z1 * _cosP;

    final x3 = x1 * _cosY - y2 * _sinY;
    final y3 = x1 * _sinY + y2 * _cosY;

    return _Vec3(scene.droneX + x3, scene.droneY + y3, _curDroneZ + z2);
  }

  @override
  void paint(Canvas canvas, Size size) {
    _setupCamera(size);

    // 1. Bright Open-Sky Horizon Atmosphere
    final bgRect = Offset.zero & size;
    canvas.drawRect(
      bgRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.42, 0.68, 1.0],
          colors: [
            Color(0xFFC2E7FD),
            Color(0xFFE3F4FF),
            Color(0xFFF3FBFF),
            Color(0xFFE9FBF4),
          ],
        ).createShader(bgRect),
    );

    // 2. Batched Infinite Rolling World Ground Grid (only 5 GPU draw calls!)
    _drawInfiniteGroundBatched(canvas, size);

    // 3. Permanent Home Helipad & 3.0m Firmware Ceiling Pole at World Origin (0,0,0)
    _drawHomeOriginLandmark(canvas);

    // 3.5 Preset Mission Objects (Target Pad / Obstacle Rings & Pillar / QR Matrix)
    _drawMissionObjects(canvas);

    // 4. 3D Flight Trajectory Ribbon + Floor Shadow Path
    _drawFlightTrail(canvas);

    // 5. Dynamic Ground Shadow & Vertical Laser TOF Beam under Drone
    _drawGroundShadowAndLaser(canvas);

    // 6. Real 3D Depth-Sorted Industrial Quadcopter
    _draw3DDrone(canvas);

    // 7. Right-side Live Altitude Scale Bar (0m - 3.0m real firmware ceiling)
    _drawAltitudeGauge(canvas, size);
  }

  void _drawGroundCircle(
    Canvas canvas,
    double cx,
    double cy,
    double radius,
    double z,
    Paint paint, {
    int segments = 24,
  }) {
    final path = Path();
    var started = false;
    for (var i = 0; i <= segments; i++) {
      final a = (i / segments) * math.pi * 2;
      final p = _project(_Vec3(cx + radius * math.cos(a), cy + radius * math.sin(a), z));
      if (p == null) continue;
      if (!started) {
        path.moveTo(p.screen.dx, p.screen.dy);
        started = true;
      } else {
        path.lineTo(p.screen.dx, p.screen.dy);
      }
    }
    if (started) {
      path.close();
      canvas.drawPath(path, paint);
    }
  }

  void _drawMissionObjects(Canvas canvas) {
    switch (scene.preset) {
      case ArenaScenePreset.openGrid:
        return;
      case ArenaScenePreset.targetPad:
        // Precision concentric bullseye pad at (1.5m, 1.5m)
        _drawGroundCircle(
          canvas,
          1.5,
          1.5,
          0.56,
          0.004,
          Paint()..color = const Color(0xFFEF4444).withValues(alpha: 0.25),
        );
        _drawGroundCircle(
          canvas,
          1.5,
          1.5,
          0.56,
          0.005,
          Paint()
            ..color = const Color(0xFFEF4444)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
        _drawGroundCircle(
          canvas,
          1.5,
          1.5,
          0.36,
          0.006,
          Paint()..color = Colors.white.withValues(alpha: 0.90),
        );
        _drawGroundCircle(
          canvas,
          1.5,
          1.5,
          0.18,
          0.007,
          Paint()..color = const Color(0xFF0EA5E9).withValues(alpha: 0.85),
        );
        final lbl = _project(const _Vec3(1.5, 1.5, 0.08));
        if (lbl != null) {
          _drawCachedLabel(canvas, 'T (1.5,1.5)', lbl.screen + const Offset(0, -16),
              const Color(0xFFDC2626), 9.5);
        }
      case ArenaScenePreset.obstacleCourse:
        // Ring #1 at (0, 1.0, 1.0) lying in XZ plane; Ring #2 at (1.0, 1.0, 1.0) in YZ plane
        _drawFlightRing(canvas, 0.0, 1.0, 1.0, 0.45, alongX: true, label: '1#', color: const Color(0xFF0284C7));
        _drawFlightRing(canvas, 1.0, 1.0, 1.0, 0.45, alongX: false, label: '2#', color: const Color(0xFF0D9488));
        // Central obstacle pillar at (0.5, 0.5)
        _drawObstaclePillar(canvas, 0.5, 0.5, 2.2);
      case ArenaScenePreset.qrMatrix:
        const pads = [
          (0.0, 0.0, 'QR-1'),
          (0.0, 1.5, 'QR-2'),
          (1.5, 1.5, 'QR-3'),
          (1.5, 0.0, 'QR-4'),
        ];
        for (final (px, py, label) in pads) {
          _drawQrPad(canvas, px, py, label);
        }
    }
  }

  void _drawFlightRing(
    Canvas canvas,
    double cx,
    double cy,
    double cz,
    double radius, {
    required bool alongX,
    required String label,
    required Color color,
  }) {
    // Support legs from ring base to ground
    final legPaint = Paint()
      ..color = const Color(0xFF64748B).withValues(alpha: 0.65)
      ..strokeWidth = 2.0;
    for (final sign in [-1.0, 1.0]) {
      final top = alongX
          ? _Vec3(cx + sign * radius * 0.72, cy, cz - radius * 0.68)
          : _Vec3(cx, cy + sign * radius * 0.72, cz - radius * 0.68);
      final bot = alongX
          ? _Vec3(cx + sign * radius * 0.72, cy, 0.0)
          : _Vec3(cx, cy + sign * radius * 0.72, 0.0);
      final pTop = _project(top);
      final pBot = _project(bot);
      if (pTop != null && pBot != null) {
        canvas.drawLine(pTop.screen, pBot.screen, legPaint);
      }
    }

    // Ring circle
    final ringPath = Path();
    var started = false;
    const segs = 28;
    for (var i = 0; i <= segs; i++) {
      final a = (i / segs) * math.pi * 2;
      final pt = alongX
          ? _Vec3(cx + radius * math.cos(a), cy, cz + radius * math.sin(a))
          : _Vec3(cx, cy + radius * math.cos(a), cz + radius * math.sin(a));
      final pr = _project(pt);
      if (pr == null) continue;
      if (!started) {
        ringPath.moveTo(pr.screen.dx, pr.screen.dy);
        started = true;
      } else {
        ringPath.lineTo(pr.screen.dx, pr.screen.dy);
      }
    }
    if (started) {
      ringPath.close();
      canvas.drawPath(
        ringPath,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2,
      );
    }
    final topLabel = _project(_Vec3(cx, cy, cz + radius + 0.14));
    if (topLabel != null) {
      _drawCachedLabel(canvas, label, topLabel.screen, color, 9.5);
    }
  }

  void _drawObstaclePillar(Canvas canvas, double cx, double cy, double height) {
    _drawGroundCircle(
      canvas,
      cx,
      cy,
      0.22,
      0.005,
      Paint()..color = const Color(0xFFF59E0B).withValues(alpha: 0.35),
    );
    final bot = _project(_Vec3(cx, cy, 0));
    final top = _project(_Vec3(cx, cy, height));
    if (bot != null && top != null) {
      final width = (bot.scale * 0.14).clamp(4.0, 14.0);
      canvas.drawLine(
        bot.screen,
        top.screen,
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        bot.screen,
        top.screen,
        Paint()
          ..color = const Color(0xFFDC2626)
          ..strokeWidth = width * 0.45
          ..strokeCap = StrokeCap.round,
      );
      _drawCachedLabel(canvas, '!', top.screen + const Offset(0, -10), const Color(0xFFDC2626), 10);
    }
  }

  void _drawQrPad(Canvas canvas, double cx, double cy, String label) {
    const half = 0.24;
    final corners = [
      _project(_Vec3(cx - half, cy - half, 0.005)),
      _project(_Vec3(cx + half, cy - half, 0.005)),
      _project(_Vec3(cx + half, cy + half, 0.005)),
      _project(_Vec3(cx - half, cy + half, 0.005)),
    ];
    if (corners.any((c) => c == null)) return;
    final p0 = corners[0]!.screen;
    final p1 = corners[1]!.screen;
    final p2 = corners[2]!.screen;
    final p3 = corners[3]!.screen;
    final padPath = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy)
      ..close();
    canvas.drawPath(padPath, Paint()..color = Colors.white.withValues(alpha: 0.95));
    canvas.drawPath(
      padPath,
      Paint()
        ..color = const Color(0xFF0F2942)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    // Inner finder square
    const inner = 0.11;
    final ic = [
      _project(_Vec3(cx - inner, cy - inner, 0.006)),
      _project(_Vec3(cx + inner, cy - inner, 0.006)),
      _project(_Vec3(cx + inner, cy + inner, 0.006)),
      _project(_Vec3(cx - inner, cy + inner, 0.006)),
    ];
    if (!ic.any((c) => c == null)) {
      final innerPath = Path()
        ..moveTo(ic[0]!.screen.dx, ic[0]!.screen.dy)
        ..lineTo(ic[1]!.screen.dx, ic[1]!.screen.dy)
        ..lineTo(ic[2]!.screen.dx, ic[2]!.screen.dy)
        ..lineTo(ic[3]!.screen.dx, ic[3]!.screen.dy)
        ..close();
      canvas.drawPath(innerPath, Paint()..color = const Color(0xFF0F2942));
    }
    final center = _project(_Vec3(cx, cy, 0.04));
    if (center != null) {
      _drawCachedLabel(canvas, label, center.screen + const Offset(0, -14), const Color(0xFF0F2942), 9.0);
    }
  }

  void _drawInfiniteGroundBatched(Canvas canvas, Size size) {
    final double tile = _curCamDist < 7.5
        ? 1.0
        : _curCamDist < 16.0
        ? 2.0
        : _curCamDist < 36.0
        ? 5.0
        : 10.0;

    const int halfCells = 5;
    final double cx = (scene.smoothTargetX / tile).floorToDouble() * tile;
    final double cy = (scene.smoothTargetY / tile).floorToDouble() * tile;

    // Batch ALL light tiles into 1 Path and ALL sky-tint tiles into 1 Path!
    final lightTiles = Path();
    final altTiles = Path();
    final gridMinor = Path();
    final axisX = Path();
    final axisY = Path();

    for (int ix = -halfCells; ix < halfCells; ix++) {
      for (int iy = -halfCells; iy < halfCells; iy++) {
        final wx = cx + ix * tile;
        final wy = cy + iy * tile;
        final t0 = _project(_Vec3(wx, wy, 0));
        final t1 = _project(_Vec3(wx + tile, wy, 0));
        final t2 = _project(_Vec3(wx + tile, wy + tile, 0));
        final t3 = _project(_Vec3(wx, wy + tile, 0));
        if (t0 == null || t1 == null || t2 == null || t3 == null) continue;

        final cellX = (wx / tile).round();
        final cellY = (wy / tile).round();
        final target = (cellX + cellY).isOdd ? altTiles : lightTiles;
        target
          ..moveTo(t0.screen.dx, t0.screen.dy)
          ..lineTo(t1.screen.dx, t1.screen.dy)
          ..lineTo(t2.screen.dx, t2.screen.dy)
          ..lineTo(t3.screen.dx, t3.screen.dy)
          ..close();
      }
    }

    canvas.drawPath(lightTiles, _tileLightPaint);
    canvas.drawPath(altTiles, _tileAltPaint);

    // Batch grid lines into 3 Paths (minor, X-axis, Y-axis)
    final double minX = cx - halfCells * tile;
    final double maxX = cx + halfCells * tile;
    final double minY = cy - halfCells * tile;
    final double maxY = cy + halfCells * tile;

    for (int i = -halfCells; i <= halfCells; i++) {
      final gx = cx + i * tile;
      final gy = cy + i * tile;
      final p0 = _project(_Vec3(gx, minY, 0.001));
      final p1 = _project(_Vec3(gx, maxY, 0.001));
      if (p0 != null && p1 != null) {
        final target = gx.abs() < 0.001 ? axisX : gridMinor;
        target
          ..moveTo(p0.screen.dx, p0.screen.dy)
          ..lineTo(p1.screen.dx, p1.screen.dy);
      }
      final q0 = _project(_Vec3(minX, gy, 0.001));
      final q1 = _project(_Vec3(maxX, gy, 0.001));
      if (q0 != null && q1 != null) {
        final target = gy.abs() < 0.001 ? axisY : gridMinor;
        target
          ..moveTo(q0.screen.dx, q0.screen.dy)
          ..lineTo(q1.screen.dx, q1.screen.dy);
      }
    }

    canvas.drawPath(gridMinor, _minorGridPaint);
    canvas.drawPath(axisX, _axisXPaint);
    canvas.drawPath(axisY, _axisYPaint);

    // Cached real-world metric ground markers (max ~9 labels, zero layout cost!)
    final double labelStep = tile * 2;
    final double lxBase =
        (scene.smoothTargetX / labelStep).floorToDouble() * labelStep;
    final double lyBase =
        (scene.smoothTargetY / labelStep).floorToDouble() * labelStep;
    for (int ix = -1; ix <= 1; ix++) {
      for (int iy = -1; iy <= 1; iy++) {
        final wx = lxBase + ix * labelStep;
        final wy = lyBase + iy * labelStep;
        if (wx.abs() < 0.01 && wy.abs() < 0.01) continue;
        final p = _project(_Vec3(wx, wy, 0.01));
        if (p == null) continue;
        if (p.screen.dx < 20 ||
            p.screen.dx > size.width - 52 ||
            p.screen.dy < 28 ||
            p.screen.dy > size.height - 28) {
          continue;
        }
        final label = wy.abs() < 0.01
            ? 'X ${wx.toStringAsFixed(0)}m'
            : wx.abs() < 0.01
            ? 'Y ${wy.toStringAsFixed(0)}m'
            : '(${wx.toStringAsFixed(0)},${wy.toStringAsFixed(0)})';
        _drawCachedLabel(
          canvas,
          label,
          p.screen + const Offset(3, -5),
          const Color(0x9E0369A1),
          8.5,
        );
      }
    }
  }

  void _drawHomeOriginLandmark(Canvas canvas) {
    _draw3DCircle(
      canvas,
      const _Vec3(0, 0, 0.004),
      0.42,
      fill: const Color(0x61BAE6FD),
      stroke: const Color(0xD90EA5E9),
      strokeWidth: 1.5,
    );
    _draw3DCircle(
      canvas,
      const _Vec3(0, 0, 0.005),
      0.26,
      stroke: const Color(0xB314B8A6),
      strokeWidth: 1.1,
    );

    final hPaint = Paint()
      ..color = const Color(0xC70284C7)
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    void line3d(_Vec3 a, _Vec3 b) {
      final pa = _project(a), pb = _project(b);
      if (pa != null && pb != null) canvas.drawLine(pa.screen, pb.screen, hPaint);
    }
    line3d(const _Vec3(-0.09, -0.11, 0.006), const _Vec3(-0.09, 0.11, 0.006));
    line3d(const _Vec3(0.09, -0.11, 0.006), const _Vec3(0.09, 0.11, 0.006));
    line3d(const _Vec3(-0.09, 0, 0.006), const _Vec3(0.09, 0, 0.006));

    // 3.0m firmware maxHeight reference pole near Home
    const poleX = -0.85;
    const poleY = 0.85;
    final pb = _project(const _Vec3(poleX, poleY, 0));
    final pt = _project(const _Vec3(poleX, poleY, 3.0));
    if (pb != null && pt != null) {
      canvas.drawLine(
        pb.screen,
        pt.screen,
        Paint()
          ..color = const Color(0x6B0EA5E9)
          ..strokeWidth = 1.4,
      );
      for (final hz in [1.0, 2.0, 3.0]) {
        final pm = _project(_Vec3(poleX, poleY, hz));
        if (pm != null) {
          canvas.drawCircle(pm.screen, 2.2, Paint()..color = const Color(0xBF0284C7));
          _drawCachedLabel(
            canvas,
            '${hz.toStringAsFixed(0)}m',
            pm.screen + const Offset(5, -5),
            const Color(0xCC0284C7),
            8.5,
          );
        }
      }
    }

    if (math.sqrt(scene.droneX * scene.droneX + scene.droneY * scene.droneY) >
        0.35) {
      final pHome = _project(const _Vec3(0, 0, 0.006));
      final pDroneG = _project(_Vec3(scene.droneX, scene.droneY, 0.006));
      if (pHome != null && pDroneG != null) {
        canvas.drawLine(
          pHome.screen,
          pDroneG.screen,
          Paint()
            ..color = const Color(0x4D14B8A6)
            ..strokeWidth = 1.2,
        );
      }
    }
  }

  void _drawFlightTrail(Canvas canvas) {
    final trail = scene.trail;
    if (trail.length < 2) return;
    final airPath = Path();
    final groundPath = Path();
    var airStarted = false;
    var groundStarted = false;

    for (final pt in trail) {
      final pa = _project(_Vec3(pt.x, pt.y, pt.z));
      if (pa != null) {
        if (!airStarted) {
          airPath.moveTo(pa.screen.dx, pa.screen.dy);
          airStarted = true;
        } else {
          airPath.lineTo(pa.screen.dx, pa.screen.dy);
        }
      } else {
        airStarted = false;
      }
      final pg = _project(_Vec3(pt.x, pt.y, 0.008));
      if (pg != null) {
        if (!groundStarted) {
          groundPath.moveTo(pg.screen.dx, pg.screen.dy);
          groundStarted = true;
        } else {
          groundPath.lineTo(pg.screen.dx, pg.screen.dy);
        }
      } else {
        groundStarted = false;
      }
    }

    if (groundStarted) {
      canvas.drawPath(
        groundPath,
        Paint()
          ..color = const Color(0x400EA5E9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    if (airStarted) {
      canvas.drawPath(
        airPath,
        Paint()
          ..color = const Color(0x4D38BDF8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        airPath,
        Paint()
          ..color = const Color(0xFF0284C7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  void _drawGroundShadowAndLaser(Canvas canvas) {
    final groundCenter = _Vec3(scene.droneX, scene.droneY, 0.006);
    final pg = _project(groundCenter);
    final pd = _project(_Vec3(scene.droneX, scene.droneY, _curDroneZ));

    final shadowScale = (1.0 - _curDroneZ * 0.16).clamp(0.42, 1.0);
    final shadowAlpha = (0.28 - _curDroneZ * 0.06).clamp(0.08, 0.28);
    _draw3DCircle(
      canvas,
      groundCenter,
      0.20 * shadowScale,
      fill: const Color(0xFF0F2942).withValues(alpha: shadowAlpha),
    );

    if (pg != null && pd != null && _curDroneZ > 0.03) {
      final laserPath = Path();
      final totalDist = (pg.screen - pd.screen).distance;
      final steps = (totalDist / 7.0).floor().clamp(1, 36);
      for (var i = 0; i < steps; i += 2) {
        final t0 = i / steps;
        final t1 = math.min(1.0, (i + 1) / steps);
        final a = Offset.lerp(pd.screen, pg.screen, t0)!;
        final b = Offset.lerp(pd.screen, pg.screen, t1)!;
        laserPath
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy);
      }
      canvas.drawPath(
        laserPath,
        Paint()
          ..color = scene.activeLink
              ? const Color(0xD10EA5E9)
              : const Color(0x9994A3B8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      _draw3DCircle(
        canvas,
        groundCenter,
        0.11,
        stroke: const Color(0xB80EA5E9),
        strokeWidth: 1.2,
      );
      canvas.drawCircle(
        pg.screen,
        2.8,
        Paint()..color = const Color(0xFF0EA5E9),
      );
    }
  }

  void _draw3DDrone(Canvas canvas) {
    final drawables = <(double depth, void Function() draw)>[];

    final visualBoost =
        _curCamDist > 9.0 ? (_curCamDist / 9.0).clamp(1.0, 3.2) : 1.0;
    final arm = 0.22 * visualBoost;
    final rotorR = 0.13 * visualBoost;
    final bScale = visualBoost;

    final rotorColor = scene.airborne
        ? const Color(0xFF0EA5E9)
        : scene.armed
        ? const Color(0xFFF59E0B)
        : scene.activeLink
        ? const Color(0xFF14B8A6)
        : const Color(0xFF64748B);

    final motors = [
      (pos: _Vec3(-arm, arm, 0.018 * bScale), isFront: true, dir: 1.0),
      (pos: _Vec3(arm, arm, 0.018 * bScale), isFront: true, dir: -1.0),
      (pos: _Vec3(-arm, -arm, 0.018 * bScale), isFront: false, dir: -1.0),
      (pos: _Vec3(arm, -arm, 0.018 * bScale), isFront: false, dir: 1.0),
    ];

    for (final m in motors) {
      final rootWorld =
          _droneToWorld(_Vec3(m.pos.x * 0.25, m.pos.y * 0.25, 0.008 * bScale));
      final tipWorld = _droneToWorld(m.pos);
      final skidWorld =
          _droneToWorld(_Vec3(m.pos.x * 0.94, m.pos.y * 0.94, -0.07 * bScale));
      final pRoot = _project(rootWorld);
      final pTip = _project(tipWorld);
      final pSkid = _project(skidWorld);

      if (pRoot != null && pTip != null) {
        final avgDepth = (pRoot.depth + pTip.depth) * 0.5;
        drawables.add((avgDepth + 0.02, () {
          if (pSkid != null) {
            canvas.drawLine(
              pTip.screen,
              pSkid.screen,
              Paint()
                ..color = const Color(0xFF1E293B)
                ..strokeWidth = (pTip.scale * 0.016 * bScale).clamp(1.5, 4.0)
                ..strokeCap = StrokeCap.round,
            );
          }
          final w = (pTip.scale * 0.028 * bScale).clamp(2.5, 6.8);
          canvas.drawLine(
            pRoot.screen,
            pTip.screen,
            Paint()
              ..color = const Color(0xFF1E293B)
              ..strokeWidth = w
              ..strokeCap = StrokeCap.round,
          );
          canvas.drawLine(
            Offset.lerp(pRoot.screen, pTip.screen, 0.22)!,
            Offset.lerp(pRoot.screen, pTip.screen, 0.78)!,
            Paint()
              ..color = (m.isFront ? rotorColor : const Color(0xFF14B8A6))
                  .withValues(alpha: 0.85)
              ..strokeWidth = (w * 0.34).clamp(1.0, 2.2)
              ..strokeCap = StrokeCap.round,
          );
          final mr = (pTip.scale * 0.03 * bScale).clamp(2.8, 7.0);
          canvas.drawCircle(
            pTip.screen,
            mr,
            Paint()..color = const Color(0xFF0F172A),
          );
          canvas.drawCircle(
            pTip.screen,
            mr * 0.72,
            Paint()..color = const Color(0xFF64748B),
          );
          canvas.drawCircle(
            pTip.screen + Offset(0, mr * 0.55),
            (mr * 0.42).clamp(1.5, 3.0),
            Paint()
              ..color = m.isFront
                  ? (scene.activeLink ? scene.ledColor : const Color(0xFF94A3B8))
                  : (scene.activeLink
                        ? const Color(0xFF10B981)
                        : const Color(0xFF94A3B8)),
          );
        }));

        final rotorCenterLocal =
            _Vec3(m.pos.x, m.pos.y, m.pos.z + 0.03 * bScale);
        final pRotor = _project(_droneToWorld(rotorCenterLocal));
        if (pRotor != null) {
          drawables.add((pRotor.depth - 0.01, () {
            _draw3DRotor(
              canvas,
              rotorCenterLocal,
              rotorR,
              scene.rotorPhase * m.dir + (m.isFront ? 0.5 : 1.7),
              m.isFront ? rotorColor : const Color(0xFF14B8A6),
            );
          }));
        }
      }
    }

    // Faceted Carbon-Titanium + Matte Pearl-White Fuselage
    final nose = _Vec3(0, 0.17 * bScale, 0.0);
    final tail = _Vec3(0, -0.15 * bScale, 0.008 * bScale);
    final topF = _Vec3(0, 0.095 * bScale, 0.065 * bScale);
    final topB = _Vec3(0, -0.085 * bScale, 0.058 * bScale);
    final leftF = _Vec3(-0.08 * bScale, 0.07 * bScale, 0.018 * bScale);
    final rightF = _Vec3(0.08 * bScale, 0.07 * bScale, 0.018 * bScale);
    final leftB = _Vec3(-0.07 * bScale, -0.095 * bScale, 0.018 * bScale);
    final rightB = _Vec3(0.07 * bScale, -0.095 * bScale, 0.018 * bScale);
    final botF = _Vec3(0, 0.078 * bScale, -0.038 * bScale);
    final botB = _Vec3(0, -0.078 * bScale, -0.035 * bScale);

    void addFace(List<_Vec3> localVerts, Color baseColor, {Color? stroke}) {
      final worldVerts = localVerts.map(_droneToWorld).toList();
      final projected = worldVerts.map(_project).toList();
      if (projected.any((p) => p == null)) return;

      final e1 = worldVerts[1] - worldVerts[0];
      final e2 = worldVerts[2] - worldVerts[0];
      final normal = e1.cross(e2).normalized();
      const lightDir = _Vec3(-0.45, 0.35, 0.82);
      final ndl = normal.dot(lightDir).abs().clamp(0.35, 1.0);
      final shaded =
          Color.lerp(const Color(0xFF0F2942), baseColor, 0.42 + ndl * 0.58)!;

      final avgDepth =
          projected.fold<double>(0, (s, p) => s + p!.depth) / projected.length;
      drawables.add((avgDepth, () {
        final path = Path()
          ..moveTo(projected.first!.screen.dx, projected.first!.screen.dy);
        for (var i = 1; i < projected.length; i++) {
          path.lineTo(projected[i]!.screen.dx, projected[i]!.screen.dy);
        }
        path.close();
        canvas.drawPath(path, Paint()..color = shaded);
        if (stroke != null) {
          canvas.drawPath(
            path,
            Paint()
              ..color = stroke
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.85,
          );
        }
      }));
    }

    addFace([nose, leftF, botF], const Color(0xFF1E293B));
    addFace([nose, botF, rightF], const Color(0xFF1E293B));
    addFace([leftF, leftB, botB, botF], const Color(0xFF0F172A));
    addFace([rightF, botF, botB, rightB], const Color(0xFF0F172A));
    addFace([tail, botB, leftB], const Color(0xFF1E293B));
    addFace([tail, rightB, botB], const Color(0xFF1E293B));

    addFace([nose, topF, leftF], const Color(0xFFF1F5F9), stroke: const Color(0xB3FFFFFF));
    addFace([nose, rightF, topF], const Color(0xFFFFFFFF), stroke: const Color(0xCCFFFFFF));
    addFace([leftF, topF, topB, leftB], const Color(0xFFE2E8F0), stroke: const Color(0x99FFFFFF));
    addFace([rightF, rightB, topB, topF], const Color(0xFFF8FAFC), stroke: const Color(0xBFFFFFFF));
    addFace([tail, leftB, topB], const Color(0xFFCBD5E1), stroke: const Color(0x80FFFFFF));
    addFace([tail, topB, rightB], const Color(0xFFE2E8F0), stroke: const Color(0x99FFFFFF));

    // Front Optical Gimbal Lens + GPU-friendly soft LED halo (no MaskFilter.blur!)
    final camLensPos =
        _project(_droneToWorld(_Vec3(0, 0.168 * bScale, -0.012 * bScale)));
    if (camLensPos != null) {
      drawables.add((camLensPos.depth - 0.03, () {
        final lr = (camLensPos.scale * 0.028 * bScale).clamp(2.6, 6.8);
        if (scene.activeLink) {
          canvas.drawCircle(
            camLensPos.screen,
            lr * 2.1,
            Paint()..color = scene.ledColor.withValues(alpha: 0.22),
          );
        }
        canvas.drawCircle(
          camLensPos.screen,
          lr,
          Paint()..color = const Color(0xFF020617),
        );
        canvas.drawCircle(
          camLensPos.screen,
          lr * 0.65,
          Paint()
            ..color = scene.activeLink
                ? scene.ledColor
                : const Color(0xFF0369A1),
        );
        canvas.drawCircle(
          camLensPos.screen - Offset(lr * 0.25, lr * 0.25),
          lr * 0.24,
          Paint()..color = Colors.white,
        );
      }));
    }

    // Forward Heading Pointer
    final noseTip = _project(_droneToWorld(_Vec3(0, 0.21 * bScale, 0.0)));
    final arrowTip = _project(_droneToWorld(_Vec3(0, 0.42 * bScale, 0.0)));
    if (noseTip != null && arrowTip != null) {
      drawables.add((arrowTip.depth + 0.01, () {
        canvas.drawLine(
          noseTip.screen,
          arrowTip.screen,
          Paint()
            ..color = const Color(0xC70EA5E9)
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          arrowTip.screen,
          2.6,
          Paint()..color = const Color(0xFF0284C7),
        );
      }));
    }

    drawables.sort((a, b) => b.$1.compareTo(a.$1));
    for (final item in drawables) {
      item.$2();
    }
  }

  void _draw3DRotor(
    Canvas canvas,
    _Vec3 centerLocal,
    double radius,
    double angle,
    Color ringColor,
  ) {
    final path = Path();
    var started = false;
    const segs = 14;
    for (var i = 0; i <= segs; i++) {
      final a = (i / segs) * math.pi * 2;
      final pt = _project(
        _droneToWorld(
          _Vec3(
            centerLocal.x + math.cos(a) * radius,
            centerLocal.y + math.sin(a) * radius,
            centerLocal.z,
          ),
        ),
      );
      if (pt == null) continue;
      if (!started) {
        path.moveTo(pt.screen.dx, pt.screen.dy);
        started = true;
      } else {
        path.lineTo(pt.screen.dx, pt.screen.dy);
      }
    }
    if (started) {
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = ringColor.withValues(
            alpha: scene.airborne
                ? 0.14
                : scene.armed
                ? 0.09
                : 0.04,
          ),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = ringColor.withValues(
            alpha: scene.airborne
                ? 0.72
                : scene.armed
                ? 0.52
                : 0.34,
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15,
      );
    }

    final bladeAngles = scene.airborne ? [angle, angle + 0.55] : [angle];
    for (var b = 0; b < bladeAngles.length; b++) {
      final a = bladeAngles[b];
      final ca = math.cos(a) * radius * 0.92;
      final sa = math.sin(a) * radius * 0.92;
      final p1 = _project(
        _droneToWorld(
          _Vec3(centerLocal.x + ca, centerLocal.y + sa, centerLocal.z),
        ),
      );
      final p2 = _project(
        _droneToWorld(
          _Vec3(centerLocal.x - ca, centerLocal.y - sa, centerLocal.z),
        ),
      );
      if (p1 != null && p2 != null) {
        canvas.drawLine(
          p1.screen,
          p2.screen,
          Paint()
            ..color = const Color(0xFF1E293B).withValues(alpha: b == 0 ? 0.80 : 0.28)
            ..strokeWidth = b == 0 ? 2.1 : 3.2
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  void _draw3DCircle(
    Canvas canvas,
    _Vec3 center,
    double radius, {
    Color? fill,
    Color? stroke,
    double strokeWidth = 1.0,
  }) {
    final path = Path();
    var started = false;
    const segs = 18;
    for (var i = 0; i <= segs; i++) {
      final a = (i / segs) * math.pi * 2;
      final pt = _project(
        _Vec3(
          center.x + math.cos(a) * radius,
          center.y + math.sin(a) * radius,
          center.z,
        ),
      );
      if (pt == null) continue;
      if (!started) {
        path.moveTo(pt.screen.dx, pt.screen.dy);
        started = true;
      } else {
        path.lineTo(pt.screen.dx, pt.screen.dy);
      }
    }
    if (!started) return;
    path.close();
    if (fill != null) canvas.drawPath(path, Paint()..color = fill);
    if (stroke != null) {
      canvas.drawPath(
        path,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth,
      );
    }
  }

  void _drawAltitudeGauge(Canvas canvas, Size size) {
    final x = size.width - 12.0;
    const top = 34.0;
    final bottom = size.height - 30.0;
    if (bottom - top < 40) return;

    final altNorm = (_curDroneZ / 3.0).clamp(0.0, 1.0);
    final markerY = bottom - altNorm * (bottom - top);

    canvas.drawLine(
      Offset(x, top),
      Offset(x, bottom),
      Paint()
        ..color = const Color(0xB37DD3FC)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(x, markerY),
      Offset(x, bottom),
      Paint()
        ..color = const Color(0xFF0EA5E9)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      Offset(x, markerY),
      3.5,
      Paint()..color = const Color(0xFF0284C7),
    );
    canvas.drawCircle(
      Offset(x, markerY),
      1.5,
      Paint()..color = Colors.white,
    );
  }

  void _drawCachedLabel(
    Canvas canvas,
    String text,
    Offset offset,
    Color color,
    double fontSize,
  ) {
    final key = '$text|${color.toARGB32()}|$fontSize';
    var painter = _labelCache[key];
    if (painter == null) {
      if (_labelCache.length > 64) {
        _labelCache.clear();
      }
      painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: color,
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      _labelCache[key] = painter;
    }
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(_Drone3DArenaPainter oldDelegate) =>
      oldDelegate.scene != scene;
}
