import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'workspace.dart';

enum RcStickMode { mode2Us, mode1Jp }

class _RcSpeedGear {
  const _RcSpeedGear({
    required this.labelZh,
    required this.labelEn,
    required this.maxXY,
    required this.maxZ,
    required this.maxYaw,
  });

  final String labelZh;
  final String labelEn;
  final int maxXY;
  final int maxZ;
  final int maxYaw;
}

const List<_RcSpeedGear> _kRcGears = [
  _RcSpeedGear(labelZh: '慢', labelEn: 'Slow', maxXY: 40, maxZ: 30, maxYaw: 35),
  _RcSpeedGear(labelZh: '中', labelEn: 'Med', maxXY: 65, maxZ: 45, maxYaw: 55),
  _RcSpeedGear(labelZh: '快', labelEn: 'Fast', maxXY: 95, maxZ: 65, maxYaw: 75),
];

/// Floating dual-stick keyboard + touch virtual RC transmitter HUD.
/// Captures WASD + Arrow keys (with simultaneous multi-key support) plus
/// touch/mouse analog gimbals, and streams continuous 0x27 commands (~18Hz)
/// to real drones or drives the 3D simulator offline.
class RcControllerOverlay extends StatefulWidget {
  const RcControllerOverlay({
    super.key,
    required this.controller,
    required this.onClose,
  });

  final WorkspaceController controller;
  final VoidCallback onClose;

  @override
  State<RcControllerOverlay> createState() => _RcControllerOverlayState();
}

class _RcControllerOverlayState extends State<RcControllerOverlay>
    with WidgetsBindingObserver {
  RcStickMode _stickMode = RcStickMode.mode2Us;
  int _gearIndex = 1; // 默认中挡 (65 cm/s)

  // Held physical keyboard keys
  final Set<LogicalKeyboardKey> _heldKeys = {};

  // Virtual touch/mouse gimbal vectors in [-1.0, 1.0]
  // x: +1 = right, -1 = left; y: +1 = up, -1 = down
  Offset _leftTouch = Offset.zero;
  Offset _rightTouch = Offset.zero;

  Timer? _streamTimer;
  bool _wasActiveSent = false;
  DateTime _lastSendAt = DateTime.now();

  WorkspaceController get _c => widget.controller;
  _RcSpeedGear get _gear => _kRcGears[_gearIndex];
  String _t(String zh, String en) => _c.text(zh, en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _streamTimer = Timer.periodic(
      const Duration(milliseconds: 55),
      (_) => _tickStream(),
    );
  }

  @override
  void dispose() {
    _streamTimer?.cancel();
    _streamTimer = null;
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    _clearAndStop(notifyUi: false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _clearAndStop();
    }
  }

  bool _isKeyDown(LogicalKeyboardKey key) => _heldKeys.contains(key);

  /// Left stick vector: x (+1 right / -1 left), y (+1 up / -1 down)
  Offset get _leftStick {
    double kx = 0;
    double ky = 0;
    if (_isKeyDown(LogicalKeyboardKey.keyD)) kx += 1;
    if (_isKeyDown(LogicalKeyboardKey.keyA)) kx -= 1;
    if (_isKeyDown(LogicalKeyboardKey.keyW)) ky += 1;
    if (_isKeyDown(LogicalKeyboardKey.keyS)) ky -= 1;
    final x = (kx != 0 ? kx : _leftTouch.dx).clamp(-1.0, 1.0);
    final y = (ky != 0 ? ky : _leftTouch.dy).clamp(-1.0, 1.0);
    return Offset(x, y);
  }

  /// Right stick vector: x (+1 right / -1 left), y (+1 up / -1 down)
  Offset get _rightStick {
    double kx = 0;
    double ky = 0;
    if (_isKeyDown(LogicalKeyboardKey.arrowRight)) kx += 1;
    if (_isKeyDown(LogicalKeyboardKey.arrowLeft)) kx -= 1;
    if (_isKeyDown(LogicalKeyboardKey.arrowUp)) ky += 1;
    if (_isKeyDown(LogicalKeyboardKey.arrowDown)) ky -= 1;
    final x = (kx != 0 ? kx : _rightTouch.dx).clamp(-1.0, 1.0);
    final y = (ky != 0 ? ky : _rightTouch.dy).clamp(-1.0, 1.0);
    return Offset(x, y);
  }

  /// Convert stick vectors into ACFly 0x27 axes (-100..+100):
  /// +fwd = forward, +left = left, +up = climb, +yaw = CCW (turn left)
  ({int fwd, int left, int up, int yaw}) _computeAxes() {
    final ls = _leftStick;
    final rs = _rightStick;
    final double fwdNorm;
    final double upNorm;
    if (_stickMode == RcStickMode.mode2Us) {
      // 美国手 (Mode 2): 左手 W/S=油门升降 A/D=偏航转向；右手 ↑/↓=前进后退 ←/→=左右平移
      upNorm = ls.dy;
      fwdNorm = rs.dy;
    } else {
      // 日本手 (Mode 1): 左手 W/S=前进后退 A/D=偏航转向；右手 ↑/↓=油门升降 ←/→=左右平移
      fwdNorm = ls.dy;
      upNorm = rs.dy;
    }
    final leftNorm = -rs.dx; // 右摇杆向左(-dx) = +left
    final yawNorm = -ls.dx; // 左摇杆向左(-dx) = +yaw(逆时针左转)

    return (
      fwd: (fwdNorm * 100).round().clamp(-100, 100),
      left: (leftNorm * 100).round().clamp(-100, 100),
      up: (upNorm * 100).round().clamp(-100, 100),
      yaw: (yawNorm * 100).round().clamp(-100, 100),
    );
  }

  void _clearAndStop({bool notifyUi = true}) {
    final hadInput =
        _heldKeys.isNotEmpty ||
        _leftTouch != Offset.zero ||
        _rightTouch != Offset.zero ||
        _wasActiveSent;
    _heldKeys.clear();
    _leftTouch = Offset.zero;
    _rightTouch = Offset.zero;
    if (hadInput) {
      _wasActiveSent = false;
      _c.sendRcStick(
        fwd: 0,
        left: 0,
        up: 0,
        yaw: 0,
        maxXY: _gear.maxXY,
        maxZ: _gear.maxZ,
        maxYaw: _gear.maxYaw,
        active: false,
      );
    }
    if (notifyUi && mounted) {
      setState(() {});
    }
  }

  void _tickStream({bool immediate = false}) {
    final axes = _computeAxes();
    final hasStick =
        axes.fwd != 0 || axes.left != 0 || axes.up != 0 || axes.yaw != 0;
    final now = DateTime.now();
    final dtSec =
        (now.difference(_lastSendAt).inMilliseconds / 1000.0).clamp(0.015, 0.10);

    if (hasStick) {
      _lastSendAt = now;
      _wasActiveSent = true;
      _c.sendRcStick(
        fwd: axes.fwd,
        left: axes.left,
        up: axes.up,
        yaw: axes.yaw,
        maxXY: _gear.maxXY,
        maxZ: _gear.maxZ,
        maxYaw: _gear.maxYaw,
        active: true,
        dtSec: immediate ? 0.035 : dtSec,
      );
    } else if (_wasActiveSent) {
      _lastSendAt = now;
      _wasActiveSent = false;
      _c.sendRcStick(
        fwd: 0,
        left: 0,
        up: 0,
        yaw: 0,
        maxXY: _gear.maxXY,
        maxZ: _gear.maxZ,
        maxYaw: _gear.maxYaw,
        active: false,
        dtSec: dtSec,
      );
    }
  }

  bool _isRcStickKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.keyW ||
      key == LogicalKeyboardKey.keyA ||
      key == LogicalKeyboardKey.keyS ||
      key == LogicalKeyboardKey.keyD ||
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted) return false;
    final focusWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusWidget is EditableText) return false;

    final key = event.logicalKey;

    if (_isRcStickKey(key)) {
      if (event is KeyDownEvent) {
        final added = _heldKeys.add(key);
        if (added) {
          setState(() {});
          _tickStream(immediate: true);
        }
        return true;
      }
      if (event is KeyRepeatEvent) {
        return true;
      }
      if (event is KeyUpEvent) {
        if (_heldKeys.remove(key)) {
          setState(() {});
          _tickStream(immediate: true);
        }
        return true;
      }
      return true;
    }

    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.space) {
        _c.triggerRcAction('takeoff');
        return true;
      }
      if (key == LogicalKeyboardKey.keyL) {
        _clearAndStop();
        _c.triggerRcAction('land');
        return true;
      }
      if (key == LogicalKeyboardKey.keyF) {
        _clearAndStop();
        _c.triggerRcAction('flip_back');
        return true;
      }
      if (key == LogicalKeyboardKey.escape) {
        _clearAndStop();
        _c.triggerRcAction('stop');
        return true;
      }
    }
    if (event is KeyRepeatEvent || event is KeyUpEvent) {
      if (key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.keyL ||
          key == LogicalKeyboardKey.keyF ||
          key == LogicalKeyboardKey.escape) {
        return true;
      }
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_c, _c.telemetryTick]),
      builder: (context, _) {
        final screenW = MediaQuery.sizeOf(context).width;
        final compact = screenW < 700;
        final isReal = _c.isRealRcReady;
        final isConnectedLocked = _c.connected != null && !isReal;

        final alt = (_c.readings['viewAlt'] ??
                _c.readings['laserHeight'] ??
                _c.readings['pressureAltitude'] ??
                0)
            .toDouble();
        final yaw = (_c.readings['viewYaw'] ?? _c.readings['gyroZ'] ?? 0)
            .toDouble();
        final volt = (_c.readings['voltage'] ?? 0).toDouble();

        final ls = _leftStick;
        final rs = _rightStick;
        final isMode2 = _stickMode == RcStickMode.mode2Us;

        final gimbalSize = compact ? 100.0 : 124.0;

        return Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 8 : 16,
              0,
              compact ? 8 : 16,
              compact ? 8 : 14,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 740),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xF00B1B2E),
                    borderRadius: BorderRadius.circular(compact ? 16 : 20),
                    border: Border.all(
                      color: isReal
                          ? const Color(0xFF38BDF8).withValues(alpha: 0.72)
                          : const Color(0xFF64748B).withValues(alpha: 0.45),
                      width: 1.3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF020617).withValues(alpha: 0.42),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  padding: EdgeInsets.fromLTRB(
                    compact ? 10 : 14,
                    compact ? 8 : 10,
                    compact ? 10 : 14,
                    compact ? 10 : 12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Header bar: Mode badge, stick mode, speed gears, telemetry, close
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: isReal
                                  ? const Color(0xFF0EA5E9).withValues(alpha: 0.22)
                                  : isConnectedLocked
                                      ? const Color(0xFFF59E0B)
                                          .withValues(alpha: 0.22)
                                      : const Color(0xFF6366F1)
                                          .withValues(alpha: 0.24),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isReal
                                    ? const Color(0xFF38BDF8)
                                    : isConnectedLocked
                                        ? const Color(0xFFFBBF24)
                                        : const Color(0xFF818CF8),
                                width: 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.sports_esports_rounded,
                                  size: 14,
                                  color: isReal
                                      ? const Color(0xFF38BDF8)
                                      : isConnectedLocked
                                          ? const Color(0xFFFBBF24)
                                          : const Color(0xFFA5B4FC),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  isReal
                                      ? _t('实机遥控 (0x27)', 'LIVE RC (0x27)')
                                      : isConnectedLocked
                                          ? _t('已锁定·仿真遥控', 'Locked · Sim RC')
                                          : _t('3D 仿真遥控', '3D Sim RC'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: isReal
                                        ? const Color(0xFF7DD3FC)
                                        : isConnectedLocked
                                            ? const Color(0xFFFDE68A)
                                            : const Color(0xFFC7D2FE),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isConnectedLocked && !_c.deviceSecurity.locked) ...[
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () => _c.setFlightRunLocked(false),
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  _t('解锁实机', 'Unlock'),
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          // Stick mode toggle: 美国手 / 日本手
                          _SegmentedMiniToggle(
                            leftLabel: _t('美国手', 'Mode 2'),
                            rightLabel: _t('日本手', 'Mode 1'),
                            isLeftSelected: isMode2,
                            onChanged: (left) {
                              _clearAndStop();
                              setState(() {
                                _stickMode = left
                                    ? RcStickMode.mode2Us
                                    : RcStickMode.mode1Jp;
                              });
                            },
                          ),
                          const SizedBox(width: 6),
                          // 3-gear speed selector
                          if (!compact) _buildGearSelector(),
                          const Spacer(),
                          // Live compact telemetry
                          if (!compact) ...[
                            Text(
                              'H ${alt.toStringAsFixed(2)}m · ${yaw.round()}°'
                              '${volt > 0.1 ? ' · ${volt.toStringAsFixed(2)}V' : ''}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          InkWell(
                            onTap: () {
                              _clearAndStop();
                              widget.onClose();
                            },
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (compact) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            _buildGearSelector(),
                            const Spacer(),
                            Text(
                              'H ${alt.toStringAsFixed(2)}m · ${yaw.round()}°'
                              '${volt > 0.1 ? ' · ${volt.toStringAsFixed(2)}V' : ''}',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          ],
                        ),
                      ],
                      SizedBox(height: compact ? 8 : 10),
                      // Main dual-stick + center action deck
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // Left gimbal: WASD
                          _VirtualGimbal(
                            size: gimbalSize,
                            vector: ls,
                            topKey: 'W',
                            bottomKey: 'S',
                            leftKey: 'A',
                            rightKey: 'D',
                            topHint: isMode2 ? _t('升', 'Up') : _t('前', 'Fwd'),
                            bottomHint: isMode2 ? _t('降', 'Dn') : _t('后', 'Bck'),
                            leftHint: _t('左转', 'CCW'),
                            rightHint: _t('右转', 'CW'),
                            topActive: _isKeyDown(LogicalKeyboardKey.keyW) ||
                                _leftTouch.dy > 0.25,
                            bottomActive: _isKeyDown(LogicalKeyboardKey.keyS) ||
                                _leftTouch.dy < -0.25,
                            leftActive: _isKeyDown(LogicalKeyboardKey.keyA) ||
                                _leftTouch.dx < -0.25,
                            rightActive: _isKeyDown(LogicalKeyboardKey.keyD) ||
                                _leftTouch.dx > 0.25,
                            onChanged: (v) {
                              setState(() => _leftTouch = v);
                              _tickStream(immediate: true);
                            },
                            onReleased: () {
                              setState(() => _leftTouch = Offset.zero);
                              _tickStream(immediate: true);
                            },
                          ),
                          SizedBox(width: compact ? 8 : 14),
                          // Center action buttons & hint
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: compact ? 6 : 8,
                                  runSpacing: 6,
                                  children: [
                                    _RcActionPill(
                                      icon: Icons.flight_takeoff_rounded,
                                      label: _t('起飞', 'Takeoff'),
                                      shortcut: 'Space',
                                      color: const Color(0xFF0EA5E9),
                                      compact: compact,
                                      onTap: () =>
                                          _c.triggerRcAction('takeoff'),
                                    ),
                                    _RcActionPill(
                                      icon: Icons.flight_land_rounded,
                                      label: _t('降落', 'Land'),
                                      shortcut: 'L',
                                      color: const Color(0xFF10B981),
                                      compact: compact,
                                      onTap: () {
                                        _clearAndStop();
                                        _c.triggerRcAction('land');
                                      },
                                    ),
                                    _RcActionPill(
                                      icon: Icons.loop_rounded,
                                      label: _t('后空翻', 'Flip'),
                                      shortcut: 'F',
                                      color: const Color(0xFF8B5CF6),
                                      compact: compact,
                                      onTap: () {
                                        _clearAndStop();
                                        _c.triggerRcAction('flip_back');
                                      },
                                    ),
                                    _RcActionPill(
                                      icon: Icons.power_settings_new_rounded,
                                      label: _t('急停', 'STOP'),
                                      shortcut: 'Esc',
                                      color: const Color(0xFFEF4444),
                                      compact: compact,
                                      onTap: () {
                                        _clearAndStop();
                                        _c.triggerRcAction('stop');
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  isMode2
                                      ? _t(
                                          'W/S 升降 · A/D 转向 · ↑↓←→ 前后左右 · 松手自动悬停',
                                          'W/S Alt · A/D Yaw · Arrows Move · Auto-Hover on Release',
                                        )
                                      : _t(
                                          'W/S 前后 · A/D 转向 · ↑/↓ 升降 · ←/→ 左右 · 松手悬停',
                                          'W/S Pitch · A/D Yaw · Up/Dn Alt · L/R Roll',
                                        ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: compact ? 10 : 11,
                                    color: const Color(0xFF94A3B8),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(width: compact ? 8 : 14),
                          // Right gimbal: Arrow keys
                          _VirtualGimbal(
                            size: gimbalSize,
                            vector: rs,
                            topKey: '↑',
                            bottomKey: '↓',
                            leftKey: '←',
                            rightKey: '→',
                            topHint: isMode2 ? _t('前', 'Fwd') : _t('升', 'Up'),
                            bottomHint:
                                isMode2 ? _t('后', 'Bck') : _t('降', 'Dn'),
                            leftHint: _t('左移', 'Left'),
                            rightHint: _t('右移', 'Right'),
                            topActive: _isKeyDown(LogicalKeyboardKey.arrowUp) ||
                                _rightTouch.dy > 0.25,
                            bottomActive:
                                _isKeyDown(LogicalKeyboardKey.arrowDown) ||
                                    _rightTouch.dy < -0.25,
                            leftActive:
                                _isKeyDown(LogicalKeyboardKey.arrowLeft) ||
                                    _rightTouch.dx < -0.25,
                            rightActive:
                                _isKeyDown(LogicalKeyboardKey.arrowRight) ||
                                    _rightTouch.dx > 0.25,
                            onChanged: (v) {
                              setState(() => _rightTouch = v);
                              _tickStream(immediate: true);
                            },
                            onReleased: () {
                              setState(() => _rightTouch = Offset.zero);
                              _tickStream(immediate: true);
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGearSelector() {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < _kRcGears.length; i++)
            InkWell(
              onTap: () => setState(() => _gearIndex = i),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: _gearIndex == i
                      ? const Color(0xFF0EA5E9)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${_t(_kRcGears[i].labelZh, _kRcGears[i].labelEn)} ${_kRcGears[i].maxXY}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: _gearIndex == i
                        ? Colors.white
                        : const Color(0xFF94A3B8),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SegmentedMiniToggle extends StatelessWidget {
  const _SegmentedMiniToggle({
    required this.leftLabel,
    required this.rightLabel,
    required this.isLeftSelected,
    required this.onChanged,
  });

  final String leftLabel;
  final String rightLabel;
  final bool isLeftSelected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _seg(leftLabel, isLeftSelected, () => onChanged(true)),
          _seg(rightLabel, !isLeftSelected, () => onChanged(false)),
        ],
      ),
    );
  }

  Widget _seg(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF334155) : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            color: active ? Colors.white : const Color(0xFF94A3B8),
          ),
        ),
      ),
    );
  }
}

class _RcActionPill extends StatelessWidget {
  const _RcActionPill({
    required this.icon,
    required this.label,
    required this.shortcut,
    required this.color,
    required this.compact,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String shortcut;
  final Color color;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 6 : 7,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.65), width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: compact ? 14 : 15, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: compact ? 11 : 12,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    shortcut,
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFE2E8F0),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive circular dual-axis gimbal that reflects both physical key presses
/// and direct touch/mouse dragging, auto-centering on release.
class _VirtualGimbal extends StatelessWidget {
  const _VirtualGimbal({
    required this.size,
    required this.vector,
    required this.topKey,
    required this.bottomKey,
    required this.leftKey,
    required this.rightKey,
    required this.topHint,
    required this.bottomHint,
    required this.leftHint,
    required this.rightHint,
    required this.topActive,
    required this.bottomActive,
    required this.leftActive,
    required this.rightActive,
    required this.onChanged,
    required this.onReleased,
  });

  final double size;
  final Offset vector;
  final String topKey;
  final String bottomKey;
  final String leftKey;
  final String rightKey;
  final String topHint;
  final String bottomHint;
  final String leftHint;
  final String rightHint;
  final bool topActive;
  final bool bottomActive;
  final bool leftActive;
  final bool rightActive;
  final ValueChanged<Offset> onChanged;
  final VoidCallback onReleased;

  void _updateFromLocal(Offset localPos) {
    final radius = size * 0.5;
    final maxTravel = radius * 0.68;
    final dx = localPos.dx - radius;
    final dy = -(localPos.dy - radius); // screen down -> negative y
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < 4) {
      onChanged(Offset.zero);
      return;
    }
    final clampedDist = dist.clamp(0.0, maxTravel);
    final nx = (dx / dist) * (clampedDist / maxTravel);
    final ny = (dy / dist) * (clampedDist / maxTravel);
    onChanged(Offset(nx.clamp(-1.0, 1.0), ny.clamp(-1.0, 1.0)));
  }

  @override
  Widget build(BuildContext context) {
    final isMoving = vector.distanceSquared > 0.01;
    final travel = size * 0.28;
    final knobSize = size * 0.30;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (d) => _updateFromLocal(d.localPosition),
      onPanUpdate: (d) => _updateFromLocal(d.localPosition),
      onPanEnd: (_) => onReleased(),
      onPanCancel: onReleased,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Outer gimbal ring
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF1E293B).withValues(alpha: 0.92),
                    const Color(0xFF0F172A).withValues(alpha: 0.96),
                  ],
                ),
                border: Border.all(
                  color: isMoving
                      ? const Color(0xFF38BDF8)
                      : const Color(0xFF334155),
                  width: isMoving ? 1.8 : 1.2,
                ),
              ),
            ),
            // Crosshair guides
            Container(
              width: size * 0.72,
              height: 1,
              color: Colors.white.withValues(alpha: 0.08),
            ),
            Container(
              width: 1,
              height: size * 0.72,
              color: Colors.white.withValues(alpha: 0.08),
            ),
            // Directional keycap labels
            Positioned(
              top: 5,
              child: _keyBadge(topKey, topHint, topActive),
            ),
            Positioned(
              bottom: 5,
              child: _keyBadge(bottomKey, bottomHint, bottomActive),
            ),
            Positioned(
              left: 5,
              child: _keyBadge(leftKey, leftHint, leftActive),
            ),
            Positioned(
              right: 5,
              child: _keyBadge(rightKey, rightHint, rightActive),
            ),
            // Movable stick knob
            Transform.translate(
              offset: Offset(vector.dx * travel, -vector.dy * travel),
              child: Container(
                width: knobSize,
                height: knobSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: isMoving
                        ? const [Color(0xFF7DD3FC), Color(0xFF0284C7)]
                        : const [Color(0xFF64748B), Color(0xFF334155)],
                  ),
                  border: Border.all(
                    color: isMoving
                        ? Colors.white
                        : const Color(0xFF94A3B8),
                    width: 1.5,
                  ),
                  boxShadow: isMoving
                      ? [
                          BoxShadow(
                            color: const Color(0xFF38BDF8)
                                .withValues(alpha: 0.55),
                            blurRadius: 12,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _keyBadge(String keyText, String hint, bool active) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
          decoration: BoxDecoration(
            color: active
                ? const Color(0xFF0EA5E9)
                : Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            keyText,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: active ? Colors.white : const Color(0xFFCBD5E1),
              height: 1.1,
            ),
          ),
        ),
        Text(
          hint,
          style: TextStyle(
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            color: active ? const Color(0xFF7DD3FC) : const Color(0xFF64748B),
            height: 1.15,
          ),
        ),
      ],
    );
  }
}
