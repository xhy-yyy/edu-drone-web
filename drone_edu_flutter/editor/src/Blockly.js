// src/composables/Blockly.js [最终完整版]

import { t, locale } from './locale.js';
import { lineLabDefaults, lineLabKeys } from './vision.js';
import { TEMPLATE_WORKSPACES } from './templates.js';
import { installCustomDialogs, closeActiveDialog, openKeyPickerModal } from './dialogs.js';
import {
  CUSTOM_KEY_SENTINEL,
  formatKeyDisplayLabel,
  getPresetKeyOptions,
  normalizeKeyValue,
} from './keys.js';
import * as Blockly from 'blockly/core';
import { javascriptGenerator, Order } from 'blockly/javascript';
import 'blockly/blocks';
import 'blockly/javascript';
import * as ZhHans from 'blockly/msg/zh-hans';
import * as En from 'blockly/msg/en';
import { serialization } from 'blockly/core';

// Flight blocks await their commands. Blockly's stock procedures are
// synchronous, so procedure bodies and calls must also be generated as async.
for (const type of ['procedures_defnoreturn', 'procedures_defreturn']) {
  const generate = javascriptGenerator.forBlock[type];
  javascriptGenerator.forBlock[type] = (block, generator) => {
    const result = generate(block, generator);
    const definition = '%' + generator.getProcedureName(block.getFieldValue('NAME'));
    generator.definitions_[definition] =
      generator.definitions_[definition].replace(/(^|\n)function /, '$1async function ');
    return result;
  };
}
const generateProcedureCall = javascriptGenerator.forBlock.procedures_callreturn;
javascriptGenerator.forBlock.procedures_callreturn = (block, generator) => {
  const [code] = generateProcedureCall(block, generator);
  return [`(await ${code})`, Order.ATOMIC];
};

// --- 模块内部状态和定义 ---

const blocklyWorkspace = { value: null };
const AUTOSAVE_KEY = 'edu_drone_blockly_autosave_v1';

// Note: Block definitions now use translation keys that will be resolved dynamically
const droneBlockDefinitions = [
  // 基础飞行动作：按真实飞行流程排列（解锁 → 起飞 → 移动 → 旋转 → 降落 → 急停）
  { id: 'unlock_drone', nameKey: 'blockly.unlockDrone', category: '动作', color: '#865b1d', inputs: [] },
  { id: 'take_off', nameKey: 'blockly.takeOff', category: '动作', color: '#4CAF50', inputs: [{ key: 'HEIGHT', labelKey: 'blockly.height', type: 'number', value: 100 }] },
  { id: 'fly_direction', nameKey: 'blockly.flyDirection', category: '动作', color: '#2196F3', inputs: [ { key: 'DIRECTION', labelKey: 'blockly.direction', type: 'select', value: 'forward', options: [{ value: 'forward', labelKey: 'blockly.forward' }, { value: 'backward', labelKey: 'blockly.backward' }, { value: 'left', labelKey: 'blockly.left' }, { value: 'right', labelKey: 'blockly.right' }, { value: 'up', labelKey: 'blockly.up' }, { value: 'down', labelKey: 'blockly.down' }] }, { key: 'DISTANCE', labelKey: 'blockly.distance', type: 'number', value: 50 } ] },
  { id: 'rotate_drone', nameKey: 'blockly.rotateDrone', category: '动作', color: '#9C27B0', inputs: [ { key: 'DIRECTION', labelKey: 'blockly.direction', type: 'select', value: 'clockwise', options: [{ value: 'clockwise', labelKey: 'blockly.clockwise' }, { value: 'counterclockwise', labelKey: 'blockly.counterclockwise' }] }, { key: 'ANGLE', labelKey: 'blockly.angle', type: 'number', value: 90 } ] },
  { id: 'land_drone', nameKey: 'blockly.landDrone', category: '动作', color: '#FF9800', inputs: [{ key: 'SPEED', labelKey: 'blockly.speed', type: 'number', value: 30 }] },
  { id: 'emergency_stop', nameKey: 'blockly.emergencyStop', category: '动作', color: '#F44336', inputs: [] },
  // 特技动作：优先使用 0x2A 机载 50Hz 连续闭环轨迹（平滑无停顿），旧固件自动降级 0x24/0x25/0x26（真机 + 3D 模拟全支持）
  {
    id: 'stunt_circle',
    nameKey: 'blockly.stuntCircle',
    category: '特技',
    color: '#8B5CF6',
    descZh: '○ 轨迹：向前切出，顺时针绕右侧（或逆时针绕左侧）画整圆回原点 · 需 2×半径 净空',
    descEn: '○ Path: Sweeps forward into a full CW (right) or CCW (left) circle back to start',
    inputs: [
      { key: 'DIRECTION', labelKey: 'blockly.direction', type: 'select', value: 'clockwise', options: [{ value: 'clockwise', labelKey: 'blockly.clockwise' }, { value: 'counterclockwise', labelKey: 'blockly.counterclockwise' }] },
      { key: 'RADIUS', labelKey: 'blockly.radiusCm', type: 'number', value: 60 },
    ],
  },
  {
    id: 'stunt_figure_eight',
    nameKey: 'blockly.stuntFigureEight',
    category: '特技',
    color: '#7C3AED',
    descZh: '∞ 轨迹：先向右绕顺时针圆回中心，再向左绕逆时针圆成「8」字回原点 · 左右各需 2×半径',
    descEn: '∞ Path: Clockwise right loop back to center, then CCW left loop forming a figure-8',
    inputs: [{ key: 'RADIUS', labelKey: 'blockly.radiusCm', type: 'number', value: 50 }],
  },
  {
    id: 'stunt_wave',
    nameKey: 'blockly.stuntWave',
    category: '特技',
    color: '#6366F1',
    descZh: '∿ 轨迹：向前直飞同时先升后降成正弦波浪弧线，末段平稳回到原高度',
    descEn: '∿ Path: Flies forward along a sine wave (climb crest → dip trough → return level)',
    inputs: [
      { key: 'DISTANCE', labelKey: 'blockly.distance', type: 'number', value: 120 },
      { key: 'HEIGHT', labelKey: 'blockly.waveHeightCm', type: 'number', value: 30 },
    ],
  },
  {
    id: 'stunt_helix',
    nameKey: 'blockly.stuntHelix',
    category: '特技',
    color: '#9333EA',
    descZh: '⟳ 轨迹：边绕右侧圆周盘旋边同步爬升或下降，形成立体弹簧螺旋轨迹',
    descEn: '⟳ Path: Circles around the right while smoothly climbing/descending in a 3D helix',
    inputs: [
      { key: 'DIRECTION', labelKey: 'blockly.direction', type: 'select', value: 'up', options: [{ value: 'up', labelKey: 'blockly.climbUp' }, { value: 'down', labelKey: 'blockly.descendDown' }] },
      { key: 'RADIUS', labelKey: 'blockly.radiusCm', type: 'number', value: 50 },
      { key: 'HEIGHT', labelKey: 'blockly.helixHeightCm', type: 'number', value: 60 },
    ],
  },
  {
    id: 'stunt_diamond',
    nameKey: 'blockly.stuntDiamond',
    category: '特技',
    color: '#A855F7',
    descZh: '◇ 轨迹：机头朝向不变，按「右前 → 左前 → 左后 → 右后」45° 斜线飞出菱形回原点',
    descEn: '◇ Path: Fixed heading, 4 crisp 45° diagonal legs (FR → FL → BL → BR) back to start',
    inputs: [{ key: 'SIZE', labelKey: 'blockly.sideLengthCm', type: 'number', value: 60 }],
  },
  {
    id: 'stunt_spin_show',
    nameKey: 'blockly.stuntSpinShow',
    category: '特技',
    color: '#EC4899',
    descZh: '✦ 轨迹：原地悬停连续旋转 N 圈，每转 90° 自动切换七彩大灯，不偏离原位',
    descEn: '✦ Path: Hovers in place spinning N full turns while cycling RGB LEDs every 90°',
    inputs: [{ key: 'TURNS', labelKey: 'blockly.turnsCount', type: 'number', value: 2 }],
  },
  {
    id: 'flip_drone',
    nameKey: 'blockly.flipDrone',
    category: '特技',
    color: '#DB2777',
    descZh: '↻ 轨迹：强力弹起拉高后 360° 空中翻滚（后/前/左/右），回平止坠后自动飞回起翻点 · 需 03 固件与 ≥1m 净空',
    descEn: '↻ Path: Pops up, executes a 360° flip (back/front/left/right), and auto-returns to start · requires 03 firmware',
    inputs: [
      {
        key: 'DIRECTION',
        labelKey: 'blockly.direction',
        type: 'select',
        value: 'back',
        options: [
          { value: 'back', labelKey: 'blockly.flipBack' },
          { value: 'front', labelKey: 'blockly.flipFront' },
          { value: 'left', labelKey: 'blockly.flipLeft' },
          { value: 'right', labelKey: 'blockly.flipRight' },
        ],
      },
    ],
  },
  // 进阶视觉 / 定点 / 巡线 / 校准 / 外设动作（暂归入「测试中」分类，便于后续逐项联调）
  { id: 'fixed_point_current_tag_height', nameKey: 'blockly.fixedPointCurrentTagHeight', category: '动作', testing: true, testingNoteZh: '测试中：需下视 OpenMV 识别标签，且固件超时已注释、无标签会持续悬停', testingNoteEn: 'Testing: requires OpenMV tag detection; firmware timeout is disabled', color: '#4CAF50', inputs: [{ key: 'HEIGHT', labelKey: 'blockly.height', type: 'number', value: 100 }] },
  { id: 'fixed_point_current_position_height', nameKey: 'blockly.fixedPointCurrentPositionHeight', category: '动作', testing: true, testingNoteZh: '测试中：固件限高判断变量有偏差且仅 ±15cm/s，待真机实测调整', testingNoteEn: 'Testing: firmware height check needs verification on hardware', color: '#4CAF50', inputs: [{ key: 'HEIGHT', labelKey: 'blockly.height', type: 'number', value: 100.0 }] },
  { id: 'line_following_flight', nameKey: 'blockly.lineFollowingFlight', category: '动作', testing: true, testingNoteZh: '测试中：固件循线误读 msg.params 而非 sdi_msg 且忽略方向参数，需 OpenMV 与固件修正', testingNoteEn: 'Testing: firmware line-following reads wrong msg buffer and ignores direction', color: '#4CAF50', inputs: [{ key: 'DIRECTION', labelKey: 'blockly.direction', type: 'select', value: '01', options: [{ value: '01', labelKey: 'blockly.front' }, { value: '02', labelKey: 'blockly.back' }, { value: '03', labelKey: 'blockly.left' }, { value: '04', labelKey: 'blockly.right' }] }] },
  { id: 'stop_line_following', nameKey: 'blockly.stopLineFollowing', category: '动作', testing: true, testingNoteZh: '测试中：配套循线飞行使用，待循线功能联调后启用', testingNoteEn: 'Testing: companion block for line following', color: '#4CAF50', inputs: [] },
  { id: 'take_photo_save_c_drive', nameKey: 'blockly.takePhotoSaveCDrive', category: '动作', testing: true, testingNoteZh: 'OpenMV 下视拍照（0x2C）：通过飞控触发 OpenMV 拍 QQVGA JPEG 并蓝牙分片回传（带丢包自动重传），需电机未解锁时执行', testingNoteEn: 'OpenMV downward photo (0x2C): triggers OpenMV JPEG capture with BLE auto-retry; run while disarmed', color: '#4CAF50', inputs: [] },
  { id: 'qr_code_calibration_offset', nameKey: 'blockly.qrCodeCalibrationOffset', category: '动作', testing: true, testingNoteZh: '测试中：固件存在 float→uint64 越界强转，需 OpenMV 标定联调', testingNoteEn: 'Testing: firmware has float-to-uint64 cast issue; needs OpenMV calibration', color: '#4CAF50', inputs: [{ key: 'X_OFFSET', labelKey: 'blockly.xOffset', type: 'number', value: 0.0 }, { key: 'Y_OFFSET', labelKey: 'blockly.yOffset', type: 'number', value: 0.0 }] },
  { id: 'distance_offset', nameKey: 'blockly.distanceOffset', category: '动作', testing: true, testingNoteZh: '测试中：仅用于 OpenMV 距离比例参数微调，固件存在 float→uint64 强转', testingNoteEn: 'Testing: OpenMV distance ratio trim with firmware cast issue', color: '#4CAF50', inputs: [{ key: 'DIRECTION', labelKey: 'blockly.direction', type: 'select', value: '01', options: [{ value: '01', labelKey: 'blockly.frontBackDirection' }, { value: '02', labelKey: 'blockly.leftRightDirection' }] }, { key: 'OFFSET_TYPE', labelKey: 'blockly.offsetType', type: 'select', value: '01', options: [{ value: '01', labelKey: 'blockly.offsetLong' }, { value: '02', labelKey: 'blockly.offsetShort' }] }] },
  { id: 'control_drone_servo', nameKey: 'blockly.controlDroneServo', category: '动作', testing: true, testingNoteZh: '测试中：需外接红外/舵机扩展板（IRServo）实测', testingNoteEn: 'Testing: requires optional IR/Servo expansion board', color: '#4CAF50', inputs: [{ key: 'ANGLE', labelKey: 'blockly.angle', type: 'number', value: 90 }] },
  { id: 'emit_infrared_data', nameKey: 'blockly.emitInfraredData', category: '动作', testing: true, testingNoteZh: '测试中：需外接红外发射扩展板（IRServo）实测', testingNoteEn: 'Testing: requires optional IR emitter expansion board', color: '#4CAF50', inputs: [{ key: 'BYTE1', labelKey: 'blockly.dataByte1', type: 'number', value: 0 }, { key: 'BYTE2', labelKey: 'blockly.dataByte2', type: 'number', value: 0 }, { key: 'BYTE3', labelKey: 'blockly.dataByte3', type: 'number', value: 0 }, { key: 'BYTE4', labelKey: 'blockly.dataByte4', type: 'number', value: 0 }] },
  // 控制类
  { id: 'wait', nameKey: 'blockly.wait', category: '控制', color: '#607D8B', inputs: [{ key: 'DURATION', labelKey: 'blockly.duration', type: 'number', value: 1 }] },
  { id: 'data_response_acknowledgment', nameKey: 'blockly.dataResponseAcknowledgment', category: '控制', testing: true, testingNoteZh: '测试中：底层与自动 0x71 心跳重复且不等待确认，待后续精简或改造', testingNoteEn: 'Testing: duplicate manual 0x71 heartbeat without ACK wait', color: '#607D8B', inputs: [] },
  { id: 'drone_qr_code_calibration', nameKey: 'blockly.droneQrCodeCalibration', category: '控制', testing: true, testingNoteZh: '测试中：固件写死仅识别 4 号 AprilTag，无 4 号标签会一直等待不返回', testingNoteEn: 'Testing: firmware requires AprilTag ID #4 and otherwise hangs', color: '#607D8B', inputs: [] },
  // 设置类
  { id: 'set_flight_speed', nameKey: 'blockly.setFlightSpeed', category: '设置', color: '#E91E63', inputs: [{ key: 'SPEED', labelKey: 'blockly.speedRange', type: 'number', value: 50 }] },
  { id: 'set_aircraft_light_rgb', nameKey: 'blockly.setAircraftLightRgb', category: '设置', color: '#E91E63', inputs: [{ key: 'R', labelKey: 'blockly.rValue', type: 'number', value: 255 }, { key: 'G', labelKey: 'blockly.gValue', type: 'number', value: 255 }, { key: 'B', labelKey: 'blockly.bValue', type: 'number', value: 255 }] },
  { id: 'switch_open_mv_mode', nameKey: 'blockly.switchOpenMvMode', category: '设置', testing: true, testingNoteZh: '测试中：需 OpenMV 模块，且固件仅响应 01/03/06（常规/颜色定位/特殊标志未实现）', testingNoteEn: 'Testing: requires OpenMV; firmware only handles modes 01/03/06', color: '#E91E63', inputs: [{ key: 'MODE', labelKey: 'blockly.mode', type: 'select', value: '04', options: [{ value: '04', labelKey: 'blockly.normal' }, { value: '01', labelKey: 'blockly.qrCode' }, { value: '02', labelKey: 'blockly.colorPositioning' }, { value: '03', labelKey: 'blockly.lineFollowing' }, { value: '05', labelKey: 'blockly.specialMarker' }, { value: '06', labelKey: 'blockly.colorRecognition' }] }] },
  { id: 'switch_prev_open_mv_mode', nameKey: 'blockly.switchPrevOpenMvMode', category: '设置', testing: true, testingNoteZh: '测试中：需前视副 OpenMV 摄像头模块实测', testingNoteEn: 'Testing: requires front sub-OpenMV module', color: '#E91E63', inputs: [{ key: 'MODE', labelKey: 'blockly.mode', type: 'select', value: '01', options: [{ value: '01', labelKey: 'blockly.qrCode' }, { value: '02', labelKey: 'blockly.colorDetection' }] }] },
  { id: 'set_programming_station_tag', nameKey: 'blockly.setProgrammingStationTag', category: '设置', testing: true, testingNoteZh: '测试中：积木缺少标签 ID 输入参数，当前固定发送 0', testingNoteEn: 'Testing: missing tag ID input parameter (always sends 0)', color: '#E91E63', inputs: [] },
  { id: 'set_programming_station_takeoff_height', nameKey: 'blockly.setProgrammingStationTakeoffHeight', category: '设置', testing: true, testingNoteZh: '测试中：仅影响离线无屏编程台参数，不影响蓝牙起飞积木', testingNoteEn: 'Testing: only affects offline programming station, not BLE take_off', color: '#E91E63', inputs: [{ key: 'HEIGHT', labelKey: 'blockly.height', type: 'number', value: 100 }] },
  {
    id: 'set_line_following_lab_threshold', nameKey: 'blockly.setLineFollowingLabThreshold',
    category: '设置', color: '#E91E63',
    inputs: lineLabKeys.map((key, index) => ({
      key, label: key.replace('_', ' '), type: 'number', value: lineLabDefaults[index],
    })),
  },
];

class FieldKeyInput extends Blockly.FieldDropdown {
  constructor() {
    super(function () {
      const options = getPresetKeyOptions();
      const current = this.getValue?.();
      if (current && current !== CUSTOM_KEY_SENTINEL && !options.some(([, v]) => v === current)) {
        options.unshift([formatKeyDisplayLabel(current), current]);
      }
      options.push([
        locale.value === 'zh-CN' ? '⌨️ 自定义按键…' : '⌨️ Custom key…',
        CUSTOM_KEY_SENTINEL,
      ]);
      return options;
    });
  }

  doClassValidation_(newValue) {
    if (typeof newValue !== 'string' || !newValue) return null;
    if (newValue === CUSTOM_KEY_SENTINEL) return newValue;
    const normalized = normalizeKeyValue(newValue);
    if (!normalized) return null;
    this.getOptions(false);
    if (!this.generatedOptions?.some(([, v]) => v === normalized)) {
      this.generatedOptions = [
        [formatKeyDisplayLabel(normalized), normalized],
        ...(this.generatedOptions || []),
      ];
    }
    return normalized;
  }

  onItemSelected_(menu, menuItem) {
    const val = menuItem.getValue();
    if (val === CUSTOM_KEY_SENTINEL) {
      const prev = this.getValue() || ' ';
      openKeyPickerModal({
        currentKey: prev,
        onConfirm: (picked) => {
          if (picked) this.setValue(picked);
        },
      });
      return;
    }
    this.setValue(val);
  }
}

const eventBlockDefinitions = [
  { id: 'when_run_clicked', nameKey: 'blockly.whenRunClicked', category: '事件', color: '#FFBF00', hat: true },
  { id: 'when_simulate_clicked', nameKey: 'blockly.whenSimulateClicked', category: '事件', color: '#FFBF00', hat: true },
  { id: 'when_key_pressed', nameKey: 'blockly.whenKeyPressed', category: '事件', color: '#FFBF00', hat: true, inputs: [
      { key: 'KEY', type: 'key', value: ' ' } ] },
  { id: 'wait_until_key', nameKey: 'blockly.waitUntilKey', category: '事件', color: '#F59E0B', inputs: [
      { key: 'KEY', type: 'key', value: ' ' } ] },
  { id: 'is_key_pressed', nameKey: 'blockly.isKeyPressed', category: '事件', color: '#F59E0B', output: 'Boolean', inputs: [
      { key: 'KEY', type: 'key', value: ' ' } ] },
  { id: 'when_clicked', nameKey: 'blockly.whenClicked', category: '事件', color: '#33B5E5', hat: true }
];

const sensorBlockDefinitions = [
  { id: 'sensor_voltage', nameKey: 'blockly.sensorVoltage', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_pressure_altitude', nameKey: 'blockly.sensorPressureAltitude', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_optical_flow_x', nameKey: 'blockly.sensorOpticalFlowX', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_optical_flow_y', nameKey: 'blockly.sensorOpticalFlowY', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_laser_height', nameKey: 'blockly.sensorLaserHeight', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_obstacle_laser', nameKey: 'blockly.sensorObstacleLaser', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_accel_x', nameKey: 'blockly.sensorAccelX', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_accel_y', nameKey: 'blockly.sensorAccelY', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_accel_z', nameKey: 'blockly.sensorAccelZ', category: '传感器', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_gyro_x', nameKey: 'blockly.sensorGyroX', category: '传感器', testing: true, testingNoteZh: '测试中：固件 pzstudio_unpack.cpp:151 误调 GetAccelerometer 读取陀螺仪通道', testingNoteEn: 'Testing: firmware calls GetAccelerometer instead of GetGyroscope', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_gyro_y', nameKey: 'blockly.sensorGyroY', category: '传感器', testing: true, testingNoteZh: '测试中：固件 pzstudio_unpack.cpp:151 误调 GetAccelerometer 读取陀螺仪通道', testingNoteEn: 'Testing: firmware calls GetAccelerometer instead of GetGyroscope', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_gyro_z', nameKey: 'blockly.sensorGyroZ', category: '传感器', testing: true, testingNoteZh: '测试中：固件 pzstudio_unpack.cpp:151 误调 GetAccelerometer 读取陀螺仪通道', testingNoteEn: 'Testing: firmware calls GetAccelerometer instead of GetGyroscope', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_offset_x', nameKey: 'blockly.sensorOffsetX', category: '传感器', testing: true, testingNoteZh: '测试中：需 OpenMV 校准，返回静态校准参数而非实时视觉偏差', testingNoteEn: 'Testing: static OpenMV calibration parameter', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_offset_y', nameKey: 'blockly.sensorOffsetY', category: '传感器', testing: true, testingNoteZh: '测试中：需 OpenMV 校准，返回静态校准参数而非实时视觉偏差', testingNoteEn: 'Testing: static OpenMV calibration parameter', color: '#5BC2E7', output: 'Number' },
  { id: 'sensor_qr_code_id', nameKey: 'blockly.sensorQrCodeId', category: '传感器', color: '#5BC2E7', output: 'Number' }
];

// --- 导出的组合式函数 ---
export function createBlockly(reportFileError, download, pickFile, showStatus = () => {}) {
  let resizeObserver;
  let autoSaveTimer = null;
  let dragCleanupListeners = null;

  /**
   * 彻底修复 Blockly 12.2.0 在 Flutter Web / WebView2 / Android 下的长按按不住与多块连接卡顿：
   * 1. 修复 Blockly 12.2.0 `WorkspaceSvg.markFocused()` 调用 `svg.focus()` 抢走积木焦点，
   *    导致 `FocusManager` 把 `getSelected()` 清空、进而 `Gesture.updateIsDragging()` 抓不住积木的问题；
   * 2. 加固 `Gesture.updateIsDragging()`：直接以 `this.targetBlock` 为拖动目标并恢复焦点，杜绝“按不住/变拖画布”；
   * 3. 修正连接吸附迟滞半径（connectingSnapRadius > snapRadius），消除多模块连接时预览鬼畜闪烁；
   * 4. 支持 Shift/Alt/Ctrl/Cmd + 拖动抽离单块，并在右键/长按菜单置顶两个一键拆分项。
   */
  function _installDragAndSplitEnhancements() {
    if (Blockly.config) {
      Blockly.config.dragRadius = 3;
      Blockly.config.flyoutDragRadius = 5;
      // 必须满足 connectingSnapRadius >= snapRadius（迟滞回差），否则多模块靠近连接口会逐帧闪烁！
      Blockly.config.snapRadius = 28;
      Blockly.config.connectingSnapRadius = 36;
      Blockly.config.currentConnectionPreference = 6;
    }

    // 关键修复 1：阻止 WorkspaceSvg.markFocused() 在按住积木时调用 parentSvg.focus() 抢走积木焦点
    const wsProto = Blockly.WorkspaceSvg?.prototype;
    if (wsProto && !wsProto._eduMarkFocusedPatched) {
      wsProto._eduMarkFocusedPatched = true;
      wsProto.markFocused = function () {
        if (this.options.parentWorkspace) {
          this.options.parentWorkspace.markFocused();
          return;
        }
        Blockly.common.setMainWorkspace(this);
        if (this.currentGesture_?.targetBlock) return;
        const svg = this.getParentSvg?.();
        if (svg && !svg.contains(document.activeElement)) {
          svg.focus({ preventScroll: true });
        }
      };
    }

    // 关键修复 2：修复 Gesture.handleWsStart（点击数字阴影块时应聚焦 targetBlock）
    // 与 Gesture.updateIsDragging（永远优先抓取 this.targetBlock，不因 FocusManager 失焦而“按不住”）
    const gestureProto = Blockly.Gesture?.prototype;
    if (gestureProto && !gestureProto._eduDragPatched) {
      gestureProto._eduDragPatched = true;
      const origUpdateIsDragging = gestureProto.updateIsDragging;
      gestureProto.updateIsDragging = function (e) {
        if (!this.startWorkspace_) {
          throw Error('Cannot update dragging because the start workspace is undefined');
        }
        if (this.calledUpdateIsDragging) {
          throw Error('updateIsDragging_ should only be called once per gesture.');
        }

        // 工具箱拉出场景仍交给原逻辑处理（包含滚动方向判断与新块创建）
        if (this.flyout) {
          this.calledUpdateIsDragging = true;
          const pulled = this.updateIsDraggingFromFlyout();
          const dragged = pulled ? this.targetBlock : null;
          if (dragged && dragged.isMovable?.()) {
            try {
              Blockly.getFocusManager?.()?.focusNode?.(dragged);
            } catch {}
            this.dragging = true;
            this.dragger = this.createDragger(dragged, this.startWorkspace_);
            this.dragger.onDragStart(e);
            this.dragger.onDrag(e, this.currentDragDeltaXY);
          } else {
            this.updateIsDraggingWorkspace();
          }
          return;
        }

        // 画布积木拖动：只要按下命中了 targetBlock（且非气泡/注释），无条件抓取该积木
        if (this.targetBlock && !this.startBubble && !this.startComment) {
          this.calledUpdateIsDragging = true;
          const block = this.targetBlock;
          if (block.isMovable?.()) {
            try {
              Blockly.getFocusManager?.()?.focusNode?.(block);
            } catch {}
            this.dragging = true;
            this.dragger = this.createDragger(block, this.startWorkspace_);
            this.dragger.onDragStart(e);
            this.dragger.onDrag(e, this.currentDragDeltaXY);
          } else {
            this.updateIsDraggingWorkspace();
          }
          return;
        }

        return origUpdateIsDragging.call(this, e);
      };
    }

    const dragProto = Blockly.dragging?.BlockDragStrategy?.prototype;
    if (dragProto && !dragProto._eduHealPatched) {
      dragProto._eduHealPatched = true;
      dragProto.shouldHealStack = function (e) {
        return Boolean(e && (e.altKey || e.ctrlKey || e.metaKey || e.shiftKey));
      };
    }

    const registry = Blockly.ContextMenuRegistry?.registry;
    if (registry) {
      const registerOrReplace = (item) => {
        if (registry.getItem(item.id)) registry.unregister(item.id);
        registry.register(item);
      };

      registerOrReplace({
        id: 'edu_extract_single_block',
        scopeType: Blockly.ContextMenuRegistry.ScopeType.BLOCK,
        weight: -20,
        displayText: () =>
          locale.value === 'zh-CN'
            ? '✂️ 单独拆出此积木（自动拼接上下）'
            : '✂️ Extract single block (heal stack)',
        preconditionFn: (scope) => {
          const b = scope?.block;
          if (!b || b.isInFlyout || !b.isMovable?.() || !b.isDeletable?.()) {
            return 'hidden';
          }
          const hasParent = Boolean(b.getParent?.());
          const hasNext = Boolean(b.getNextBlock?.());
          return hasParent || hasNext ? 'enabled' : 'hidden';
        },
        callback: (scope) => {
          const b = scope?.block;
          if (!b) return;
          Blockly.Events.setGroup(true);
          try {
            b.unplug(true);
            b.moveBy(40, 14);
            b.select?.();
          } finally {
            Blockly.Events.setGroup(false);
          }
        },
      });

      registerOrReplace({
        id: 'edu_split_stack_here',
        scopeType: Blockly.ContextMenuRegistry.ScopeType.BLOCK,
        weight: -19,
        displayText: () =>
          locale.value === 'zh-CN'
            ? '↕️ 从此处拆分为两段'
            : '↕️ Split stack here',
        preconditionFn: (scope) => {
          const b = scope?.block;
          if (!b || b.isInFlyout || !b.isMovable?.()) return 'hidden';
          return b.getParent?.() ? 'enabled' : 'hidden';
        },
        callback: (scope) => {
          const b = scope?.block;
          if (!b) return;
          Blockly.Events.setGroup(true);
          try {
            b.unplug(false);
            b.moveBy(0, 34);
            b.select?.();
          } finally {
            Blockly.Events.setGroup(false);
          }
        },
      });
    }
  }

  /**
   * 注册所有自定义积木及其代码生成器
   */
  function _registerBlocksAndGenerators() {
    const allBlockDefinitions = [...droneBlockDefinitions, ...eventBlockDefinitions, ...sensorBlockDefinitions];

    allBlockDefinitions.forEach(b => {
      const typeName = `drone_${b.id}`;
      const blockId = b.id;

      // 1. 注册积木外观 (Block Definition)
      Blockly.Blocks[typeName] = {
        init: function() {
          this.setColour(b.color);
          const blockName = b.nameKey ? t(b.nameKey) : b.name;
          const extraHint = b.testing
            ? (locale.value === 'zh-CN' ? b.testingNoteZh : b.testingNoteEn)
            : (locale.value === 'zh-CN' ? b.descZh : b.descEn) || '';
          this.setTooltip(extraHint ? `${blockName}\n${extraHint}` : blockName);
          this.setHelpUrl('');

          if (b.output) {
            this.setOutput(true, b.output);
            const mainInput = this.appendDummyInput().appendField(blockName);
            if (b.inputs) {
              b.inputs.forEach(input => {
                if (input.type === 'key') {
                  mainInput.appendField(new FieldKeyInput(), input.key);
                } else if (input.type === 'select') {
                  const options = input.options.map(opt => [
                    opt.labelKey ? t(opt.labelKey) : opt.label,
                    opt.value
                  ]);
                  mainInput.appendField(new Blockly.FieldDropdown(options), input.key);
                }
              });
            }
          } else if (b.hat) {
            this.setNextStatement(true, 'Statement');
            this.setPreviousStatement(false);
            const mainInput = this.appendDummyInput().appendField(blockName);
            if (b.inputs) {
              b.inputs.forEach(input => {
                if (input.type === 'key') {
                  mainInput.appendField(new FieldKeyInput(), input.key);
                } else if (input.type === 'select') {
                  const options = input.options.map(opt => [
                    opt.labelKey ? t(opt.labelKey) : opt.label,
                    opt.value
                  ]);
                  mainInput.appendField(new Blockly.FieldDropdown(options), input.key);
                }
              });
            }
          } else {
            this.setInputsInline(true);
            this.setNextStatement(true, 'Statement');
            this.setPreviousStatement(true, 'Statement');
            const mainInput = this.appendDummyInput().appendField(blockName);
            if (b.inputs) {
              b.inputs.forEach(input => {
                if (input.type === 'key') {
                  mainInput.appendField(new FieldKeyInput(), input.key);
                } else if (input.type === 'select') {
                  const options = input.options.map(opt => [
                    opt.labelKey ? t(opt.labelKey) : opt.label,
                    opt.value
                  ]);
                  mainInput.appendField(new Blockly.FieldDropdown(options), input.key);
                } else if (input.type === 'number') {
                  const inputLabel = input.labelKey ? t(input.labelKey) : (input.label || '');
                  this.appendValueInput(input.key).setCheck('Number').appendField(inputLabel);
                }
              });
            }
          }
        }
      };

      // 2. 注册积木对应的 JavaScript 代码生成器
      if (b.hat) {
        javascriptGenerator.forBlock[typeName] = function() {
          return '';
        };
      } else if (blockId === 'wait_until_key') {
        javascriptGenerator.forBlock[typeName] = function(block) {
          const key = JSON.stringify(block.getFieldValue('KEY') ?? ' ');
          return `await waitForKey(${key});\n`;
        };
      } else if (blockId === 'is_key_pressed') {
        javascriptGenerator.forBlock[typeName] = function(block) {
          const key = JSON.stringify(block.getFieldValue('KEY') ?? ' ');
          return [`isKeyPressed(${key})`, Order.FUNCTION_CALL];
        };
      } else if (b.output) {
        javascriptGenerator.forBlock[typeName] = function() {
          const sensorKey = blockId.replace('sensor_', '').replace(/_([a-z])/g, g => g[1].toUpperCase());
          return [`sensors.${sensorKey}`, Order.MEMBER];
        };
      } else {
        javascriptGenerator.forBlock[typeName] = function(block) {
          const params = {};
          if (b.inputs) {
            b.inputs.forEach(input => {
              if (input.type === 'number') {
                params[input.key] = javascriptGenerator.valueToCode(block, input.key, Order.ATOMIC) || input.value;
              } else if (input.type === 'select') {
                params[input.key] = `'${block.getFieldValue(input.key)}'`;
              }
            });
          }
          const paramsString = Object.entries(params).map(([key, value]) => `${key}: ${value}`).join(', ');
          return `await executeCommand('${b.id}', { ${paramsString} });\n`;
        };
      }
    });
  }

  /**
   * 生成工具箱的XML定义
   */
  function _createToolboxXml() {
    const generateShadowBlocks = (block) => {
      if (!block.inputs) return '';
      return block.inputs
          .filter(input => input.type === 'number')
          .map(input => `<value name="${input.key}"><shadow type="math_number"><field name="NUM">${input.value || 0}</field></shadow></value>`)
          .join('');
    };
    return `
        <xml xmlns="https://developers.google.com/blockly/xml" id="toolbox" style="display: none">
          <category name="${t('blockly.events')}" colour="#FFBF00">
            <block type="drone_when_run_clicked"></block>
            <block type="drone_when_simulate_clicked"></block>
            <block type="drone_when_key_pressed"></block>
            <block type="drone_wait_until_key"></block>
            <block type="drone_is_key_pressed"></block>
            <block type="drone_when_clicked"></block>
          </category>
          <sep></sep>
          <category name="${t('blockly.droneActions')}" colour="#4CAF50">
            ${droneBlockDefinitions.filter(b => b.category === '动作' && !b.testing).map(b => `<block type="drone_${b.id}">${generateShadowBlocks(b)}</block>`).join('')}
          </category>
          <category name="${t('blockly.droneStunts')}" colour="#8B5CF6">
            ${droneBlockDefinitions.filter(b => b.category === '特技' && !b.testing).map(b => {
              const desc = (locale.value === 'zh-CN' ? b.descZh : b.descEn) || '';
              const safeDesc = desc.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
              return `${safeDesc ? `<label text="${safeDesc}"></label>` : ''}<block type="drone_${b.id}">${generateShadowBlocks(b)}</block>`;
            }).join('')}
          </category>
          <category name="${t('blockly.droneSettings')}" colour="#E91E63">
            ${droneBlockDefinitions.filter(b => b.category === '设置' && !b.testing).map(b => `<block type="drone_${b.id}">${generateShadowBlocks(b)}</block>`).join('')}
          </category>
          <category name="${t('blockly.control')}" colour="#607D8B">
            ${droneBlockDefinitions.filter(b => b.category === '控制' && !b.testing).map(b => `<block type="drone_${b.id}">${generateShadowBlocks(b)}</block>`).join('')}
          </category>
          <category name="${t('blockly.sensors')}" colour="#5BC2E7">
            ${sensorBlockDefinitions.filter(b => !b.testing).map(b => `<block type="drone_${b.id}"></block>`).join('')}
          </category>
          <sep></sep>
          <category name="${t('blockly.logic')}" colour="#FF6B35"> <block type="controls_if"></block> <block type="logic_compare"></block> <block type="logic_operation"></block> <block type="logic_negate"></block> <block type="logic_boolean"></block> </category>
          <category name="${t('blockly.loops')}" colour="#4ECDC4"> <block type="controls_repeat_ext"><value name="TIMES"><shadow type="math_number"><field name="NUM">10</field></shadow></value></block> <block type="controls_whileUntil"></block> <block type="controls_for"><value name="FROM"><shadow type="math_number"><field name="NUM">1</field></shadow></value><value name="TO"><shadow type="math_number"><field name="NUM">10</field></shadow></value><value name="BY"><shadow type="math_number"><field name="NUM">1</field></shadow></value></block> </category>
          <category name="${t('blockly.math')}" colour="#FFD93D"> <block type="math_number"><field name="NUM">123</field></block> <block type="math_arithmetic"></block> <block type="math_single"></block> <block type="math_trig"></block> <block type="math_constant"></block> <block type="math_random_int"><value name="FROM"><shadow type="math_number"><field name="NUM">1</field></shadow></value><value name="TO"><shadow type="math_number"><field name="NUM">100</field></shadow></value></block> </category>
          <category name="${t('blockly.variables')}" colour="#A8E6CF" custom="VARIABLE"></category>
          <category name="${t('blockly.functions')}" colour="#B4A7D6" custom="PROCEDURE"></category>
          <sep></sep>
          <category name="${t('blockly.testing')}" colour="#D97706">
            <label text="${t('blockly.testingActions')}"></label>
            ${droneBlockDefinitions.filter(b => b.category === '动作' && b.testing).map(b => `<block type="drone_${b.id}">${generateShadowBlocks(b)}</block>`).join('')}
            <label text="${t('blockly.testingSettings')}"></label>
            ${droneBlockDefinitions.filter(b => (b.category === '设置' || b.category === '控制') && b.testing).map(b => `<block type="drone_${b.id}">${generateShadowBlocks(b)}</block>`).join('')}
            <label text="${t('blockly.testingSensors')}"></label>
            ${sensorBlockDefinitions.filter(b => b.testing).map(b => `<block type="drone_${b.id}"></block>`).join('')}
          </category>
        </xml>
      `;
  }

  function _patchToolboxFocus(workspace) {
    // Blockly 12's FocusManager closes the flyout whenever offscreen WebView2
    // emits focusout(relatedTarget: null) or focuses the toolbox root container
    // immediately after pointerdown. Guard those spurious closes while keeping
    // normal workspace-click auto-hide and intentional category toggling intact.
    const toolbox = workspace?.getToolbox?.();
    if (!toolbox || toolbox._eduFocusPatched) return;
    toolbox._eduFocusPatched = true;

    const origToolboxBlur = toolbox.onTreeBlur?.bind(toolbox);
    if (origToolboxBlur) {
      toolbox.onTreeBlur = (nextTree) => {
        if (!nextTree) return;
        origToolboxBlur(nextTree);
      };
    }
    const origToolboxFocus = toolbox.onTreeFocus?.bind(toolbox);
    if (origToolboxFocus) {
      toolbox.onTreeFocus = (node, prevTree) => {
        if (node === toolbox) return;
        origToolboxFocus(node, prevTree);
      };
    }
    let lastSelectId = null;
    let lastSelectTime = 0;
    const origSetSelectedItem = toolbox.setSelectedItem?.bind(toolbox);
    if (origSetSelectedItem) {
      toolbox.setSelectedItem = (newItem) => {
        const now = performance.now();
        const id = newItem?.getId?.() ?? null;
        if (
          newItem &&
          newItem === toolbox.getSelectedItem?.() &&
          id === lastSelectId &&
          now - lastSelectTime < 350
        ) {
          return;
        }
        lastSelectId = id;
        lastSelectTime = now;
        origSetSelectedItem(newItem);
      };
    }
    const flyoutWorkspace = toolbox.getFlyout?.()?.getWorkspace?.();
    if (flyoutWorkspace && !flyoutWorkspace._eduFocusPatched) {
      flyoutWorkspace._eduFocusPatched = true;
      const origFlyoutBlur = flyoutWorkspace.onTreeBlur?.bind(flyoutWorkspace);
      if (origFlyoutBlur) {
        flyoutWorkspace.onTreeBlur = (nextTree) => {
          if (!nextTree) return;
          origFlyoutBlur(nextTree);
        };
      }
    }
  }

  const _applyBlocklyLocale = () => {
    const isZh = locale.value === 'zh-CN';
    Blockly.setLocale(isZh ? ZhHans : En);
    if (isZh) {
      // 把 Blockly 默认生硬的“赋值/更改…自…”改成更通俗直观的中文表达
      Blockly.Msg.VARIABLES_SET = '把 %1 设为 %2';
      Blockly.Msg.MATH_CHANGE_TITLE = '把 %1 增加 %2';
      Blockly.Msg.NEW_VARIABLE = '新建一个变量…';
      Blockly.Msg.RENAME_VARIABLE = '修改变量名称…';
      Blockly.Msg.DELETE_VARIABLE = '删除变量「%1」';
    }
  };

  /**
   * 初始化Blockly工作区
   */
  const initBlockly = (blocklyDiv, media) => {
    installCustomDialogs();
    _installDragAndSplitEnhancements();
    _applyBlocklyLocale();
    _registerBlocksAndGenerators();
    const toolboxXml = _createToolboxXml();

    const isAndroid =
      typeof navigator !== 'undefined' && /Android/i.test(navigator.userAgent || '');
    const isCompactViewport =
      typeof window !== 'undefined' &&
      Math.min(
        window.innerWidth || window.screen?.width || 999,
        window.innerHeight || window.screen?.height || 999,
      ) < 600;
    const startScale = isAndroid
      ? (isCompactViewport ? 0.68 : 0.78)
      : (isCompactViewport ? 0.72 : 0.9);

    blocklyWorkspace.value = Blockly.inject(blocklyDiv, {
      toolbox: toolboxXml,
      // 保留点阵视觉参考但关闭强制 20px 吸附跳格，拖动与拆块落点更顺滑
      grid: { spacing: 20, length: 3, colour: 'rgba(14, 165, 233, 0.16)', snap: false },
      trashcan: true,
      move: { scrollbars: { horizontal: true, vertical: true }, drag: true, wheel: false },
      zoom: { controls: true, wheel: true, pinch: true, startScale, maxScale: 3, minScale: 0.3, scaleSpeed: 1.2 },
      renderer: 'zelos',
      media
    });

    _patchToolboxFocus(blocklyWorkspace.value);

    // 防止触屏遇到 pointercancel 或真实切出窗口时手势卡死在半空（忽略内部元素失焦）
    const cancelStuckDrag = () => {
      const ws = blocklyWorkspace.value;
      if (ws?.isDragging?.()) {
        try {
          ws.cancelCurrentGesture?.();
        } catch {}
      }
      document.body?.classList?.remove('edu-blockly-dragging');
    };
    const handleWindowBlur = () => {
      if (!document.hasFocus()) cancelStuckDrag();
    };
    const clearDraggingClass = () => {
      document.body?.classList?.remove('edu-blockly-dragging');
    };
    window.addEventListener('pointercancel', cancelStuckDrag, true);
    window.addEventListener('pointerup', clearDraggingClass, true);
    window.addEventListener('blur', handleWindowBlur);
    dragCleanupListeners = () => {
      window.removeEventListener('pointercancel', cancelStuckDrag, true);
      window.removeEventListener('pointerup', clearDraggingClass, true);
      window.removeEventListener('blur', handleWindowBlur);
    };

    resizeObserver = new ResizeObserver(() => {
      if (blocklyWorkspace.value) {
        Blockly.svgResize(blocklyWorkspace.value);
      }
    });
    resizeObserver.observe(blocklyDiv);
  };

  /**
   * 销毁Blockly实例，释放内存
   */
  const disposeBlockly = () => {
    clearTimeout(autoSaveTimer);
    dragCleanupListeners?.();
    dragCleanupListeners = null;
    resizeObserver?.disconnect();
    if (blocklyWorkspace.value) {
      blocklyWorkspace.value.dispose();
      blocklyWorkspace.value = null;
    }
  };

  const scheduleAutoSave = () => {
    clearTimeout(autoSaveTimer);
    autoSaveTimer = setTimeout(() => {
      try {
        const ws = blocklyWorkspace.value;
        if (!ws || typeof localStorage === 'undefined') return;
        const state = serialization.workspaces.save(ws);
        localStorage.setItem(AUTOSAVE_KEY, JSON.stringify(state));
      } catch {
        // Ignore storage quota or private mode restrictions.
      }
    }, 700);
  };

  const restoreAutoSave = () => {
    try {
      const ws = blocklyWorkspace.value;
      if (!ws || typeof localStorage === 'undefined') return false;
      const raw = localStorage.getItem(AUTOSAVE_KEY);
      if (!raw) return false;
      const state = JSON.parse(raw);
      if (!state || Array.isArray(state) || typeof state !== 'object') return false;
      const count = state.blocks?.blocks?.length ?? 0;
      if (count === 0) return false;
      serialization.workspaces.load(state, ws);
      ws.clearUndo();
      showStatus(
        {
          zh: `已自动恢复上次编辑的积木草稿（${ws.getAllBlocks(false).length} 块）`,
          en: `Restored last auto-saved draft (${ws.getAllBlocks(false).length} blocks)`,
        },
        'info',
      );
      return true;
    } catch {
      return false;
    }
  };

  const clearProgram = () => {
    const ws = blocklyWorkspace.value;
    if (!ws) return;
    ws.clear();
    try {
      localStorage?.removeItem(AUTOSAVE_KEY);
    } catch {}
    showStatus({ zh: '已清空工作区', en: 'Workspace cleared' }, 'info');
  };

  const undo = () => {
    blocklyWorkspace.value?.undo(false);
  };

  const redo = () => {
    blocklyWorkspace.value?.undo(true);
  };

  const canUndo = () => (blocklyWorkspace.value?.getUndoStack?.()?.length ?? 0) > 0;
  const canRedo = () => (blocklyWorkspace.value?.getRedoStack?.()?.length ?? 0) > 0;

  const fitWorkspaceView = (ws) => {
    if (!ws) return;
    try {
      const blocks = ws.getAllBlocks(false);
      if (blocks.length === 0) return;
      if (typeof ws.zoomToFit === 'function') {
        ws.zoomToFit();
        const maxScale = 0.92;
        if (ws.scale > maxScale && typeof ws.setScale === 'function') {
          ws.setScale(maxScale);
        }
      }
      ws.scrollCenter?.();
    } catch {
      ws.scrollCenter?.();
    }
  };

  const cleanUpWorkspace = () => {
    const ws = blocklyWorkspace.value;
    if (!ws) return;
    ws.cleanUp?.();
    fitWorkspaceView(ws);
    showStatus({ zh: '已整理并居中积木', en: 'Blocks organized & centered' }, 'info');
  };

  const loadTemplate = (templateId) => {
    const ws = blocklyWorkspace.value;
    const tpl = TEMPLATE_WORKSPACES[templateId];
    if (!ws || !tpl) return;

    const currentState = serialization.workspaces.save(ws);
    const currentTopBlocks = currentState?.blocks?.blocks ?? [];
    const existingSensorTypes = [];
    for (const blk of currentTopBlocks) {
      if (blk?.type?.startsWith('drone_sensor_') && !existingSensorTypes.includes(blk.type)) {
        existingSensorTypes.push(blk.type);
      }
    }

    if (templateId === 'sensors') {
      const nonSensorBlocks = currentTopBlocks.filter(
        (b) => !b?.type?.startsWith('drone_sensor_'),
      );
      if (nonSensorBlocks.length > 0) {
        const merged = JSON.parse(JSON.stringify(currentState));
        const mergedBlocks = merged.blocks?.blocks ?? (merged.blocks = { languageVersion: 0, blocks: [] }).blocks;
        const maxX = Math.max(60, ...nonSensorBlocks.map((b) => Number(b.x) || 60));
        const sensorX = maxX + 360;
        let nextY = 40;
        for (const blk of mergedBlocks) {
          if (blk?.type?.startsWith('drone_sensor_')) {
            nextY = Math.max(nextY, (Number(blk.y) || 40) + 55);
          }
        }
        let added = 0;
        for (const sBlk of tpl.state?.blocks?.blocks ?? []) {
          if (!existingSensorTypes.includes(sBlk.type)) {
            mergedBlocks.push({ type: sBlk.type, x: sensorX, y: nextY });
            nextY += 55;
            added++;
          }
        }
        serialization.workspaces.load(merged, ws);
        fitWorkspaceView(ws);
        showStatus(
          {
            zh: added > 0
              ? `已叠加传感器监测积木（+${added} 个，原有程序已保留）`
              : '画布中已包含全部常用传感器监测积木',
            en: added > 0
              ? `Added ${added} sensor monitor blocks (existing program kept)`
              : 'All sensor monitor blocks are already on the canvas',
          },
          'success',
        );
        return;
      }
      serialization.workspaces.load(tpl.state, ws);
      fitWorkspaceView(ws);
      showStatus(
        {
          zh: `已加载示例模板：${tpl.zh}`,
          en: `Loaded template: ${tpl.en}`,
        },
        'success',
      );
      return;
    }

    const nextState = JSON.parse(JSON.stringify(tpl.state));
    const nextBlocks = nextState.blocks?.blocks ?? [];
    let preservedCount = 0;
    if (existingSensorTypes.length > 0) {
      const existingInTpl = new Set(nextBlocks.map((b) => b.type));
      const maxX = Math.max(60, ...nextBlocks.map((b) => Number(b.x) || 60));
      const sensorX = maxX + 360;
      let sensorY = 40;
      for (const sType of existingSensorTypes) {
        if (existingInTpl.has(sType)) continue;
        nextBlocks.push({ type: sType, x: sensorX, y: sensorY });
        sensorY += 55;
        preservedCount++;
      }
    }

    serialization.workspaces.load(nextState, ws);
    fitWorkspaceView(ws);
    showStatus(
      {
        zh: preservedCount > 0
          ? `已加载示例模板：${tpl.zh}（已保留 ${preservedCount} 个传感器监测）`
          : `已加载示例模板：${tpl.zh}`,
        en: preservedCount > 0
          ? `Loaded template: ${tpl.en} (kept ${preservedCount} sensor monitors)`
          : `Loaded template: ${tpl.en}`,
      },
      'success',
    );
  };

  const generatePreviewCode = () => {
    const ws = blocklyWorkspace.value;
    if (!ws) return '';
    javascriptGenerator.init(ws);
    javascriptGenerator.STATEMENT_PREFIX = null;
    javascriptGenerator.INFINITE_LOOP_TRAP = null;
    const topBlocks = ws.getTopBlocks(true);
    if (topBlocks.length === 0) return '';
    const sections = [];
    for (const block of topBlocks) {
      if (block.type === 'procedures_defnoreturn' || block.type === 'procedures_defreturn') {
        javascriptGenerator.blockToCode(block);
      }
    }
    for (const block of topBlocks) {
      if (block.type === 'procedures_defnoreturn' || block.type === 'procedures_defreturn') {
        continue;
      }
      const next = block.type.startsWith('drone_when_') ? block.getNextBlock() : block;
      const body = next ? javascriptGenerator.blockToCode(next) : '';
      if (block.type === 'drone_when_run_clicked') {
        sections.push(`// ${t('blockly.whenRunClicked')}\nasync function onRunClicked() {\n${indentCode(body)}\n}`);
      } else if (block.type === 'drone_when_simulate_clicked') {
        sections.push(`// ${t('blockly.whenSimulateClicked')}\nasync function onSimulateClicked() {\n${indentCode(body)}\n}`);
      } else if (block.type === 'drone_when_key_pressed') {
        const key = block.getFieldValue('KEY') === ' ' ? 'Space' : block.getFieldValue('KEY');
        sections.push(`// ${t('blockly.whenKeyPressed')} [${key}]\nasync function onKey_${String(key).replace(/\W/g, '_')}() {\n${indentCode(body)}\n}`);
      } else if (block.type === 'drone_when_clicked') {
        sections.push(`// ${t('blockly.whenClicked')}\nasync function onGroupClicked() {\n${indentCode(body)}\n}`);
      } else if (typeof body === 'string' && body.trim()) {
        sections.push(body.trim());
      } else if (Array.isArray(body) && body[0]) {
        sections.push(`// ${block.toString()}\nconst value = ${body[0]};`);
      }
    }
    return javascriptGenerator.finish(sections.join('\n\n')).trim();
  };

  function indentCode(text) {
    if (!text || !text.trim()) return '  // (空)';
    return text
      .trimEnd()
      .split('\n')
      .map(line => `  ${line}`)
      .join('\n');
  }

  const saveWorkspaceToFile = async () => {
    const state = serialization.workspaces.save(blocklyWorkspace.value);
    const date = new Date().toISOString().replace(/[:.]/g, '-');
    const filename = `${t('blockly.filename')}-${date}.json`;
    const saved = await download(
      new Blob([JSON.stringify(state, null, 2)], { type: 'application/json' }),
      filename,
    );
    if (saved !== false) {
      showStatus(
        { zh: `已保存项目：${filename}`, en: `Saved project: ${filename}` },
        'success',
      );
    }
    return saved;
  };

  const loadWorkspaceFromFile = async () => {
    try {
      const content = await pickFile();
      const workspace = blocklyWorkspace.value;
      if (content == null || !workspace) return;
      const previous = serialization.workspaces.save(workspace);
      try {
        const state = JSON.parse(content);
        if (!state || Array.isArray(state) || typeof state !== 'object') {
          throw new Error(t('blockly.parseFileFailed'));
        }
        serialization.workspaces.load(state, workspace);
        fitWorkspaceView(workspace);
        scheduleAutoSave();
        const total = workspace.getAllBlocks(false).filter(b => !b.isShadow?.()).length;
        showStatus(
          { zh: `已加载项目（共 ${total} 块积木）`, en: `Loaded project (${total} blocks)` },
          'success',
        );
      } catch (error) {
        serialization.workspaces.load(previous, workspace);
        throw error;
      }
    } catch (error) {
      reportFileError(error);
    }
  };

  /**
   * 更新工具箱并同步翻译画布上已有的所有积木
   */
  const updateToolbox = () => {
    const ws = blocklyWorkspace.value;
    if (!ws) return;

    const prevToolbox = ws.getToolbox?.();
    const prevSelected = prevToolbox?.getSelectedItem?.();
    const prevSelectedIndex = prevSelected
      ? (prevToolbox?.getToolboxItems?.() ?? []).indexOf(prevSelected)
      : -1;

    const savedState = serialization.workspaces.save(ws);
    _applyBlocklyLocale();
    _registerBlocksAndGenerators();
    ws.updateToolbox(_createToolboxXml());
    _patchToolboxFocus(ws);

    // Reload existing blocks on canvas so their labels immediately switch language
    Blockly.Events.disable();
    try {
      serialization.workspaces.load(savedState, ws);
    } finally {
      Blockly.Events.enable();
    }

    // Refresh open flyout immediately so its block labels also switch language
    const nextToolbox = ws.getToolbox?.();
    if (nextToolbox && prevSelectedIndex >= 0) {
      const items = nextToolbox.getToolboxItems?.() ?? [];
      if (items[prevSelectedIndex]) {
        nextToolbox.clearSelection?.();
        nextToolbox.setSelectedItem?.(items[prevSelectedIndex]);
      }
    }
  };

  const dismissPopups = () => {
    closeActiveDialog();
    try {
      Blockly.WidgetDiv?.hide?.();
      Blockly.DropDownDiv?.hideWithoutAnimation?.();
      Blockly.Tooltip?.hide?.();
      blocklyWorkspace.value?.hideChaff?.(false);
    } catch {
      // Ignore Blockly teardown/no-op states.
    }
  };

  // --- 公共接口 ---
  return {
    blocklyWorkspace,
    droneBlockDefinitions,
    eventBlockDefinitions,
    sensorBlockDefinitions,

    initBlockly,
    updateToolbox,
    disposeBlockly,
    dismissPopups,
    fitWorkspaceView: () => fitWorkspaceView(blocklyWorkspace.value),
    clearProgram,
    undo,
    redo,
    canUndo,
    canRedo,
    cleanUpWorkspace,
    loadTemplate,
    generatePreviewCode,
    scheduleAutoSave,
    restoreAutoSave,
    saveWorkspaceToFile,
    loadWorkspaceFromFile,
  };
}
