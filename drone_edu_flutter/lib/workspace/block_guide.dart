import 'package:material_ui/material_ui.dart';

class BlockGuideItem {
  const BlockGuideItem({
    required this.category,
    required this.nameZh,
    required this.nameEn,
    required this.paramsZh,
    required this.paramsEn,
    required this.rangeZh,
    required this.rangeEn,
    required this.tipZh,
    required this.tipEn,
  });

  final String category; // 'action' | 'setting' | 'sensor' | 'event'
  final String nameZh;
  final String nameEn;
  final String paramsZh;
  final String paramsEn;
  final String rangeZh;
  final String rangeEn;
  final String tipZh;
  final String tipEn;
}

const List<BlockGuideItem> kBlockGuideItems = [
  BlockGuideItem(
    category: 'action',
    nameZh: '无人机解锁怠速',
    nameEn: 'Unlock Drone Idle',
    paramsZh: '无参数',
    paramsEn: 'None',
    rangeZh: '起飞前可选热机',
    rangeEn: 'Optional before takeoff',
    tipZh: '电机解锁进入低速怠速，不离地，适合检查旋翼转向与电池接触。',
    tipEn: 'Arms motors at idle speed on the ground before liftoff.',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '起飞',
    nameEn: 'Take Off',
    paramsZh: '高度 (cm)',
    paramsEn: 'Height (cm)',
    rangeZh: '建议 50–200 cm · 飞控限高 300 cm',
    rangeEn: 'Recommended 50–200 cm · Max 300 cm',
    tipZh: '真机起飞前需保证电量 ≥ 3.55V；超过 300 cm 会被飞控自动限高。',
    tipEn: 'Requires battery >= 3.55V; firmware clamps height to 300 cm.',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '移动',
    nameEn: 'Move',
    paramsZh: '方向（前/后/左/右/上/下）、距离 (cm)',
    paramsEn: 'Direction, Distance (cm)',
    rangeZh: '建议 20–300 cm · 单次协议上限 65535 cm',
    rangeEn: 'Recommended 20–300 cm · Max 65535 cm',
    tipZh: '按机头当前朝向移动；真机必须先执行「起飞」后才能水平飞行。',
    tipEn: 'Moves relative to current drone nose heading after takeoff.',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '旋转',
    nameEn: 'Rotate',
    paramsZh: '方向（顺时针/逆时针）、角度 (°)',
    paramsEn: 'Direction (CW/CCW), Angle (°)',
    rangeZh: '常用 0–360° · 偏航速度 56°/s',
    rangeEn: 'Typical 0–360° · Yaw rate 56°/s',
    tipZh: '原地改变机头航向，正俯视顺时针为向右转、逆时针为向左转。',
    tipEn: 'Rotates yaw in place (CW turns right, CCW turns left from above).',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '降落 / 急停',
    nameEn: 'Land / Emergency Stop',
    paramsZh: '降落速度 (cm/s)',
    paramsEn: 'Landing speed (cm/s)',
    rangeZh: '降落建议 20–50 cm/s（默认 30）；急停 80 cm/s',
    rangeEn: 'Land 20–50 cm/s (default 30); E-Stop 80 cm/s',
    tipZh: '任务末尾建议放置「降落」；遇突发情况随时点击界面红色「急停」。',
    tipEn: 'Always end flight programs with Land; use E-Stop for emergencies.',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '定点当前标签 / 位置高度',
    nameEn: 'Fixed Point Tag / Position Height',
    paramsZh: '目标高度 (cm)',
    paramsEn: 'Target Height (cm)',
    rangeZh: '30–300 cm',
    rangeEn: '30–300 cm',
    tipZh: '配合 OpenMV 标签识别或在当前位置定高悬停对准，需室内光线良好。',
    tipEn: 'Holds fixed height over detected tag or current position.',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '循线飞行 / 巡线停止',
    nameEn: 'Line Following / Stop',
    paramsZh: '方向（前/后/左/右）',
    paramsEn: 'Direction (Front/Back/Left/Right)',
    rangeZh: '需先切换 OpenMV 至循线模式',
    rangeEn: 'Switch OpenMV to Line Following mode first',
    tipZh: '开启视觉循线任务后，可使用「巡线停止」退出并悬停。',
    tipEn: 'Follows high-contrast ground lines using OpenMV.',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '二维码校准偏移 / 距离偏移',
    nameEn: 'QR Calibration Offset / Distance Offset',
    paramsZh: 'X/Y 偏移 (cm) 或 方向+偏长/偏短',
    paramsEn: 'X/Y offset (cm) or Axis + Long/Short',
    rangeZh: '支持正负值（0 为不偏移）',
    rangeEn: 'Signed values in cm (0 = neutral)',
    tipZh: '微调相机相对机心的安装误差：X 正向右、Y 正向前。',
    tipEn: 'Compensates camera mounting offset (+X right, +Y forward).',
  ),
  BlockGuideItem(
    category: 'action',
    nameZh: '控制无人机舵机 / 发射红外数据',
    nameEn: 'Servo Control / Emit IR Data',
    paramsZh: '舵机角度 (°) / 4 字节数据',
    paramsEn: 'Servo Angle (°) / 4 Data Bytes',
    rangeZh: '舵机 0–180° · 红外单字节 0–255',
    rangeEn: 'Servo 0–180° · IR bytes 0–255',
    tipZh: '用于挂载投掷机构（舵机）或触发场地红外接收靶标。',
    tipEn: 'Controls payload release servo or infrared beacon emitter.',
  ),
  BlockGuideItem(
    category: 'setting',
    nameZh: '设置速度',
    nameEn: 'Set Speed',
    paramsZh: '飞行速度 (1–100)',
    paramsEn: 'Flight Speed (1–100)',
    rangeZh: '飞控默认 30 cm/s · 室内建议 20–60',
    rangeEn: 'Default 30 cm/s · Indoor 20–60',
    tipZh: '速度越大惯性与制动距离越大，小场地建议保持 30–50 cm/s。',
    tipEn: 'Higher speed increases braking distance; keep 30–50 indoors.',
  ),
  BlockGuideItem(
    category: 'setting',
    nameZh: '设置飞机大灯 RGB',
    nameEn: 'Set Aircraft Light RGB',
    paramsZh: 'R、G、B 通道值',
    paramsEn: 'R, G, B channels',
    rangeZh: '每通道 0–255',
    rangeEn: '0–255 per channel',
    tipZh: '例如红 (255,0,0)、绿 (0,255,0)、蓝 (0,120,255)；发送时自动映射为飞控 0–100% 亮度，地面与飞行中均可控制。',
    tipEn: 'Auto-maps 0–255 RGB to the firmware 0–100% LED brightness scale.',
  ),
  BlockGuideItem(
    category: 'setting',
    nameZh: '切换 OpenMV 模式 / LAB 阈值',
    nameEn: 'OpenMV Mode / LAB Threshold',
    paramsZh: '模式下拉选择 / 阈值参数',
    paramsEn: 'Vision mode / threshold',
    rangeZh: '常规 / 二维码 / 颜色定位 / 循线等',
    rangeEn: 'Normal / QR / Color / Line Following',
    tipZh: '执行视觉任务（二维码、循线、色块）前需先切换到对应模式。',
    tipEn: 'Switch vision mode before running QR, color, or line blocks.',
  ),
  BlockGuideItem(
    category: 'sensor',
    nameZh: '电压 / 定高激光 / 气压 / 避障',
    nameEn: 'Voltage / Laser / Pressure / Obstacle',
    paramsZh: '拖入画布自动显示实时数值',
    paramsEn: 'Drag to workspace to monitor live',
    rangeZh: '满电 ~4.15V · 低电告警 3.55V · 高度单位 m',
    rangeEn: 'Full ~4.15V · Low 3.55V · Height in meters',
    tipZh: '可在条件积木中读取传感器做闭环判断（如高度 > 1.5m 时降落）。',
    tipEn: 'Use inside logic/if blocks for autonomous closed-loop control.',
  ),
  BlockGuideItem(
    category: 'sensor',
    nameZh: '光流 X/Y & 陀螺仪 / 加速度计',
    nameEn: 'Optical Flow X/Y & Gyro / Accel',
    paramsZh: '只读实时遥测积木',
    paramsEn: 'Read-only live telemetry blocks',
    rangeZh: '光流 X/Y (m) · 陀螺仪 Z 即航向角 (°)',
    rangeEn: 'Flow X/Y (m) · Gyro Z = heading (°)',
    tipZh: '室内光流依赖地面纹理，避免在纯白反光地板上飞行。',
    tipEn: 'Optical flow tracks ground texture; avoid glossy featureless floors.',
  ),
  BlockGuideItem(
    category: 'event',
    nameZh: '当按下按键（空格 / 方向键 / A B C）',
    nameEn: 'When Key Pressed (Space / Arrows / A B C)',
    paramsZh: '按键选择下拉框',
    paramsEn: 'Key dropdown',
    rangeZh: '桌面支持物理键盘 · 手机支持虚拟按键条',
    rangeEn: 'Physical keyboard on desktop · Virtual bar on mobile',
    tipZh: '独立事件入口，支持连续按键飞行（保持当前悬停高度与坐标），急停/降落按键可立即中断当前动作。',
    tipEn: 'Independent event stack supporting continuous multi-key flight without resetting altitude.',
  ),
  BlockGuideItem(
    category: 'event',
    nameZh: '等待按下 [按键]（过程内事件）',
    nameEn: 'Wait Until Key Pressed (In-Process Event)',
    paramsZh: '按键选择下拉框',
    paramsEn: 'Key dropdown',
    rangeZh: '可拼接在任意程序或循环中间',
    rangeEn: 'Snaps inside any sequence or loop',
    tipZh: '可放在起飞、巡航等过程中，飞机悬停等待指定按键触发后继续执行后续积木（真机与 3D 模拟均支持）。',
    tipEn: 'Holds hover mid-program until the selected key is pressed, then continues.',
  ),
  BlockGuideItem(
    category: 'event',
    nameZh: '按键被按下 [按键]（条件布尔值）',
    nameEn: 'Key Is Pressed (Boolean)',
    paramsZh: '按键选择下拉框',
    paramsEn: 'Key dropdown',
    rangeZh: '返回 true / false，可拼入「如果」「重复直到」',
    rangeEn: 'Returns true/false for If or Repeat-Until blocks',
    tipZh: '在循环或条件分支中实时检测指定按键是否正被按下，实现自定义交互逻辑。',
    tipEn: 'Checks live key press state inside loops or conditionals.',
  ),
  BlockGuideItem(
    category: 'event',
    nameZh: '等待',
    nameEn: 'Wait',
    paramsZh: '时长 (秒)',
    paramsEn: 'Duration (seconds)',
    rangeZh: '0.1–60 s（支持小数如 0.5）',
    rangeEn: '0.1–60 s (decimals supported)',
    tipZh: '让飞机原地悬停指定时间，常用于动作间稳定姿态或灯光展示。',
    tipEn: 'Holds hover in place between maneuvers.',
  ),
];

class BlockGuideDialog extends StatefulWidget {
  const BlockGuideDialog({super.key, required this.zh});

  final bool zh;

  @override
  State<BlockGuideDialog> createState() => _BlockGuideDialogState();
}

class _BlockGuideDialogState extends State<BlockGuideDialog> {
  String _category = 'all';
  String _query = '';

  String _t(String zh, String en) => widget.zh ? zh : en;

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = kBlockGuideItems.where((item) {
      if (_category != 'all' && item.category != _category) return false;
      if (q.isEmpty) return true;
      return item.nameZh.toLowerCase().contains(q) ||
          item.nameEn.toLowerCase().contains(q) ||
          item.tipZh.toLowerCase().contains(q) ||
          item.tipEn.toLowerCase().contains(q) ||
          item.rangeZh.toLowerCase().contains(q);
    }).toList();

    final cats = [
      ('all', _t('全部', 'All')),
      ('action', _t('无人机动作', 'Actions')),
      ('setting', _t('设置', 'Settings')),
      ('sensor', _t('传感器', 'Sensors')),
      ('event', _t('事件/控制', 'Events')),
    ];

    final size = MediaQuery.sizeOf(context);
    final isLandscapeTight = size.height < 500;
    final isNarrow = size.width < 520;
    final modalW = (size.width * (isLandscapeTight || isNarrow ? 0.94 : 0.78))
        .clamp(300.0, 720.0);
    final modalH = (size.height * (isLandscapeTight ? 0.92 : 0.80))
        .clamp(250.0, 560.0);

    final searchField = TextField(
      onChanged: (v) => setState(() => _query = v),
      style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F2942)),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        filled: true,
        fillColor: Colors.white,
        prefixIcon: const Icon(Icons.search_rounded, size: 17),
        prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 30),
        hintText: _t('搜索积木、限高、舵机、速度…', 'Search blocks or parameters…'),
        hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xFFBAE6FD)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xFFBAE6FD)),
        ),
      ),
    );

    final categoryRow = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (id, label) in cats)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                showCheckmark: false,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                label: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _category == id
                        ? Colors.white
                        : const Color(0xFF0369A1),
                  ),
                ),
                selected: _category == id,
                selectedColor: const Color(0xFF0284C7),
                backgroundColor: const Color(0xFFE0F2FE),
                side: BorderSide.none,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _category = id),
              ),
            ),
        ],
      ),
    );

    Widget buildCard(BlockGuideItem item) => Container(
      padding: EdgeInsets.all(isLandscapeTight ? 8 : 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFD5ECF9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                widget.zh ? item.nameZh : item.nameEn,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: Color(0xFF0F2942),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFE0F2FE),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  widget.zh ? item.paramsZh : item.paramsEn,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0369A1),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${_t('安全范围：', 'Range: ')}${widget.zh ? item.rangeZh : item.rangeEn}',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0284C7),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            widget.zh ? item.tipZh : item.tipEn,
            style: const TextStyle(
              fontSize: 11.5,
              color: Color(0xFF475569),
              height: 1.35,
            ),
          ),
        ],
      ),
    );

    return Dialog(
      backgroundColor: const Color(0xFFF8FCFF),
      insetPadding: EdgeInsets.all(isLandscapeTight || isNarrow ? 8 : 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: modalW,
        height: modalH,
        child: Padding(
          padding: EdgeInsets.all(isLandscapeTight ? 10 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Compact header row (in landscape, search box sits inline in the header!)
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
                      Icons.help_outline_rounded,
                      size: 16,
                      color: Color(0xFF0284C7),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    flex: isLandscapeTight ? 0 : 1,
                    child: Text(
                      _t('积木参数与安全范围手册', 'Block Parameters & Safe Ranges'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isLandscapeTight ? 14 : 15.5,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF0F2942),
                      ),
                    ),
                  ),
                  if (isLandscapeTight && !isNarrow) ...[
                    const SizedBox(width: 10),
                    Expanded(child: searchField),
                  ],
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: Text(_t('关闭', 'Close')),
                  ),
                ],
              ),
              if (!isLandscapeTight || isNarrow) ...[
                const SizedBox(height: 8),
                searchField,
              ],
              const SizedBox(height: 7),
              categoryRow,
              const SizedBox(height: 7),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          _t('没有匹配的积木说明', 'No matching blocks'),
                          style: const TextStyle(color: Color(0xFF64748B)),
                        ),
                      )
                    : (modalW >= 580 && isLandscapeTight)
                    ? ListView.separated(
                        itemCount: (filtered.length / 2).ceil(),
                        separatorBuilder: (_, _) => const SizedBox(height: 7),
                        itemBuilder: (context, rowIndex) {
                          final left = filtered[rowIndex * 2];
                          final rightIdx = rowIndex * 2 + 1;
                          final right = rightIdx < filtered.length
                              ? filtered[rightIdx]
                              : null;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: buildCard(left)),
                              const SizedBox(width: 7),
                              Expanded(
                                child: right != null
                                    ? buildCard(right)
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          );
                        },
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 7),
                        itemBuilder: (context, index) =>
                            buildCard(filtered[index]),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
