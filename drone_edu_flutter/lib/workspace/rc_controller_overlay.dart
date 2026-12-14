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
  _RcSpeedGear(labelZh: '低速', labelEn: 'Low', maxXY: 40, maxZ: 30, maxYaw: 35),
  _RcSpeedGear(labelZh: '中速', labelEn: 'Med', maxXY: 65, maxZ: 45, maxYaw: 55),
  _RcSpeedGear(labelZh: '高速', labelEn: 'High', maxXY: 95, maxZ: 65, maxYaw: 75),
];

/// Floating dual-stick keyboard + touch virtual RC transmitter deck.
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
  int _gearIndex = 1; // 默认中速 (65 cm/s)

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
      upNorm = ls.dy;
      fwdNorm = rs.dy;
    } else {
      fwdNorm = ls.dy;
      upNorm = rs.dy;
    }
    final leftNorm = -rs.dx;
    final yawNorm = -ls.dx;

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
      if (key == LogicalKeyboardKey.escape) {
        _clearAndStop();
        _c.triggerRcAction('stop');
        return true;
      }
    }
    if (event is KeyRepeatEvent || event is KeyUpEvent) {
      if (key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.keyL ||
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

        final statusColor = isReal
            ? const Color(0xFF16A34A)
            : isConnectedLocked
                ? const Color(0xFFD97706)
                : const Color(0xFF64748B);
        final statusText = isReal
            ? _t('实机遥控', 'Live RC')
            : isConnectedLocked
                ? _t('已锁定 · 仿真', 'Locked · Sim')
                : _t('3D 仿真遥控', '3D Sim RC');

        final gimbalWellSize = compact ? 84.0 : 104.0;

        return Focus(
          canRequestFocus: false,
          descendantsAreFocusable: false,
          child: Align(
            alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 8 : 16,
              0,
              compact ? 8 : 16,
              compact ? 8 : 14,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xF7FAFDFF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFFCBD5E1),
                      width: 1,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x1E0F172A),
                        blurRadius: 18,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Clean instrument top bar
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          compact ? 10 : 14,
                          8,
                          compact ? 6 : 10,
                          8,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              statusText,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F2942),
                              ),
                            ),
                            if (isConnectedLocked &&
                                !_c.deviceSecurity.locked) ...[
                              const SizedBox(width: 8),
                              TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  foregroundColor: const Color(0xFFB45309),
                                  backgroundColor: const Color(0xFFFEF3C7),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                onPressed: () => _c.setFlightRunLocked(false),
                                child: Text(
                                  _t('解锁实机', 'Unlock'),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 12),
                            _FlatSegmentedControl(
                              labels: [
                                _t('美国手', 'Mode 2'),
                                _t('日本手', 'Mode 1'),
                              ],
                              selectedIndex: isMode2 ? 0 : 1,
                              onChanged: (idx) {
                                _clearAndStop();
                                setState(() {
                                  _stickMode = idx == 0
                                      ? RcStickMode.mode2Us
                                      : RcStickMode.mode1Jp;
                                });
                              },
                            ),
                            if (!compact) ...[
                              const SizedBox(width: 8),
                              _FlatSegmentedControl(
                                labels: [
                                  for (final g in _kRcGears)
                                    _t(g.labelZh, g.labelEn),
                                ],
                                selectedIndex: _gearIndex,
                                onChanged: (idx) =>
                                    setState(() => _gearIndex = idx),
                              ),
                            ],
                            const Spacer(),
                            if (!compact) ...[
                              Text(
                                '${_t('高度', 'Alt')} ${alt.toStringAsFixed(2)}m   '
                                '${_t('航向', 'Yaw')} ${yaw.round()}°'
                                '${volt > 0.1 ? '   ${volt.toStringAsFixed(2)}V' : ''}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                  color: Color(0xFF475569),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              tooltip: _t('关闭遥控器', 'Close RC'),
                              onPressed: () {
                                _clearAndStop();
                                widget.onClose();
                              },
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: Color(0xFFE2E8F0)),
                      if (compact)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                          child: Row(
                            children: [
                              _FlatSegmentedControl(
                                labels: [
                                  for (final g in _kRcGears)
                                    _t(g.labelZh, g.labelEn),
                                ],
                                selectedIndex: _gearIndex,
                                onChanged: (idx) =>
                                    setState(() => _gearIndex = idx),
                              ),
                              const Spacer(),
                              Text(
                                '${alt.toStringAsFixed(2)}m · ${yaw.round()}°'
                                '${volt > 0.1 ? ' · ${volt.toStringAsFixed(2)}V' : ''}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ],
                          ),
                        ),
                      // Main dual-stick + center controls
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          compact ? 10 : 18,
                          compact ? 8 : 12,
                          compact ? 10 : 18,
                          compact ? 10 : 12,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Left Stick (WASD)
                            _HardwareGimbalCluster(
                              wellSize: gimbalWellSize,
                              compact: compact,
                              vector: ls,
                              caption: isMode2
                                  ? _t('升降 / 转向', 'Throttle / Yaw')
                                  : _t('前后 / 转向', 'Pitch / Yaw'),
                              topKey: 'W',
                              bottomKey: 'S',
                              leftKey: 'A',
                              rightKey: 'D',
                              topActive: _isKeyDown(LogicalKeyboardKey.keyW) ||
                                  _leftTouch.dy > 0.25,
                              bottomActive:
                                  _isKeyDown(LogicalKeyboardKey.keyS) ||
                                      _leftTouch.dy < -0.25,
                              leftActive: _isKeyDown(LogicalKeyboardKey.keyA) ||
                                  _leftTouch.dx < -0.25,
                              rightActive:
                                  _isKeyDown(LogicalKeyboardKey.keyD) ||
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
                            SizedBox(width: compact ? 8 : 16),
                            // Center flight control buttons
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Wrap(
                                    alignment: WrapAlignment.center,
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      _DeckActionButton(
                                        label: _t('起飞', 'Takeoff'),
                                        keyHint: compact ? null : 'Space',
                                        style: _DeckButtonStyle.primary,
                                        compact: compact,
                                        onPressed: () =>
                                            _c.triggerRcAction('takeoff'),
                                      ),
                                      _DeckActionButton(
                                        label: _t('降落', 'Land'),
                                        keyHint: compact ? null : 'L',
                                        style: _DeckButtonStyle.secondary,
                                        compact: compact,
                                        onPressed: () {
                                          _clearAndStop();
                                          _c.triggerRcAction('land');
                                        },
                                      ),
                                      _DeckActionButton(
                                        label: _t('急停', 'STOP'),
                                        keyHint: compact ? null : 'Esc',
                                        style: _DeckButtonStyle.danger,
                                        compact: compact,
                                        onPressed: () {
                                          _clearAndStop();
                                          _c.triggerRcAction('stop');
                                        },
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    _t(
                                      '当前限速 ${_gear.maxXY} cm/s · 松键原地悬停 · 长按${isMode2 ? ' S ' : ' ↓ '}触地上锁',
                                      'Speed ${_gear.maxXY} cm/s · Release to hover · Hold ${isMode2 ? 'S' : 'Down'} to disarm',
                                    ),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: compact ? 10 : 11,
                                      color: const Color(0xFF64748B),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(width: compact ? 8 : 16),
                            // Right Stick (Arrows)
                            _HardwareGimbalCluster(
                              wellSize: gimbalWellSize,
                              compact: compact,
                              vector: rs,
                              caption: isMode2
                                  ? _t('前后 / 左右', 'Pitch / Roll')
                                  : _t('升降 / 左右', 'Throttle / Roll'),
                              topKey: '↑',
                              bottomKey: '↓',
                              leftKey: '←',
                              rightKey: '→',
                              topActive:
                                  _isKeyDown(LogicalKeyboardKey.arrowUp) ||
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
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        );
      },
    );
  }
}

class _FlatSegmentedControl extends StatelessWidget {
  const _FlatSegmentedControl({
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF4F8),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++)
            InkWell(
              onTap: () => onChanged(i),
              borderRadius: BorderRadius.circular(5),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: selectedIndex == i ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  boxShadow: selectedIndex == i
                      ? const [
                          BoxShadow(
                            color: Color(0x140F172A),
                            blurRadius: 2,
                            offset: Offset(0, 1),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight:
                        selectedIndex == i ? FontWeight.w700 : FontWeight.w500,
                    color: selectedIndex == i
                        ? const Color(0xFF0F2942)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

enum _DeckButtonStyle { primary, secondary, danger }

class _DeckActionButton extends StatelessWidget {
  const _DeckActionButton({
    required this.label,
    required this.keyHint,
    required this.style,
    required this.compact,
    required this.onPressed,
  });

  final String label;
  final String? keyHint;
  final _DeckButtonStyle style;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final bg = switch (style) {
      _DeckButtonStyle.primary => const Color(0xFF0284C7),
      _DeckButtonStyle.secondary => Colors.white,
      _DeckButtonStyle.danger => const Color(0xFFDC2626),
    };
    final fg = switch (style) {
      _DeckButtonStyle.primary => Colors.white,
      _DeckButtonStyle.secondary => const Color(0xFF0F2942),
      _DeckButtonStyle.danger => Colors.white,
    };
    final border = switch (style) {
      _DeckButtonStyle.primary => const Color(0xFF0284C7),
      _DeckButtonStyle.secondary => const Color(0xFFCBD5E1),
      _DeckButtonStyle.danger => const Color(0xFFDC2626),
    };

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 11 : 14,
            vertical: compact ? 7 : 8,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: compact ? 12 : 12.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              if (keyHint != null) ...[
                const SizedBox(width: 6),
                Text(
                  keyHint!,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: style == _DeckButtonStyle.secondary
                        ? const Color(0xFF64748B)
                        : Colors.white.withValues(alpha: 0.78),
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

/// Physical-style circular gimbal well surrounded by crisp tactile keycaps.
class _HardwareGimbalCluster extends StatelessWidget {
  const _HardwareGimbalCluster({
    required this.wellSize,
    required this.compact,
    required this.vector,
    required this.caption,
    required this.topKey,
    required this.bottomKey,
    required this.leftKey,
    required this.rightKey,
    required this.topActive,
    required this.bottomActive,
    required this.leftActive,
    required this.rightActive,
    required this.onChanged,
    required this.onReleased,
  });

  final double wellSize;
  final bool compact;
  final Offset vector;
  final String caption;
  final String topKey;
  final String bottomKey;
  final String leftKey;
  final String rightKey;
  final bool topActive;
  final bool bottomActive;
  final bool leftActive;
  final bool rightActive;
  final ValueChanged<Offset> onChanged;
  final VoidCallback onReleased;

  void _updateFromLocal(Offset localPos) {
    final radius = wellSize * 0.5;
    final maxTravel = radius * 0.72;
    final dx = localPos.dx - radius;
    final dy = -(localPos.dy - radius);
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
    final keySize = compact ? 20.0 : 22.0;
    final gap = compact ? 4.0 : 5.0;
    final totalSize = wellSize + (keySize + gap) * 2;
    final travel = wellSize * 0.30;
    final stickCapSize = wellSize * 0.34;
    final isMoving = vector.distanceSquared > 0.01;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: totalSize,
          height: totalSize,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Directional keycaps cleanly outside the gimbal well
              Positioned(
                top: 0,
                child: _KeyCap(
                  label: topKey,
                  size: keySize,
                  active: topActive,
                ),
              ),
              Positioned(
                bottom: 0,
                child: _KeyCap(
                  label: bottomKey,
                  size: keySize,
                  active: bottomActive,
                ),
              ),
              Positioned(
                left: 0,
                child: _KeyCap(
                  label: leftKey,
                  size: keySize,
                  active: leftActive,
                ),
              ),
              Positioned(
                right: 0,
                child: _KeyCap(
                  label: rightKey,
                  size: keySize,
                  active: rightActive,
                ),
              ),
              // Interactive gimbal well
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) => _updateFromLocal(d.localPosition),
                onPanUpdate: (d) => _updateFromLocal(d.localPosition),
                onPanEnd: (_) => onReleased(),
                onPanCancel: onReleased,
                child: SizedBox(
                  width: wellSize,
                  height: wellSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(
                        size: Size.square(wellSize),
                        painter: _GimbalWellPainter(
                          vector: vector,
                          travel: travel,
                          active: isMoving,
                        ),
                      ),
                      // Machined matte thumb-stick cap
                      Transform.translate(
                        offset: Offset(vector.dx * travel, -vector.dy * travel),
                        child: Container(
                          width: stickCapSize,
                          height: stickCapSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isMoving
                                ? const Color(0xFF0284C7)
                                : const Color(0xFF334155),
                            border: Border.all(
                              color: isMoving
                                  ? const Color(0xFF0369A1)
                                  : const Color(0xFF1E293B),
                              width: 1.5,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x330F172A),
                                blurRadius: 5,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Center(
                            child: Container(
                              width: stickCapSize * 0.48,
                              height: stickCapSize * 0.48,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.35),
                                  width: 1,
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
            ],
          ),
        ),
        const SizedBox(height: 5),
        Text(
          caption,
          style: TextStyle(
            fontSize: compact ? 10 : 11,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF475569),
          ),
        ),
      ],
    );
  }
}

class _GimbalWellPainter extends CustomPainter {
  const _GimbalWellPainter({
    required this.vector,
    required this.travel,
    required this.active,
  });

  final Offset vector;
  final double travel;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Matte recessed gimbal bowl
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = const Color(0xFFEFF4F8),
    );
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..color = active ? const Color(0xFF94A3B8) : const Color(0xFFCBD5E1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Subtle calibration ring & axis crosshair
    final guidePaint = Paint()
      ..color = const Color(0xFFD5E1EC)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(center, radius * 0.52, guidePaint);
    canvas.drawLine(
      Offset(center.dx - radius * 0.78, center.dy),
      Offset(center.dx + radius * 0.78, center.dy),
      guidePaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - radius * 0.78),
      Offset(center.dx, center.dy + radius * 0.78),
      guidePaint,
    );

    // Center pivot dot & stick shaft line when deflected
    if (active) {
      final tip = Offset(
        center.dx + vector.dx * travel,
        center.dy - vector.dy * travel,
      );
      canvas.drawLine(
        center,
        tip,
        Paint()
          ..color = const Color(0xFF64748B)
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawCircle(
      center,
      2.5,
      Paint()..color = const Color(0xFF94A3B8),
    );
  }

  @override
  bool shouldRepaint(_GimbalWellPainter old) =>
      old.vector != vector || old.active != active || old.travel != travel;
}

class _KeyCap extends StatelessWidget {
  const _KeyCap({
    required this.label,
    required this.size,
    required this.active,
  });

  final String label;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? const Color(0xFF0284C7) : Colors.white,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: active ? const Color(0xFF0369A1) : const Color(0xFFCBD5E1),
          width: 1,
        ),
        boxShadow: active
            ? null
            : const [
                BoxShadow(
                  color: Color(0xFFCBD5E1),
                  offset: Offset(0, 1.5),
                  blurRadius: 0,
                ),
              ],
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: active ? Colors.white : const Color(0xFF334155),
          height: 1.0,
        ),
      ),
    );
  }
}
