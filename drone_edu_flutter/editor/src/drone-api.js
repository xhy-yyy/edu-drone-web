// src/services/drone-api.js
import { validLineLab } from './vision.js';

let writeCharacteristic = null;
let writeQueue = Promise.resolve();

export function setProtocolWriteCharacteristic(characteristic) {
  writeCharacteristic = characteristic;
  writeQueue = Promise.resolve();
}

// 修复：校验码是字节2到字节14的和取低8位
function calculateChecksum(data) {
  let sum = 0;
  for (let i = 2; i <= 14; i++) {
    sum += data[i];
  }
  return sum & 0xFF;
}

function clampUint16(value, fallback = 0) {
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(0, Math.min(65535, Math.round(n)));
}

async function writeCharacteristicBytes(characteristic, data) {
  const props = characteristic.properties;
  if (props?.writeWithoutResponse && typeof characteristic.writeValueWithoutResponse === 'function') {
    await characteristic.writeValueWithoutResponse(data);
    return 'writeValueWithoutResponse';
  }
  if (props?.write && typeof characteristic.writeValueWithResponse === 'function') {
    await characteristic.writeValueWithResponse(data);
    return 'writeValueWithResponse';
  }
  await characteristic.writeValue(data);
  return 'writeValue';
}

async function sendBluetoothData(data, description = '', { quiet = false } = {}) {
  if (!writeCharacteristic) throw new Error('[API] 蓝牙写入特征未设置');
  const task = writeQueue.then(async () => {
    const characteristic = writeCharacteristic;
    if (!characteristic) throw new Error('[API] 蓝牙写入特征未设置');
    try {
      if (!quiet) {
        const hexData = Array.from(data).map(b => '0x' + b.toString(16).padStart(2, '0')).join(' ');
        const hexDataSpaced = Array.from(data).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');

        console.log(`%c[蓝牙发送] 准备发送 ${data.length} 字节`, 'color: red; font-weight: bold;');
        console.log(`%c[蓝牙发送] 描述: ${description}`, 'color: red;');
        console.log(`%c[蓝牙发送] 数据: ${hexDataSpaced}`, 'color: red; font-weight: bold;');
        console.log(`%c[蓝牙发送] 解析: [0]=${data[0].toString(16)} [1]=${data[1].toString(16)} [2]=${data[2].toString(16)} [3]=${data[3].toString(16)} ... [15]=${data[15].toString(16)}`, 'color: red;');

        console.log(`[API] 正在发送${description ? ' ' + description : ''}: ${hexData}`);
      }

      const startTime = performance.now();
      const mode = await writeCharacteristicBytes(characteristic, data);
      const endTime = performance.now();

      if (!quiet) {
        console.log(`%c[蓝牙发送] 发送完成 (${mode})，耗时: ${(endTime - startTime).toFixed(2)}ms`, 'color: red; font-weight: bold;');
      }
      return true;
    } catch (error) {
      console.error(`%c[蓝牙发送] 发送失败: ${error.message}`, 'color: red; background: yellow;');
      console.error('[API] 发送数据失败:', error);
      throw error;
    }
  });
  writeQueue = task.catch(() => {});
  return task;
}

// 导出发送蓝牙数据函数，供图片确认使用
export async function sendRawBluetoothData(data) {
  return sendBluetoothData(data);
}

// ===================================================================
// ---          无人机指令函数 (恢复为你原始的、正确的命名)        ---
// ===================================================================

// 适配飞控 M35_Auto1.cpp:56,664 — 室内起飞安全高度钳位 20–300cm（防止 0 或超限高撞顶）
export async function takeOff(heightCm) {
  const raw = Number(heightCm);
  const h = Number.isFinite(raw) ? Math.max(20, Math.min(300, Math.round(raw))) : 100;
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x22, (h >> 8) & 0xFF, h & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `起飞指令 - 高度: ${h}cm`);
}

// 适配飞控 M35_Auto1.cpp:740 — 降落速度钳位 10–100cm/s（禁止 0 导致空中死悬停不降落）
export async function landDrone(speed = 30) {
  const raw = Number(speed);
  const s = Number.isFinite(raw) ? Math.max(10, Math.min(100, Math.round(raw))) : 30;
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x2F, (s >> 8) & 0xFF, s & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `普通降落指令 - 速度: ${s}cm/s`);
}

// 新增：急停指令 - 使用正确的0xF4命令码
export async function emergencyStop() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF4, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '急停指令');
}

// 修复：移动指令 - 距离2字节在字节4-5位置
export async function flyDirection(direction, distanceCm) {
  const directionCodes = { 'up': 0x01, 'down': 0x02, 'forward': 0x03, 'backward': 0x04, 'left': 0x05, 'right': 0x06 };
  const dist = clampUint16(distanceCm, 0);
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x23, directionCodes[direction] ?? 0x03, (dist >> 8) & 0xFF, dist & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `移动指令 - 方向: ${direction}, 距离: ${dist}cm`);
}

// 适配飞控 pzstudio_unpack.cpp:459-485 & M35_Auto1.cpp:874-920 (PZStudio_WayPoint_2 = 0x24)
// 机身 FLU 坐标系三轴同步相对航点：+fwdCm 前进 / +leftCm 左移 / +upCm 上升（方向字节恒取 0x01/0x02 保证固件 params[4..6] 全部初始化）
export async function flyWaypoint3D(fwdCm = 0, leftCm = 0, upCm = 0) {
  const fx = Number(fwdCm) || 0;
  const ly = Number(leftCm) || 0;
  const uz = Number(upCm) || 0;
  const divX = fx >= 0 ? 0x01 : 0x02;
  const distX = clampUint16(Math.abs(fx), 0);
  const divY = ly >= 0 ? 0x01 : 0x02;
  const distY = clampUint16(Math.abs(ly), 0);
  const divZ = uz >= 0 ? 0x01 : 0x02;
  const distZ = clampUint16(Math.abs(uz), 0);
  const data = new Uint8Array(16);
  data.set([
    0xAA, 0xFA, 0x24,
    divX, (distX >> 8) & 0xFF, distX & 0xFF,
    divY, (distY >> 8) & 0xFF, distY & 0xFF,
    divZ, (distZ >> 8) & 0xFF, distZ & 0xFF,
    0x00, 0x00, 0x00,
  ]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(
    data,
    `三轴航点(0x24) - 前:${Math.round(fx)}cm 左:${Math.round(ly)}cm 上:${Math.round(uz)}cm`,
  );
}

// 修复：旋转指令 - 角度2字节在字节4-5位置
export async function rotateDrone(direction, angleDegrees) {
  const rotationCode = direction === 'clockwise' ? 0x01 : 0x02;
  const ang = clampUint16(angleDegrees, 0);
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x25, rotationCode, (ang >> 8) & 0xFF, ang & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `旋转指令 - 方向: ${direction === 'clockwise' ? '顺时针' : '逆时针'}, 角度: ${ang}°`);
}

// 后空翻实验固件扩展指令 0x29 (PZStudio_Flip)：0x01后空翻 / 0x02前空翻 / 0x03左空翻 / 0x04右空翻
export async function flipDrone(direction = 'back') {
  const dirMap = { back: 0x01, '01': 0x01, front: 0x02, '02': 0x02, left: 0x03, '03': 0x03, right: 0x04, '04': 0x04 };
  const dirByte = dirMap[String(direction)] ?? 0x01;
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x29, dirByte, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  const labels = { 1: '后空翻', 2: '前空翻', 3: '左空翻', 4: '右空翻' };
  return sendBluetoothData(data, `空中翻滚(0x29) - ${labels[dirByte] || '后空翻'}`);
}

// 连续轨迹特技指令 0x2A (PZStudio_Stunt)：50Hz 机载闭环位置+速度+加速度前馈，平滑无打点停顿
// type: 1=绕圆 2=8字 3=波浪 4=螺旋 5=菱形 6=炫彩陀螺秀
export async function stuntAction(stuntType, dir = 1, param1 = 0, param2 = 0, speedCm = 0) {
  const tCode = Math.max(1, Math.min(6, Math.round(Number(stuntType) || 1)));
  const dCode = Math.max(0, Math.min(255, Math.round(Number(dir) || 0)));
  const p1 = clampUint16(param1, 0);
  const p2 = clampUint16(param2, 0);
  const spd = clampUint16(speedCm, 0);
  const data = new Uint8Array(16);
  data.set([
    0xAA, 0xFA, 0x2A,
    tCode, dCode,
    (p1 >> 8) & 0xFF, p1 & 0xFF,
    (p2 >> 8) & 0xFF, p2 & 0xFF,
    (spd >> 8) & 0xFF, spd & 0xFF,
    0x00, 0x00, 0x00, 0x00,
  ]);
  data[15] = calculateChecksum(data);
  const labels = { 1: '绕圆', 2: '8字', 3: '波浪', 4: '螺旋', 5: '菱形', 6: '炫彩陀螺秀' };
  return sendBluetoothData(
    data,
    `连续特技(0x2A) - ${labels[tCode] || tCode} dir:${dCode} p1:${p1} p2:${p2} spd:${spd}cm/s`,
  );
}

// 虚拟遥控器连续速度指令 0x27 (PZStudio_VirtualRC)：机身速度环连续操控（松杆自动悬停，350ms 失联保护）
// fwdPct/leftPct/upPct/yawPct: -100..+100 (+fwd前/+left左/+up上/+yaw逆时针左转)
export async function sendVirtualRc(
  fwdPct = 0,
  leftPct = 0,
  upPct = 0,
  yawPct = 0,
  maxVelXY = 65,
  maxVelZ = 45,
  maxYawDeg = 50,
  active = true,
) {
  const clampPct = (v) => {
    const n = Number(v);
    if (!Number.isFinite(n)) return 0;
    return Math.max(-100, Math.min(100, Math.round(n)));
  };
  const clampByte = (v, min, max, fallback) => {
    const n = Number(v);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(min, Math.min(max, Math.round(n)));
  };
  const fwd = clampPct(fwdPct);
  const left = clampPct(leftPct);
  const up = clampPct(upPct);
  const yaw = clampPct(yawPct);
  const mxy = clampByte(maxVelXY, 20, 120, 65);
  const mz = clampByte(maxVelZ, 20, 80, 45);
  const myaw = clampByte(maxYawDeg, 20, 90, 50);
  const flags = active ? 0x01 : 0x00;

  const data = new Uint8Array(16);
  data.set([
    0xAA, 0xFA, 0x27,
    fwd & 0xFF, left & 0xFF, up & 0xFF, yaw & 0xFF,
    mxy, mz, myaw, flags,
    0x00, 0x00, 0x00, 0x00,
  ]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(
    data,
    `虚拟遥控(0x27) fwd:${fwd}% left:${left}% up:${up}% yaw:${yaw}% ${active ? 'ON' : 'STOP'}`,
    { quiet: true },
  );
}

// 修复：解锁怠速指令 - 确保16字节格式和正确的校验码
export async function unlockDrone() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x2B, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '解锁怠速指令');
}


// ===================================================================
// --- [新增功能] 实现了 "等待" 指令，用于暂停程序执行 ---
// ===================================================================
/**
 * 等待指定的秒数。这是一个纯软件延时，不向无人机发送任何指令。
 * @param {number} DURATION - 等待的秒数，从Blockly积木传入。
 */
export async function wait(DURATION) {
  console.log(`[API] 程序开始等待 ${DURATION} 秒...`);
  // 使用 Promise 和 setTimeout 创建一个异步延迟
  return new Promise(resolve => {
    // setTimeout 的时间单位是毫秒，所以需要将秒数乘以1000
    setTimeout(() => {
      console.log(`[API] ${DURATION} 秒等待结束。`);
      resolve(); // Promise 完成，程序可以继续执行
    }, DURATION * 1000);
  });
}
// ===================================================================


// 适配飞控 pzstudio_unpack.cpp:420 — 飞行速度钳位 5–100cm/s（防止 0 导致水平移动卡死）
export async function setFlightSpeed(speed) {
  const raw = Number(speed);
  const s = Number.isFinite(raw) ? Math.max(5, Math.min(100, Math.round(raw))) : 30;
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x28, (s >> 8) & 0xFF, s & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `设置飞行速度 - 速度: ${s}cm/s`);
}

// 新增：时间飞行指令 - 按时间飞行（*0.01秒）
export async function flyDirectionByTime(direction, timeMs) {
  const directionCodes = { 'forward': 0x31, 'backward': 0x32, 'left': 0x33, 'right': 0x34, 'up': 0x35, 'down': 0x36 };
  const t = clampUint16(timeMs, 0);
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x51, directionCodes[direction] ?? 0x31, (t >> 8) & 0xFF, t & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `时间飞行指令 - 方向: ${direction}, 时间: ${t * 0.01}秒`);
}



// 修复：切换OpenMV模式指令 - 确保16字节格式
export async function switchOpenMvMode(mode) {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xA0, parseInt(mode, 16), 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `切换OpenMV模式 - 模式: ${mode}`);
}

// 修复：切换前OpenMV模式指令 - 确保16字节格式
export async function switchPrevOpenMvMode(mode) {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xA1, parseInt(mode, 16), 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `切换前OpenMV模式 - 模式: ${mode}`);
}

// 适配飞控 pzstudio_unpack.cpp:425 -> Commulink.cpp:38 -> drv_LED.cpp:16-30：
// 飞控底层 set_LedBrightness 只接受 0-100 亮度百分比（>100 的通道会被直接忽略），
// 因此将积木输入的标准 0-255 RGB 自动线性映射为 0-100 写入字节 6-8。
function toFirmwareLedPercent(value) {
  const n = Number(value);
  if (!Number.isFinite(n)) return 0;
  return Math.round((Math.max(0, Math.min(255, n)) / 255) * 100);
}

export async function setAircraftLightRgb(r, g, b) {
  const rPct = toFirmwareLedPercent(r);
  const gPct = toFirmwareLedPercent(g);
  const bPct = toFirmwareLedPercent(b);
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x26, 0x14, 0x00, 0x00, rPct, gPct, bPct, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `设置飞机大灯RGB - R:${r}(${rPct}%), G:${g}(${gPct}%), B:${b}(${bPct}%)`);
}

// 修复：设置编程台标签指令 - 确保16字节格式
export async function setProgrammingStationTag() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF3, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '设置编程台标签指令');
}

export async function setLineFollowingLabThreshold(values) {
  if (!validLineLab(values)) throw new RangeError('Invalid OpenMV LAB thresholds');
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF2]);
  const view = new DataView(data.buffer);
  values.forEach((value, index) => view.setInt16(3 + 2 * index, value, false));
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '设置LAB阈值指令');
}

// 适配飞控 pzstudio_unpack.cpp:588 — 编程台起飞高度 uint16 小端序在字节3-4位置
export async function setProgrammingStationTakeoffHeight(height) {
  const val = Math.max(0, Math.round(Number(height) || 0)) & 0xFFFF;
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF7, val & 0xFF, (val >> 8) & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `设置编程台起飞高度 - 高度: ${val}cm`);
}

// 修复：定点当前标签高度指令 - 高度2字节在字节3-4位置
export async function fixedPointCurrentTagHeight(heightCm) {
  const val = Math.max(0, Math.round(Number(heightCm) || 0)) & 0xFFFF;
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xA6, (val >> 8) & 0xFF, val & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `定点当前标签高度 - 高度: ${val}cm`);
}

// 适配飞控 pzstudio_unpack.cpp:290 — 循线方向在字节6(data[3])，兼容 '01'-'04' 与英文方向名
export async function lineFollowingFlight(direction) {
  const directionCodes = {
    '01': 0x01, '02': 0x02, '03': 0x03, '04': 0x04,
    forward: 0x01, backward: 0x02, left: 0x03, right: 0x04,
  };
  const dirByte = directionCodes[String(direction)] ?? (parseInt(direction, 16) & 0xFF);
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x41, 0x00, 0x00, 0x00, dirByte, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `循线飞行指令 - 方向: ${direction} (0x${dirByte.toString(16)})`);
}

// 修复：拍照保存到C盘指令 - 确保16字节格式
export async function takePhotoSaveCDrive() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x2C, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '拍照保存到C盘指令');
}

// 修复：停止循线指令 - 确保16字节格式
export async function stopLineFollowing() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF1, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '停止循线指令');
}

// 修复：数据响应确认指令 - 确保16字节格式
export async function dataResponseAcknowledgment() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x71, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '数据响应确认指令');
}

// 修复：二维码校准指令 - 确保16字节格式
export async function droneQrCodeCalibration() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x21, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '二维码校准指令');
}

// 适配飞控 pzstudio_unpack.cpp:537-546 — X/Y偏移大端序float在字节3-10位置
export async function qrCodeCalibrationOffset(xOffset, yOffset) {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF5, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);

  const view = new DataView(data.buffer);
  view.setFloat32(3, Number(xOffset) || 0, false); // 大端序匹配固件反序拼装
  view.setFloat32(7, Number(yOffset) || 0, false);

  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `二维码校准偏移 - X:${xOffset}, Y:${yOffset}`);
}

// 修复：距离偏移指令 - 方向和偏移类型在字节3-4位置
export async function distanceOffset(direction, offsetType) {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF6, parseInt(direction), parseInt(offsetType), 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `距离偏移 - 方向:${direction}, 类型:${offsetType}`);
}

// 适配飞控 pzstudio_unpack.cpp:597 — 舵机角度 uint16 小端序在字节3-4位置 (0-180°)
export async function controlDroneServo(angle) {
  const val = Math.max(0, Math.min(180, Math.round(Number(angle) || 0)));
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF8, val & 0xFF, (val >> 8) & 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `控制舵机 - 角度: ${val}°`);
}

// 修复：发射红外数据指令 - 4字节数据在字节3-6位置
export async function emitInfraredData(byte1, byte2, byte3, byte4) {
  const toByte = (v) => {
    const n = Number(v);
    return Number.isFinite(n) ? (Math.round(n) & 0xFF) : 0;
  };
  const b1 = toByte(byte1);
  const b2 = toByte(byte2);
  const b3 = toByte(byte3);
  const b4 = toByte(byte4);
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xF9, b1, b2, b3, b4, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `发射红外数据 - 数据: ${b1},${b2},${b3},${b4}`);
}

// 适配飞控 pzstudio_unpack.cpp:616-619 — 定点当前位置高度大端序float在字节3-6位置
export async function fixedPointCurrentPositionHeight(height) {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xA8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);

  const view = new DataView(data.buffer);
  view.setFloat32(3, Number(height) || 0, false); // 大端序匹配固件反序拼装

  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, `定点当前位置高度 - 高度: ${height}cm`);
}

// 修复：请求传感器数据指令 - 确保16字节格式
export async function requestSensorData() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0x71, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '请求传感器数据');
}

// 实验固件蓝牙安全扩展 0xE1：查询锁状态（resetSession=true 表示新连接握手）
export async function bleAuthQuery(resetSession = true) {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xE1, 0x01, resetSession ? 0x01 : 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '查询设备密码状态(0xE1)');
}

// 实验固件蓝牙安全扩展 0xE1：提交 4-6 位数字密码解锁会话
export async function bleAuthUnlock(pin) {
  const clean = String(pin ?? '').trim();
  if (!/^\d{4,6}$/.test(clean)) {
    throw new Error('密码必须为 4-6 位数字');
  }
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xE1, 0x02, clean.length, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  for (let i = 0; i < clean.length; i++) {
    data[5 + i] = clean.charCodeAt(i);
  }
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '提交设备连接密码(0xE1)');
}

// 实验固件蓝牙安全扩展 0xE1：设置/修改/清除密码（pin='' 为清除）
export async function bleAuthSetPin(pin = '') {
  const clean = String(pin ?? '').trim();
  if (clean.length > 0 && !/^\d{4,6}$/.test(clean)) {
    throw new Error('密码必须为 4-6 位数字');
  }
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xE1, 0x03, clean.length, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  for (let i = 0; i < clean.length; i++) {
    data[5 + i] = clean.charCodeAt(i);
  }
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, clean.length > 0 ? '设置/修改设备密码(0xE1)' : '清除设备密码(0xE1)');
}

// 实验固件蓝牙安全扩展 0xE1：断开前注销会话，立即重新上锁
export async function bleAuthLogout() {
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xE1, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '锁定当前蓝牙会话(0xE1)');
}

// 实验固件蓝牙安全扩展 0xE1：忘记密码快捷重置（需飞机地面未解锁且倒扣翻面 + 10 个 '0'）
export async function bleAuthResetPin() {
  const data = new Uint8Array(16);
  data.set([
    0xAA, 0xFA, 0xE1, 0x06, 10,
    0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30,
  ]);
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, '倒扣快捷重置设备密码(0xE1 0x06)');
}

// 实验固件蓝牙改名扩展 0xE2：设置自定义广播名 PZ-<suffix>（空串恢复出厂名）
export async function bleRenameDevice(suffix = '') {
  const clean = String(suffix ?? '').trim();
  if (clean.length > 0 && !/^[A-Za-z0-9_-]{1,11}$/.test(clean)) {
    throw new Error('蓝牙广播名后缀仅支持 1-11 位字母、数字、- 或 _');
  }
  const data = new Uint8Array(16);
  data.set([0xAA, 0xFA, 0xE2, clean.length, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
  for (let i = 0; i < clean.length; i++) {
    data[4 + i] = clean.charCodeAt(i);
  }
  data[15] = calculateChecksum(data);
  return sendBluetoothData(data, clean.length > 0 ? `修改飞机蓝牙名 PZ-${clean} (0xE2)` : '恢复出厂蓝牙名(0xE2)');
}
