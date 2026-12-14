import * as Blockly from 'blockly/core';
import { javascriptGenerator } from 'blockly/javascript';
import { t } from './locale.js';
import * as DroneProtocol from './drone-api.js';
import { normalizeKeyValue } from './keys.js';
import { buildStuntCommandPayload, planStuntTrajectory, STUNT_BLOCK_IDS } from './stunts.js';
import { assembleJpeg, lineLabFromBlock, maxPhotoChunkSize, maxPhotoFragments, readPhotoFragment, validLineLab } from './vision.js';

javascriptGenerator.addReservedWords('highlightBlock,stepGate,__readVars,executeCommand,sensors,checkLoop,waitForKey,isKeyPressed');

const responseWaitQueue = new Map();
let responseWaitId = 0;
const currentExecutionAborter = { value: null };
const keyPressDebounce = new Map();

const communicationLog = [];

function logCommunication(direction, data, description) {
  const hex = data ? Array.from(data).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ') : 'N/A';
  const logEntry = {
    timestamp: new Date().toISOString(),
    direction,
    description,
    hex,
  };
  communicationLog.push(logEntry);
  console.log(`[COMM LOG] ${direction} | ${description} | ${hex}`);
}

const COMMAND_PRIORITY = {
  NORMAL: 0,
  EMERGENCY_LAND: 100
};

let currentCommandPriority = COMMAND_PRIORITY.NORMAL;

function canInterruptCommand(newPriority, currentPriority) {
  return newPriority === COMMAND_PRIORITY.EMERGENCY_LAND && currentPriority !== COMMAND_PRIORITY.EMERGENCY_LAND;
}

const MIN_VOLTAGE_TAKEOFF = 3.60;
const MIN_VOLTAGE_FLIGHT = 3.60;
let autoLandTimer = null;
let telemetryPollTimer = null;
let telemetryInitialTimer = null;
let receiveBuffer = new Uint8Array(0);
let legacySensorTimer;
const legacySensorLength = 60;
const firmwareSensorLength = 72;
const visionTelemetryTimeoutMs = 4500;
const photoStartTimeoutMs = 15000;
const photoAckRetryMs = 1800;
const photoPartialTimeoutMs = 700;
const photoFragmentRetryMs = 1500;
const photoFragmentTimeoutMs = 9500;
const maxPhotoAckRetries = 2;
const maxPhotoFragmentRetries = 5;
const cameraModeTimeoutMs = 3000;
const groundCameraModes = new Map([
  ['downTag', { key: 'downMode', value: 'tag', code: 0xa0, send: () => DroneProtocol.switchOpenMvMode('01') }],
  ['downLine', { key: 'downMode', value: 'line', code: 0xa0, send: () => DroneProtocol.switchOpenMvMode('03') }],
  ['frontTag', { key: 'frontMode', value: 'tag', code: 0xa1, send: () => DroneProtocol.switchPrevOpenMvMode('01') }],
  ['frontColor', { key: 'frontMode', value: 'color', code: 0xa1, send: () => DroneProtocol.switchPrevOpenMvMode('02') }],
]);

// [新增] 缓冲区监控定时器
let bufferMonitorTimer = null;

function startBufferMonitoring() {
  if (bufferMonitorTimer) clearInterval(bufferMonitorTimer);
  bufferMonitorTimer = setInterval(() => {
    if (receiveBuffer.length > 0) {
      const bufferHex = Array.from(receiveBuffer).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
      console.log(`%c[缓冲区监控] 当前缓冲区: ${receiveBuffer.length} 字节: ${bufferHex}`, 'color: magenta;');
    }
  }, 2000); // 每2秒检查一次
}

function stopBufferMonitoring() {
  if (bufferMonitorTimer) {
    clearInterval(bufferMonitorTimer);
    bufferMonitorTimer = null;
  }
}

// =================================================================
// [核心] 主逻辑导出
// =================================================================

export function createExecution(state, editor, bluetooth, showStatus, download, onPhoto = null, onDebugStateChanged = null) {
  const { isExecuting, setIsExecuting, sensorData, updateSensorData, updateExecutionStatus, connectedDevice, sensorPromiseResolver, flightStatus, updateFlightStatus } = state;
  const { blocklyWorkspace, droneBlockDefinitions, sensorBlockDefinitions } = editor;
  const { connectDevice: originalConnectDevice, reconnectLast: originalReconnectLast } = bluetooth;
  let runningCode;
  let debugPaused = false;
  let debugStepCredits = 0;
  let debugWaiters = [];
  let visionTimer;
  let lastGroundTelemetryAt = null;
  let photoTransfer;
  let cameraModeChange;
  const savedPhotos = new Map();

  // 真机 3D 画面专用位姿（与原始光流速度 opticalFlowX/Y 和原始角速度 gyroZ 彻底隔离，防止真机画面乱飘；
  // 高度优先使用实机 0x71 激光定高实时同步，水平位姿与航向仅在收到飞控 0x00 确认后按指令平滑推进）
  const realPose = { x: 0, y: 0, alt: 0, yaw: 0, speedCm: 30 };
  let poseAnimTimer = null;
  let lastLaserSyncAt = 0;
  let takeoffConfirmedAt = 0;
  let consecutiveGroundPackets = 0;
  let consecutiveAirPackets = 0;

  const emitRealPose = (extra = {}) => {
    if (state.isSimulating?.value) return;
    updateSensorData({
      viewX: realPose.x,
      viewY: realPose.y,
      viewAlt: realPose.alt,
      viewYaw: realPose.yaw,
      ...extra,
    });
  };

  const syncRealPoseToView = () => {
    emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
  };

  const stopRealPoseAnim = () => {
    if (poseAnimTimer) {
      clearInterval(poseAnimTimer);
      poseAnimTimer = null;
    }
    if (!state.isSimulating?.value) {
      updateSensorData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
    }
  };

  const resetRealPose = () => {
    stopRealPoseAnim();
    realPose.x = 0;
    realPose.y = 0;
    realPose.alt = 0;
    realPose.yaw = 0;
    consecutiveGroundPackets = 0;
    consecutiveAirPackets = 0;
    emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
  };

  const planRealPose = (blockId, params = {}) => {
    const rad = (realPose.yaw * Math.PI) / 180;
    if (blockId === 'take_off') {
      const hM = Math.max(0, Math.min(3.0, (Number(params.HEIGHT) || 100) / 100));
      const dist = Math.abs(hM - realPose.alt);
      return {
        blockId,
        isVertical: true,
        x: realPose.x,
        y: realPose.y,
        alt: hM,
        yaw: realPose.yaw,
        durationMs: Math.max(900, (dist / 0.45) * 1000 + 500),
        pitch: 0,
        roll: 0,
        speedMs: 0.45,
      };
    }
    if (blockId === 'land_drone' || blockId === 'emergency_stop') {
      const velM = blockId === 'emergency_stop'
        ? 0.8
        : Math.max(0.1, Math.min(1.0, (Number(params.SPEED) || 30) / 100));
      return {
        blockId,
        isVertical: true,
        isLanding: true,
        x: realPose.x,
        y: realPose.y,
        alt: 0,
        yaw: realPose.yaw,
        durationMs: Math.max(600, (realPose.alt / velM) * 1000),
        pitch: 0,
        roll: 0,
        speedMs: velM,
      };
    }
    if (blockId === 'fixed_point_current_tag_height' || blockId === 'fixed_point_current_position_height') {
      const hM = Math.max(0, Math.min(3.0, (Number(params.HEIGHT) || 100) / 100));
      return {
        blockId,
        isVertical: true,
        x: realPose.x,
        y: realPose.y,
        alt: hM,
        yaw: realPose.yaw,
        durationMs: Math.max(600, (Math.abs(hM - realPose.alt) / 0.45) * 1000),
        pitch: 0,
        roll: 0,
        speedMs: 0.45,
      };
    }
    if (blockId === 'fly_waypoint_3d') {
      const fwdM = (Number(params.FWD) || 0) / 100;
      const leftM = (Number(params.LEFT) || 0) / 100;
      const upM = (Number(params.UP) || 0) / 100;
      const velM = Math.max(0.15, Math.min(3.0, realPose.speedCm / 100));
      const dx = Math.sin(rad) * fwdM - Math.cos(rad) * leftM;
      const dy = Math.cos(rad) * fwdM + Math.sin(rad) * leftM;
      const distM = Math.hypot(fwdM, leftM, upM);
      const horiz = Math.hypot(fwdM, leftM) || 1;
      const pitch = Math.abs(fwdM) > 0.01 ? -(fwdM / horiz) * 6 : 0;
      const roll = Math.abs(leftM) > 0.01 ? -(leftM / horiz) * 6 : 0;
      return {
        blockId,
        isVertical: Math.abs(upM) > 0.01,
        x: realPose.x + dx,
        y: realPose.y + dy,
        alt: Math.max(0.15, Math.min(3.0, realPose.alt + upM)),
        yaw: realPose.yaw,
        durationMs: Math.max(350, (distM / velM) * 1000),
        pitch,
        roll,
        speedMs: velM,
      };
    }
    if (blockId === 'fly_direction') {
      const dir = String(params.DIRECTION || 'forward');
      const distM = Math.max(0, (Number(params.DISTANCE) || 50) / 100);
      const velM = Math.max(0.1, Math.min(3.0, realPose.speedCm / 100));
      const isVertical = dir === 'up' || dir === 'down';
      let nx = realPose.x;
      let ny = realPose.y;
      let nAlt = realPose.alt;
      let pitch = 0;
      let roll = 0;
      if (dir === 'up') nAlt = Math.min(3.0, realPose.alt + distM);
      else if (dir === 'down') nAlt = Math.max(0.1, realPose.alt - distM);
      else if (dir === 'forward') { nx += Math.sin(rad) * distM; ny += Math.cos(rad) * distM; pitch = -6; }
      else if (dir === 'backward') { nx -= Math.sin(rad) * distM; ny -= Math.cos(rad) * distM; pitch = 6; }
      else if (dir === 'right') { nx += Math.cos(rad) * distM; ny -= Math.sin(rad) * distM; roll = 6; }
      else if (dir === 'left') { nx -= Math.cos(rad) * distM; ny += Math.sin(rad) * distM; roll = -6; }
      return {
        blockId,
        isVertical,
        x: nx,
        y: ny,
        alt: nAlt,
        yaw: realPose.yaw,
        durationMs: Math.max(600, (distM / velM) * 1000),
        pitch,
        roll,
        speedMs: velM,
      };
    }
    if (blockId === 'rotate_drone') {
      const sign = String(params.DIRECTION || 'clockwise') === 'clockwise' ? 1 : -1;
      const angle = Math.max(0, Number(params.ANGLE) || 90);
      return {
        blockId,
        isVertical: false,
        x: realPose.x,
        y: realPose.y,
        alt: realPose.alt,
        yaw: realPose.yaw + sign * angle,
        durationMs: Math.max(500, (angle / 56) * 1000),
        pitch: 0,
        roll: 0,
        speedMs: 0,
      };
    }
    return null;
  };

  const startRealPoseAnim = (plan) => {
    stopRealPoseAnim();
    if (!plan) return;
    const start = { x: realPose.x, y: realPose.y, alt: realPose.alt, yaw: realPose.yaw };
    const startedAt = performance.now();
    poseAnimTimer = setInterval(() => {
      if (state.isSimulating?.value) {
        stopRealPoseAnim();
        return;
      }
      const now = performance.now();
      const rawT = Math.min(0.95, (now - startedAt) / plan.durationMs);
      const ease = rawT < 0.5 ? 2 * rawT * rawT : 1 - Math.pow(-2 * rawT + 2, 2) / 2;
      realPose.x = start.x + (plan.x - start.x) * ease;
      realPose.y = start.y + (plan.y - start.y) * ease;
      realPose.yaw = start.yaw + (plan.yaw - start.yaw) * ease;
      // 仅当本次是垂直动作且超过 1.5s 未收到实机激光定高时才按计划高度插值，否则以实机激光定高为准
      const hasFreshLaser = now - lastLaserSyncAt < 1500;
      if (plan.isVertical && !hasFreshLaser) {
        realPose.alt = start.alt + (plan.alt - start.alt) * ease;
      }
      emitRealPose({
        simPitch: plan.pitch,
        simRoll: plan.roll,
        simSpeed: plan.speedMs,
      });
    }, 40);
  };

  const finishRealPoseAnim = (plan) => {
    stopRealPoseAnim();
    if (!plan) return;
    realPose.x = plan.x;
    realPose.y = plan.y;
    realPose.yaw = ((plan.yaw % 360) + 360) % 360;
    const hasFreshLaser = performance.now() - lastLaserSyncAt < 2000;
    if (plan.isLanding) {
      realPose.alt = 0;
    } else if (plan.isVertical && (!hasFreshLaser || (plan.blockId === 'take_off' && realPose.alt < 0.06))) {
      // 仅当激光数据过期时才回退到目标高度；若有新鲜实机激光高度则直接保持真实高度
      if (!hasFreshLaser) realPose.alt = plan.alt;
    }
    emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
  };

  const isPaused = () => debugPaused;
  const flushDebugWaiters = () => {
    const list = debugWaiters;
    debugWaiters = [];
    for (const fn of list) fn();
  };
  const pauseExecution = () => {
    if (!isExecuting.value || debugPaused) return;
    debugPaused = true;
    showStatus('已请求暂停（当前指令完成后暂停）', 'info');
    onDebugStateChanged?.();
  };
  const resumeExecution = () => {
    if (!isExecuting.value || !debugPaused) return;
    debugPaused = false;
    debugStepCredits = 0;
    flushDebugWaiters();
    showStatus('继续执行程序', 'info');
    onDebugStateChanged?.();
  };
  const stepExecution = () => {
    if (!isExecuting.value) return;
    debugPaused = true;
    debugStepCredits += 1;
    flushDebugWaiters();
    onDebugStateChanged?.();
  };
  const waitDebugGate = (signal) => {
    if (!debugPaused) return Promise.resolve();
    if (debugStepCredits > 0) {
      debugStepCredits -= 1;
      return Promise.resolve();
    }
    return new Promise((resolve, reject) => {
      if (signal.aborted) return reject(new Error('Execution was stopped'));
      const onResume = () => {
        signal.removeEventListener('abort', onAbort);
        if (debugPaused && debugStepCredits > 0) debugStepCredits -= 1;
        resolve();
      };
      const onAbort = () => {
        debugWaiters = debugWaiters.filter((fn) => fn !== onResume);
        reject(new Error('Execution was stopped'));
      };
      debugWaiters.push(onResume);
      signal.addEventListener('abort', onAbort, { once: true });
    });
  };
  const buildVarReader = (workspace) => {
    const vars = workspace.getVariableMap?.()?.getAllVariables?.() || [];
    if (vars.length === 0 || !javascriptGenerator.nameDB_) return '() => []';
    const entries = vars.map((v) => {
      const jsName = javascriptGenerator.nameDB_.getName(
        v.getId(),
        Blockly.Names.NameType.VARIABLE,
      );
      const label = JSON.stringify(v.name);
      return `{ name: ${label}, value: typeof ${jsName} === 'undefined' ? '' : String(${jsName}) }`;
    });
    return `() => [${entries.join(', ')}]`;
  };
  const uint8ToBase64 = (bytes) => {
    let binary = '';
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
      binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
    }
    return typeof btoa === 'function' ? btoa(binary) : '';
  };

  const toCamelCase = (str) => str.replace(/_([a-z])/g, (g) => g[1].toUpperCase());

  function getCommandCode(blockId, params) {
    switch (blockId) {
      case 'take_off': return 0x22;
      case 'land_drone':
        const landingType = params?.TYPE || 'normal';
        return landingType === 'normal' ? 0x2F : 0xF4;
      case 'fly_direction': return 0x23;
      case 'fly_waypoint_3d': return 0x24;
      case 'rotate_drone': return 0x25;
      case 'flip_drone': return 0x29;
      case 'stunt_action': return 0x2A;
      case 'unlock_drone': return 0x2B;
      case 'set_flight_speed': return 0x28;
      case 'take_photo_save_c_drive': return 0x2C;
      case 'emergency_stop': return 0xF4;
      case 'switch_open_mv_mode': return 0xA0;
      case 'switch_prev_open_mv_mode': return 0xA1;
      case 'set_aircraft_light_rgb': return 0x26;
      case 'set_programming_station_tag': return 0xF3;
      case 'set_line_following_lab_threshold': return 0xF2;
      case 'fixed_point_current_tag_height': return 0xA6;
      case 'line_following_flight': return 0x41;
      case 'stop_line_following': return 0xF1;
      case 'data_response_acknowledgment': return 0x71;
      case 'drone_qr_code_calibration': return 0x21;
      case 'qr_code_calibration_offset': return 0xF5;
      case 'distance_offset': return 0xF6;
      case 'control_drone_servo': return 0xF8;
      case 'emit_infrared_data': return 0xF9;
      case 'fixed_point_current_position_height': return 0xA8;
      case 'set_programming_station_takeoff_height': return 0xF7;
      default: return null;
    }
  }

  function getCommandName(commandCode) {
    switch (commandCode) {
      case 0x22: return '起飞';
      case 0x2F: return '普通降落';
      case 0x2E: return '定点降落';
      case 0x23: return '移动';
      case 0x24: return '三轴航点';
      case 0x25: return '旋转';
      case 0x29: return '空中翻滚';
      case 0x2A: return '连续特技';
      case 0x2B: return '解锁';
      case 0x28: return '设置飞行速度';
      case 0x2C: return '拍照';
      case 0xF4: return '急停';
      case 0x26: return '设置飞机灯光RGB';
      case 0x21: return '无人机二维码校准';
      case 0x41: return '循线飞行';
      case 0x71: return '数据响应确认';
      case 0xF1: return '停止循线';
      case 0xF2: return '设置循线LAB阈值';
      case 0xF3: return '设置编程台标签';
      case 0xF5: return '二维码校准偏移';
      case 0xF6: return '距离偏移';
      case 0xF7: return '设置编程台起飞高度';
      case 0xF8: return '控制舵机';
      case 0xF9: return '发射红外数据';
      case 0xA0: return '切换OpenMV模式';
      case 0xA1: return '切换上一个OpenMV模式';
      case 0xA6: return '定点当前标签高度';
      case 0xA8: return '定点当前位置高度';
      default: return `未知指令(0x${commandCode.toString(16).toUpperCase()})`;
    }
  }

  function needsTwoStageResponse(blockId) {
    // 适配固件 acfly-edu(slow)_20250606_test：
    // - unlock_drone 在 pzstudio_unpack.cpp:206 回 0x00（收到），在 Modes.cpp:865 通过 runPreflightCheck 后才回 0x01（真正解锁进入 Mode 35）
    // - land_drone 在已解锁/飞行中时，由 Modes.cpp:872 在真正触地关电机+3s 冷却后回 0x01，须等两阶段；地面未解锁时单阶段放行
    // - 急停在未解锁时不会触发 Modes.cpp:871 的 0x01
    if (blockId === 'land_drone') {
      return Boolean(flightStatus.isArmed || flightStatus.isFlying || realPose.alt >= 0.06);
    }
    const twoStageCommands = [
      'unlock_drone', 'take_off', 'fly_direction', 'fly_waypoint_3d', 'rotate_drone', 'flip_drone', 'stunt_action',
      'set_flight_speed', 'switch_open_mv_mode',
      'switch_prev_open_mv_mode', 'set_aircraft_light_rgb', 'set_programming_station_tag',
      'set_line_following_lab_threshold', 'fixed_point_current_tag_height',
      'line_following_flight', 'stop_line_following', 'data_response_acknowledgment',
      'drone_qr_code_calibration', 'qr_code_calibration_offset', 'distance_offset',
      'control_drone_servo', 'emit_infrared_data', 'fixed_point_current_position_height',
      'set_programming_station_takeoff_height'
    ];
    return twoStageCommands.includes(blockId);
  }

  async function checkVoltageForTakeoff() {
    try {
      showStatus('🔋 检查电压...', 'info');
      logCommunication('SENT', null, 'Requesting Sensor Data for Voltage Check');
      const freshPacket = new Promise((resolve) => {
        const timer = setTimeout(() => {
          if (sensorPromiseResolver.value?.timer === timer) {
            sensorPromiseResolver.value = null;
          }
          resolve(sensorData);
        }, 1500);
        sensorPromiseResolver.value = {
          timer,
          resolve: (data) => {
            clearTimeout(timer);
            resolve(data);
          },
        };
      });
      await DroneProtocol.requestSensorData();
      await freshPacket;
      const voltage = sensorData.voltage;
      if (voltage < MIN_VOLTAGE_TAKEOFF) {
        showStatus(`❌ 电压不足！当前电压: ${voltage.toFixed(2)}V，最低要求: ${MIN_VOLTAGE_TAKEOFF}V`, 'error');
        return false;
      }
      showStatus(`✅ 电压检查通过: ${voltage.toFixed(2)}V`, 'success');
      return true;
    } catch (error) {
      showStatus(`❌ 电压检查失败: ${error.message}`, 'error');
      return false;
    }
  }

  function checkVoltageInFlight() {
    const voltage = sensorData.voltage;
    const now = Date.now();
    if (now - flightStatus.lastVoltageCheck > 5000) {
      updateFlightStatus({ lastVoltageCheck: now });
      if (voltage < MIN_VOLTAGE_FLIGHT && !flightStatus.lowVoltageWarned) {
        updateFlightStatus({ lowVoltageWarned: true });
        showStatus(`⚠️ 电量不足！当前电压: ${voltage.toFixed(2)}V，正在自动降落...`, 'warning');
        executeEmergencyLanding('电量不足');
      }
    }
  }

  async function executeEmergencyLanding(reason) {
    try {
      runningCode?.abort();
      showStatus(`🚨 紧急降落: ${reason}`, 'warning');
      currentCommandPriority = COMMAND_PRIORITY.EMERGENCY_LAND;
      responseWaitQueue.clear();
      if (currentExecutionAborter.value) {
        currentExecutionAborter.value(new Error(`Emergency landing: ${reason}`));
      }
      setIsExecuting(false);
      updateFlightStatus({ isLanding: true });
      logCommunication('SENT', null, `Auto-Land Command (0x2F). Reason: ${reason}`);
      // 安全修复：低电量/异常自动降落必须发送 0x2F 普通降落，绝不发送 0xF4 空中直接断桨！
      await DroneProtocol.landDrone(30);
      setTimeout(() => {
        updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
        currentCommandPriority = COMMAND_PRIORITY.NORMAL;
        onDebugStateChanged?.();
        showStatus(`✅ 紧急降落完成: ${reason}`, 'info');
      }, 3000);
    } catch (error) {
      showStatus(`❌ 紧急降落失败: ${error.message}`, 'error');
    }
  }

  function startAutoLandTimer() {
    clearTimeout(autoLandTimer);
    autoLandTimer = setTimeout(() => {
      if (flightStatus.isFlying && !flightStatus.isLanding) {
        executeEmergencyLanding('指令执行超时');
      }
    }, 10000);
  }

  function resetAutoLandTimer() {
    clearTimeout(autoLandTimer);
    autoLandTimer = null;
  }

  function waitForTwoStageResponse(
    blockId,
    params,
    priority = COMMAND_PRIORITY.NORMAL,
    expectedCommandCode = null,
    onStage1Confirmed = null,
  ) {
    return new Promise((resolve, reject) => {
      if (currentExecutionAborter.value && canInterruptCommand(priority, currentCommandPriority)) {
        currentExecutionAborter.value(new Error(`Command interrupted by ${blockId}`));
      }
      currentExecutionAborter.value = reject;
      if (priority === COMMAND_PRIORITY.EMERGENCY_LAND) {
        currentCommandPriority = priority;
      }

      const currentId = ++responseWaitId;
      let stage1Completed = false;
      let retryCount = 0;
      const maxRetries = 10;
      let stage1Timer = null;
      let acceptTimer = null;
      let stage2Timer = null;
      const requireAcceptByte = expectedCommandCode === 0x2A;

      const cleanup = () => {
        clearTimeout(stage1Timer);
        clearTimeout(acceptTimer);
        clearTimeout(stage2Timer);
        stage1Timer = null;
        acceptTimer = null;
        stage2Timer = null;
        if (currentExecutionAborter.value === reject) currentExecutionAborter.value = null;
        responseWaitQueue.delete(currentId);
        resetAutoLandTimer();
        currentCommandPriority = COMMAND_PRIORITY.NORMAL;
      };

      const sendCommand = async () => {
        try {
          const blockDef = droneBlockDefinitions.find(b => b.id === blockId);
          let commandFunction, commandArgs, label;
          if (blockId === 'emergency_stop') {
            commandFunction = DroneProtocol.emergencyStop;
            commandArgs = [];
            label = blockDef ? t(blockDef.nameKey) : '急停';
          } else if (blockId === 'land_drone') {
            commandFunction = DroneProtocol.landDrone;
            commandArgs = [params?.SPEED || 30];
            label = blockDef ? t(blockDef.nameKey) : '降落';
          } else if (blockId === 'fly_waypoint_3d') {
            commandFunction = DroneProtocol.flyWaypoint3D;
            commandArgs = [params?.FWD ?? 0, params?.LEFT ?? 0, params?.UP ?? 0];
            label = '三轴航点(0x24)';
          } else if (blockId === 'stunt_action') {
            commandFunction = DroneProtocol.stuntAction;
            commandArgs = [params?.TYPE ?? 1, params?.DIR ?? 1, params?.P1 ?? 0, params?.P2 ?? 0, params?.SPEED ?? 0];
            label = '连续特技(0x2A)';
          } else {
            if (!blockDef) throw new Error(`指令定义 ${blockId} 未找到`);
            const commandFunctionName = toCamelCase(blockId);
            commandFunction = DroneProtocol[commandFunctionName];
            commandArgs = params ? Object.values(params) : [];
            label = t(blockDef.nameKey);
          }

          if (typeof commandFunction === 'function') {
            logCommunication('SENT', null, `重发指令 (第${retryCount + 1}次): ${label}`);
            await commandFunction(...commandArgs);
          }
        } catch (error) {
          console.error(`重发指令失败: ${error.message}`);
        }
      };

      const stage1TimeoutHandler = async () => {
        if (responseWaitQueue.has(currentId) && !stage1Completed) {
          retryCount++;
          if (retryCount <= maxRetries) {
            console.log(`[两阶段响应] ${blockId} 第一阶段超时，重发指令 (第${retryCount}次)`);
            await sendCommand();
            stage1Timer = setTimeout(stage1TimeoutHandler, 500);
          } else {
            const waiter = responseWaitQueue.get(currentId);
            waiter.reject(new Error(`${blockId} 指令重试${maxRetries}次后仍无响应（飞控未返回 0x00 接收确认，请检查蓝牙串口通信）`));
          }
        }
      };

      const markStage1Confirmed = () => {
        if (stage1Completed) return;
        stage1Completed = true;
        clearTimeout(stage1Timer);
        clearTimeout(acceptTimer);
        stage1Timer = null;
        acceptTimer = null;
        // 飞控已确认收到指令(0x00/0x02)并正在执行，取消 10s 无响应保护定时器，避免长距离飞行(>3m)被误判超时
        resetAutoLandTimer();
        console.log(`[两阶段响应] ${blockId} 第一阶段完成，指令已发送，等待第二阶段...`);
        onStage1Confirmed?.();
        if (blockId === 'unlock_drone') {
          showStatus('飞控已收到解锁指令(0x00)，等待飞控自检通过并启动电机(0x01)...', 'info');
          stage2Timer = setTimeout(() => {
            if (!responseWaitQueue.has(currentId)) return;
            const v = Number(sensorData.voltage || 0);
            const vHint = v > 0 ? `当前电压 ${v.toFixed(2)}V` : '暂未读到电压';
            const waiter = responseWaitQueue.get(currentId);
            waiter.reject(
              new Error(
                `飞控已收到解锁指令但拒绝解锁（未返回 0x01）：${vHint}，请确认电池电压≥3.60V、上电静止校准完成且光流/定位正常（机身非红灯报警）`,
              ),
            );
          }, 5000);
        } else if (blockId === 'land_drone') {
          showStatus('飞控已收到降落指令(0x00)，正在平稳降落并等待上锁确认(0x01)...', 'info');
          // 兜底保护：若飞控本已上锁未在 Mode 35 中，最多等待 15s 自动结束，避免死等
          stage2Timer = setTimeout(() => {
            if (!responseWaitQueue.has(currentId)) return;
            const waiter = responseWaitQueue.get(currentId);
            waiter.resolve();
          }, 15000);
        } else if (blockId === 'flip_drone') {
          showStatus('飞控已收到翻滚指令(0x29 0x00)，等待翻滚与回原点完成(0x01)...', 'info');
          stage2Timer = setTimeout(() => {
            if (!responseWaitQueue.has(currentId)) return;
            const waiter = responseWaitQueue.get(currentId);
            waiter.reject(
              new Error('未收到翻滚完成信号(0x29 0x01)：请确认飞控已刷入 03 特技固件且已起飞离地'),
            );
          }, 7500);
        } else if (blockId === 'stunt_action') {
          const maxWaitMs = Math.max(15000, (Number(params?.EST_MS) || 8000) + 12000);
          stage2Timer = setTimeout(() => {
            if (!responseWaitQueue.has(currentId)) return;
            const waiter = responseWaitQueue.get(currentId);
            waiter.reject(new Error('连续轨迹特技(0x2A)执行超时，未收到完成信号(0x01)'));
          }, maxWaitMs);
        }
      };

      responseWaitQueue.set(currentId, {
        resolve: () => { cleanup(); resolve(); },
        reject: (err) => { cleanup(); reject(err); },
        blockId,
        priority,
        expectedCommandCode,
        requireAcceptByte,
        isStage1Done: () => stage1Completed,
        onGenericAck00: requireAcceptByte
          ? () => {
              // 收到通用 0x00：停止重发，等待 450ms 看飞控是否回 0x02（支持 0x2A 连续轨迹）；
              // 若为旧版原厂固件，仅回 0x00 不回 0x02，超时后自动无缝降级为分段执行。
              clearTimeout(stage1Timer);
              stage1Timer = null;
              resetAutoLandTimer();
              if (!stage1Completed && !acceptTimer) {
                acceptTimer = setTimeout(() => {
                  if (!responseWaitQueue.has(currentId) || stage1Completed) return;
                  const err = new Error('当前飞控固件不支持 0x2A 连续轨迹接口');
                  err.code = 'STUNT_UNSUPPORTED';
                  responseWaitQueue.get(currentId).reject(err);
                }, 450);
              }
            }
          : null,
        onAccepted: requireAcceptByte ? markStage1Confirmed : null,
        stage1Completed: markStage1Confirmed,
        isTwoStage: true
      });

      stage1Timer = setTimeout(stage1TimeoutHandler, 500);

      if (flightStatus.isFlying) {
        startAutoLandTimer();
      }
    });
  }

  function waitForResponse(blockId, params, priority = COMMAND_PRIORITY.NORMAL, expectedCommandCode = null) {
    return new Promise((resolve, reject) => {
      if (currentExecutionAborter.value && canInterruptCommand(priority, currentCommandPriority)) {
        currentExecutionAborter.value(new Error(`Command interrupted by ${blockId}`));
      }
      currentExecutionAborter.value = reject;
      if (priority === COMMAND_PRIORITY.EMERGENCY_LAND) {
        currentCommandPriority = priority;
      }
      const currentId = ++responseWaitId;
      const timeoutTime = 10000;
      const cleanup = () => {
        if (currentExecutionAborter.value === reject) currentExecutionAborter.value = null;
        responseWaitQueue.delete(currentId);
        resetAutoLandTimer();
        currentCommandPriority = COMMAND_PRIORITY.NORMAL;
      };
      const timeoutHandler = () => {
        if (responseWaitQueue.has(currentId)) {
          const waiter = responseWaitQueue.get(currentId);
          waiter.reject(new Error(`${blockId} 指令执行超时`));
          if (flightStatus.isFlying && !flightStatus.isLanding) {
            executeEmergencyLanding(`指令 ${blockId} 执行超时`);
          }
        }
      };
      responseWaitQueue.set(currentId, {
        resolve: () => { cleanup(); resolve(); },
        reject: (err) => { cleanup(); reject(err); },
        blockId,
        priority,
        expectedCommandCode
      });
      setTimeout(timeoutHandler, timeoutTime);
      if (flightStatus.isFlying) {
        startAutoLandTimer();
      }
    });
  }

  function handleBluetoothResponse(event) {
    clearTimeout(legacySensorTimer);
    const newData = new Uint8Array(event.target.value.buffer, event.target.value.byteOffset, event.target.value.byteLength);
    const newDataHex = Array.from(newData).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
    console.log(`%c[蓝牙接收] 收到 ${newData.length} 字节: ${newDataHex}`, 'color: blue; font-weight: bold;');

    const newBuffer = new Uint8Array(receiveBuffer.length + newData.length);
    newBuffer.set(receiveBuffer);
    newBuffer.set(newData, receiveBuffer.length);
    receiveBuffer = newBuffer;

    let packetCount = 0;
    while (processNextPacketFromBuffer()) {
      packetCount++;
    }
    if (photoTransfer) {
      clearTimeout(photoTransfer.partialTimer);
      photoTransfer.partialTimer = null;
      if (
        receiveBuffer.length >= 3 &&
        receiveBuffer[0] === 0xAA &&
        receiveBuffer[1] === 0xFA &&
        receiveBuffer[2] === 0x2C
      ) {
        const activeTransfer = photoTransfer;
        activeTransfer.partialTimer = setTimeout(() => {
          void recoverPartialPhotoFragment(activeTransfer);
        }, photoPartialTimeoutMs);
      }
    }
    // Older devices send 60 bytes. The supplied firmware sends 72 bytes and
    // may deliver the final bytes in a separate BLE notification.
    if (receiveBuffer.length === legacySensorLength && receiveBuffer[2] === 0x71) {
      legacySensorTimer = setTimeout(() => {
        const packet = receiveBuffer;
        receiveBuffer = new Uint8Array(0);
        dispatchPacket(packet);
      }, 120);
    }

    if(packetCount > 0){
        const remainingBufferHex = receiveBuffer.length > 0 ?
        Array.from(receiveBuffer).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ') : '(空)';
        console.log(`%c[数据包处理] 处理了 ${packetCount} 个包，剩余缓冲区: ${receiveBuffer.length} 字节: ${remainingBufferHex}`, 'color: purple;');
    }
  }

  // =================================================================
  // [核心逻辑修改处] 健壮的数据包解析函数
  // =================================================================
  function processNextPacketFromBuffer() {
    const header = [0xAA, 0xFA];
    let buffer = receiveBuffer;

    // 1. 寻找包头 'AA FA'
    let headerIndex = -1;
    for (let i = 0; i <= buffer.length - 2; i++) {
        if (buffer[i] === header[0] && buffer[i + 1] === header[1]) {
            headerIndex = i;
            break;
        }
    }

    if (headerIndex === -1) {
      // The last byte may be the first half of a split header.
      receiveBuffer = buffer.at(-1) === header[0] ? buffer.slice(-1) : new Uint8Array(0);
      return false;
    }
    
    // 如果包头不是从0开始，说明前面有垃圾数据，丢弃它们
    if (headerIndex > 0) {
        const discardedData = buffer.slice(0, headerIndex);
        const discardedHex = Array.from(discardedData).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
        console.warn(`%c[包处理] 数据流不同步，丢弃 ${discardedData.length} 个损坏字节: ${discardedHex}`, 'color: red;');
        receiveBuffer = buffer.slice(headerIndex);
        buffer = receiveBuffer;
    }
    
    // 2. 检查包头后是否有足够的数据来确定长度
    if (buffer.length < 3) {
        return false;
    }

    // 3. 确定包的预期长度
    const packetLength = determinePacketLength(buffer);
    if (packetLength === null) return false;
    if (packetLength === 0) {
        console.error(`%c[包处理] 无法确定包长度，指令码: 0x${buffer[2].toString(16)}。为避免死循环，丢弃损坏的包头。`, 'color: red;');
        receiveBuffer = buffer.slice(2); // 丢弃'AA FA'，从下一个字节开始重新寻找
        return true; // 返回true以继续循环处理
    }

    // 4. 检查数据是否完整
    if (buffer.length < packetLength) {
        return false;
    }

    // 5. 提取并处理完整的数据包
    const completePacket = buffer.slice(0, packetLength);
    receiveBuffer = buffer.slice(packetLength);

    const packetHex = Array.from(completePacket).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
    console.log(`%c[包处理] 提取完整包 (${packetLength} 字节): ${packetHex}`, 'color: green; font-weight: bold;');
    
    dispatchPacket(completePacket);
    
    // 如果处理后还有剩余数据，返回 true 以便 while 循环继续处理下一个包
    return receiveBuffer.length > 0;
  }

  function determinePacketLength(buffer) {
    const commandCode = buffer[2];
    switch(commandCode) {
        case 0x71: {
            const hasFollowingFrame = buffer[legacySensorLength] === 0xaa &&
              buffer[legacySensorLength + 1] === 0xfa;
            if (hasFollowingFrame) return legacySensorLength;
            if (buffer.length < firmwareSensorLength) return null;
            const checksum = buffer.subarray(2, firmwareSensorLength - 1)
              .reduce((sum, byte) => (sum + byte) & 0xff, 0);
            return checksum === buffer[firmwareSensorLength - 1] ? firmwareSensorLength : legacySensorLength;
        }
        case 0x2C: {
            if (buffer.length < 6) return null;
            const imageLength = (buffer[5] << 8) | buffer[4];
            if (imageLength > maxPhotoChunkSize) return 0;
            if (photoTransfer && buffer[3] > maxPhotoFragments) return 0;
            if (imageLength > 0) return imageLength + 9;
            // A JPEG with a size divisible by 128 has an empty final fragment.
            const previous = photoTransfer?.fragments.get(buffer[3] - 1);
            return previous?.length === maxPhotoChunkSize ? 9 : 16;
        }
        case 0x2D: return 16;
        default:
             return (commandCode >= 0x20 && commandCode <= 0xFF) ? 16 : 0;
    }
  }

  function dispatchPacket(packet) {
    const commandCode = packet[2];
    let description = `Unknown Packet (Code 0x${commandCode.toString(16).toUpperCase()})`;

    switch(commandCode) {
        case 0x71:
            description = "Sensor Data";
            logCommunication('RECEIVED', packet, description);
            handleSensorData(packet);
            break;
        case 0x2C: {
            if (photoTransfer && (packet.length === 9 || packet[4] !== 0 || packet[5] !== 0)) {
                logCommunication('RECEIVED', packet, `Image Data Packet #${packet[3]}`);
                void handleImageDataPacket(packet);
            } else if (photoTransfer && validatePacket(packet, 0x2c, 0)) {
                photoTransfer.captureAcknowledged = true;
                clearTimeout(photoTransfer.retryTimer);
                photoTransfer.retryTimer = null;
                if (photoTransfer.fragments.size === 0) {
                    state.updateVision?.({ photoStage: 'capturing' });
                }
            }
            break;
        }
        case 0x2D:
            if (photoTransfer) {
                logCommunication('RECEIVED', packet, `Image Transfer Status: ${packet[3]}`);
                handleImageTransferComplete(packet);
            }
            break;
        case 0xE1:
        case 0xE2:
            description = commandCode === 0xE1 ? 'Device Security Auth (0xE1)' : 'Device Rename ACK (0xE2)';
            logCommunication('RECEIVED', packet, description);
            bluetooth.handleSecurityPacket?.(packet);
            break;
        default:
            description = `Command Response (Code 0x${commandCode.toString(16).toUpperCase()})`;
            logCommunication('RECEIVED', packet, description);
            if (commandCode === cameraModeChange?.code) {
                if (validatePacket(packet, commandCode, 1)) finishCameraModeChange();
                break;
            }
            handleCommandResponse(packet);
            break;
    }
  }

  function processPacketsFromBuffer(buffer) {
    const packets = [];
    let offset = 0;

    while (offset < buffer.length) {
      let startIndex = -1;
      for (let i = offset; i < buffer.length - 1; i++) {
        if (buffer[i] === 0xAA && buffer[i + 1] === 0xFA) {
          startIndex = i;
          break;
        }
      }

      if (startIndex === -1) break; 

      if (startIndex + 16 > buffer.length) break;

      const packet = buffer.slice(startIndex, startIndex + 16);
      packets.push(packet);
      offset = startIndex + 16;
    }

    return packets;
  }

  function validatePacket(packet, expectedCommandCode, expectedStatus) {
    if (packet.length !== 16) return false;
    if (packet[0] !== 0xAA || packet[1] !== 0xFA) return false;
    if (packet[2] !== expectedCommandCode) return false;
    if (expectedStatus !== null && packet[3] !== expectedStatus) return false;

    let calculatedChecksum = 0;
    for (let i = 2; i <= 14; i++) {
      calculatedChecksum += packet[i];
    }
    calculatedChecksum &= 0xFF;

    return packet[15] === calculatedChecksum;
  }

  function handleCommandResponse(packet) {
    const responseCommandCode = packet[2];
    const statusByte = packet[3];
    const commandName = getCommandName(responseCommandCode);

    if (packet.length > 16) {
      console.log(`%c[粘包处理] 检测到${packet.length}字节数据，进行拆分处理`, 'color: orange; font-weight: bold;');
      const packets = processPacketsFromBuffer(packet);
      for (const singlePacket of packets) {
        handleCommandResponse(singlePacket);
      }
      return;
    }

    const matchingWaiters = Array.from(responseWaitQueue.entries()).filter(([id, waiter]) => waiter.expectedCommandCode === responseCommandCode);

    if (matchingWaiters.length > 0) {
        for (const [waiterId, waiter] of matchingWaiters) {
            const needsTwoStage = needsTwoStageResponse(waiter.blockId);
            const isTwoStageWaiter = waiter.isTwoStage;

            if (statusByte === 0x00) { // 接收确认
                if (isTwoStageWaiter) {
                    // 适配固件 M35_Auto1.cpp:1176 — PZStudio_AckFindAtage(0) 第二次 0xA6(status=0,未重算sum)表示完成
                    if (responseCommandCode === 0xA6 && waiter.isStage1Done?.()) {
                        console.log(`[两阶段响应] ${waiter.blockId} 收到 PZStudio_AckFindAtage(0) 完成信号`);
                        waiter.resolve();
                    } else if (waiter.requireAcceptByte && validatePacket(packet, responseCommandCode, 0x00)) {
                        console.log(`[两阶段响应] ${waiter.blockId} 收到通用 0x00，等待 0x02 连续轨迹受理确认...`);
                        waiter.onGenericAck00?.();
                    } else if (validatePacket(packet, responseCommandCode, 0x00)) {
                        console.log(`[两阶段响应] ${waiter.blockId} 收到第一阶段确认 (状态00)`);
                        if (waiter.stage1Completed) waiter.stage1Completed();
                    }
                } else if (!needsTwoStage && validatePacket(packet, responseCommandCode, 0x00)) {
                    console.log(`[响应处理] 单阶段指令 ${waiter.blockId} 确认，正在 resolve...`);
                    waiter.resolve();
                }
            } else if (statusByte === 0x02) { // 连续特技接口受理确认 (0x2A 0x02)
                if (isTwoStageWaiter && waiter.onAccepted && validatePacket(packet, responseCommandCode, 0x02)) {
                    console.log(`[两阶段响应] ${waiter.blockId} 收到飞控连续轨迹受理确认 (状态02)`);
                    waiter.onAccepted();
                }
            } else if (statusByte === 0x01) { // 执行完成
                if (isTwoStageWaiter) {
                    if (validatePacket(packet, responseCommandCode, 0x01)) {
                        console.log(`[两阶段响应] ${waiter.blockId} 收到第二阶段完成 (状态01)`);
                        waiter.resolve();
                    }
                } else if (validatePacket(packet, responseCommandCode, 0x01)) {
                    console.log(`[响应处理] 指令 ${waiter.blockId} 执行完成，正在 resolve...`);
                    waiter.resolve();
                }
            }
        }
        resetAutoLandTimer();
    } else {
      if (statusByte === 0x01) {
        console.log(`⚠️ 收到无人机自主执行的指令完成信号: ${commandName} (0x${responseCommandCode.toString(16).toUpperCase()})`);
        if (responseCommandCode === 0xF4 || responseCommandCode === 0x2F || responseCommandCode === 0x2E) {
          console.log('[自主指令] 无人机执行了急停/降落，更新飞行状态');
          stopRealPoseAnim();
          realPose.alt = 0;
          emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
          updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
          resetAutoLandTimer();
          currentCommandPriority = COMMAND_PRIORITY.NORMAL;
          onDebugStateChanged?.();
        }
      } else {
        console.log(`⚠️ 在等待队列中未找到匹配指令 0x${responseCommandCode.toString(16).toUpperCase()} 的等待者。`);
      }
    }
  }

  function handleSensorData(data) {
    const dataView = new DataView(data.buffer, data.byteOffset, data.byteLength);
    // 固件 pzstudio_unpack.cpp:122,136,142 返回的高度单位为 cm，转换为 m 匹配界面与 3D 试飞场
    const parsedData = {
        voltage: dataView.getFloat32(3, true),
        pressureAltitude: dataView.getFloat32(7, true) / 100,
        opticalFlowX: dataView.getFloat32(11, true),
        opticalFlowY: dataView.getFloat32(15, true),
        laserHeight: dataView.getFloat32(19, true) / 100,
        obstacleLaser: dataView.getFloat32(23, true) / 100,
        accelX: dataView.getFloat32(27, true), accelY: dataView.getFloat32(31, true),
        accelZ: dataView.getFloat32(35, true), gyroX: dataView.getFloat32(39, true),
        gyroY: dataView.getFloat32(43, true), gyroZ: dataView.getFloat32(47, true),
        offsetX: dataView.getFloat32(data.length === firmwareSensorLength ? 55 : 51, true),
        offsetY: dataView.getFloat32(data.length === firmwareSensorLength ? 59 : 55, true),
      };
      if (!Object.values(parsedData).every(Number.isFinite)) return;
      if (state.isSimulating?.value) return;
      // 飞控 0x71 的 opticalFlowX/Y 是光流速度(cm/s)，gyroZ 是角速度/原始值，不能直接当 3D 世界坐标与航向；
      // 但定高激光 laserHeight(m) 是实机真实离地高度：全程实时同步到 3D 画面（地面 6cm 死区归零），
      // 并在空闲期自动校正离地/落地状态，确保 3D 画面高度与实机严格一致。
       const lh = parsedData.laserHeight;
       const hasTagTelemetry = data.length === firmwareSensorLength;
       const rawTag = hasTagTelemetry ? dataView.getFloat32(51, true) : -1;
       const tagId = Number.isInteger(rawTag) && rawTag >= 0 ? rawTag : null;
       // Front telemetry shares one float between AprilTag ID and color blob count.
       const rawFront = hasTagTelemetry ? dataView.getFloat32(63, true) : -1;
       const frontValue = Number.isInteger(rawFront) && rawFront >= 0 ? rawFront : null;
       const visionPaused = Boolean(photoTransfer || cameraModeChange);
       parsedData.qrCodeId = visionPaused ? -1 : tagId ?? -1;
      if (lh >= 0 && lh <= 4.0) {
        const realAlt = lh < 0.06 ? 0 : lh;
        lastLaserSyncAt = performance.now();
        realPose.alt = realAlt;
        parsedData.viewAlt = realAlt;
        parsedData.viewX = realPose.x;
        parsedData.viewY = realPose.y;
        parsedData.viewYaw = realPose.yaw;

        if (!isExecuting.value) {
          if (realAlt === 0) {
            consecutiveGroundPackets += 1;
            consecutiveAirPackets = 0;
            if (
              flightStatus.isFlying &&
              consecutiveGroundPackets >= 2 &&
              performance.now() - takeoffConfirmedAt > 2000
            ) {
              updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
              onDebugStateChanged?.();
            }
          } else if (realAlt > 0.15) {
            consecutiveAirPackets += 1;
            consecutiveGroundPackets = 0;
            // 仅在已解锁状态下才由高度推定起飞，避免手持未解锁飞机测试下视 OpenMV 拍照时被误判为飞行中
            if (flightStatus.isArmed && !flightStatus.isFlying && consecutiveAirPackets >= 2) {
              updateFlightStatus({ isFlying: true, isLanding: false });
              onDebugStateChanged?.();
            }
          } else {
            consecutiveGroundPackets = 0;
            consecutiveAirPackets = 0;
          }
        }
      }
       updateSensorData(parsedData);
       if (!visionPaused) {
         lastGroundTelemetryAt = lh >= 0 && lh < 0.06 ? performance.now() : null;
         clearTimeout(visionTimer);
         visionTimer = setTimeout(() => resetVisionTelemetry('stale'), visionTelemetryTimeoutMs);
         state.updateVision?.({
           telemetry: hasTagTelemetry ? 'available' : 'unsupported',
           tagId,
           frontValue,
           groundReported: lastGroundTelemetryAt !== null,
         });
       }
      if (flightStatus.isFlying && !flightStatus.isLanding) checkVoltageInFlight();
      if (sensorPromiseResolver.value) {
        sensorPromiseResolver.value.resolve(sensorData);
        sensorPromiseResolver.value = null;
      }
  }

  function resetVisionTelemetry(telemetry = 'waiting') {
    clearTimeout(visionTimer);
    lastGroundTelemetryAt = null;
    state.updateVision?.({ telemetry, tagId: null, frontValue: null, groundReported: false });
    updateSensorData({ qrCodeId: -1 });
  }

  function resetVisionSession() {
    finishCameraModeChange(new Error(t('vision.disconnected')));
    resetVisionTelemetry();
    state.updateVision?.({ downMode: null, frontMode: null, lineLab: null, modeError: null });
  }

  function mayUseGroundCamera(allowExecuting = false) {
    return Boolean(connectedDevice.value) &&
      !state.isSimulating?.value && (allowExecuting || !isExecuting.value) &&
      !flightStatus.isArmed && !flightStatus.isFlying && !flightStatus.isLanding;
  }

  function clearPhotoTimers(transfer) {
    if (!transfer) return;
    clearTimeout(transfer.timer);
    clearTimeout(transfer.retryTimer);
    clearTimeout(transfer.partialTimer);
    transfer.timer = null;
    transfer.retryTimer = null;
    transfer.partialTimer = null;
  }

  function resetOpenMvAfterPhoto() {
    if (!connectedDevice.value || bluetooth.isSessionLocked?.()) return;
    // 适配原厂固件 pzstudio_unpack.cpp:232-246：拍照超时未重置 openmvmode，
    // 发送 0xA0 0x01 恢复 atage_mode，确保下一次拍照能重新触发 OpenMV 切换。
    void DroneProtocol.switchOpenMvMode('01').catch(() => {});
  }

  function scheduleCaptureAckRetry(transfer) {
    clearTimeout(transfer.retryTimer);
    transfer.retryTimer = setTimeout(async () => {
      if (photoTransfer !== transfer || transfer.captureAcknowledged || transfer.fragments.size > 0) return;
      if (transfer.ackRetries >= maxPhotoAckRetries) return;
      transfer.ackRetries += 1;
      transfer.retries += 1;
      state.updateVision?.({ photoRetries: transfer.retries });
      logCommunication('SENT', null, `Retrying Photo Capture Request (#${transfer.ackRetries})`);
      try {
        await DroneProtocol.takePhotoSaveCDrive();
        if (photoTransfer === transfer && !transfer.captureAcknowledged && transfer.fragments.size === 0) {
          scheduleCaptureAckRetry(transfer);
        }
      } catch (error) {
        if (photoTransfer === transfer) failPhoto(error.message, { resetOpenMv: true });
      }
    }, photoAckRetryMs);
  }

  function scheduleFragmentRetry(transfer) {
    clearTimeout(transfer.retryTimer);
    transfer.retryTimer = setTimeout(async () => {
      if (photoTransfer !== transfer || transfer.fragments.size === 0) return;
      const expectedSeq = transfer.fragments.size;
      // 若尾片已校验通过但飞控 0x2D 0x01 完成包在蓝牙中丢失，重试一次 ACK 后直接组装已完整的 JPEG
      if (transfer.finalFragmentReceived && transfer.fragmentRetries >= 1) {
        const recovered = assembleJpeg(transfer.fragments);
        if (recovered) {
          completePhotoTransfer(transfer, recovered);
          return;
        }
      }
      if (transfer.fragmentRetries >= maxPhotoFragmentRetries) return;
      transfer.fragmentRetries += 1;
      transfer.retries += 1;
      state.updateVision?.({ photoRetries: transfer.retries });
      if (receiveBuffer.length > 0 && receiveBuffer[0] === 0xAA && receiveBuffer[1] === 0xFA && receiveBuffer[2] === 0x2C) {
        receiveBuffer = new Uint8Array(0);
      }
      try {
        if (transfer.finalFragmentReceived) {
          await sendImageAck(expectedSeq - 1, 0x00);
        } else if (transfer.fragmentRetries % 2 === 1 || expectedSeq === 0) {
          await sendImageAck(expectedSeq, 0x01);
        } else {
          await sendImageAck(expectedSeq - 1, 0x00);
        }
        if (photoTransfer === transfer) scheduleFragmentRetry(transfer);
      } catch (error) {
        if (photoTransfer === transfer) {
          failPhoto(`${t('vision.photoAckFailed')} ${error.message}`, { resetOpenMv: true });
        }
      }
    }, photoFragmentRetryMs);
  }

  async function recoverPartialPhotoFragment(transfer) {
    if (photoTransfer !== transfer) return;
    if (
      receiveBuffer.length < 3 ||
      receiveBuffer[0] !== 0xAA ||
      receiveBuffer[1] !== 0xFA ||
      receiveBuffer[2] !== 0x2C
    ) {
      return;
    }
    if (transfer.fragmentRetries >= maxPhotoFragmentRetries) return;
    const droppedLen = receiveBuffer.length;
    receiveBuffer = new Uint8Array(0);
    const expectedSeq = transfer.fragments.size;
    transfer.fragmentRetries += 1;
    transfer.retries += 1;
    state.updateVision?.({ photoRetries: transfer.retries });
    logCommunication('SYSTEM', null, `Partial photo fragment stalled (${droppedLen}B), requesting retransmit #${expectedSeq}`);
    try {
      await sendImageAck(expectedSeq, 0x01);
      if (photoTransfer === transfer) scheduleFragmentRetry(transfer);
    } catch (error) {
      if (photoTransfer === transfer) {
        failPhoto(`${t('vision.photoAckFailed')} ${error.message}`, { resetOpenMv: true });
      }
    }
  }

  function completePhotoTransfer(transfer, jpeg) {
    if (photoTransfer !== transfer) return;
    photoTransfer = null;
    clearPhotoTimers(transfer);
    const durationMs = Math.max(1, Math.round(performance.now() - transfer.startedAt));
    state.updateVision?.({
      photoStatus: 'complete',
      photoStage: 'complete',
      photoFragments: transfer.fragments.size,
      photoBytes: jpeg.length,
      photoRetries: transfer.retries,
      photoDurationMs: durationMs,
      photoError: null,
    });
    const filename = `drone_photo_${new Date().toISOString().replace(/[:.]/g, '-')}.jpg`;
    savedPhotos.set(filename, new Blob([jpeg], { type: 'image/jpeg' }));
    while (savedPhotos.size > 20) {
      const oldestKey = savedPhotos.keys().next().value;
      if (oldestKey === undefined) break;
      savedPhotos.delete(oldestKey);
    }
    onPhoto?.({
      dataUrl: `data:image/jpeg;base64,${uint8ToBase64(jpeg)}`,
      filename,
      bytes: jpeg.length,
      fragments: transfer.fragments.size,
      durationMs,
    });
    setTimeout(() => pollTelemetryOnce(true), 150);
    if (transfer.saveAutomatically) saveLastPhoto(filename).then(transfer.resolve, transfer.reject);
    else transfer.resolve();
  }

  async function setGroundCameraMode(selection) {
    const request = groundCameraModes.get(selection);
    if (!request) throw new Error(t('vision.invalidMode'));
    return applyGroundCameraSetting(request);
  }

  async function setGroundLineLab(values, allowExecuting = false) {
    if (!validLineLab(values)) throw new Error(t('vision.invalidLineLab'));
    return applyGroundCameraSetting({
      key: 'lineLab', value: values, code: 0xf2,
      send: () => DroneProtocol.setLineFollowingLabThreshold(values),
      timeoutKey: 'vision.lineLabTimeout',
    }, allowExecuting);
  }

  async function applyGroundCameraSetting(request, allowExecuting = false) {
    if (!connectedDevice.value) throw new Error(t('status.connectBluetoothFirst'));
    if (bluetooth.isSessionLocked?.()) {
      bluetooth.requestAuthPrompt?.();
      throw new Error(t('vision.cameraLocked'));
    }
    if (photoTransfer) throw new Error(t('vision.photoBusy'));
    if (cameraModeChange) throw new Error(t('vision.modeBusy'));
    if (!mayUseGroundCamera(allowExecuting)) throw new Error(t('vision.modeGroundRequired'));

    return new Promise((resolve, reject) => {
      const change = { ...request, resolve, reject };
      cameraModeChange = change;
      resetVisionTelemetry();
      state.updateVision?.({ modeSwitching: true, modeError: null });
      change.timer = setTimeout(() => {
        finishCameraModeChange(new Error(t(request.timeoutKey ?? 'vision.modeTimeout')));
      }, cameraModeTimeoutMs);
      request.send().catch(error => {
        if (cameraModeChange === change) finishCameraModeChange(error);
      });
    });
  }

  function finishCameraModeChange(error = null) {
    if (!cameraModeChange) return;
    const change = cameraModeChange;
    cameraModeChange = null;
    clearTimeout(change.timer);
    state.updateVision?.({
      modeSwitching: false,
      modeError: error?.message ?? null,
      ...(!error && { [change.key]: change.value }),
    });
    if (error) change.reject(error);
    else change.resolve();
  }

  async function capturePhoto(saveAutomatically = false) {
    if (!connectedDevice.value) throw new Error(t('status.connectBluetoothFirst'));
    if (bluetooth.isSessionLocked?.()) {
      bluetooth.requestAuthPrompt?.();
      throw new Error(t('vision.deviceLocked'));
    }
    if (photoTransfer) throw new Error(t('vision.photoBusy'));
    if (cameraModeChange) throw new Error(t('vision.modeBusy'));
    if (!mayUseGroundCamera(saveAutomatically)) {
      throw new Error(t('vision.groundRequired'));
    }

    await new Promise((resolve, reject) => {
      const transfer = {
        fragments: new Map(),
        totalBytes: 0,
        retries: 0,
        fragmentRetries: 0,
        ackRetries: 0,
        startedAt: performance.now(),
        resolve,
        reject,
        saveAutomatically,
        captureAcknowledged: false,
        finalFragmentReceived: false,
        timer: null,
        retryTimer: null,
        partialTimer: null,
      };
      photoTransfer = transfer;
      resetVisionTelemetry();
      transfer.timer = setTimeout(() => failPhoto(
        t(transfer.captureAcknowledged ? 'vision.photoNoImage' : 'vision.photoNoResponse'),
        { resetOpenMv: true },
      ), photoStartTimeoutMs);
      state.updateVision?.({
        photoStatus: 'receiving',
        photoStage: 'requesting',
        photoFragments: 0,
        photoBytes: 0,
        photoRetries: 0,
        photoDurationMs: null,
        photoError: null,
        downMode: null,
      });
      scheduleCaptureAckRetry(transfer);
      DroneProtocol.takePhotoSaveCDrive().catch(error => {
        if (photoTransfer === transfer) failPhoto(error.message);
      });
    });
  }

  function cancelPhoto() {
    if (!photoTransfer) return;
    failPhoto(t('vision.photoCancelled'), { resetOpenMv: true, status: 'idle', silentReject: true });
    showStatus(t('vision.photoCancelled'), 'info');
  }

  function failPhoto(message, { resetOpenMv = false, status = 'error', silentReject = false } = {}) {
    if (!photoTransfer) return;
    const transfer = photoTransfer;
    photoTransfer = null;
    clearPhotoTimers(transfer);
    if (receiveBuffer.length > 0 && receiveBuffer[0] === 0xAA && receiveBuffer[1] === 0xFA && receiveBuffer[2] === 0x2C) {
      receiveBuffer = new Uint8Array(0);
    }
    resetVisionTelemetry();
    state.updateVision?.({
      photoStatus: status,
      photoStage: status === 'idle' ? 'idle' : 'error',
      photoError: status === 'idle' ? null : message,
    });
    if (resetOpenMv) resetOpenMvAfterPhoto();
    setTimeout(() => pollTelemetryOnce(true), 180);
    if (silentReject) transfer.resolve();
    else transfer.reject(new Error(message));
  }

  async function handleImageDataPacket(packet) {
    const transfer = photoTransfer;
    if (!transfer) return;
    clearTimeout(transfer.partialTimer);
    transfer.partialTimer = null;
    clearTimeout(transfer.retryTimer);
    transfer.retryTimer = null;

    const sequence = packet[3];
    const expectedSeq = transfer.fragments.size;
    const fragment = readPhotoFragment(packet);
    if (fragment) {
      transfer.captureAcknowledged = true;
      if (!transfer.fragments.has(sequence)) {
        transfer.fragments.set(sequence, fragment);
        transfer.totalBytes += fragment.length;
        transfer.fragmentRetries = 0;
        if (fragment.length < maxPhotoChunkSize) {
          transfer.finalFragmentReceived = true;
        }
        const count = transfer.fragments.size;
        state.updateVision?.({
          photoStage: 'transferring',
          photoFragments: count,
          photoBytes: transfer.totalBytes,
        });
        clearTimeout(transfer.timer);
        transfer.timer = setTimeout(() => {
          failPhoto(t('vision.photoStalled').replace('{count}', count), { resetOpenMv: true });
        }, photoFragmentTimeoutMs);
      }
      scheduleFragmentRetry(transfer);
    } else {
      transfer.retries += 1;
      state.updateVision?.({ photoRetries: transfer.retries });
      if (transfer.fragments.size > 0) scheduleFragmentRetry(transfer);
    }
    const ackSeq = fragment ? sequence : (sequence <= expectedSeq ? sequence : expectedSeq);
    try {
      await sendImageAck(ackSeq, fragment ? 0x00 : 0x01);
    } catch (error) {
      if (photoTransfer === transfer) {
        failPhoto(`${t('vision.photoAckFailed')} ${error.message}`, { resetOpenMv: true });
      }
    }
  }

  function handleImageTransferComplete(packet) {
    const status = packet[3];
    if (status === 0xff) return failPhoto(t('vision.photoFailed'), { resetOpenMv: true });
    if (status === 0 || !validatePacket(packet, 0x2d, status)) return;

    const transfer = photoTransfer;
    if (!transfer) return;
    const jpeg = assembleJpeg(transfer.fragments);
    if (!jpeg || (status > 1 && transfer.fragments.size !== status)) {
      return failPhoto(t('vision.photoIncomplete'), { resetOpenMv: true });
    }
    completePhotoTransfer(transfer, jpeg);
  }

  async function sendImageAck(sequence, checkResult) {
    const data = new Uint8Array(16);
    data.set([0xAA, 0xFA, 0x2D, sequence, checkResult, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    let checksum = 0;
    for (let i = 2; i <= 14; i++) checksum += data[i];
    data[15] = checksum & 0xFF;
    logCommunication('SENT', data, `Image ACK - Seq: ${sequence}, Result: ${checkResult === 0x00 ? 'Success' : 'Fail'}`);
    await DroneProtocol.sendRawBluetoothData(data);
  }

  async function saveLastPhoto(filename) {
    const blob = filename
      ? savedPhotos.get(filename)
      : Array.from(savedPhotos.values()).at(-1);
    const targetName = filename || Array.from(savedPhotos.keys()).at(-1);
    if (!blob || !targetName) throw new Error(t('vision.photoUnavailable'));
    if (await download(blob, targetName) !== false) {
      showStatus(`${t('vision.photoSaved')} ${targetName}`, 'success');
    }
  }

  async function executeSmoothStunt0x2A(blockId, params, plan) {
    const curAltCm = Math.round(realPose.alt * 100);
    const payload = buildStuntCommandPayload(blockId, params, curAltCm, realPose.speedCm);
    if (!payload) throw new Error(`无法构造特技指令参数: ${blockId}`);

    const startPose = { ...realPose };
    const rad = (startPose.yaw * Math.PI) / 180;
    const durationMs = Math.max(1200, payload.EST_MS - 350);
    let animStarted = false;

    const startSmoothAnim = () => {
      if (animStarted) return;
      animStarted = true;
      stopRealPoseAnim();
      const startedAt = performance.now();
      let lastLedIdx = -1;
      poseAnimTimer = setInterval(() => {
        if (state.isSimulating?.value) {
          stopRealPoseAnim();
          return;
        }
        const now = performance.now();
        const rawT = Math.min(0.98, (now - startedAt) / durationMs);
        if (plan.kind === 'spin') {
          const totalDeg = plan.turns * 360;
          const deg = totalDeg * rawT;
          realPose.yaw = ((startPose.yaw + deg) % 360 + 360) % 360;
          const ledIdx = Math.floor(deg / 90) % plan.colors.length;
          if (ledIdx !== lastLedIdx) {
            lastLedIdx = ledIdx;
            const [r, g, b] = plan.colors[ledIdx];
            updateSensorData({ ledR: r, ledG: g, ledB: b });
          }
          emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
        } else if (typeof plan.sampleM === 'function') {
          const pt = plan.sampleM(rawT);
          realPose.x = startPose.x + Math.sin(rad) * pt.fwdM - Math.cos(rad) * pt.leftM;
          realPose.y = startPose.y + Math.cos(rad) * pt.fwdM + Math.sin(rad) * pt.leftM;
          const hasFreshLaser = now - lastLaserSyncAt < 1500;
          if (!hasFreshLaser && Math.abs(pt.upM) > 0.001) {
            realPose.alt = Math.max(0.15, Math.min(3.0, startPose.alt + pt.upM));
          }
          const spdMs = Math.min(0.85, Math.max(0.25, payload.SPEED / 100));
          const leanDeg = Math.min(12, spdMs * 9);
          emitRealPose({
            simPitch: -pt.tanFwd * leanDeg,
            simRoll: -pt.tanLeft * leanDeg,
            simSpeed: spdMs,
          });
        }
      }, 40);
    };

    const waitPromise = waitForTwoStageResponse(
      'stunt_action',
      payload,
      COMMAND_PRIORITY.NORMAL,
      0x2A,
      startSmoothAnim,
    );

    logCommunication('SENT', null, `Smooth Stunt (0x2A): ${plan.summaryZh}, Payload: ${JSON.stringify(payload)}`);
    await DroneProtocol.stuntAction(payload.TYPE, payload.DIR, payload.P1, payload.P2, payload.SPEED);

    updateExecutionStatus({ currentCommand: `${plan.summaryZh}（连续轨迹）`, isWaiting: true });
    try {
      await waitPromise;
      stopRealPoseAnim();
      if (plan.kind === 'spin') {
        realPose.yaw = ((startPose.yaw % 360) + 360) % 360;
      } else if (typeof plan.sampleM === 'function') {
        const endPt = plan.sampleM(1);
        realPose.x = startPose.x + Math.sin(rad) * endPt.fwdM - Math.cos(rad) * endPt.leftM;
        realPose.y = startPose.y + Math.cos(rad) * endPt.fwdM + Math.sin(rad) * endPt.leftM;
        const hasFreshLaser = performance.now() - lastLaserSyncAt < 2000;
        if (!hasFreshLaser) {
          realPose.alt = Math.max(0.15, Math.min(3.0, startPose.alt + endPt.upM));
        }
      }
      emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
      showStatus(`✅ ${plan.summaryZh} 完成`, 'success');
    } catch (err) {
      stopRealPoseAnim();
      if (!animStarted) {
        realPose.x = startPose.x;
        realPose.y = startPose.y;
        realPose.alt = startPose.alt;
        realPose.yaw = startPose.yaw;
        emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
      }
      throw err;
    } finally {
      updateExecutionStatus({ isWaiting: false });
    }
  }

  async function executeStuntBlock(blockId, params) {
    const plan = planStuntTrajectory(blockId, params, Math.round(realPose.alt * 100));
    if (!plan) throw new Error(`未知特技指令: ${blockId}`);
    updateExecutionStatus({ currentCommand: plan.summaryZh, isWaiting: false });
    showStatus(`✨ 执行特技: ${plan.summaryZh}`, 'info');

    // 优先使用 0x2A 机载 50Hz 连续闭环位置+速度+加速度前馈轨迹（平滑无打点卡顿）；
    // 若飞控为旧版原厂固件不支持 0x2A（450ms 内未回 0x02），自动无缝降级为分段航点执行。
    try {
      await executeSmoothStunt0x2A(blockId, params, plan);
      return;
    } catch (err) {
      if (err?.code !== 'STUNT_UNSUPPORTED') throw err;
      showStatus('ℹ️ 当前固件不支持 0x2A 连续轨迹，自动降级为分段执行（刷入 03 固件可体验丝滑特技）', 'info');
    }

    if (plan.kind === 'spin') {
      const totalQuarters = plan.turns * 4;
      for (let i = 0; i < totalQuarters; i++) {
        if (!isExecuting.value) throw new Error('Execution was stopped');
        const [r, g, b] = plan.colors[i % plan.colors.length];
        await executeCommand('set_aircraft_light_rgb', { R: r, G: g, B: b });
        if (!isExecuting.value) throw new Error('Execution was stopped');
        await executeCommand('rotate_drone', { DIRECTION: 'clockwise', ANGLE: 90 });
      }
      return;
    }

    const total = plan.steps.length;
    for (let i = 0; i < total; i++) {
      if (!isExecuting.value) throw new Error('Execution was stopped');
      const step = plan.steps[i];
      updateExecutionStatus({
        currentCommand: `${plan.summaryZh} (${i + 1}/${total})`,
        isWaiting: false,
      });
      await executeCommand('fly_waypoint_3d', {
        FWD: step.fwdCm,
        LEFT: step.leftCm,
        UP: step.upCm,
      });
    }
  }

  async function executeCommand(blockId, params, isCompositeModule = false) {
    if (!isExecuting.value) {
        throw new Error('Execution was stopped');
    }
    if (blockId === 'take_photo_save_c_drive') return capturePhoto(true);
    if (blockId === 'set_line_following_lab_threshold') {
      return setGroundLineLab(lineLabFromBlock(params), true);
    }
    if (photoTransfer && blockId !== 'emergency_stop' && blockId !== 'land_drone') {
      throw new Error(t('vision.photoBusy'));
    }
    if (cameraModeChange && blockId !== 'emergency_stop' && blockId !== 'land_drone') {
      throw new Error(t('vision.modeBusy'));
    }
    if (blockId === 'switch_prev_open_mv_mode') {
      state.updateVision?.({ frontMode: null });
    } else if (['switch_open_mv_mode', 'line_following_flight', 'stop_line_following',
      'fixed_point_current_tag_height', 'unlock_drone', 'land_drone'].includes(blockId)) {
      state.updateVision?.({ downMode: null });
    }

    if (STUNT_BLOCK_IDS.has(blockId)) {
      await executeStuntBlock(blockId, params);
      return;
    }

    const blockDef =
      blockId === 'fly_waypoint_3d'
        ? { id: 'fly_waypoint_3d', nameKey: 'blockly.flyDirection', category: '动作' }
        : droneBlockDefinitions.find(b => b.id === blockId);
    if (!blockDef) throw new Error(`指令定义 ${blockId} 未找到`);

    let priority = COMMAND_PRIORITY.NORMAL;
    if (blockId === 'emergency_stop') priority = COMMAND_PRIORITY.EMERGENCY_LAND;

    if (blockId === 'take_off') {
      const voltageOk = await checkVoltageForTakeoff();
      if (!voltageOk) {
        throw new Error("Takeoff cancelled due to low voltage.");
      }
      updateFlightStatus({ lowVoltageWarned: false });
    }

    if (blockId === 'land_drone' || blockId === 'emergency_stop') {
      updateFlightStatus({ isLanding: true });
    }

    updateExecutionStatus({ currentCommand: t(blockDef.nameKey), isWaiting: false });
    showStatus(`执行: ${t(blockDef.nameKey)}`, 'info');

    let commandFunction, commandArgs;
    if (blockId === 'emergency_stop') {
        commandFunction = DroneProtocol.emergencyStop;
        commandArgs = [];
    } else if (blockId === 'land_drone') {
        commandFunction = DroneProtocol.landDrone;
        commandArgs = [params?.SPEED ?? 30];
    } else if (blockId === 'fly_waypoint_3d') {
        commandFunction = DroneProtocol.flyWaypoint3D;
        commandArgs = [params?.FWD ?? 0, params?.LEFT ?? 0, params?.UP ?? 0];
    } else if (blockId === 'fly_direction' && params?.DIRECTION === 'down') {
        // 适配固件 M35_Auto1.cpp:800-815：下降指令无地面下限检查，若目标低于 15cm 会撞地且永远不回 0x01
        let distCm = Math.max(0, Math.round(Number(params?.DISTANCE) || 0));
        const hasFreshLaser = performance.now() - lastLaserSyncAt < 2500;
        const curAltCm = Math.round(realPose.alt * 100);
        if (hasFreshLaser && curAltCm > 20 && curAltCm - distCm < 15) {
          const safeDist = Math.max(0, curAltCm - 15);
          showStatus(`⚠️ 防撞地保护：当前高度 ${curAltCm}cm，下移距离已从 ${distCm}cm 限制为 ${safeDist}cm（如需落地请用「降落」）`, 'warning');
          distCm = safeDist;
          params = { ...params, DISTANCE: distCm };
        }
        commandFunction = DroneProtocol.flyDirection;
        commandArgs = ['down', distCm];
    } else {
        const commandFunctionName = toCamelCase(blockId);
        commandFunction = DroneProtocol[commandFunctionName];
        commandArgs = params ? Object.values(params) : [];
    }

    if (typeof commandFunction !== 'function') {
      throw new Error(`API函数未找到: ${blockId}`);
    }

    const logDescription = `Command: ${t(blockDef.nameKey)}, Params: ${JSON.stringify(params || {})}`;
    const settingDescription = `Setting: ${t(blockDef.nameKey)}, Params: ${JSON.stringify(params || {})}`;

    if (
      blockDef.category === '动作' ||
      blockDef.category === '特技' ||
      blockDef.id === 'wait' ||
      blockDef.id === 'drone_qr_code_calibration'
    ) {
      const prevPose = { ...realPose };
      const prevFlight = { ...flightStatus };
      const posePlan = blockId !== 'wait' ? planRealPose(blockId, params) : null;
      let animStarted = false;
      const beginPoseAnim = () => {
        if (animStarted) return;
        animStarted = true;
        if (blockId === 'take_off') {
          takeoffConfirmedAt = performance.now();
          updateFlightStatus({ isArmed: true, isFlying: true, isLanding: false });
          onDebugStateChanged?.();
        }
        if (posePlan) startRealPoseAnim(posePlan);
      };

      let waitPromise;
      const isTwoStageCmd = blockDef.id !== 'wait' && needsTwoStageResponse(blockId);
      if (blockDef.id === 'wait') {
        const waitTime = Math.max(0, Number(commandArgs[0]) || 0) * 1000;
        waitPromise = new Promise((resolve, reject) => {
          const abortWait = (err) => {
            clearTimeout(timer);
            if (currentExecutionAborter.value === abortWait) currentExecutionAborter.value = null;
            reject(err);
          };
          const timer = setTimeout(() => {
            if (currentExecutionAborter.value === abortWait) currentExecutionAborter.value = null;
            resolve();
          }, waitTime);
          currentExecutionAborter.value = abortWait;
        });
        logCommunication('SYSTEM', null, `Executing Wait: ${waitTime / 1000} seconds`);
      } else {
        const expectedCommandCode = getCommandCode(blockId, params);
        if (!isTwoStageCmd) {
          waitPromise = waitForResponse(blockId, params, priority, expectedCommandCode);
        } else {
          waitPromise = waitForTwoStageResponse(
            blockId,
            params,
            priority,
            expectedCommandCode,
            beginPoseAnim,
          );
        }
      }

      if (blockId !== 'wait') {
        logCommunication('SENT', null, logDescription);
        await commandFunction(...commandArgs);
        // 单阶段指令在发送后启动动画；两阶段指令严格等待飞控 0x00 确认后再启动，防止未起飞/被拒时画面提前乱飞
        if (!isTwoStageCmd) beginPoseAnim();
      }

      updateExecutionStatus({ isWaiting: true });
      try {
        await waitPromise;
        if (posePlan) finishRealPoseAnim(posePlan);
      } catch (err) {
        stopRealPoseAnim();
        // 若飞控尚未确认(0x00)就失败，或起飞失败且实机激光仍停在地面，回滚画面位姿，避免出现“实机在地面、画面在半空”
        const freshGroundLaser = performance.now() - lastLaserSyncAt < 2500 && realPose.alt < 0.06;
        if (!animStarted || (blockId === 'take_off' && freshGroundLaser)) {
          realPose.x = prevPose.x;
          realPose.y = prevPose.y;
          realPose.alt = prevPose.alt;
          realPose.yaw = prevPose.yaw;
          emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
          if (blockId === 'take_off') {
            updateFlightStatus({ isFlying: prevFlight.isFlying, isArmed: prevFlight.isArmed });
            onDebugStateChanged?.();
          }
        }
        throw err;
      } finally {
        updateExecutionStatus({ isWaiting: false });
      }

      if (blockId === 'unlock_drone') {
        updateFlightStatus({ isArmed: true });
        onDebugStateChanged?.();
        // 适配固件 Modes.cpp:865-869 & Modes.cpp:154：
        // 飞控先回 0x2B(0x01)，随后两次 xQueueReset(message_queue) 并启动 M35_Auto1 主循环；
        // 缓冲 260ms 再发下一条起飞指令，彻底杜绝紧接的起飞包被清空队列吞掉！
        await new Promise((resolve) => setTimeout(resolve, 260));
      } else if (blockId === 'take_off') {
        updateFlightStatus({ isArmed: true, isFlying: true });
        onDebugStateChanged?.();
      } else if (blockId === 'land_drone' || blockId === 'emergency_stop') {
        updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
        resetAutoLandTimer();
        currentCommandPriority = COMMAND_PRIORITY.NORMAL;
        onDebugStateChanged?.();
      }
      showStatus(`✅ ${t(blockDef.nameKey)} 完成`, 'success');

    } else {
      logCommunication('SENT', null, settingDescription);
      await commandFunction(...commandArgs);
      if (blockId === 'set_flight_speed') {
        realPose.speedCm = Math.max(5, Math.min(300, Number(params?.SPEED) || 30));
      } else if (blockId === 'set_aircraft_light_rgb') {
        updateSensorData({
          ledR: Math.max(0, Math.min(255, Math.round(Number(params?.R) || 0))),
          ledG: Math.max(0, Math.min(255, Math.round(Number(params?.G) || 0))),
          ledB: Math.max(0, Math.min(255, Math.round(Number(params?.B) || 0))),
        });
      }
      // 给 KT6368A 蓝牙透传留 45ms 发送间隔，避免紧随其后的动作指令因 0ms 连发丢包
      await new Promise((resolve) => setTimeout(resolve, 45));
    }
  }

  async function executeGeneratedCode(startBlock, isCompositeModule = false, singleBlock = false) {
    if (!blocklyWorkspace.value || !startBlock) {
      console.warn("executeGeneratedCode called with no workspace or startBlock.");
      return;
    }

    // 1. 初始化总是作为第一步，在这里进行
    javascriptGenerator.init(blocklyWorkspace.value);
    javascriptGenerator.STATEMENT_PREFIX = 'await stepGate(%1, __readVars());\n';
    javascriptGenerator.INFINITE_LOOP_TRAP = 'await checkLoop();\n';

    for (const block of blocklyWorkspace.value.getTopBlocks(false)) {
      if (block.type === 'procedures_defnoreturn' || block.type === 'procedures_defreturn') {
        javascriptGenerator.blockToCode(block);
      }
    }
    const code = javascriptGenerator.finish(javascriptGenerator.blockToCode(startBlock, singleBlock));
    const varReader = buildVarReader(blocklyWorkspace.value);
    const run = new AbortController();
    runningCode = run;
    debugPaused = false;
    debugStepCredits = 0;
    state.updateVariables?.([]);
    const stopped = () => new Error('Execution was stopped');
    const checkActive = () => {
      if (run.signal.aborted || !isExecuting.value) throw stopped();
    };
    let lastYield = performance.now();
    const checkLoop = async () => {
      checkActive();
      if (performance.now() - lastYield >= 16) {
        await new Promise(resolve => setTimeout(resolve, 0));
        lastYield = performance.now();
        checkActive();
      }
    };
    const interrupted = new Promise((resolve, reject) => {
      run.signal.addEventListener('abort', () => reject(stopped()), { once: true });
    });

    let highlightTimer = null;
    const stepGate = async (id, varsSnapshot, isEnd = false) => {
        checkActive();
        if (Array.isArray(varsSnapshot)) {
            state.updateVariables?.(varsSnapshot);
        }
        if (isEnd) return;
        if (blocklyWorkspace.value && !run.signal.aborted) {
            blocklyWorkspace.value.highlightBlock(id);
        }
        await waitDebugGate(run.signal);
        checkActive();
    };

    const wrappedExecuteCommand = async (blockId, params) => {
        checkActive();
        try {
            const result = await executeCommand(blockId, params, isCompositeModule);
            checkActive();
            if (blocklyWorkspace.value) {
                blocklyWorkspace.value.highlightBlock(null);
            }
            return result;
        } catch (error) {
            if (blocklyWorkspace.value) {
                blocklyWorkspace.value.highlightBlock(null);
            }
            throw error;
        }
    };

    const waitForKey = async (key) => {
      checkActive();
      const keyLabel = state.keyEvents?.formatKeyLabel?.(key) ?? String(key);
      updateExecutionStatus({ currentCommand: `等待按键 ${keyLabel}`, isWaiting: true });
      showStatus(`⌨️ 悬停等待按下「${keyLabel}」…`, 'info');
      await state.keyEvents.waitForKey(key, run.signal);
      checkActive();
      updateExecutionStatus({ isWaiting: false });
    };
    const isKeyPressed = (key) => Boolean(state.keyEvents?.isKeyPressed?.(key));

    try {
      if (!code.trim()) return;
      const asyncFunc = new Function(
        'executeCommand',
        'stepGate',
        'sensors',
        'checkLoop',
        'waitForKey',
        'isKeyPressed',
        `return (async () => { const __readVars = ${varReader}; ${code}\nawait stepGate(null, __readVars(), true); })();`,
      );
      await Promise.race([
        asyncFunc(wrappedExecuteCommand, stepGate, sensorData, checkLoop, waitForKey, isKeyPressed),
        interrupted,
      ]);

    } catch (error) {
      if (!error.message.includes('Execution was stopped')) {
        showStatus(`执行出错: ${error.message}`, 'error');
        console.error("Blockly code execution failed:", error);
      }
      throw error;
    } finally {
      clearTimeout(highlightTimer);
      debugPaused = false;
      debugStepCredits = 0;
      flushDebugWaiters();
      if (runningCode === run) {
        runningCode = undefined;
        blocklyWorkspace.value?.highlightBlock(null);
      }
      onDebugStateChanged?.();
    }
  }

  // // =================================================================
  // // [核心逻辑修改处] handleBlockClick 函数
  // // =================================================================
  async function handleBlockClick(event) {
    if (event.type !== Blockly.Events.CLICK || !event.blockId || !blocklyWorkspace.value) return;

    const clickedBlock = blocklyWorkspace.value.getBlockById(event.blockId);
    if (!clickedBlock) return;
    const topBlock = clickedBlock.getRootBlock();
    if (topBlock.type === 'drone_when_simulate_clicked') {
      return showStatus(t('vision.simProgramOnly'), 'info');
    }
    if (!connectedDevice.value) return showStatus(t('status.connectBluetoothFirst'), 'error');
    if (photoTransfer) return showStatus(t('vision.photoBusy'), 'warning');
    if (cameraModeChange) return showStatus(t('vision.modeBusy'), 'warning');
    if (state.flightRunLocked?.value) {
      showStatus('🔒 实机运行已锁定（仅允许仿真），请先点击「解锁实机」再运行真机', 'warning');
      return;
    }
    if (bluetooth.isSessionLocked?.()) {
      showStatus('🔒 设备已开启密码保护，请先输入连接密码解锁后再运行', 'warning');
      bluetooth.requestAuthPrompt?.();
      return;
    }

    // 1. 处理传感器模块点击 (此部分逻辑不变)
    if (clickedBlock.type.startsWith('drone_sensor_')) {
      try {
        showStatus('📊 正在请求传感器数据...', 'info');
        await DroneProtocol.requestSensorData();
        setTimeout(() => {
          const sensorKey = clickedBlock.type.replace('drone_sensor_', '').replace(/_([a-z])/g, (g) => g[1].toUpperCase());
          const definition = sensorBlockDefinitions.find(b => b.id === clickedBlock.type.replace('drone_', ''));
          const sensorName = definition ? t(definition.nameKey) : sensorKey;
          const currentValue = sensorData[sensorKey];
          const displayValue = typeof currentValue === 'number' ? currentValue.toFixed(2) : currentValue;
          showStatus(`✅ ${sensorName}: ${displayValue}`, 'success');
        }, 200);
      } catch (error) { 
        showStatus(`❌ 获取数据失败: ${error.message}`, 'error'); 
      }
      return;
    }

    // 2. [核心修改处] 处理可中断的程序堆栈点击
    if (topBlock.type === 'drone_when_clicked') {
      if (isExecuting.value) {
        console.log('[中断] 检测到新程序堆栈点击，正在中断当前任务...');
        stopProgram();
        await new Promise(resolve => setTimeout(resolve, 100));
      }

      const nextBlock = topBlock.getNextBlock();
      if (!nextBlock) {
        return showStatus('模块组为空', 'info');
      }

      setIsExecuting(true);
      showStatus('🚀 开始执行点击的模块组...', 'info');
      logCommunication('SYSTEM', null, `--- New Stack Execution Started (Block ID: ${clickedBlock.id}) ---`);

      try {
        // 直接将起始块对象传递过去，不再自己生成代码
        await executeGeneratedCode(nextBlock, true);
        
        if (isExecuting.value) {
          showStatus('✅ 模块组执行完成', 'success');
        }
      } catch (error) {
        if (error.message && !error.message.includes('Execution was stopped')) {
          showStatus(`🛑 模块组执行被意外中断: ${error.message}`, 'warning');
        } else {
          showStatus('🛑 模块组执行已停止', 'info');
        }
      } finally {
        setIsExecuting(false);
        resetAutoLandTimer();
        if (blocklyWorkspace.value) blocklyWorkspace.value.highlightBlock(null);
        responseWaitQueue.clear();
        if (currentExecutionAborter.value) currentExecutionAborter.value = null;
        logCommunication('SYSTEM', null, '--- Stack Execution Finished ---');
      }
      return;
    }
    
    // 3. 处理孤立的动作模块点击 (此部分逻辑不变)
    if (clickedBlock.type.startsWith('drone_') && !clickedBlock.previousConnection) {
        if (isExecuting.value) {
            showStatus('🟡 任务执行中，无法执行单个模块', 'warning');
            return;
        }

        const blockDef = droneBlockDefinitions.find(b => b.id === clickedBlock.type.replace('drone_', ''));
        if (!blockDef) return;
        if (blockDef.id !== 'emergency_stop' && state.flightRunLocked?.value) {
            showStatus('🔒 实机运行已锁定（仅仿真模式），请先点击「解锁实机」', 'warning');
            return;
        }
        if (blockDef.id !== 'emergency_stop' && bluetooth.isSessionLocked?.()) {
            showStatus('🔒 设备已开启密码保护，请先输入连接密码解锁', 'warning');
            bluetooth.requestAuthPrompt?.();
            return;
        }

        if (blockDef.id === 'emergency_stop' || blockDef.id === 'land_drone') {
            if (currentExecutionAborter.value) {
              currentExecutionAborter.value(new Error(`Emergency command: ${t(blockDef.nameKey)}`));
            }
            responseWaitQueue.clear();
            setIsExecuting(false);
        }

        try {
            showStatus(`🚀 执行单个模块: ${t(blockDef.nameKey)}`, 'info');
            setIsExecuting(true);
            if (blockDef.id === 'set_line_following_lab_threshold') {
              await executeGeneratedCode(clickedBlock, false, true);
              return;
            }
            const params = {};
            clickedBlock.inputList.forEach(input => {
                input.fieldRow.forEach(field => {
                    if (field.name && field.getValue) params[field.name] = field.getValue();
                });
            });
            await executeCommand(blockDef.id, params, false);
        } catch (error) {
            showStatus(`❌ ${t(blockDef.nameKey)} 执行失败: ${error.message}`, 'error');
        } finally {
            setIsExecuting(false);
        }
    }
  }

  const pendingRealKeyQueue = [];
  const stackContainsUrgent = (stacks) => {
    for (const st of stacks) {
      let cur = st.getNextBlock?.();
      while (cur) {
        if (cur.type === 'drone_emergency_stop' || cur.type === 'drone_land_drone') {
          return true;
        }
        cur = cur.getNextBlock?.();
      }
    }
    return false;
  };

  async function handleKeyPress(event) {
    if (event.repeat || !connectedDevice.value || !blocklyWorkspace.value || event.target?.closest?.('input, textarea, [contenteditable=true]')) return;
    const normalizedEventKey = normalizeKeyValue(event.key);
    if (!normalizedEventKey) return;
    const now = Date.now();
    if (now - (keyPressDebounce.get(normalizedEventKey) || 0) < 100) return;
    keyPressDebounce.set(normalizedEventKey, now);
    const keyPressStacks = blocklyWorkspace.value
      .getTopBlocks(true)
      .filter(b => b.type === 'drone_when_key_pressed' && normalizeKeyValue(b.getFieldValue('KEY')) === normalizedEventKey);
    
    if (keyPressStacks.length > 0) {
      const urgent = stackContainsUrgent(keyPressStacks);
      if (!urgent && state.flightRunLocked?.value) {
        showStatus('🔒 实机运行已锁定（仅仿真模式），请先点击「解锁实机」', 'warning');
        return;
      }
      if (!urgent && bluetooth.isSessionLocked?.()) {
        showStatus('🔒 设备已开启密码保护，请先输入连接密码解锁', 'warning');
        bluetooth.requestAuthPrompt?.();
        return;
      }
      if (isExecuting.value) {
        if (urgent) {
          console.log('[中断] 紧急/降落按键触发，立即中断当前任务...');
          pendingRealKeyQueue.length = 0;
          stopProgram();
          await new Promise(resolve => setTimeout(resolve, 100));
        } else {
          if (pendingRealKeyQueue.length < 6) {
            pendingRealKeyQueue.push(event.key);
            showStatus(`⌨️ 已加入连续执行队列: ${event.key === ' ' ? '空格' : event.key}`, 'info');
          }
          return;
        }
      }

      showStatus(`⌨️ 按下按键: ${event.key === ' ' ? '空格' : event.key}`, 'info');
      
      setIsExecuting(true);
      logCommunication('SYSTEM', null, `--- Key Press Execution Started (Key: ${event.key}) ---`);

      try {
        for (const startBlock of keyPressStacks) {
          const nextBlock = startBlock.getNextBlock();
          if (nextBlock) {
            await executeGeneratedCode(nextBlock, true);
          }
        }
        if (isExecuting.value) {
          showStatus('✅ 按键事件执行完成', 'success');
        }
      } catch (err) {
        if (err.message && !err.message.includes('Execution was stopped')) {
          showStatus(`❌ 按键事件执行失败: ${err.message}`, 'error');
        } else {
           showStatus('🛑 按键事件执行已停止', 'info');
        }
      } finally {
        setIsExecuting(false);
        updateExecutionStatus({ currentCommand: '', isWaiting: false });
        resetAutoLandTimer();
        if (blocklyWorkspace.value) blocklyWorkspace.value.highlightBlock(null);
        responseWaitQueue.clear();
        if (currentExecutionAborter.value) currentExecutionAborter.value = null;
        logCommunication('SYSTEM', null, '--- Key Press Execution Finished ---');
        if (pendingRealKeyQueue.length > 0 && connectedDevice.value) {
          const nextKey = pendingRealKeyQueue.shift();
          queueMicrotask(() => {
            void handleKeyPress({ key: nextKey, repeat: false, target: null });
          });
        }
      }
    }
  }

  function stopProgram() {
    pendingRealKeyQueue.length = 0;
    if (!isExecuting.value) return;
    failPhoto(t('status.programStopped'));
    stopRealPoseAnim();
    runningCode?.abort();
    showStatus(`🛑 ${t('status.stoppingProgram')}`, 'warning');
    logCommunication('SYSTEM', null, 'Program execution stopped by user.');
    if (currentExecutionAborter.value) {
      currentExecutionAborter.value(new Error('Execution was stopped'));
    }
    responseWaitQueue.clear();
    resetAutoLandTimer();
    setIsExecuting(false);
    updateExecutionStatus({ currentCommand: '', isWaiting: false });
    currentCommandPriority = COMMAND_PRIORITY.NORMAL;
    if(blocklyWorkspace.value) blocklyWorkspace.value.highlightBlock(null);
    showStatus(`✅ ${t('status.programStopped')}`, 'info');
  }

  async function executeProgram() {
    if (isExecuting.value) {
      stopProgram();
      return;
    }
    if (!connectedDevice.value) return showStatus(t('status.connectBluetoothFirst'), 'error');
    if (photoTransfer) return showStatus(t('vision.photoBusy'), 'warning');
    if (cameraModeChange) return showStatus(t('vision.modeBusy'), 'warning');
    if (state.flightRunLocked?.value) {
      showStatus('🔒 实机运行已锁定（仅允许仿真），请先点击「解锁实机」再运行真机', 'warning');
      return;
    }
    if (bluetooth.isSessionLocked?.()) {
      showStatus('🔒 设备已开启密码保护，请先输入连接密码解锁后再运行', 'warning');
      bluetooth.requestAuthPrompt?.();
      return;
    }
    
    const runStack = blocklyWorkspace.value.getTopBlocks(true).find(b => b.type === 'drone_when_run_clicked');
    if (runStack) {
      const nextBlock = runStack.getNextBlock();
      if (!nextBlock) return showStatus(t('status.noRunnableBlocks'), 'info');

      setIsExecuting(true);
      const alreadyAirborne = flightStatus.isFlying || realPose.alt >= 0.06;
      if (!alreadyAirborne) {
        resetRealPose();
      } else {
        syncRealPoseToView();
      }
      showStatus(t('status.programStarting'), 'info');
      logCommunication('SYSTEM', null, '--- Program Execution Started (Run Button) ---');
      updateFlightStatus({ isFlying: alreadyAirborne, isLanding: false, lowVoltageWarned: false, lastVoltageCheck: 0 });
      currentCommandPriority = COMMAND_PRIORITY.NORMAL;
      resetAutoLandTimer();
      
      try {
        await executeGeneratedCode(nextBlock);
        if (isExecuting.value) {
            showStatus(`✅ ${t('status.programComplete')}`, 'success');
            logCommunication('SYSTEM', null, '--- Program Execution Finished Successfully ---');
        }
      } catch (error) {
        if (error.message && !error.message.includes('Emergency landing') && !error.message.includes('Execution was stopped')) {
          showStatus(`🛑 ${t('status.programInterrupted')}`, 'warning');
          logCommunication('SYSTEM', null, `--- Program Execution Interrupted: ${error.message} ---`);
        } else {
          logCommunication('SYSTEM', null, `--- Program Execution Stopped ---`);
        }
      } finally {
        setIsExecuting(false);
        updateExecutionStatus({ currentCommand: '', isWaiting: false });
        resetAutoLandTimer();
        if(blocklyWorkspace.value) blocklyWorkspace.value.highlightBlock(null);
      }
    } else {
      showStatus(t('status.noRunBlockFound'), 'info');
      logCommunication('SYSTEM', null, '--- Program Execution Aborted: No "when run clicked" block found. ---');
    }
  }

  async function stopMotors() {
    failPhoto(t('status.programStopped'));
    console.log('%c--- [EMERGENCY STOP] Dumping Communication Log ---', 'color: red; font-weight: bold;');
    if (communicationLog.length === 0) {
      console.log('Log is empty.');
    } else {
      const formattedLog = communicationLog.map((log, index) => ({
        '#': index + 1,
        Time: log.timestamp.split('T')[1].replace('Z', ''),
        Direction: log.direction,
        Description: log.description,
        'Hex Data': log.hex,
      }));
      console.table(formattedLog);
    }
    console.log('%c--- End of Communication Log ---', 'color: red; font-weight: bold;');

    console.log('%c--- [EMERGENCY STOP] Dumping and Clearing Raw Receive Buffer ---', 'color: blue; font-weight: bold;');
    if (receiveBuffer.length > 0) {
        const hexString = Array.from(receiveBuffer).map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
        console.log(`[Buffer Content Before Clearing] (${receiveBuffer.length} bytes): ${hexString}`);
        receiveBuffer = new Uint8Array(0);
        console.log('[Buffer Cleared]');
    } else {
        console.log('[Buffer was empty]');
    }
    console.log('%c--- End of Buffer Dump ---', 'color: blue; font-weight: bold;');

    communicationLog.length = 0;
    logCommunication('SYSTEM', null, 'Communication log has been cleared after emergency stop.');

    showStatus(`🛑 ${t('status.sendingEmergencyStop')}`, 'warning');
    pendingRealKeyQueue.length = 0;
    stopRealPoseAnim();
    realPose.alt = 0;
    emitRealPose({ simPitch: 0, simRoll: 0, simSpeed: 0 });
    runningCode?.abort();
    currentCommandPriority = COMMAND_PRIORITY.EMERGENCY_LAND;
    if (currentExecutionAborter.value) {
      currentExecutionAborter.value(new Error('Execution was stopped by stop button'));
    }
    responseWaitQueue.clear();
    resetAutoLandTimer();
    setIsExecuting(false);
    // 0xF4 急停直接切断电机，立即同步画面落地停桨，不再延迟 3 秒空转
    updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
    onDebugStateChanged?.();

    try {
      logCommunication('SENT', null, `Emergency Stop Command (from stopMotors button)`);
      await DroneProtocol.emergencyStop();
      currentCommandPriority = COMMAND_PRIORITY.NORMAL;
      showStatus(`✅ ${t('status.emergencyStopComplete')}`, 'info');
    } catch (error) {
      showStatus(`❌ ${t('status.emergencyStopFailed')}: ${error.message}`, 'error');
    }
  }

  const hasPendingStage1 = () => {
    for (const waiter of responseWaitQueue.values()) {
      if (waiter.isTwoStage && !waiter.isStage1Done?.()) return true;
    }
    return false;
  };

  let lastTelemetryPollAt = 0;
  const stopTelemetryPolling = () => {
    clearTimeout(telemetryInitialTimer);
    clearInterval(telemetryPollTimer);
    telemetryInitialTimer = null;
    telemetryPollTimer = null;
  };

  const pollTelemetryOnce = (force = false) => {
    if (!connectedDevice.value || state.isSimulating?.value || photoTransfer || cameraModeChange || hasPendingStage1()) {
      return;
    }
    const now = performance.now();
    const minInterval = (isExecuting.value || flightStatus.isFlying || flightStatus.isArmed) ? 750 : 1500;
    if (!force && now - lastTelemetryPollAt < minInterval) return;
    lastTelemetryPollAt = now;
    void DroneProtocol.requestSensorData().catch(() => {});
  };

  const startTelemetryPolling = () => {
    stopTelemetryPolling();
    if (!connectedDevice.value) return;
    lastTelemetryPollAt = 0;
    telemetryInitialTimer = setTimeout(() => pollTelemetryOnce(true), 250);
    telemetryPollTimer = setInterval(() => pollTelemetryOnce(false), 800);
  };

  const connectDevice = async (deviceId) => {
    clearTimeout(legacySensorTimer);
    stopTelemetryPolling();
    failPhoto(t('vision.disconnected'));
    resetVisionSession();
    updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
    resetRealPose();
    receiveBuffer = new Uint8Array(0);
    communicationLog.length = 0;
    console.log(`%c[连接设备] ${t('logs.connectingDevice')} ${deviceId}，${t('logs.bufferMonitoring')}`, 'color: blue; font-weight: bold;');
    logCommunication('SYSTEM', null, `Connecting to device ${deviceId}...`);
    startBufferMonitoring();
    await originalConnectDevice(deviceId, handleBluetoothResponse);
    if (connectedDevice.value) {
      await bluetooth.probeSecurity?.();
    }
    onDebugStateChanged?.();
    if (connectedDevice.value) {
      startTelemetryPolling();
    }
  };

  const reconnectLast = async () => {
    clearTimeout(legacySensorTimer);
    stopTelemetryPolling();
    failPhoto(t('vision.disconnected'));
    resetVisionSession();
    updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
    resetRealPose();
    receiveBuffer = new Uint8Array(0);
    communicationLog.length = 0;
    startBufferMonitoring();
    await originalReconnectLast?.(handleBluetoothResponse);
    if (connectedDevice.value) {
      await bluetooth.probeSecurity?.();
    }
    onDebugStateChanged?.();
    if (connectedDevice.value) {
      startTelemetryPolling();
    }
  };

  let rcWriteBusy = false;
  let rcActionBusy = false;

  const isRealRcAllowed = () => {
    if (!connectedDevice.value) return false;
    if (state.flightRunLocked?.value) return false;
    if (bluetooth.snapshot?.()?.deviceSecurity?.locked) return false;
    return true;
  };

  const sendRcStick = async ({
    fwd = 0,
    left = 0,
    up = 0,
    yaw = 0,
    maxXY = 65,
    maxZ = 45,
    maxYaw = 50,
    active = true,
    dtSec = 0.055,
  } = {}) => {
    if (!isRealRcAllowed()) return false;
    const isStop = !active;
    if (!isStop && (rcWriteBusy || rcActionBusy || isExecuting.value)) {
      return false;
    }

    // 实时同步 3D 预览姿态（高度优先使用 0x71 激光定高，无新激光包时平滑积分）
    if (isStop) {
      updateSensorData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
    } else if (flightStatus.isFlying || flightStatus.isArmed || realPose.alt > 0.08) {
      const dt = Math.max(0.015, Math.min(0.12, Number(dtSec) || 0.055));
      let fx = Math.max(-1, Math.min(1, (Number(fwd) || 0) / 100));
      let ly = Math.max(-1, Math.min(1, (Number(left) || 0) / 100));
      const norm = Math.hypot(fx, ly);
      if (norm > 1) {
        fx /= norm;
        ly /= norm;
      }
      const uz = Math.max(-1, Math.min(1, (Number(up) || 0) / 100));
      const yr = Math.max(-1, Math.min(1, (Number(yaw) || 0) / 100));
      const vxyM = Math.max(0.2, Math.min(1.2, (Number(maxXY) || 65) / 100));
      const vzM = Math.max(0.2, Math.min(0.8, (Number(maxZ) || 45) / 100));
      const vyawDeg = Math.max(20, Math.min(90, Number(maxYaw) || 50));

      const rad = (realPose.yaw * Math.PI) / 180;
      const fwdStep = fx * vxyM * dt;
      const leftStep = ly * vxyM * dt;
      realPose.x += Math.sin(rad) * fwdStep - Math.cos(rad) * leftStep;
      realPose.y += Math.cos(rad) * fwdStep + Math.sin(rad) * leftStep;
      if (performance.now() - lastLaserSyncAt > 1500) {
        realPose.alt = Math.max(0.18, Math.min(2.9, realPose.alt + uz * vzM * dt));
      }
      // +yawPct = 逆时针(左转)，3D 舞台 viewYaw 顺时针为正，故减去
      realPose.yaw = (((realPose.yaw - yr * vyawDeg * dt) % 360) + 360) % 360;

      const horizSpeed = Math.hypot(fx * vxyM, ly * vxyM);
      const speedMs = Math.hypot(horizSpeed, uz * vzM);
      const leanMax = 14;
      emitRealPose({
        simPitch: -fx * leanMax,
        simRoll: -ly * leanMax,
        simSpeed: speedMs,
      });
    }

    rcWriteBusy = true;
    try {
      await DroneProtocol.sendVirtualRc(
        isStop ? 0 : fwd,
        isStop ? 0 : left,
        isStop ? 0 : up,
        isStop ? 0 : yaw,
        maxXY,
        maxZ,
        maxYaw,
        !isStop,
      );
      return true;
    } catch {
      return false;
    } finally {
      rcWriteBusy = false;
    }
  };

  const rcTakeoff = async (heightCm = 90) => {
    if (!connectedDevice.value) {
      showStatus({ zh: '请先连接飞机蓝牙', en: 'Connect drone Bluetooth first' }, 'warning');
      return;
    }
    if (bluetooth.snapshot?.()?.deviceSecurity?.locked) {
      showStatus({ zh: '设备密码未验证，请先解锁设备', en: 'Device PIN locked' }, 'warning');
      bluetooth.requestAuthPrompt?.();
      return;
    }
    if (state.flightRunLocked?.value) {
      showStatus({ zh: '🔒 实机运行已锁定，请先解锁实机开关后再起飞', en: 'Real-flight locked' }, 'warning');
      return;
    }
    if (rcActionBusy || isExecuting.value) return;
    rcActionBusy = true;
    try {
      const voltageOk = await checkVoltageForTakeoff();
      if (!voltageOk) return;
      updateFlightStatus({ lowVoltageWarned: false, isLanding: false });
      showStatus({ zh: `🎮 遥控解锁并起飞至 ${heightCm}cm…`, en: `RC arm & takeoff to ${heightCm}cm…` }, 'info');
      if (!flightStatus.isArmed) {
        await DroneProtocol.unlockDrone();
        updateFlightStatus({ isArmed: true });
        onDebugStateChanged?.();
        await new Promise((r) => setTimeout(r, 280));
      }
      await DroneProtocol.takeOff(heightCm);
      takeoffConfirmedAt = performance.now();
      updateFlightStatus({ isArmed: true, isFlying: true, isLanding: false });
      onDebugStateChanged?.();
      const posePlan = planRealPose('take_off', { HEIGHT: heightCm });
      if (posePlan) startRealPoseAnim(posePlan);
      showStatus({ zh: `✅ 遥控起飞指令已发送 (${heightCm}cm)，起飞平稳后即可推杆飞行`, en: `Takeoff sent (${heightCm}cm)` }, 'success');
    } catch (error) {
      showStatus(`❌ 遥控起飞失败: ${error.message}`, 'error');
    } finally {
      rcActionBusy = false;
    }
  };

  const rcLand = async (speed = 30) => {
    if (!isRealRcAllowed()) return;
    if (rcActionBusy) return;
    rcActionBusy = true;
    try {
      showStatus({ zh: '🛬 遥控降落指令已发送…', en: 'RC landing…' }, 'info');
      await DroneProtocol.sendVirtualRc(0, 0, 0, 0, 65, 45, 50, false).catch(() => {});
      await new Promise((r) => setTimeout(r, 40));
      updateFlightStatus({ isLanding: true });
      await DroneProtocol.landDrone(speed);
      const posePlan = planRealPose('land_drone', { SPEED: speed });
      if (posePlan) startRealPoseAnim(posePlan);
    } catch (error) {
      showStatus(`❌ 遥控降落失败: ${error.message}`, 'error');
    } finally {
      rcActionBusy = false;
    }
  };

  const rcFlip = async (direction = 'back') => {
    if (!isRealRcAllowed()) return;
    if (rcActionBusy || isExecuting.value) return;
    rcActionBusy = true;
    try {
      const labels = { back: '后空翻', front: '前空翻', left: '左空翻', right: '右空翻' };
      const lbl = labels[direction] || '后空翻';
      const curAltCm = Math.round(realPose.alt * 100);
      if (performance.now() - lastLaserSyncAt < 2500 && curAltCm > 0 && curAltCm < 115) {
        showStatus({ zh: `⚠️ 当前高度 ${curAltCm}cm 偏低，建议先推杆升至 ≥130cm 再执行${lbl}`, en: `Altitude ${curAltCm}cm too low for flip` }, 'warning');
      } else {
        showStatus({ zh: `🤸 遥控触发${lbl} (0x29)…`, en: `RC ${direction} flip…` }, 'info');
      }
      // 先松杆切回悬停稳定 120ms 再翻滚，避免带横向初速度侧偏
      await DroneProtocol.sendVirtualRc(0, 0, 0, 0, 65, 45, 50, false).catch(() => {});
      updateSensorData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
      await new Promise((r) => setTimeout(r, 120));
      await DroneProtocol.flipDrone(direction);
    } catch (error) {
      showStatus(`❌ 遥控空翻失败: ${error.message}`, 'error');
    } finally {
      rcActionBusy = false;
    }
  };

  return {
    executeProgram,
    stopProgram,
    stopMotors,
    pauseExecution,
    resumeExecution,
    stepExecution,
    isPaused,
    handleBlockClick,
    handleKeyPress,
    connectDevice,
    reconnectLast,
    resetRealPose,
    syncRealPoseToView,
    sendRcStick,
    rcTakeoff,
    rcLand,
    rcFlip,
    requestLiveTelemetry: () => pollTelemetryOnce(true),
    setGroundCameraMode,
    setGroundLineLab,
    capturePhoto,
    cancelPhoto,
    saveLastPhoto,
    dispose() {
      pendingRealKeyQueue.length = 0;
      stopRealPoseAnim();
      debugPaused = false;
      debugStepCredits = 0;
      flushDebugWaiters();
      runningCode?.abort();
      resetAutoLandTimer();
      stopBufferMonitoring();
      stopTelemetryPolling();
      clearTimeout(legacySensorTimer);
      updateFlightStatus({ isArmed: false, isFlying: false, isLanding: false, lowVoltageWarned: false });
      currentExecutionAborter.value?.(new Error('Execution was stopped'));
      currentExecutionAborter.value = null;
      responseWaitQueue.clear();
      receiveBuffer = new Uint8Array(0);
      failPhoto(t('vision.disconnected'));
      resetVisionSession();
      currentCommandPriority = COMMAND_PRIORITY.NORMAL;
      keyPressDebounce.clear();
    }
  };
}
