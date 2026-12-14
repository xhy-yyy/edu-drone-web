import * as Blockly from 'blockly/core';
import { javascriptGenerator } from 'blockly/javascript';
import { locale, t } from './locale.js';
import { lineLabFromBlock, readSimVision, simLineTrack, validLineLab } from './vision.js';
import { planStuntTrajectory, STUNT_BLOCK_IDS } from './stunts.js';

javascriptGenerator.addReservedWords('stepGate,__readVars');

/**
 * 1:1 ACFly EDU Firmware Physics Simulator (acfly-edu slow firmware parity)
 *
 * Exact firmware constants sourced from acfly-edu(slow)_20250606_test:
 * - Default horizontal/vertical flyspeed: 30 cm/s (pzstudio_unpack.cpp:192)
 * - Max auto horizontal speed (maxAutoVelXY): 300 cm/s (ctrl_Position.cpp:4199)
 * - Max auto horizontal accel (maxAutoAccXY): 300 cm/s² (ctrl_Position.cpp:4201)
 * - Max auto vertical speed (maxAutoVelUp/Down): 100 cm/s (ctrl_Position.cpp:4218-4220)
 * - Max auto vertical accel (maxAutoAccUp/Down): 250 / 200 cm/s² (ctrl_Position.cpp:4222-4224)
 * - Yaw tracking angular speed (maxYSp * 0.7): 80 * 0.7 = 56 deg/s (Ctrl_Attitude.cpp:3696,4210)
 * - Emergency landing descent speed: 80 cm/s (M35_Auto1.cpp:240)
 * - Default normal landing speed: 30 cm/s, touchdown < 6 cm (M35_Auto1.cpp:740,744)
 * - Max indoor ceiling height (maxHeight): 300 cm = 3.0 m (M35_Auto1.cpp:56)
 * - Max lean angle (maxLean): 35 deg (Ctrl_Attitude.cpp:4207)
 */
export function createSimulator(state, editor, showStatus, update) {
  const FW = {
    DEFAULT_SPEED_CM: 30, // pzstudio_unpack.cpp: static uint16_t flyspeed = 30
    MAX_AUTO_VEL_XY_CM: 300,
    MAX_AUTO_ACC_XY_CM: 300,
    MAX_AUTO_VEL_Z_CM: 100,
    TAKEOFF_VEL_CM: 45, // Smooth ACFly EDU takeoff climb rate
    MAX_AUTO_ACC_UP_CM: 250,
    MAX_AUTO_ACC_DOWN_CM: 200,
    YAW_RATE_DEG_S: 56, // cfg.maxYSp (80) * 0.7
    YAW_ACC_DEG_S2: 180,
    EMERGENCY_LAND_VEL_CM: 80,
    MAX_HEIGHT_M: 3.0, // M35_Auto1.cpp: double maxHeight = 300
    MAX_LEAN_DEG: 35,
    GRAVITY_M_S2: 9.81,
    UINT16_MAX_CM: 65535,
  };

  let activeRun = null;
  let simulating = false;
  let paused = false;
  let stepCredits = 0;
  let pauseResumeResolvers = [];
  let activeCommand = '';
  let timeScale = 1; // Strictly 1x (1:1 real-time) by default; user can switch 1x/2x/5x/10x
  const pendingSimQueue = [];

  // 持久化的 3D 模拟机位姿：按键事件触发多段控制时（空格起飞 → ↑前进 → →右移 → a降落）保持当前高度与坐标，不再重置坠机
  const simState = {
    x: 0,
    y: 0,
    alt: 0,
    yaw: 0,
    voltage: 4.02,
    flyspeedCm: FW.DEFAULT_SPEED_CM,
    airborne: false,
  };

  function resetSimStateValues() {
    simState.x = 0;
    simState.y = 0;
    simState.alt = 0;
    simState.yaw = 0;
    simState.voltage = 4.02;
    simState.flyspeedCm = FW.DEFAULT_SPEED_CM;
    simState.airborne = false;
  }

  function stackHasUrgentStop(block) {
    let cur = block;
    while (cur) {
      if (cur.type === 'drone_emergency_stop' || cur.type === 'drone_land_drone') {
        return true;
      }
      cur = cur.getNextBlock?.();
    }
    return false;
  }

  const updateSimData = (values) => {
    const patch = { ...values };
    if ('opticalFlowX' in values) patch.viewX = values.opticalFlowX;
    if ('opticalFlowY' in values) patch.viewY = values.opticalFlowY;
    if ('laserHeight' in values) patch.viewAlt = values.laserHeight;
    if ('gyroZ' in values) patch.viewYaw = values.gyroZ;
    state.updateSensorData(patch);
  };

  const isSimulating = () => simulating;
  const isPaused = () => paused;
  const getActiveCommand = () => activeCommand;
  const getTimeScale = () => timeScale;

  function flushPauseWaiters() {
    const list = pauseResumeResolvers;
    pauseResumeResolvers = [];
    for (const fn of list) fn();
  }

  function pauseSimulation() {
    if (!simulating || paused) return;
    paused = true;
    showStatus({ zh: '模拟已暂停', en: 'Simulation paused' }, 'info');
    update();
  }

  function resumeSimulation() {
    if (!simulating || !paused) return;
    paused = false;
    stepCredits = 0;
    flushPauseWaiters();
    showStatus({ zh: '模拟已继续', en: 'Simulation resumed' }, 'info');
    update();
  }

  function stepSimulation() {
    if (!simulating) return;
    paused = true;
    stepCredits += 1;
    flushPauseWaiters();
    update();
  }

  function waitWhilePaused(signal) {
    if (!paused) return Promise.resolve();
    if (stepCredits > 0) {
      stepCredits -= 1;
      return Promise.resolve();
    }
    return new Promise((resolve, reject) => {
      if (signal.aborted) return reject(new Error('Simulation stopped'));
      const onResume = () => {
        signal.removeEventListener('abort', onAbort);
        if (paused && stepCredits > 0) {
          stepCredits -= 1;
        }
        resolve();
      };
      const onAbort = () => {
        pauseResumeResolvers = pauseResumeResolvers.filter((fn) => fn !== onResume);
        reject(new Error('Simulation stopped'));
      };
      pauseResumeResolvers.push(onResume);
      signal.addEventListener('abort', onAbort, { once: true });
    });
  }

  function buildVarReader(workspace) {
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
  }

  function setTimeScale(scale) {
    const val = Number(scale);
    if (!Number.isFinite(val) || val <= 0) return;
    timeScale = Math.max(1, Math.min(20, val));
    update();
  }

  /**
   * Sleep in simulated seconds (automatically respects live timeScale changes!).
   */
  function sleepSimSeconds(simSeconds, signal) {
    const targetSim = Math.max(0, Number(simSeconds) || 0);
    if (targetSim <= 0) return Promise.resolve();
    return new Promise((resolve, reject) => {
      if (signal.aborted) return reject(new Error('Simulation stopped'));
      let elapsedSim = 0;
      let lastReal = performance.now();
      const tick = () => {
        if (signal.aborted) return;
        const now = performance.now();
        const dtReal = Math.min(0.1, (now - lastReal) / 1000);
        lastReal = now;
        if (!paused) {
          elapsedSim += dtReal * timeScale;
        }
        if (elapsedSim >= targetSim) {
          signal.removeEventListener('abort', onAbort);
          resolve();
          return;
        }
        timer = setTimeout(tick, 25);
      };
      const onAbort = () => {
        clearTimeout(timer);
        reject(new Error('Simulation stopped'));
      };
      signal.addEventListener('abort', onAbort, { once: true });
      let timer = setTimeout(tick, 25);
    });
  }

  /**
   * 1:1 Trapezoidal velocity-profile kinematic integrator.
   * Computes exact real-world travel time from (distance, maxSpeed, accel):
   * - Short distance (triangular profile): d <= v²/a -> T = 2 * sqrt(d / a)
   * - Normal/Long distance (trapezoidal profile): T = d / v + v / a
   * Drives smooth 35Hz real-time telemetry with physically accurate velocity & tilt!
   */
  async function runLinearProfile({
    distance,
    maxSpeed,
    accel,
    signal,
    onStep,
    canAdvance,
  }) {
    const d = Math.abs(distance);
    if (d < 1e-5) {
      onStep(1, 0, 0);
      return;
    }
    const vMax = Math.max(0.05, maxSpeed);
    const aMax = Math.max(0.2, accel);

    // Triangular vs Trapezoidal motion profile
    const dAccelFull = (vMax * vMax) / aMax; // total accel + decel distance
    let tAccel, tCruise, tTotal, vPeak;
    if (d <= dAccelFull) {
      tAccel = Math.sqrt(d / aMax);
      tCruise = 0;
      vPeak = aMax * tAccel;
      tTotal = 2 * tAccel;
    } else {
      tAccel = vMax / aMax;
      tCruise = (d - dAccelFull) / vMax;
      vPeak = vMax;
      tTotal = 2 * tAccel + tCruise;
    }

    await new Promise((resolve, reject) => {
      if (signal.aborted) return reject(new Error('Simulation stopped'));
      let simT = 0;
      let lastReal = performance.now();
      const dtIntervalMs = 28;

      const onAbort = () => {
        clearTimeout(timer);
        reject(new Error('Simulation stopped'));
      };
      signal.addEventListener('abort', onAbort, { once: true });

      const step = () => {
        if (signal.aborted) return;
        const now = performance.now();
        const dtReal = Math.min(0.08, (now - lastReal) / 1000);
        lastReal = now;
        if (paused || (canAdvance && !canAdvance())) {
          timer = setTimeout(step, dtIntervalMs);
          return;
        }
        simT += dtReal * timeScale;

        if (simT >= tTotal) {
          signal.removeEventListener('abort', onAbort);
          onStep(1.0, 0, 0);
          resolve();
          return;
        }

        let s, v, a;
        if (simT < tAccel) {
          // Acceleration phase
          a = aMax;
          v = aMax * simT;
          s = 0.5 * aMax * simT * simT;
        } else if (simT < tAccel + tCruise) {
          // Constant-velocity cruise phase (exact firmware speed!)
          const tc = simT - tAccel;
          a = 0;
          v = vPeak;
          s = 0.5 * aMax * tAccel * tAccel + vPeak * tc;
        } else {
          // Deceleration braking phase
          const td = simT - (tAccel + tCruise);
          a = -aMax;
          v = Math.max(0, vPeak - aMax * td);
          const remT = tTotal - simT;
          s = d - 0.5 * aMax * remT * remT;
        }

        onStep((s / d), v, a);
        timer = setTimeout(step, dtIntervalMs);
      };

      let timer = setTimeout(step, dtIntervalMs);
    });
  }

  function stopSimulation(silent = false) {
    pendingSimQueue.length = 0;
    if (!simulating && !activeRun) return;
    paused = false;
    stepCredits = 0;
    flushPauseWaiters();
    activeRun?.abort();
    activeRun = null;
    simulating = false;
    if (state.isSimulating) state.isSimulating.value = false;
    activeCommand = '';
    updateSimData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
    editor.blocklyWorkspace.value?.highlightBlock(null);
    update();
    if (!silent) {
      showStatus(
        { zh: '已停止三维模拟试飞', en: '3D simulation stopped' },
        'info',
      );
    }
  }

  let rcAnimTimer = null;
  function stopRcSimAnim() {
    if (rcAnimTimer) {
      clearInterval(rcAnimTimer);
      rcAnimTimer = null;
    }
  }

  function resetSimulator(silent = false) {
    stopRcSimAnim();
    stopSimulation(true);
    resetSimStateValues();
    updateSimData({
      ...(state.connectedDevice?.value ? {} : { voltage: 0 }),
      laserHeight: 0,
      pressureAltitude: 0,
      opticalFlowX: 0,
      opticalFlowY: 0,
      gyroZ: 0,
      simPitch: 0,
      simRoll: 0,
      simSpeed: 0,
      ledR: 37,
      ledG: 99,
      ledB: 235,
    });
    update();
    if (!silent) {
      showStatus(
        { zh: '模拟无人机已归位至原点 (0, 0, 0)', en: 'Simulated drone reset to origin (0, 0, 0)' },
        'info',
      );
    }
  }

  async function simulateProgram(overrideStartBlock = null) {
    if (simulating && !overrideStartBlock) {
      stopSimulation();
      return;
    }
    if (simulating && overrideStartBlock) {
      if (stackHasUrgentStop(overrideStartBlock)) {
        pendingSimQueue.length = 0;
        stopSimulation(true);
      } else {
        if (pendingSimQueue.length < 8) {
          pendingSimQueue.push(overrideStartBlock);
        }
        return;
      }
    }
    if (state.isExecuting.value) {
      showStatus(
        { zh: '真机程序正在运行中，请先停止', en: 'Real flight is running; stop it first' },
        'warning',
      );
      return;
    }

    const workspace = editor.blocklyWorkspace.value;
    if (!workspace) return;

    const isEventContinuation = overrideStartBlock != null;
    let nextBlock = overrideStartBlock;
    if (!nextBlock) {
      const topBlocks = workspace.getTopBlocks(true);
      const runStack = topBlocks.find((b) => b.type === 'drone_when_simulate_clicked') ??
        topBlocks.find((b) => b.type === 'drone_when_run_clicked');
      if (!runStack) {
        const hasKeyStacks = workspace
          .getTopBlocks(true)
          .some((b) => b.type === 'drone_when_key_pressed');
        if (hasKeyStacks) {
          showStatus(
            {
              zh: '当前为按键遥控程序：请直接按键盘（空格起飞、方向键移动、A 降落）或点击下方虚拟按键开始模拟',
              en: 'Keyboard control program: press Space/Arrows/A or tap the virtual key bar to fly',
            },
            'info',
          );
          return;
        }
        showStatus(t('status.noRunBlockFound'), 'warning');
        return;
      }
      nextBlock = runStack.getNextBlock();
      if (!nextBlock) {
        showStatus(t('status.noRunnableBlocks'), 'info');
        return;
      }
      // 仿真模式完全由当前积木程序决定：若程序不含巡线相关积木，自动恢复为默认 AprilTag 模式，避免残留巡线黑线导致冲突
      const stackBlocks = runStack.getDescendants(false);
      const usesLineMode = stackBlocks.some(
        (b) =>
          b.type === 'drone_line_following_flight' ||
          b.type === 'drone_set_line_following_lab_threshold' ||
          (b.type === 'drone_switch_open_mv_mode' && b.getFieldValue?.('MODE') === '03'),
      );
      if (!usesLineMode && state.vision?.simCameraMode === 'line') {
        state.updateVision?.({ simCameraMode: 'tag' });
      }
    }

    javascriptGenerator.init(workspace);
    javascriptGenerator.STATEMENT_PREFIX = 'await stepGate(%1, __readVars());\n';
    javascriptGenerator.INFINITE_LOOP_TRAP = 'await checkLoop();\n';
    for (const block of workspace.getTopBlocks(false)) {
      if (
        block.type === 'procedures_defnoreturn' ||
        block.type === 'procedures_defreturn'
      ) {
        javascriptGenerator.blockToCode(block);
      }
    }
    const code = javascriptGenerator.finish(
      javascriptGenerator.blockToCode(nextBlock),
    );
    const varReader = buildVarReader(workspace);
    if (!code.trim()) return;

    const run = new AbortController();
    activeRun = run;
    simulating = true;
    if (state.isSimulating) state.isSimulating.value = true;
    paused = false;
    stepCredits = 0;
    if (!isEventContinuation) {
      state.updateVariables?.([]);
      resetSimStateValues();
    }
    activeCommand = locale.value === 'zh-CN' ? '准备执行…' : 'Preparing…';

    // Exact 1:1 firmware state (meters, degrees, cm/s)
    // 按键/点击事件连续触发时继承当前空中状态，防止按上箭头直接归零坠机！
    let x = simState.x;
    let y = simState.y;
    let alt = simState.alt;
    let yaw = simState.yaw;
    let voltage = simState.voltage;
    let flyspeedCm = simState.flyspeedCm;
    let airborne = simState.airborne;
    let warnedNotAirborne = false;

    const syncSimState = () => {
      simState.x = x;
      simState.y = y;
      simState.alt = alt;
      simState.yaw = yaw;
      simState.voltage = voltage;
      simState.flyspeedCm = flyspeedCm;
      simState.airborne = airborne;
    };

    if (!isEventContinuation) {
      updateSimData({
        voltage,
        laserHeight: 0,
        pressureAltitude: 0,
        obstacleLaser: 2.0,
        opticalFlowX: 0,
        opticalFlowY: 0,
        gyroZ: 0,
        simPitch: 0,
        simRoll: 0,
        simSpeed: 0,
        ledR: 14,
        ledG: 165,
        ledB: 233,
      });
      showStatus(
        {
          zh: `开始 1:1 三维试飞（默认速度 ${flyspeedCm}cm/s，可在3D视图调节倍速）`,
          en: `Starting 1:1 3D flight simulation (default ${flyspeedCm}cm/s)`,
        },
        'info',
      );
    }
    update();

    const checkActive = () => {
      if (run.signal.aborted || !simulating) {
        throw new Error('Simulation stopped');
      }
    };

    let lastYield = performance.now();
    const checkLoop = async () => {
      checkActive();
      if (performance.now() - lastYield >= 16) {
        await sleepSimSeconds(0.001, run.signal);
        lastYield = performance.now();
        checkActive();
      }
    };

    const stepGate = async (id, varsSnapshot, isEnd = false) => {
      checkActive();
      if (Array.isArray(varsSnapshot)) {
        state.updateVariables?.(varsSnapshot);
      }
      if (isEnd) return;
      if (!run.signal.aborted && workspace) {
        workspace.highlightBlock(id);
      }
      await waitWhilePaused(run.signal);
      checkActive();
    };

    const executeSimCommand = async (blockId, params = {}) => {
      checkActive();
      const def = editor.droneBlockDefinitions.find((b) => b.id === blockId);
      const label = def ? t(def.nameKey) : blockId;
      const isZh = locale.value === 'zh-CN';

      switch (blockId) {
        case 'switch_open_mv_mode': {
          if (params.MODE === '06') throw new Error(t('vision.invalidMode'));
          state.updateVision?.({ simCameraMode: params.MODE === '03' ? 'line' : 'tag' });
          updateSimData({});
          break;
        }
        case 'set_line_following_lab_threshold': {
          const simLineLab = lineLabFromBlock(params);
          if (!validLineLab(simLineLab)) throw new Error(t('vision.invalidLineLab'));
          state.updateVision?.({ simLineLab });
          updateSimData({});
          break;
        }
        case 'line_following_flight': {
          if (!airborne) throw new Error(t('vision.simLineTakeoffRequired'));
          const yawRad = yaw * Math.PI / 180;
          const directionY = {
            '01': Math.cos(yawRad),   // forward
            '02': -Math.cos(yawRad),  // backward
            '03': Math.sin(yawRad),   // left
            '04': -Math.sin(yawRad),  // right
          }[params.DIRECTION ?? '01'];
          if (!Number.isFinite(directionY) || Math.abs(directionY) < Math.SQRT1_2) {
            throw new Error(t('vision.simLineDirectionMismatch'));
          }
          const endY = directionY > 0 ? simLineTrack.endY : simLineTrack.startY;
          if ((endY - y) * directionY <= 0) {
            showStatus(t('vision.simLineEnd'), 'info');
            break;
          }

          state.updateVision?.({ simCameraMode: 'line' });
          const startX = x;
          const startY = y;
          await runLinearProfile({
            distance: Math.hypot(startX, endY - startY),
            maxSpeed: flyspeedCm / 100,
            accel: FW.MAX_AUTO_ACC_XY_CM / 100,
            signal: run.signal,
            canAdvance: () => {
              const detected = readSimVision(state.vision, state.sensorData).simLineDetected === 1;
              const command = detected ? t('vision.simLineFollowing') : t('vision.simLineWaiting');
              if (activeCommand !== command) {
                activeCommand = command;
                showStatus(command, 'info');
                updateSimData({ simSpeed: 0, simPitch: 0, simRoll: 0 });
                update();
              }
              return detected;
            },
            onStep: (fraction, speed) => {
              x = startX * (1 - fraction);
              y = startY + (endY - startY) * fraction;
              updateSimData({ opticalFlowX: x, opticalFlowY: y, simSpeed: speed });
            },
          });
          showStatus(t('vision.simLineEnd'), 'info');
          break;
        }
        case 'unlock_drone': {
          activeCommand = isZh ? '解锁怠速' : 'Armed Idle';
          showStatus(isZh ? '[1:1模拟] 电机解锁怠速中…' : '[1:1 Sim] Motors armed idle…', 'info');
          update();
          await sleepSimSeconds(0.8, run.signal);
          break;
        }
        case 'take_off': {
          const rawCm = Math.max(0, Number(params.HEIGHT) || 100);
          const clampedM = Math.min(FW.MAX_HEIGHT_M, rawCm / 100);
          if (rawCm / 100 > FW.MAX_HEIGHT_M) {
            showStatus(
              isZh
                ? `飞控限高保护：目标 ${rawCm}cm 超出最大高度 300cm，已限制至 3.00m`
                : `Ceiling limit: ${rawCm}cm clamped to firmware maxHeight 300cm`,
              'warning',
            );
          }
          activeCommand = isZh
            ? `起飞 ${(clampedM * 100).toFixed(0)}cm`
            : `Take Off ${(clampedM * 100).toFixed(0)}cm`;
          showStatus(
            isZh
              ? `[1:1模拟] 解锁起飞至 ${(clampedM * 100).toFixed(0)} cm (速度 ${FW.TAKEOFF_VEL_CM}cm/s)`
              : `[1:1 Sim] Taking off to ${(clampedM * 100).toFixed(0)} cm`,
            'info',
          );
          // Realistic 0.5s motor spool-up before liftoff
          await sleepSimSeconds(0.5, run.signal);
          airborne = true;
          const startAlt = alt;
          const deltaAlt = clampedM - startAlt;
          const startVolt = voltage;
          await runLinearProfile({
            distance: Math.abs(deltaAlt),
            maxSpeed: FW.TAKEOFF_VEL_CM / 100,
            accel: FW.MAX_AUTO_ACC_UP_CM / 100,
            signal: run.signal,
            onStep: (frac, v) => {
              const curAlt = startAlt + deltaAlt * frac;
              updateSimData({
                laserHeight: curAlt,
                pressureAltitude: curAlt,
                simSpeed: v,
                voltage: Math.max(3.58, startVolt - 0.025 * frac),
              });
            },
          });
          alt = clampedM;
          voltage = Math.max(3.58, startVolt - 0.025);
          break;
        }
        case 'land_drone':
        case 'emergency_stop': {
          const isEmergency = blockId === 'emergency_stop';
          const landVelCm = isEmergency
            ? FW.EMERGENCY_LAND_VEL_CM
            : Math.max(10, Math.min(FW.MAX_AUTO_VEL_Z_CM, Number(params.SPEED) || 30));
          activeCommand = isZh
            ? `${label} (${landVelCm}cm/s)`
            : `${label} (${landVelCm}cm/s)`;
          showStatus(
            isZh
              ? `[1:1模拟] ${label}中 (下降速度 ${landVelCm}cm/s)`
              : `[1:1 Sim] ${label} (${landVelCm}cm/s)`,
            isEmergency ? 'warning' : 'info',
          );
          const startAlt = alt;
          await runLinearProfile({
            distance: startAlt,
            maxSpeed: landVelCm / 100,
            accel: FW.MAX_AUTO_ACC_DOWN_CM / 100,
            signal: run.signal,
            onStep: (frac, v) => {
              const curAlt = Math.max(0, startAlt * (1 - frac));
              updateSimData({
                laserHeight: curAlt,
                pressureAltitude: curAlt,
                simSpeed: v,
              });
            },
          });
          alt = 0;
          airborne = false;
          updateSimData({ laserHeight: 0, pressureAltitude: 0, simSpeed: 0 });
          break;
        }
        case 'fly_direction': {
          const dir = String(params.DIRECTION || 'forward');
          const rawDistCm = Math.max(0, Number(params.DISTANCE) || 50);
          if (rawDistCm > FW.UINT16_MAX_CM) {
            showStatus(
              isZh
                ? `提示：${rawDistCm}cm 超出飞控单次指令 uint16 上限 (65535cm)，模拟将按真实 ${ (rawDistCm / 100).toFixed(1) }m 飞行，真机请分段执行`
                : `Note: ${rawDistCm}cm exceeds uint16 max (65535cm); simulating full ${(rawDistCm / 100).toFixed(1)}m`,
              'warning',
            );
          }
          const distM = rawDistCm / 100;
          const rad = (yaw * Math.PI) / 180;

          if (dir === 'up' || dir === 'down') {
            const targetAlt =
              dir === 'up'
                ? Math.min(FW.MAX_HEIGHT_M, alt + distM)
                : Math.max(0.1, alt - distM);
            if (dir === 'up' && alt + distM > FW.MAX_HEIGHT_M) {
              showStatus(
                isZh
                  ? '已触及飞控最大安全高度 300cm (3.00m)'
                  : 'Reached firmware maxHeight ceiling (3.00m)',
                'warning',
              );
            }
            const velZ = Math.min(FW.MAX_AUTO_VEL_Z_CM, flyspeedCm) / 100;
            const accZ =
              (dir === 'up' ? FW.MAX_AUTO_ACC_UP_CM : FW.MAX_AUTO_ACC_DOWN_CM) /
              100;
            const startAlt = alt;
            const actualDelta = targetAlt - startAlt;
            activeCommand = isZh
              ? `${t(`blockly.${dir}`)} ${(Math.abs(actualDelta) * 100).toFixed(0)}cm`
              : `${dir} ${(Math.abs(actualDelta) * 100).toFixed(0)}cm`;
            showStatus(
              isZh
                ? `[1:1模拟] ${t(`blockly.${dir}`)} ${(Math.abs(actualDelta) * 100).toFixed(0)} cm (速度 ${(velZ * 100).toFixed(0)}cm/s)`
                : `[1:1 Sim] ${dir} ${(Math.abs(actualDelta) * 100).toFixed(0)} cm`,
              'info',
            );
            await runLinearProfile({
              distance: Math.abs(actualDelta),
              maxSpeed: velZ,
              accel: accZ,
              signal: run.signal,
              onStep: (frac, v) => {
                const curAlt = startAlt + actualDelta * frac;
                updateSimData({
                  laserHeight: curAlt,
                  pressureAltitude: curAlt,
                  simSpeed: v,
                });
              },
            });
            alt = targetAlt;
          } else {
            if (!airborne && !warnedNotAirborne) {
              warnedNotAirborne = true;
              showStatus(
                isZh
                  ? '提示：未先执行「起飞」，真机必须先起飞才能水平移动（模拟将继续按 1:1 演示距离）'
                  : 'Tip: No "Take Off" block yet — real drone must take off first (continuing 1:1 distance demo)',
                'warning',
              );
            }
            // Horizontal flight: ZERO artificial arena clamping! 800cm = 8.00m, 80000cm = 800.00m!
            let dx = 0;
            let dy = 0;
            let pitchSign = 0;
            let rollSign = 0;
            if (dir === 'forward') {
              dx = Math.sin(rad) * distM;
              dy = Math.cos(rad) * distM;
              pitchSign = -1; // nose pitches down
            } else if (dir === 'backward') {
              dx = -Math.sin(rad) * distM;
              dy = -Math.cos(rad) * distM;
              pitchSign = 1;
            } else if (dir === 'right') {
              dx = Math.cos(rad) * distM;
              dy = -Math.sin(rad) * distM;
              rollSign = 1;
            } else if (dir === 'left') {
              dx = -Math.cos(rad) * distM;
              dy = Math.sin(rad) * distM;
              rollSign = -1;
            }

            const velXY = Math.min(FW.MAX_AUTO_VEL_XY_CM, flyspeedCm) / 100;
            const accXY = FW.MAX_AUTO_ACC_XY_CM / 100;
            const estTime =
              distM <= (velXY * velXY) / accXY
                ? 2 * Math.sqrt(distM / accXY)
                : distM / velXY + velXY / accXY;

            activeCommand = isZh
              ? `${t(`blockly.${dir}`)} ${rawDistCm >= 1000 ? `${distM.toFixed(1)}m` : `${rawDistCm.toFixed(0)}cm`}`
              : `${dir} ${distM.toFixed(2)}m`;
            showStatus(
              isZh
                ? `[1:1模拟] ${t(`blockly.${dir}`)} ${rawDistCm.toFixed(0)}cm (${distM.toFixed(2)}m) · 速度 ${flyspeedCm}cm/s · 预计 ${estTime.toFixed(1)}s`
                : `[1:1 Sim] ${dir} ${distM.toFixed(2)}m @ ${flyspeedCm}cm/s (~${estTime.toFixed(1)}s)`,
              'info',
            );

            const startX = x;
            const startY = y;
            const startVolt = voltage;
            await runLinearProfile({
              distance: distM,
              maxSpeed: velXY,
              accel: accXY,
              signal: run.signal,
              onStep: (frac, v, a) => {
                // Realistic quadcopter tilt = accel tilt + aerodynamic drag trim tilt
                const accelTilt =
                  (Math.atan2(a, FW.GRAVITY_M_S2) * 180) / Math.PI;
                const dragTrim = v * 3.5; // realistic gentle lean during steady cruise
                const lean = Math.max(
                  -FW.MAX_LEAN_DEG,
                  Math.min(FW.MAX_LEAN_DEG, accelTilt * 0.75 + dragTrim),
                );
                updateSimData({
                  opticalFlowX: startX + dx * frac,
                  opticalFlowY: startY + dy * frac,
                  simPitch: pitchSign * lean,
                  simRoll: rollSign * lean,
                  simSpeed: v,
                  voltage: Math.max(3.56, startVolt - Math.min(0.08, distM * 0.002) * frac),
                });
              },
            });
            x = startX + dx;
            y = startY + dy;
            voltage = Math.max(3.56, startVolt - Math.min(0.08, distM * 0.002));
          }
          break;
        }
        case 'rotate_drone': {
          const dir = String(params.DIRECTION || 'clockwise');
          const angle = Math.abs(Number(params.ANGLE) || 90);
          const sign = dir === 'counterclockwise' ? -1 : 1;
          activeCommand = isZh
            ? `${sign < 0 ? '逆时针' : '顺时针'} ${angle}°`
            : `Rotate ${angle}°`;
          showStatus(
            isZh
              ? `[1:1模拟] ${sign < 0 ? '逆时针' : '顺时针'}旋转 ${angle}° (${FW.YAW_RATE_DEG_S}°/s)`
              : `[1:1 Sim] Rotate ${dir} ${angle}° (${FW.YAW_RATE_DEG_S}°/s)`,
            'info',
          );
          const startYaw = yaw;
          await runLinearProfile({
            distance: angle,
            maxSpeed: FW.YAW_RATE_DEG_S,
            accel: FW.YAW_ACC_DEG_S2,
            signal: run.signal,
            onStep: (frac) => {
              updateSimData({
                gyroZ: startYaw + sign * angle * frac,
                simPitch: 0,
                simRoll: 0,
                simSpeed: 0,
              });
            },
          });
          yaw = (((startYaw + sign * angle) % 360) + 360) % 360;
          updateSimData({ gyroZ: yaw });
          break;
        }
        case 'stunt_circle':
        case 'stunt_figure_eight':
        case 'stunt_wave':
        case 'stunt_helix':
        case 'stunt_diamond':
        case 'stunt_spin_show': {
          const plan = planStuntTrajectory(blockId, params, alt * 100);
          if (!plan) break;
          activeCommand = isZh ? plan.summaryZh : plan.summaryEn;
          showStatus(
            isZh ? `[1:1模拟] 特技：${plan.summaryZh}` : `[1:1 Sim] Stunt: ${plan.summaryEn}`,
            'info',
          );
          if (plan.kind === 'spin') {
            const totalDeg = plan.turns * 360;
            const startYaw = yaw;
            let lastColorIdx = -1;
            await runLinearProfile({
              distance: totalDeg,
              maxSpeed: FW.YAW_RATE_DEG_S * 1.45,
              accel: FW.YAW_ACC_DEG_S2 * 1.4,
              signal: run.signal,
              onStep: (frac) => {
                const curDeg = totalDeg * frac;
                const colorIdx = Math.floor(curDeg / 90) % plan.colors.length;
                const patch = {
                  gyroZ: startYaw + curDeg,
                  simPitch: 0,
                  simRoll: 0,
                  simSpeed: 0,
                };
                if (colorIdx !== lastColorIdx) {
                  lastColorIdx = colorIdx;
                  const [r, g, b] = plan.colors[colorIdx];
                  patch.ledR = r;
                  patch.ledG = g;
                  patch.ledB = b;
                }
                updateSimData(patch);
              },
            });
            yaw = (((startYaw + totalDeg) % 360) + 360) % 360;
            updateSimData({ gyroZ: yaw });
            break;
          }

          const startX = x;
          const startY = y;
          const startAlt = alt;
          const startVolt = voltage;
          const rad = (yaw * Math.PI) / 180;
          const velXY = Math.min(FW.MAX_AUTO_VEL_XY_CM, flyspeedCm) / 100;
          const accXY = FW.MAX_AUTO_ACC_XY_CM / 100;

          await runLinearProfile({
            distance: plan.totalLengthM,
            maxSpeed: velXY,
            accel: accXY,
            signal: run.signal,
            onStep: (frac, v) => {
              const s = plan.sampleM(frac);
              const wx = startX + Math.sin(rad) * s.fwdM - Math.cos(rad) * s.leftM;
              const wy = startY + Math.cos(rad) * s.fwdM + Math.sin(rad) * s.leftM;
              const wz = Math.max(0.15, Math.min(FW.MAX_HEIGHT_M, startAlt + s.upM));
              const lean = Math.min(FW.MAX_LEAN_DEG, v * 5.2);
              updateSimData({
                opticalFlowX: wx,
                opticalFlowY: wy,
                laserHeight: wz,
                pressureAltitude: wz,
                simPitch: -s.tanFwd * lean,
                simRoll: -s.tanLeft * lean,
                simSpeed: v,
                voltage: Math.max(3.56, startVolt - Math.min(0.08, plan.totalLengthM * 0.002) * frac),
              });
            },
          });
          const endPt = plan.sampleM(1.0);
          x = startX + Math.sin(rad) * endPt.fwdM - Math.cos(rad) * endPt.leftM;
          y = startY + Math.cos(rad) * endPt.fwdM + Math.sin(rad) * endPt.leftM;
          alt = Math.max(0.15, Math.min(FW.MAX_HEIGHT_M, startAlt + endPt.upM));
          voltage = Math.max(3.56, startVolt - Math.min(0.08, plan.totalLengthM * 0.002));
          updateSimData({
            opticalFlowX: x,
            opticalFlowY: y,
            laserHeight: alt,
            pressureAltitude: alt,
            simPitch: 0,
            simRoll: 0,
            simSpeed: 0,
          });
          break;
        }
        case 'flip_drone': {
          const dir = String(params.DIRECTION || 'back');
          const dirLabelZh = { back: '后空翻', front: '前空翻', left: '左空翻', right: '右空翻' }[dir] || '后空翻';
          const dirLabelEn = { back: 'Backflip', front: 'Frontflip', left: 'Left Flip', right: 'Right Flip' }[dir] || 'Backflip';
          if (alt < 1.0) {
            showStatus(
              isZh
                ? `[1:1模拟] 提示：当前高度 ${(alt * 100).toFixed(0)}cm 偏低，真机建议在 ≥100cm 净空下执行${dirLabelZh}`
                : `[1:1 Sim] Note: altitude ${(alt * 100).toFixed(0)}cm is low; recommend >=100cm clearance for ${dirLabelEn}`,
              'warning',
            );
          } else {
            showStatus(
              isZh ? `[1:1模拟] 执行 ${dirLabelZh} (0x29)` : `[1:1 Sim] ${dirLabelEn} (0x29)`,
              'info',
            );
          }
          activeCommand = isZh ? `${dirLabelZh} (0x29)` : `${dirLabelEn} (0x29)`;
          const baseAlt = alt;
          const boostAlt = Math.min(FW.MAX_HEIGHT_M, baseAlt + 0.18);
          // 阶段 1：弹起拉高 0.15s
          await runLinearProfile({
            distance: Math.max(0.05, boostAlt - baseAlt),
            maxSpeed: 1.5,
            accel: 8.0,
            signal: run.signal,
            onStep: (frac, v) => {
              const curZ = baseAlt + (boostAlt - baseAlt) * frac;
              updateSimData({ laserHeight: curZ, pressureAltitude: curZ, simSpeed: v });
            },
          });
          // 阶段 2 & 3：360° 真 3D 翻滚 + 回平接住下坠
          // 3D 舞台坐标（_droneToWorld）：机头为 +Y、右翼为 +X；
          // +pitch 使机头(+Y)上仰 = 后空翻，-pitch 使机头下压 = 前空翻；
          // -roll 使左翼(-X)下压 = 左空翻，+roll 使右翼(+X)下压 = 右空翻。
          const isPitch = dir === 'back' || dir === 'front';
          const spinSign = (dir === 'front' || dir === 'left') ? -1 : 1;
          await runLinearProfile({
            distance: 360,
            maxSpeed: 820,
            accel: 3600,
            signal: run.signal,
            onStep: (frac) => {
              const deg = spinSign * 360 * frac;
              const curZ = Math.max(0.25, boostAlt - 0.18 * Math.sin(frac * Math.PI * 0.5));
              updateSimData({
                laserHeight: curZ,
                pressureAltitude: curZ,
                simPitch: isPitch ? deg : 0,
                simRoll: isPitch ? 0 : deg,
                simSpeed: 0.4,
              });
            },
          });
          alt = baseAlt;
          updateSimData({
            laserHeight: baseAlt,
            pressureAltitude: baseAlt,
            simPitch: 0,
            simRoll: 0,
            simSpeed: 0,
          });
          await sleepSimSeconds(0.25, run.signal);
          break;
        }
        case 'wait': {
          const sec = Math.max(0, Number(params.DURATION) || 0);
          const action = airborne ? (isZh ? '悬停' : 'Hover') : (isZh ? '等待' : 'Wait');
          activeCommand = `${action} ${sec}s`;
          showStatus(
            isZh ? `[1:1模拟] ${action} ${sec} 秒` : `[1:1 Sim] ${action} ${sec}s`,
            'info',
          );
          updateSimData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
          update();
          await sleepSimSeconds(sec, run.signal);
          break;
        }
        case 'set_flight_speed': {
          flyspeedCm = Math.max(
            5,
            Math.min(FW.MAX_AUTO_VEL_XY_CM, Number(params.SPEED) || FW.DEFAULT_SPEED_CM),
          );
          activeCommand = isZh ? `速度 ${flyspeedCm}cm/s` : `Speed ${flyspeedCm}cm/s`;
          showStatus(
            isZh
              ? `[1:1模拟] 飞控速度已设为 ${flyspeedCm} cm/s (${(flyspeedCm / 100).toFixed(2)} m/s)`
              : `[1:1 Sim] Flight speed set to ${flyspeedCm} cm/s`,
            'info',
          );
          update();
          await sleepSimSeconds(0.15, run.signal);
          break;
        }
        case 'set_aircraft_light_rgb': {
          const r = Math.max(0, Math.min(255, Number(params.R) || 0));
          const g = Math.max(0, Math.min(255, Number(params.G) || 0));
          const b = Math.max(0, Math.min(255, Number(params.B) || 0));
          updateSimData({ ledR: r, ledG: g, ledB: b });
          showStatus(
            isZh
              ? `[1:1模拟] 机载大灯切换为 RGB(${r}, ${g}, ${b})`
              : `[1:1 Sim] LED set to RGB(${r}, ${g}, ${b})`,
            'info',
          );
          await sleepSimSeconds(0.2, run.signal);
          break;
        }
        case 'fixed_point_current_tag_height':
        case 'fixed_point_current_position_height': {
          const targetCm = Math.max(0, Math.min(300, Number(params.HEIGHT) || 100));
          const targetM = targetCm / 100;
          const startAlt = alt;
          activeCommand = isZh ? `定高 ${targetCm.toFixed(0)}cm` : `Hold ${targetCm.toFixed(0)}cm`;
          showStatus(
            isZh ? `[1:1模拟] ${label} ${targetCm.toFixed(0)}cm` : `[1:1 Sim] ${label} ${targetCm.toFixed(0)}cm`,
            'info',
          );
          await runLinearProfile({
            distance: Math.abs(targetM - startAlt),
            maxSpeed: FW.TAKEOFF_VEL_CM / 100,
            accel: FW.MAX_AUTO_ACC_UP_CM / 100,
            signal: run.signal,
            onStep: (frac, v) => {
              const curAlt = startAlt + (targetM - startAlt) * frac;
              updateSimData({ laserHeight: curAlt, pressureAltitude: curAlt, simSpeed: v });
            },
          });
          alt = targetM;
          updateSimData({ laserHeight: alt, pressureAltitude: alt, simSpeed: 0 });
          break;
        }
        case 'take_photo_save_c_drive': {
          activeCommand = isZh ? 'OpenMV 拍照' : 'OpenMV Photo';
          showStatus(
            isZh
              ? '[1:1模拟] OpenMV 下视拍照（实机蓝牙连接后将回传 JPEG 并自动保存）'
              : '[1:1 Sim] OpenMV photo capture (connect real drone to receive JPEG)',
            'info',
          );
          update();
          await sleepSimSeconds(0.5, run.signal);
          break;
        }
        default: {
          activeCommand = label;
          showStatus(
            isZh ? `[1:1模拟] 执行 ${label}` : `[1:1 Sim] Execute ${label}`,
            'info',
          );
          update();
          await sleepSimSeconds(0.3, run.signal);
          break;
        }
      }
      checkActive();
      syncSimState();
    };

    const waitForKey = async (key) => {
      checkActive();
      const keyLabel = state.keyEvents?.formatKeyLabel?.(key) ?? String(key);
      const isZh = locale.value === 'zh-CN';
      activeCommand = isZh ? `等待按键 ${keyLabel}` : `Wait key ${keyLabel}`;
      showStatus(
        {
          zh: `[1:1模拟] 悬停等待按下「${keyLabel}」…`,
          en: `[1:1 Sim] Hovering, waiting for "${keyLabel}"…`,
        },
        'info',
      );
      update();
      await state.keyEvents.waitForKey(key, run.signal);
      checkActive();
    };

    const isKeyPressed = (key) => Boolean(state.keyEvents?.isKeyPressed?.(key));

    try {
      const asyncFunc = new Function(
        'executeCommand',
        'stepGate',
        'sensors',
        'checkLoop',
        'waitForKey',
        'isKeyPressed',
        `return (async () => { const __readVars = ${varReader}; ${code}\nawait stepGate(null, __readVars(), true); })();`,
      );
      const simulationSensors = Object.create(state.sensorData, {
        qrCodeId: { get: () => readSimVision(state.vision, state.sensorData).qrCodeId },
      });
      await asyncFunc(executeSimCommand, stepGate, simulationSensors, checkLoop, waitForKey, isKeyPressed);
      syncSimState();
      if (simulating && !run.signal.aborted && !isEventContinuation) {
        const distFromHome = Math.hypot(x, y);
        showStatus(
          {
            zh: `1:1 模拟试飞完成（最终坐标 ${x.toFixed(2)}m, ${y.toFixed(2)}m，距起飞点 ${distFromHome.toFixed(2)}m）`,
            en: `1:1 flight simulation completed (Home dist ${distFromHome.toFixed(2)}m)`,
          },
          'success',
        );
      }
    } catch (error) {
      syncSimState();
      if (!String(error?.message || '').includes('Simulation stopped') && !String(error?.message || '').includes('Execution was stopped')) {
        showStatus(
          { zh: `模拟执行出错: ${error.message}`, en: `Simulation error: ${error.message}` },
          'error',
        );
      }
    } finally {
      syncSimState();
      if (activeRun === run) {
        activeRun = null;
        simulating = false;
        if (state.isSimulating) state.isSimulating.value = false;
        paused = false;
        stepCredits = 0;
        flushPauseWaiters();
        activeCommand = '';
        updateSimData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
        workspace.highlightBlock(null);
        update();
        if (pendingSimQueue.length > 0 && !run.signal.aborted) {
          const nextQueued = pendingSimQueue.shift();
          if (nextQueued) {
            queueMicrotask(() => {
              void simulateProgram(nextQueued);
            });
          }
        }
      }
    }
  }

  const rcSimStep = ({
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
    if (simulating) return;
    if (!active) {
      if (!rcAnimTimer) {
        updateSimData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
      }
      return;
    }
    if (rcAnimTimer) return;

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

    // 地面直接推上升油门可自动离地起飞
    if (!simState.airborne) {
      if (uz > 0.1) {
        simState.airborne = true;
        if (simState.alt < 0.18) simState.alt = 0.18;
      } else {
        updateSimData({ simPitch: 0, simRoll: 0, simSpeed: 0 });
        return;
      }
    }

    const vxyM = Math.max(0.2, Math.min(1.2, (Number(maxXY) || 65) / 100));
    const vzM = Math.max(0.2, Math.min(0.8, (Number(maxZ) || 45) / 100));
    const vyawDeg = Math.max(20, Math.min(90, Number(maxYaw) || 50));

    const rad = (simState.yaw * Math.PI) / 180;
    const fwdStep = fx * vxyM * dt;
    const leftStep = ly * vxyM * dt;
    simState.x += Math.sin(rad) * fwdStep - Math.cos(rad) * leftStep;
    simState.y += Math.cos(rad) * fwdStep + Math.sin(rad) * leftStep;
    simState.alt = Math.max(0.18, Math.min(FW.MAX_HEIGHT_M - 0.1, simState.alt + uz * vzM * dt));
    // +yawPct = 逆时针(左转)，3D 舞台 gyroZ/viewYaw 顺时针为正
    simState.yaw = (((simState.yaw - yr * vyawDeg * dt) % 360) + 360) % 360;

    const speedMs = Math.hypot(fx * vxyM, ly * vxyM, uz * vzM);
    const leanMax = 15;
    updateSimData({
      opticalFlowX: simState.x,
      opticalFlowY: simState.y,
      laserHeight: simState.alt,
      pressureAltitude: simState.alt,
      gyroZ: simState.yaw,
      simPitch: -fx * leanMax,
      simRoll: -ly * leanMax,
      simSpeed: speedMs,
      voltage: Math.max(3.60, simState.voltage - speedMs * dt * 0.0008),
    });
  };

  const runRcSimAnim = (durationMs, onFrame, onDone) => {
    stopSimulation(true);
    stopRcSimAnim();
    const startAt = performance.now();
    const dur = Math.max(120, durationMs);
    rcAnimTimer = setInterval(() => {
      const frac = Math.min(1, (performance.now() - startAt) / dur);
      onFrame(frac);
      if (frac >= 1) {
        stopRcSimAnim();
        onDone?.();
      }
    }, 24);
  };

  const rcSimTakeoff = (heightCm = 90) => {
    const targetM = Math.max(0.2, Math.min(FW.MAX_HEIGHT_M, (Number(heightCm) || 90) / 100));
    const startAlt = simState.alt;
    simState.airborne = true;
    const durMs = Math.max(450, (Math.abs(targetM - startAlt) / 0.75) * 1000);
    showStatus({ zh: `🎮 [3D 仿真遥控] 起飞至 ${Math.round(targetM * 100)}cm`, en: `[3D RC Sim] Takeoff to ${Math.round(targetM * 100)}cm` }, 'info');
    runRcSimAnim(
      durMs,
      (frac) => {
        const ease = 0.5 - 0.5 * Math.cos(Math.PI * frac);
        simState.alt = startAlt + (targetM - startAlt) * ease;
        updateSimData({
          opticalFlowX: simState.x,
          opticalFlowY: simState.y,
          laserHeight: simState.alt,
          pressureAltitude: simState.alt,
          gyroZ: simState.yaw,
          simPitch: 0,
          simRoll: 0,
          simSpeed: frac < 1 ? 0.65 : 0,
        });
      },
      () => {
        simState.alt = targetM;
        updateSimData({ laserHeight: targetM, pressureAltitude: targetM, simSpeed: 0 });
      },
    );
  };

  const rcSimLand = () => {
    const startAlt = simState.alt;
    const durMs = Math.max(380, (startAlt / 0.55) * 1000);
    showStatus({ zh: '🛬 [3D 仿真遥控] 降落中…', en: '[3D RC Sim] Landing…' }, 'info');
    runRcSimAnim(
      durMs,
      (frac) => {
        const ease = 0.5 - 0.5 * Math.cos(Math.PI * frac);
        simState.alt = Math.max(0, startAlt * (1 - ease));
        updateSimData({
          laserHeight: simState.alt,
          pressureAltitude: simState.alt,
          simPitch: 0,
          simRoll: 0,
          simSpeed: frac < 1 ? 0.45 : 0,
        });
      },
      () => {
        simState.alt = 0;
        simState.airborne = false;
        updateSimData({ laserHeight: 0, pressureAltitude: 0, simPitch: 0, simRoll: 0, simSpeed: 0 });
        showStatus({ zh: '✅ [3D 仿真遥控] 已平稳落地', en: '[3D RC Sim] Landed' }, 'success');
      },
    );
  };

  const rcSimFlip = (dir = 'back') => {
    if (!simState.airborne || simState.alt < 0.2) {
      showStatus({ zh: '⚠️ 请先按空格键起飞后再执行空翻', en: 'Take off first before flipping' }, 'warning');
      return;
    }
    const labels = { back: '后空翻', front: '前空翻', left: '左空翻', right: '右空翻' };
    showStatus({ zh: `🤸 [3D 仿真遥控] ${labels[dir] || '后空翻'}！`, en: `[3D RC Sim] ${dir} flip!` }, 'info');
    const baseAlt = simState.alt;
    const isPitch = dir === 'back' || dir === 'front';
    const spinSign = (dir === 'front' || dir === 'left') ? -1 : 1;
    runRcSimAnim(
      760,
      (frac) => {
        const arc = Math.sin(frac * Math.PI);
        const curAlt = Math.max(0.25, Math.min(FW.MAX_HEIGHT_M, baseAlt + 0.16 * arc));
        const deg = spinSign * 360 * frac;
        simState.alt = curAlt;
        updateSimData({
          laserHeight: curAlt,
          pressureAltitude: curAlt,
          simPitch: isPitch ? deg : 0,
          simRoll: isPitch ? 0 : deg,
          simSpeed: 1.2,
        });
      },
      () => {
        simState.alt = baseAlt;
        updateSimData({ laserHeight: baseAlt, pressureAltitude: baseAlt, simPitch: 0, simRoll: 0, simSpeed: 0 });
      },
    );
  };

  return {
    isSimulating,
    isPaused,
    getActiveCommand,
    getTimeScale,
    setTimeScale,
    simulateProgram,
    stopSimulation,
    pauseSimulation,
    resumeSimulation,
    stepSimulation,
    resetSimulator,
    rcSimStep,
    rcSimTakeoff,
    rcSimLand,
    rcSimFlip,
    stopRcSimAnim,
  };
}
