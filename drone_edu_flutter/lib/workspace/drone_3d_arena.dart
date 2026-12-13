import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';

import 'april_tag.dart';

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
  double camAzimuth = -0.58;
  double camElevation = 0.44;
  double camDistance = 3.35;
  double smoothCamYaw = -0.58;
  double smoothTargetX = 0;
  double smoothTargetY = 0;
  double smoothTargetZ = 0.30;
  double rotorPhase = 0;
  double hoverTime = 0;
  bool airborne = false;
  bool armed = false;
  bool activeLink = false;
  bool simulating = false;
  bool demoLinePlaced = false;
  bool visualDetected = false;
  int demoTagId = -1;
  List<(int, int)> demoTagWhiteCells = const [];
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
    this.demoTagId = -1,
    this.onEditDemoTag,
    this.allowIdleDemoTag = false,
    this.simCameraMode = 'tag',
    this.simVisualDetected = false,
    this.onSwitchSimCamera,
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
  final int demoTagId;
  final VoidCallback? onEditDemoTag;
  final bool allowIdleDemoTag;
  final String simCameraMode;
  final bool simVisualDetected;
  final VoidCallback? onSwitchSimCamera;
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
  double _scaleStartDistance = 3.35;
  Offset _lastFocalPoint = Offset.zero;

  bool get _shouldAnimate =>
      widget.altitude > 0.04 ||
      widget.armed ||
      widget.executing ||
      widget.simulating;

  bool get _showsSimVision =>
      widget.simulating ||
      (widget.allowIdleDemoTag && !widget.armed && !widget.executing);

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
    _scene.simulating = widget.simulating;
    _scene.demoLinePlaced = _showsSimVision && widget.simCameraMode == 'line';
    _scene.visualDetected = widget.simVisualDetected;
    final tagId = _showsSimVision && !_scene.demoLinePlaced && widget.demoTagId <= aprilTag36h11MaxId
        ? widget.demoTagId
        : -1;
    if (_scene.demoTagId != tagId) {
      _scene.demoTagId = tagId;
      _scene.demoTagWhiteCells = tagId >= 0 ? aprilTag36h11WhiteCells(tagId) : const [];
    }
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
                _scene.camAzimuth = -0.58;
                _scene.camElevation = 0.44;
                _scene.camDistance = 3.35;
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
                      () {
                        final cmd = widget.activeCommand?.trim() ?? '';
                        final hideRgbCmd = widget.simulating && cmd.startsWith('RGB(');
                        if (cmd.isNotEmpty && !hideRgbCmd) {
                          return widget.simulating
                              ? cmd
                              : '$cmd · ${widget.speedMs.toStringAsFixed(2)}m/s';
                        }
                        return widget.compact
                            ? '${_t('高度', 'Alt')} ${widget.altitude.toStringAsFixed(2)}m'
                            : '${_t('高度', 'Alt')} ${widget.altitude.toStringAsFixed(2)}m · ${_t('距原点', 'Home')} ${homeDist.toStringAsFixed(2)}m';
                      }(),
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
          if (widget.simulating && _scene.demoLinePlaced)
            Positioned(
              left: 8,
              top: 34,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Text(
                      widget.simVisualDetected
                          ? _t('已识别线路', 'Line detected')
                          : _t('未识别线路', 'No line detected'),
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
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
                    if (_showsSimVision && widget.onEditDemoTag != null) ...[
                      _MiniOverlayPill(
                        icon: _scene.demoLinePlaced ? Icons.tune_rounded : Icons.qr_code_2_rounded,
                        label: _scene.demoLinePlaced
                            ? _t('仿真 LAB', 'Sim LAB')
                            : _scene.demoTagId >= 0
                            ? 'AprilTag #${_scene.demoTagId}'
                            : _t('选择 AprilTag', 'Select AprilTag'),
                        highlight: _scene.demoTagId >= 0,
                        onTap: widget.onEditDemoTag!,
                      ),
                      const SizedBox(width: 5),
                    ],
                    _MiniOverlayPill(
                      icon: Icons.videocam_rounded,
                      label: _cameraLabel(),
                      onTap: _cycleCameraMode,
                    ),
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
                        widget.onExpand == null &&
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

  // Reusable Paint instances (Sky Glass palette)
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
    if (scene.demoTagId >= 0) _drawDemoAprilTag(canvas);
    if (scene.demoLinePlaced) _drawSimulatedLine(canvas);
    if (scene.simulating) {
      _draw3DCircle(
        canvas,
        _Vec3(scene.droneX, scene.droneY, 0.014),
        0.16 + scene.droneZ * 0.58,
        stroke: scene.visualDetected ? const Color(0xFF059669) : const Color(0xAA0284C7),
        strokeWidth: 1.2,
      );
    }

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

  void _drawDemoAprilTag(Canvas canvas) {
    // Outer white and black borders surround the six-by-six tag36h11 payload.
    const cell = 0.064;
    // The marker is centered on the simulation's takeoff point (0, 0).
    const start = -5 * cell;
    Path? square(int column, int row, int cells) {
      final x = start + column * cell;
      final y = start + (10 - row - cells) * cell;
      final edge = cells * cell;
      final a = _project(_Vec3(x, y, 0.012));
      final b = _project(_Vec3(x + edge, y, 0.012));
      final c = _project(_Vec3(x + edge, y + edge, 0.012));
      final d = _project(_Vec3(x, y + edge, 0.012));
      if (a == null || b == null || c == null || d == null) return null;
      return Path()..addPolygon([a.screen, b.screen, c.screen, d.screen], true);
    }

    final paper = square(0, 0, 10);
    final ink = square(1, 1, 8);
    if (paper == null || ink == null) return;
    ink.fillType = PathFillType.evenOdd;
    for (final (column, row) in scene.demoTagWhiteCells) {
      final whiteCell = square(column + 1, row + 1, 1);
      if (whiteCell != null) ink.addPath(whiteCell, Offset.zero);
    }

    canvas.drawPath(paper, Paint()..color = Colors.white);
    canvas.drawPath(ink, Paint()..color = const Color(0xFF0F172A));
    canvas.drawPath(
      paper,
      Paint()
        ..color = const Color(0xFF64748B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
    final label = _project(const _Vec3(start, start, 0.012));
    if (label != null) {
      _drawCachedLabel(canvas, 'AprilTag #${scene.demoTagId}', label.screen + const Offset(0, 3), const Color(0xFF0F172A), 10);
    }
  }

  void _drawSimulatedLine(Canvas canvas) {
    // Same ground test strip as readSimVision in the editor.
    const startY = -1.5;
    const endY = 2.5;
    final near = _project(const _Vec3(0, startY, 0.012));
    final far = _project(const _Vec3(0, endY, 0.012));
    if (near == null || far == null) return;
    canvas.drawLine(
      near.screen,
      far.screen,
      Paint()
        ..color = const Color(0xFF141414)
        ..strokeWidth = ((near.scale + far.scale) * 0.04).clamp(2.0, 12.0),
    );

    if (!scene.simulating || !scene.visualDetected) return;
    final radius = 0.16 + scene.droneZ * 0.58;
    final lateralDistance = math.max(0.0, scene.droneX.abs() - 0.04);
    final reach = math.sqrt(math.max(0.0, radius * radius - lateralDistance * lateralDistance));
    final detectedStart = math.max(startY, scene.droneY - reach);
    final detectedEnd = math.min(endY, scene.droneY + reach);
    if (detectedStart >= detectedEnd) return;
    final a = _project(_Vec3(0, detectedStart, 0.013));
    final b = _project(_Vec3(0, detectedEnd, 0.013));
    if (a == null || b == null) return;
    canvas.drawLine(
      a.screen,
      b.screen,
      Paint()
        ..color = const Color(0xFF34D399)
        ..strokeWidth = ((a.scale + b.scale) * 0.025).clamp(2.0, 6.0)
        ..strokeCap = StrokeCap.round,
    );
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

    // Soft 3-layer feathered ambient occlusion contact shadow (no hard bullseye rings)
    final shadowScale = (1.0 - _curDroneZ * 0.14).clamp(0.48, 1.0);
    final baseAlpha = (0.24 - _curDroneZ * 0.06).clamp(0.08, 0.24);
    _draw3DCircle(
      canvas,
      groundCenter,
      0.36 * shadowScale,
      fill: const Color(0xFF0F172A).withValues(alpha: baseAlpha * 0.28),
    );
    _draw3DCircle(
      canvas,
      groundCenter,
      0.26 * shadowScale,
      fill: const Color(0xFF0F172A).withValues(alpha: baseAlpha * 0.38),
    );
    _draw3DCircle(
      canvas,
      groundCenter,
      0.16 * shadowScale,
      fill: const Color(0xFF0F172A).withValues(alpha: baseAlpha * 0.50),
    );

    // Subtle technical downward TOF laser plumb line when airborne
    if (pg != null && pd != null && _curDroneZ > 0.04) {
      final laserPath = Path();
      final totalDist = (pg.screen - pd.screen).distance;
      final steps = (totalDist / 6.5).floor().clamp(1, 40);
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
        0.10,
        stroke: const Color(0xB80EA5E9),
        strokeWidth: 1.2,
      );
      canvas.drawCircle(
        pg.screen,
        2.6,
        Paint()..color = const Color(0xFF0EA5E9),
      );
    }
  }

  void _draw3DDrone(Canvas canvas) {
    final drawables = <(double depth, void Function() draw)>[];

    final visualBoost =
        _curCamDist > 8.5 ? (_curCamDist / 8.5).clamp(1.0, 3.0) : 1.0;
    final s = visualBoost;
    // Offset fuselage so rubber landing feet rest cleanly on z = 0 when landed
    final zDeck = 0.068 * s;
    final arm = 0.215 * s;
    final rotorR = 0.132 * s;
    final guardR = 0.152 * s;

    // 3-point studio lighting helper (signed key light + cool sky fill)
    final keyLight = const _Vec3(-0.46, 0.36, 0.81).normalized();

    void addFace(
      List<_Vec3> localVerts,
      Color baseColor, {
      Color? stroke,
      double strokeWidth = 0.75,
      double depthBias = 0.0,
      bool unlit = false,
    }) {
      final worldVerts = localVerts.map(_droneToWorld).toList();
      final projected = worldVerts.map(_project).toList();
      if (projected.any((p) => p == null)) return;

      Color fillColor = baseColor;
      if (!unlit && worldVerts.length >= 3) {
        final e1 = worldVerts[1] - worldVerts[0];
        final e2 = worldVerts[2] - worldVerts[0];
        var normal = e1.cross(e2).normalized();
        // Ensure face normal points toward camera so winding stays consistent
        final viewDir = (_camPos - worldVerts[0]).normalized();
        if (normal.dot(viewDir) < 0) {
          normal = _Vec3(-normal.x, -normal.y, -normal.z);
        }
        final ndl = normal.dot(keyLight);
        final sky = normal.z * 0.5 + 0.5;
        final lum = (0.56 + ndl * 0.34 + sky * 0.14).clamp(0.36, 1.08);
        fillColor = lum >= 1.0
            ? Color.lerp(baseColor, Colors.white, (lum - 1.0) * 1.4)!
            : Color.lerp(const Color(0xFF0F172A), baseColor, lum)!;
      }

      final avgDepth =
          projected.fold<double>(0, (acc, p) => acc + p!.depth) /
              projected.length +
          depthBias;

      drawables.add((avgDepth, () {
        final path = Path()
          ..moveTo(projected.first!.screen.dx, projected.first!.screen.dy);
        for (var i = 1; i < projected.length; i++) {
          path.lineTo(projected[i]!.screen.dx, projected[i]!.screen.dy);
        }
        path.close();
        canvas.drawPath(path, Paint()..color = fillColor);
        if (stroke != null) {
          canvas.drawPath(
            path,
            Paint()
              ..color = stroke
              ..style = PaintingStyle.stroke
              ..strokeWidth = strokeWidth
              ..strokeJoin = StrokeJoin.round,
          );
        }
      }));
    }

    void addBox(
      double x0,
      double x1,
      double y0,
      double y1,
      double z0,
      double z1,
      Color topColor,
      Color sideColor,
      Color botColor, {
      Color? stroke,
    }) {
      final b00 = _Vec3(x0, y0, z0);
      final b10 = _Vec3(x1, y0, z0);
      final b11 = _Vec3(x1, y1, z0);
      final b01 = _Vec3(x0, y1, z0);
      final t00 = _Vec3(x0, y0, z1);
      final t10 = _Vec3(x1, y0, z1);
      final t11 = _Vec3(x1, y1, z1);
      final t01 = _Vec3(x0, y1, z1);
      addFace([b00, b01, b11, b10], botColor);
      addFace([b00, b10, t10, t00], sideColor, stroke: stroke);
      addFace([b10, b11, t11, t10], sideColor, stroke: stroke);
      addFace([b11, b01, t01, t11], sideColor, stroke: stroke);
      addFace([b01, b00, t00, t01], sideColor, stroke: stroke);
      addFace([t00, t10, t11, t01], topColor, stroke: stroke);
    }

    // ACFly EDU authentic Props-Out motor layout:
    // M1 Left-Front (CCW +1), M4 Right-Front (CW -1),
    // M2 Left-Rear (CW -1),   M3 Right-Rear (CCW +1)
    final motors = [
      (pos: _Vec3(-arm, arm, zDeck + 0.012 * s), isFront: true, dir: 1.0, phaseOff: 0.4),
      (pos: _Vec3(arm, arm, zDeck + 0.012 * s), isFront: true, dir: -1.0, phaseOff: 1.9),
      (pos: _Vec3(-arm, -arm, zDeck + 0.012 * s), isFront: false, dir: -1.0, phaseOff: 1.1),
      (pos: _Vec3(arm, -arm, zDeck + 0.012 * s), isFront: false, dir: 1.0, phaseOff: 2.6),
    ];

    // 1. 3D Tapered Carbon Arms, Brushless Motor Pods, Landing Feet & 360° Prop Guards
    for (final m in motors) {
      final mx = m.pos.x;
      final my = m.pos.y;
      final mz = m.pos.z;
      final len = math.sqrt(mx * mx + my * my);
      final ux = mx / len;
      final uy = my / len;
      final px = -uy;
      final py = ux;

      // Tapered 3D carbon arm beam (root -> motor pod)
      final rx = mx * 0.24;
      final ry = my * 0.24;
      final rootW = 0.026 * s;
      final tipW = 0.016 * s;
      final zArmTop = mz - 0.002 * s;
      final zArmBot = mz - 0.018 * s;

      final rtL = _Vec3(rx + px * rootW, ry + py * rootW, zArmTop);
      final rtR = _Vec3(rx - px * rootW, ry - py * rootW, zArmTop);
      final ttL = _Vec3(mx + px * tipW, my + py * tipW, zArmTop);
      final ttR = _Vec3(mx - px * tipW, my - py * tipW, zArmTop);
      final rbL = _Vec3(rx + px * rootW * 0.88, ry + py * rootW * 0.88, zArmBot);
      final rbR = _Vec3(rx - px * rootW * 0.88, ry - py * rootW * 0.88, zArmBot);
      final tbL = _Vec3(mx + px * tipW * 0.88, my + py * tipW * 0.88, zArmBot);
      final tbR = _Vec3(mx - px * tipW * 0.88, my - py * tipW * 0.88, zArmBot);

      addFace([rtL, ttL, ttR, rtR], const Color(0xFF334155), stroke: const Color(0x5594A3B8), strokeWidth: 0.6);
      addFace([rbL, rbR, tbR, tbL], const Color(0xFF0F172A));
      addFace([rtL, rbL, tbL, ttL], const Color(0xFF1E293B));
      addFace([rtR, ttR, tbR, rbR], const Color(0xFF1E293B));

      // Integrated rubberized landing foot strut directly under each motor pod
      final footTop = _project(_droneToWorld(_Vec3(mx * 0.96, my * 0.96, zArmBot)));
      final footBot = _project(_droneToWorld(_Vec3(mx * 1.01, my * 1.01, 0.004 * s)));
      if (footTop != null && footBot != null) {
        final fDepth = (footTop.depth + footBot.depth) * 0.5 + 0.015;
        drawables.add((fDepth, () {
          final sw = (footTop.scale * 0.016 * s).clamp(1.8, 4.2);
          canvas.drawLine(
            footTop.screen,
            footBot.screen,
            Paint()
              ..color = const Color(0xFF334155)
              ..strokeWidth = sw
              ..strokeCap = StrokeCap.round,
          );
          canvas.drawCircle(
            footBot.screen,
            (sw * 0.65).clamp(1.6, 3.4),
            Paint()..color = const Color(0xFF0F172A),
          );
        }));
      }

      // Cylindrical brushless motor pod (mount base + copper stator band + dark bell)
      final podBot = _project(_droneToWorld(_Vec3(mx, my, mz - 0.014 * s)));
      final podMid = _project(_droneToWorld(_Vec3(mx, my, mz + 0.004 * s)));
      final podTop = _project(_droneToWorld(_Vec3(mx, my, mz + 0.018 * s)));
      if (podBot != null && podMid != null && podTop != null) {
        drawables.add((podMid.depth - 0.002, () {
          final mr = (podMid.scale * 0.032 * s).clamp(3.2, 8.2);
          // Motor housing cylinder body
          canvas.drawLine(
            podBot.screen,
            podTop.screen,
            Paint()
              ..color = const Color(0xFF1E293B)
              ..strokeWidth = mr * 1.95
              ..strokeCap = StrokeCap.round,
          );
          // Copper stator coil accent band
          canvas.drawCircle(
            podMid.screen,
            mr * 0.88,
            Paint()..color = const Color(0xFFB45309),
          );
          // Brushed dark-aluminum bell top
          canvas.drawCircle(
            podTop.screen,
            mr * 0.92,
            Paint()..color = const Color(0xFF334155),
          );
          canvas.drawCircle(
            podTop.screen,
            mr * 0.88,
            Paint()
              ..color = const Color(0xFF94A3B8)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.85,
          );
          // Subtle under-motor navigation LED dot
          final ledDot = podBot.screen + Offset(0, mr * 0.45);
          canvas.drawCircle(
            ledDot,
            (mr * 0.30).clamp(1.3, 2.4),
            Paint()
              ..color = m.isFront
                  ? (scene.activeLink ? scene.ledColor : const Color(0xFF94A3B8))
                  : (scene.activeLink
                        ? const Color(0xFF16A34A)
                        : const Color(0xFF94A3B8)),
          );
        }));
      }

      // 360° Classroom Propeller Guard Ring (outer bumper + 2 radial struts)
      final guardCenterTop = _Vec3(mx, my, mz + 0.024 * s);
      final guardCenterBot = _Vec3(mx, my, mz + 0.002 * s);
      final pGuardCenter = _project(_droneToWorld(guardCenterTop));
      if (pGuardCenter != null) {
        const segs = 22;
        final topPts = <_Projected?>[];
        final botPts = <_Projected?>[];
        for (var i = 0; i <= segs; i++) {
          final a = (i / segs) * math.pi * 2;
          final ox = math.cos(a) * guardR;
          final oy = math.sin(a) * guardR;
          topPts.add(_project(_droneToWorld(_Vec3(mx + ox, my + oy, guardCenterTop.z))));
          botPts.add(_project(_droneToWorld(_Vec3(mx + ox, my + oy, guardCenterBot.z))));
        }

        // Two radial guard brace struts from motor mount to outer guard rim
        final spokeAngles = [
          math.atan2(uy, ux) + 0.92,
          math.atan2(uy, ux) - 0.92,
        ];
        for (final sa in spokeAngles) {
          final pA = _project(_droneToWorld(_Vec3(mx, my, mz - 0.004 * s)));
          final pB = _project(
            _droneToWorld(
              _Vec3(
                mx + math.cos(sa) * guardR,
                my + math.sin(sa) * guardR,
                guardCenterBot.z,
              ),
            ),
          );
          if (pA != null && pB != null) {
            drawables.add(((pA.depth + pB.depth) * 0.5 + 0.004, () {
              canvas.drawLine(
                pA.screen,
                pB.screen,
                Paint()
                  ..color = const Color(0xFF475569)
                  ..strokeWidth = (pA.scale * 0.011 * s).clamp(1.2, 2.6)
                  ..strokeCap = StrokeCap.round,
              );
            }));
          }
        }

        // Depth-sorted guard wall segments so near/far rim occludes the rotor cleanly
        for (var i = 0; i < segs; i++) {
          final t0 = topPts[i];
          final t1 = topPts[i + 1];
          final b0 = botPts[i];
          final b1 = botPts[i + 1];
          if (t0 == null || t1 == null || b0 == null || b1 == null) continue;
          final midAngle = ((i + 0.5) / segs) * math.pi * 2;
          // Highlight front-facing outer arc of front guards in safety orange for instant nose clarity
          final sinA = math.sin(midAngle);
          final isNoseAccent = m.isFront && sinA > 0.25;
          final segDepth = (t0.depth + t1.depth + b0.depth + b1.depth) * 0.25;
          final wallColor = isNoseAccent
              ? const Color(0xFF0284C7)
              : const Color(0xFF334155);
          final rimColor = isNoseAccent
              ? const Color(0xFF38BDF8)
              : const Color(0xFF64748B);
          drawables.add((segDepth, () {
            final wall = Path()
              ..moveTo(t0.screen.dx, t0.screen.dy)
              ..lineTo(t1.screen.dx, t1.screen.dy)
              ..lineTo(b1.screen.dx, b1.screen.dy)
              ..lineTo(b0.screen.dx, b0.screen.dy)
              ..close();
            canvas.drawPath(wall, Paint()..color = wallColor);
            canvas.drawLine(
              t0.screen,
              t1.screen,
              Paint()
                ..color = rimColor
                ..strokeWidth = 1.25
                ..strokeCap = StrokeCap.round,
            );
          }));
        }
      }

      // Sculpted 2-Blade Airfoil Propeller + Motion-Blur Fan
      final rotorCenterLocal = _Vec3(mx, my, mz + 0.025 * s);
      final pRotor = _project(_droneToWorld(rotorCenterLocal));
      if (pRotor != null) {
        drawables.add((pRotor.depth - 0.008, () {
          _draw3DRotor(
            canvas,
            rotorCenterLocal,
            rotorR,
            scene.rotorPhase * m.dir + m.phaseOff,
            isFront: m.isFront,
            spinDir: m.dir,
          );
        }));
      }
    }

    // 2. Underslung LiPo Battery Pack + Bottom Optical-Flow/TOF Belly Sensor
    addBox(
      -0.052 * s,
      0.052 * s,
      -0.098 * s,
      0.068 * s,
      0.022 * s,
      zDeck - 0.012 * s,
      const Color(0xFF1E293B),
      const Color(0xFF1E293B),
      const Color(0xFF0F172A),
      stroke: const Color(0x55475569),
    );
    // Lower Carbon Chassis Deck
    addBox(
      -0.078 * s,
      0.078 * s,
      -0.118 * s,
      0.118 * s,
      zDeck - 0.012 * s,
      zDeck + 0.006 * s,
      const Color(0xFF334155),
      const Color(0xFF1E293B),
      const Color(0xFF0F172A),
      stroke: const Color(0x66475569),
    );

    // 3. Sculpted Matte Ceramic-White Upper Canopy Shell (Chamfered Crown + Sloped Nose/Tail)
    final zMid = zDeck + 0.006 * s;
    final zTop = zDeck + 0.050 * s;

    // Mid-waist perimeter (octagonal industrial contour)
    final mFL = _Vec3(-0.078 * s, 0.088 * s, zMid);
    final mFR = _Vec3(0.078 * s, 0.088 * s, zMid);
    final mNoseL = _Vec3(-0.046 * s, 0.148 * s, zMid + 0.006 * s);
    final mNoseR = _Vec3(0.046 * s, 0.148 * s, zMid + 0.006 * s);
    final mBL = _Vec3(-0.072 * s, -0.095 * s, zMid);
    final mBR = _Vec3(0.072 * s, -0.095 * s, zMid);
    final mTailL = _Vec3(-0.044 * s, -0.142 * s, zMid + 0.004 * s);
    final mTailR = _Vec3(0.044 * s, -0.142 * s, zMid + 0.004 * s);

    // Sculpted upper crown plateau
    final cFL = _Vec3(-0.052 * s, 0.072 * s, zTop);
    final cFR = _Vec3(0.052 * s, 0.072 * s, zTop);
    final cBL = _Vec3(-0.048 * s, -0.074 * s, zTop - 0.004 * s);
    final cBR = _Vec3(0.048 * s, -0.074 * s, zTop - 0.004 * s);

    const canopyLight = Color(0xFFF8FAFC);
    const canopyMid = Color(0xFFEFF3F8);
    const canopySide = Color(0xFFE2E8F0);
    const seamStroke = Color(0x8894A3B8);

    // Top crown deck
    addFace([cFL, cFR, cBR, cBL], canopyLight, stroke: seamStroke);
    // Front sloped hood & nose cheeks
    addFace([mNoseL, mNoseR, cFR, cFL], canopyLight, stroke: seamStroke);
    addFace([mFL, mNoseL, cFL], canopyMid, stroke: seamStroke);
    addFace([mNoseR, mFR, cFR], canopyMid, stroke: seamStroke);
    // Sculpted side cowls
    addFace([mBL, mFL, cFL, cBL], canopySide, stroke: seamStroke);
    addFace([mFR, mBR, cBR, cFR], canopySide, stroke: seamStroke);
    // Rear sloped battery hatch & tail cheeks
    addFace([cBL, cBR, mTailR, mTailL], canopyMid, stroke: seamStroke);
    addFace([mBL, cBL, mTailL], canopySide, stroke: seamStroke);
    addFace([cBR, mBR, mTailR], canopySide, stroke: seamStroke);

    // Front recessed black optical visor plate (between nose deck & lower chassis)
    final vBL = _Vec3(-0.042 * s, 0.146 * s, zDeck - 0.010 * s);
    final vBR = _Vec3(0.042 * s, 0.146 * s, zDeck - 0.010 * s);
    addFace([vBL, vBR, mNoseR, mNoseL], const Color(0xFF0F172A), unlit: true);

    // Top cooling louver vents (3 crisp recessed dark slots on top deck)
    for (final vy in [-0.044, -0.018, 0.008]) {
      final pL = _project(_droneToWorld(_Vec3(-0.028 * s, vy * s, zTop + 0.002 * s)));
      final pR = _project(_droneToWorld(_Vec3(0.028 * s, vy * s, zTop + 0.002 * s)));
      if (pL != null && pR != null) {
        drawables.add(((pL.depth + pR.depth) * 0.5 - 0.016, () {
          canvas.drawLine(
            pL.screen,
            pR.screen,
            Paint()
              ..color = const Color(0xFF475569)
              ..strokeWidth = (pL.scale * 0.0075 * s).clamp(1.0, 2.0)
              ..strokeCap = StrokeCap.round,
          );
        }));
      }
    }

    // Programmable RGB LED Diffuser Bar across upper nose brow (responds live to 0x26 RGB block!)
    final ledL = _project(_droneToWorld(_Vec3(-0.036 * s, 0.118 * s, zMid + 0.026 * s)));
    final ledR = _project(_droneToWorld(_Vec3(0.036 * s, 0.118 * s, zMid + 0.026 * s)));
    if (ledL != null && ledR != null) {
      final ledDepth = (ledL.depth + ledR.depth) * 0.5 - 0.006;
      drawables.add((ledDepth, () {
        final barW = (ledL.scale * 0.014 * s).clamp(2.2, 4.8);
        if (scene.activeLink) {
          if (scene.simulating && scene.ledColor != Colors.black) {
            final center = (ledL.screen + ledR.screen) / 2;
            final radius = barW * 4.0;
            canvas.drawCircle(
              center,
              radius,
              Paint()
                ..shader = RadialGradient(
                  colors: [scene.ledColor.withValues(alpha: 0.55), Colors.transparent],
                ).createShader(Rect.fromCircle(center: center, radius: radius)),
            );
          }
          canvas.drawLine(
            ledL.screen,
            ledR.screen,
            Paint()
              ..color = scene.ledColor.withValues(alpha: 0.28)
              ..strokeWidth = barW * 2.1
              ..strokeCap = StrokeCap.round,
          );
        }
        canvas.drawLine(
          ledL.screen,
          ledR.screen,
          Paint()
            ..color = scene.activeLink
                ? scene.ledColor
                : const Color(0xFF94A3B8)
            ..strokeWidth = barW
            ..strokeCap = StrokeCap.round,
        );
      }));
    }

    // Front Optical Camera Lens inside visor (metallic bezel + dark glass + subtle reflection)
    final camLensPos =
        _project(_droneToWorld(_Vec3(0, 0.150 * s, zDeck - 0.001 * s)));
    if (camLensPos != null) {
      drawables.add((camLensPos.depth - 0.012, () {
        final lr = (camLensPos.scale * 0.020 * s).clamp(2.4, 5.8);
        canvas.drawCircle(
          camLensPos.screen,
          lr * 1.15,
          Paint()..color = const Color(0xFF64748B),
        );
        canvas.drawCircle(
          camLensPos.screen,
          lr * 0.88,
          Paint()..color = const Color(0xFF020617),
        );
        canvas.drawCircle(
          camLensPos.screen,
          lr * 0.45,
          Paint()..color = const Color(0xFF1E3A5F),
        );
        canvas.drawCircle(
          camLensPos.screen - Offset(lr * 0.26, lr * 0.26),
          (lr * 0.22).clamp(0.8, 1.8),
          Paint()..color = Colors.white.withValues(alpha: 0.85),
        );
      }));
    }

    // Rear Tail Status Bar (green when linked, slate when idle)
    final tailL = _project(_droneToWorld(_Vec3(-0.028 * s, -0.140 * s, zMid + 0.006 * s)));
    final tailR = _project(_droneToWorld(_Vec3(0.028 * s, -0.140 * s, zMid + 0.006 * s)));
    if (tailL != null && tailR != null) {
      drawables.add(((tailL.depth + tailR.depth) * 0.5 - 0.005, () {
        canvas.drawLine(
          tailL.screen,
          tailR.screen,
          Paint()
            ..color = scene.activeLink
                ? const Color(0xFF16A34A)
                : const Color(0xFF64748B)
            ..strokeWidth = (tailL.scale * 0.010 * s).clamp(1.6, 3.4)
            ..strokeCap = StrokeCap.round,
        );
      }));
    }

    // Sleek flat forward heading chevron ahead of nose (Sky Glass accent)
    final chevTip = _project(_droneToWorld(_Vec3(0, 0.255 * s, zDeck)));
    final chevL = _project(_droneToWorld(_Vec3(-0.036 * s, 0.195 * s, zDeck)));
    final chevR = _project(_droneToWorld(_Vec3(0.036 * s, 0.195 * s, zDeck)));
    if (chevTip != null && chevL != null && chevR != null) {
      drawables.add((chevTip.depth + 0.01, () {
        final tri = Path()
          ..moveTo(chevTip.screen.dx, chevTip.screen.dy)
          ..lineTo(chevL.screen.dx, chevL.screen.dy)
          ..lineTo(chevR.screen.dx, chevR.screen.dy)
          ..close();
        canvas.drawPath(tri, Paint()..color = const Color(0xCC0284C7));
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
    double angle, {
    required bool isFront,
    required double spinDir,
  }) {
    final pCenter = _project(_droneToWorld(centerLocal));
    if (pCenter == null) return;

    // 1. Translucent swept motion-blur disc & trailing blur fans when spinning
    if (scene.airborne || scene.armed) {
      final discPath = Path();
      var started = false;
      const segs = 18;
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
          discPath.moveTo(pt.screen.dx, pt.screen.dy);
          started = true;
        } else {
          discPath.lineTo(pt.screen.dx, pt.screen.dy);
        }
      }
      if (started) {
        discPath.close();
        canvas.drawPath(
          discPath,
          Paint()
            ..color = const Color(0xFF334155).withValues(
              alpha: scene.airborne ? 0.11 : 0.05,
            ),
        );
        canvas.drawPath(
          discPath,
          Paint()
            ..color = const Color(0xFF64748B).withValues(
              alpha: scene.airborne ? 0.34 : 0.18,
            )
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8,
        );
      }

      // Two opposing swept motion-blur blade fans
      if (scene.airborne) {
        for (final base in [angle, angle + math.pi]) {
          final fan = Path()..moveTo(pCenter.screen.dx, pCenter.screen.dy);
          const fanSteps = 5;
          const arcSpan = 0.62;
          for (var i = 0; i <= fanSteps; i++) {
            final a = base - spinDir * (i / fanSteps) * arcSpan;
            final pt = _project(
              _droneToWorld(
                _Vec3(
                  centerLocal.x + math.cos(a) * radius * 0.96,
                  centerLocal.y + math.sin(a) * radius * 0.96,
                  centerLocal.z,
                ),
              ),
            );
            if (pt != null) fan.lineTo(pt.screen.dx, pt.screen.dy);
          }
          fan.close();
          canvas.drawPath(
            fan,
            Paint()..color = const Color(0xFF1E293B).withValues(alpha: 0.22),
          );
        }
      }
    }

    // 2. Sculpted 2-Blade Tapered Airfoil Propellers (crisp 3D polygon blades, not sticks!)
    final bladeAlpha = scene.airborne ? 0.52 : 0.92;
    for (final base in [angle, angle + math.pi]) {
      final ca = math.cos(base);
      final sa = math.sin(base);
      final pa = -sa;
      final pb = ca;
      // 5-vertex cambered airfoil silhouette: hub -> leading mid -> tip -> trailing mid
      final ptsLocal = [
        _Vec3(
          centerLocal.x + ca * radius * 0.08 + pa * radius * 0.07,
          centerLocal.y + sa * radius * 0.08 + pb * radius * 0.07,
          centerLocal.z,
        ),
        _Vec3(
          centerLocal.x + ca * radius * 0.56 + pa * radius * 0.145,
          centerLocal.y + sa * radius * 0.56 + pb * radius * 0.145,
          centerLocal.z + 0.002,
        ),
        _Vec3(
          centerLocal.x + ca * radius * 0.97 + pa * radius * 0.045,
          centerLocal.y + sa * radius * 0.97 + pb * radius * 0.045,
          centerLocal.z,
        ),
        _Vec3(
          centerLocal.x + ca * radius * 0.97 - pa * radius * 0.045,
          centerLocal.y + sa * radius * 0.97 - pb * radius * 0.045,
          centerLocal.z,
        ),
        _Vec3(
          centerLocal.x + ca * radius * 0.52 - pa * radius * 0.105,
          centerLocal.y + sa * radius * 0.52 - pb * radius * 0.105,
          centerLocal.z - 0.002,
        ),
        _Vec3(
          centerLocal.x + ca * radius * 0.08 - pa * radius * 0.07,
          centerLocal.y + sa * radius * 0.08 - pb * radius * 0.07,
          centerLocal.z,
        ),
      ];
      final proj = ptsLocal.map((v) => _project(_droneToWorld(v))).toList();
      if (!proj.any((p) => p == null)) {
        final blade = Path()..moveTo(proj[0]!.screen.dx, proj[0]!.screen.dy);
        for (var i = 1; i < proj.length; i++) {
          blade.lineTo(proj[i]!.screen.dx, proj[i]!.screen.dy);
        }
        blade.close();
        canvas.drawPath(
          blade,
          Paint()..color = const Color(0xFF1E293B).withValues(alpha: bladeAlpha),
        );
        // Subtle safety tip stripe on front blades when stopped/idling
        if (isFront && !scene.airborne) {
          canvas.drawLine(
            proj[2]!.screen,
            proj[3]!.screen,
            Paint()
              ..color = const Color(0xFF0EA5E9)
              ..strokeWidth = 1.6
              ..strokeCap = StrokeCap.round,
          );
        }
      }
    }

    // 3. Machined Silver Propeller Hub / Spinner Nut
    final hubR = (pCenter.scale * 0.015).clamp(1.8, 3.8);
    canvas.drawCircle(
      pCenter.screen,
      hubR,
      Paint()..color = const Color(0xFF0F172A),
    );
    canvas.drawCircle(
      pCenter.screen,
      hubR * 0.68,
      Paint()..color = const Color(0xFFE2E8F0),
    );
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
    final x = size.width - 11.0;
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
    // Ruler ticks at 0m, 1m, 2m, 3m
    final tickPaint = Paint()
      ..color = const Color(0x990284C7)
      ..strokeWidth = 1.0;
    for (var i = 0; i <= 3; i++) {
      final ty = bottom - (i / 3.0) * (bottom - top);
      canvas.drawLine(Offset(x - 3.5, ty), Offset(x, ty), tickPaint);
    }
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
