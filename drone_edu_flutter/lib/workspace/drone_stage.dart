import 'package:material_ui/material_ui.dart';

import 'drone_3d_arena.dart';

/// Geometric quadcopter brand mark.
class BrandQuadcopterIcon extends StatelessWidget {
  const BrandQuadcopterIcon({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _BrandQuadcopterPainter(),
    );
  }
}

class _BrandQuadcopterPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85 * s
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = Colors.white;

    canvas.drawLine(Offset(8.6 * s, 8.6 * s), Offset(15.4 * s, 15.4 * s), stroke);
    canvas.drawLine(Offset(15.4 * s, 8.6 * s), Offset(8.6 * s, 15.4 * s), stroke);

    for (final c in [
      Offset(6.2 * s, 6.2 * s),
      Offset(17.8 * s, 6.2 * s),
      Offset(6.2 * s, 17.8 * s),
      Offset(17.8 * s, 17.8 * s),
    ]) {
      canvas.drawCircle(c, 3.1 * s, stroke);
    }

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(12 * s, 12 * s), width: 5.4 * s, height: 5.4 * s),
        Radius.circular(1.6 * s),
      ),
      fill,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 3D Flight Telemetry Stage.
/// Embeds the interactive 60fps 3D Flight Arena with drag-to-orbit camera,
/// chase-cam/top-down views, 3D flight trajectory trail, live pitch/roll/yaw
/// physics, and a fullscreen 3D simulator expansion button.
class DroneTelemetryStage extends StatelessWidget {
  const DroneTelemetryStage({
    super.key,
    required this.connected,
    this.armed = false,
    required this.executing,
    this.simulating = false,
    required this.deviceName,
    required this.disconnectedLabel,
    required this.x,
    required this.y,
    required this.headingDeg,
    required this.altitude,
    this.pitchDeg = 0,
    this.rollDeg = 0,
    this.speedMs = 0,
    this.ledColor = const Color(0xFF0EA5E9),
    this.trail = const [],
    this.activeCommand,
    this.timeScale = 1.0,
    this.onTimeScaleChanged,
    this.scenePreset = ArenaScenePreset.openGrid,
    this.onScenePresetChanged,
    required this.voltage,
    required this.headingLabel,
    required this.voltageLabel,
    this.compact = false,
    this.zh = true,
    this.onExpand3D,
    this.onClearTrail,
    this.onResetSim,
  });

  final bool connected;
  final bool armed;
  final bool executing;
  final bool simulating;
  final String? deviceName;
  final String disconnectedLabel;
  final double x;
  final double y;
  final double headingDeg;
  final double altitude;
  final double pitchDeg;
  final double rollDeg;
  final double speedMs;
  final Color ledColor;
  final List<FlightPoint3D> trail;
  final String? activeCommand;
  final double timeScale;
  final ValueChanged<double>? onTimeScaleChanged;
  final ArenaScenePreset scenePreset;
  final ValueChanged<ArenaScenePreset>? onScenePresetChanged;
  final double voltage;
  final String headingLabel;
  final String voltageLabel;
  final bool compact;
  final bool zh;
  final VoidCallback? onExpand3D;
  final VoidCallback? onClearTrail;
  final VoidCallback? onResetSim;

  @override
  Widget build(BuildContext context) {
    final statusLabel = simulating
        ? (zh ? '模拟中' : 'Simulating')
        : (connected && altitude > 0.06)
        ? (zh ? '飞行中' : 'Flying')
        : (connected && armed)
        ? (zh ? '已解锁' : 'Armed')
        : executing
        ? (zh ? '执行中' : 'Running')
        : connected
        ? (zh ? '已连接' : 'Connected')
        : (zh ? '待机' : 'Standby');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Live 60fps 3D Flight Studio Viewport (single clean hairline frame, zero nested gradient boxes)
        SizedBox(
          height: compact ? 162 : 216,
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFD8E0EA), width: 1.0),
            ),
            child: Drone3DArena(
              x: x,
              y: y,
              altitude: altitude,
              headingDeg: headingDeg,
              pitchDeg: pitchDeg,
              rollDeg: rollDeg,
              speedMs: speedMs,
              connected: connected,
              armed: armed,
              executing: executing,
              simulating: simulating,
              ledColor: ledColor,
              trail: trail,
              timeScale: timeScale,
              onTimeScaleChanged: onTimeScaleChanged,
              scenePreset: scenePreset,
              onScenePresetChanged: onScenePresetChanged,
              compact: compact,
              zh: zh,
              statusLabel: statusLabel,
              activeCommand: activeCommand,
              onExpand: onExpand3D,
              onClearTrail: onClearTrail,
              onResetSim: onResetSim,
            ),
          ),
        ),
        SizedBox(height: compact ? 6 : 8),
        // Unified Telemetry Instrument Strip (X / Y / Heading)
        Container(
          padding: EdgeInsets.symmetric(vertical: compact ? 5 : 6),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: IntrinsicHeight(
            child: Row(
              children: [
                Expanded(
                  child: _MetricCell(
                    label: zh ? 'X 坐标' : 'X',
                    value: '${x.toStringAsFixed(2)} m',
                    compact: compact,
                  ),
                ),
                const VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: Color(0xFFE2E8F0),
                ),
                Expanded(
                  child: _MetricCell(
                    label: zh ? 'Y 坐标' : 'Y',
                    value: '${y.toStringAsFixed(2)} m',
                    compact: compact,
                  ),
                ),
                const VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: Color(0xFFE2E8F0),
                ),
                Expanded(
                  child: _MetricCell(
                    label: headingLabel,
                    value:
                        '${headingDeg >= 0 ? '+' : ''}${headingDeg.toStringAsFixed(0)}°',
                    compact: compact,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
    required this.label,
    required this.value,
    this.compact = false,
  });

  final String label;
  final String value;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 1.5),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 11.5 : 12.5,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF0F172A),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Clean solid engineering indicator bar for each active sensor block.
class SensorMetricTile extends StatelessWidget {
  const SensorMetricTile({
    super.key,
    required this.sensorKey,
    required this.name,
    required this.value,
    required this.unit,
  });

  final String sensorKey;
  final String name;
  final num value;
  final String unit;

  Color get _barColor => switch (sensorKey) {
    'voltage' =>
      value > 0 && value < 3.60
          ? const Color(0xFFDC2626)
          : const Color(0xFF16A34A),
    'pressureAltitude' || 'laserHeight' || 'obstacleLaser' =>
      const Color(0xFF2563EB),
    'opticalFlowX' || 'opticalFlowY' => const Color(0xFF0D9488),
    _ => const Color(0xFF475569),
  };

  double get _progress {
    final v = value.toDouble().abs();
    return switch (sensorKey) {
      'voltage' => ((value.toDouble() - 3.2) / (4.2 - 3.2)).clamp(0.0, 1.0),
      'pressureAltitude' || 'laserHeight' || 'obstacleLaser' =>
        (v / 3.0).clamp(0.0, 1.0),
      'gyroX' || 'gyroY' || 'gyroZ' => (v / 360.0).clamp(0.0, 1.0),
      'accelX' || 'accelY' || 'accelZ' => (v / 20.0).clamp(0.0, 1.0),
      _ => (v / 100.0).clamp(0.0, 1.0),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
              Text(
                '${value.toStringAsFixed(2)} $unit'.trim(),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            height: 4.5,
            decoration: BoxDecoration(
              color: const Color(0xFFE9EEF4),
              borderRadius: BorderRadius.circular(3),
            ),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: _progress.clamp(0.03, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  color: _barColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
