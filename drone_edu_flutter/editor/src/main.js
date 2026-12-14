import { createBlockly } from './Blockly.js';
import { createExecution } from './Execution.js';
import { createBluetooth } from './bluetooth.js';
import { createSimulator } from './simulator.js';
import { createProjectStore } from './projects.js';
import { download as browserDownload, pickFile as browserPickFile } from './download.js';
import { locale, t } from './locale.js';
import { lineLabDefaults, maxVisionDemoTagId, readSimVision, validLineLab, visionDemoTagId } from './vision.js';
import {
  feedKeyToActiveKeyPicker,
  isCustomDialogOpen,
  isKeyPickerOpen,
} from './dialogs.js';
import {
  formatKeyDisplayLabel,
  normalizeKeyValue,
  resolveKeyboardEventKey,
} from './keys.js';

const editorAsset = document.currentScript.src;

function mount(container, onEvent, platform = {}) {
  let active = true;
  let virtualRcActive = false;
  let pendingUpdate = false;
  let pendingTelemetry = false;
  const readings = () => state.isSimulating.value
    ? { ...state.sensorData, ...readSimVision(state.vision, state.sensorData) }
    : state.sensorData;
  const emit = (event, data) => {
    if (active) onEvent(JSON.stringify({ event, ...data }));
  };
  const emitTelemetry = () => {
    if (!active || pendingTelemetry) return;
    pendingTelemetry = true;
    queueMicrotask(() => {
      pendingTelemetry = false;
      if (!active) return;
      emit('telemetry', {
        readings: readings(),
        simCommand: simulator.isSimulating()
          ? simulator.getActiveCommand()
          : state.executionStatus.currentCommand,
        waitingKey: keyEvents.getWaitingKey(),
        variables: state.variables,
      });
    });
  };
  const update = () => {
    if (!active || pendingUpdate) return;
    pendingUpdate = true;
    queueMicrotask(() => {
      pendingUpdate = false;
      if (!active) return;
      const ws = editor.blocklyWorkspace.value;
      const blocks = ws?.getAllBlocks(false) ?? [];
      const visibleBlocks = blocks.filter(b => !b.isShadow?.());
      const sensorReadings = readings();
      const sensors = [...new Set(blocks.map(block => block.type))].flatMap(type => {
        const definition = editor.sensorBlockDefinitions.find(item => `drone_${item.id}` === type);
        if (!definition) return [];
        const key = definition.id.slice('sensor_'.length).replace(/_([a-z])/g, (part, letter) => letter.toUpperCase());
        return [{ key, name: t(definition.nameKey), value: sensorReadings[key] ?? 0 }];
      });
      const activeKeys = [
        ...new Set(
          blocks
            .filter(
              b =>
                b.type === 'drone_when_key_pressed' ||
                b.type === 'drone_wait_until_key' ||
                b.type === 'drone_is_key_pressed',
            )
            .map(b => b.getFieldValue('KEY'))
            .filter(Boolean),
        ),
      ];
      emit('state', {
        connected: state.connectedDevice.value?.name ?? null,
        armed: Boolean(state.flightStatus.isArmed),
        flightRunLocked: Boolean(state.flightRunLocked.value),
        executing: state.isExecuting.value,
        simulating: simulator.isSimulating(),
        paused: simulator.isPaused() || execution.isPaused(),
        simCommand: simulator.isSimulating()
          ? simulator.getActiveCommand()
          : state.executionStatus.currentCommand,
        simTimeScale: simulator.getTimeScale(),
        blockCount: visibleBlocks.length,
        canUndo: editor.canUndo(),
        canRedo: editor.canRedo(),
        activeKeys,
        waitingKey: keyEvents.getWaitingKey(),
        variables: state.variables,
        readings: sensorReadings,
        sensors,
        vision: state.vision,
        ...projects.snapshot(),
        ...bluetooth.snapshot(),
      });
    });
  };
  const showStatus = (message, type = 'info') => {
    if (typeof message !== 'string') message = locale.value === 'zh-CN' ? message.zh : message.en;
    emit('status', { message, type });
  };
  const pressedKeys = new Set();
  const virtualKeyTimers = new Map();
  let keyWaiters = [];

  const normalizeKey = normalizeKeyValue;
  const resolveEventKey = resolveKeyboardEventKey;
  const formatKeyLabel = formatKeyDisplayLabel;

  const keyEvents = {
    formatKeyLabel,
    getWaitingKey() {
      return keyWaiters.length > 0 ? keyWaiters[0].key : null;
    },
    isKeyPressed(rawKey) {
      return pressedKeys.has(normalizeKey(rawKey));
    },
    notifyKeyDown(rawKey, isVirtual = false) {
      const key = normalizeKey(rawKey);
      if (!key) return false;
      pressedKeys.add(key);
      if (isVirtual) {
        clearTimeout(virtualKeyTimers.get(key));
        virtualKeyTimers.set(
          key,
          setTimeout(() => {
            pressedKeys.delete(key);
            virtualKeyTimers.delete(key);
          }, 450),
        );
      }
      const idx = keyWaiters.findIndex(w => w.key === key);
      if (idx !== -1) {
        const [waiter] = keyWaiters.splice(idx, 1);
        update();
        waiter.resolve(key);
        return true;
      }
      return false;
    },
    notifyKeyUp(rawKey) {
      const key = normalizeKey(rawKey);
      if (!key) return;
      pressedKeys.delete(key);
    },
    waitForKey(rawKey, signal) {
      const key = normalizeKey(rawKey);
      return new Promise((resolve, reject) => {
        if (signal?.aborted) return reject(new Error('Execution was stopped'));
        const entry = {
          key,
          resolve: (k) => {
            signal?.removeEventListener('abort', onAbort);
            resolve(k);
          },
        };
        const onAbort = () => {
          keyWaiters = keyWaiters.filter(w => w !== entry);
          update();
          reject(new Error('Execution was stopped'));
        };
        keyWaiters.push(entry);
        update();
        signal?.addEventListener('abort', onAbort, { once: true });
      });
    },
  };

  const state = {
    connectedDevice: { value: null },
    flightRunLocked: { value: true },
    isExecuting: { value: false },
    isSimulating: { value: false },
    keyEvents,
    sensorData: {
      voltage: 0, pressureAltitude: 0, opticalFlowX: 0, opticalFlowY: 0, laserHeight: 0,
      obstacleLaser: 0, accelX: 0, accelY: 0, accelZ: 0, gyroX: 0, gyroY: 0, gyroZ: 0,
      qrCodeId: -1, offsetX: 0, offsetY: 0,
      viewX: 0, viewY: 0, viewAlt: 0, viewYaw: 0,
      simPitch: 0, simRoll: 0, simSpeed: 0, ledR: 14, ledG: 165, ledB: 233,
    },
    executionStatus: { currentCommand: '', progress: 0, isWaiting: false },
    flightStatus: { isArmed: false, isFlying: false, isLanding: false, lastVoltageCheck: 0, lowVoltageWarned: false },
    sensorPromiseResolver: { value: null },
    variables: [],
    vision: {
      telemetry: 'waiting', tagId: null, frontValue: null, groundReported: false, demoTagId: -1,
      downMode: null, frontMode: null, modeSwitching: false, modeError: null,
      lineLab: null, simLineLab: lineLabDefaults, simCameraMode: 'tag',
      photoStatus: 'idle', photoStage: 'idle', photoFragments: 0, photoBytes: 0,
      photoRetries: 0, photoDurationMs: null, photoError: null,
    },
    updateVision(values) {
      if (!Object.entries(values).some(([key, value]) => state.vision[key] !== value)) return;
      Object.assign(state.vision, values);
      update();
    },
    setIsExecuting(value) {
      state.isExecuting.value = value;
      update();
    },
    updateVariables(list) {
      state.variables = Array.isArray(list) ? list : [];
      emitTelemetry();
    },
    updateSensorData(values) {
      Object.assign(state.sensorData, values);
      emitTelemetry();
    },
    updateExecutionStatus(values) {
      Object.assign(state.executionStatus, values);
      emitTelemetry();
    },
    updateFlightStatus(values) {
      Object.assign(state.flightStatus, values);
    },
  };
  const download = platform.download ?? browserDownload;
  const pickFile = platform.pickFile ?? browserPickFile;
  const editor = createBlockly(
    error => showStatus(`${t('blockly.parseFileFailed')}: ${error.message}`, 'error'),
    download,
    pickFile,
    showStatus,
  );
  const bluetooth = createBluetooth(
    state,
    update,
    showStatus,
    () => {
      state.flightRunLocked.value = true;
      execution.dispose();
    },
    platform.bluetooth,
    {
      onAuthRequired: (info) => emit('authRequired', info),
      onSecurityResult: (info) => emit('securityResult', info),
    },
  );
  const execution = createExecution(
    state,
    editor,
    bluetooth,
    showStatus,
    download,
    photo => emit('photo', photo),
    () => update(),
  );
  const simulator = createSimulator(state, editor, showStatus, update);
  const projects = createProjectStore(editor, showStatus, update);

  let projectSyncTimer = null;
  const scheduleProjectSync = () => {
    clearTimeout(projectSyncTimer);
    projectSyncTimer = setTimeout(() => {
      projects.syncActiveWorkspace();
      update();
    }, 750);
  };

  function readNumericInput(block, inputName) {
    const target = block?.getInputTargetBlock?.(inputName);
    if (!target) return null;
    if (target.type === 'math_number') {
      const val = Number(target.getFieldValue('NUM'));
      return Number.isFinite(val) ? val : null;
    }
    return null;
  }

  function runPreflightCheck() {
    const ws = editor.blocklyWorkspace.value;
    const isZh = locale.value === 'zh-CN';
    const issues = [];
    const voltage = Number(state.sensorData.voltage || 0);
    if (voltage > 0 && voltage < 3.60) {
      issues.push({
        severity: 'error',
        message: isZh
          ? `当前电池电压偏低（${voltage.toFixed(2)}V < 3.60V），飞控将拒绝解锁，请先充电`
          : `Battery voltage is low (${voltage.toFixed(2)}V < 3.60V). Firmware will refuse to arm.`,
      });
    }
    const runStack = ws?.getTopBlocks?.(true)?.find(b => b.type === 'drone_when_run_clicked');
    if (!runStack || !runStack.getNextBlock?.()) {
      issues.push({
        severity: 'error',
        message: isZh
          ? '未找到「当▶️被点击时」积木或下方未连接执行积木'
          : 'No runnable blocks attached under "When clicked".',
      });
      emit('preflightResult', { issues, voltage });
      return;
    }

    let seenUnlock = Boolean(state.flightStatus.isArmed);
    let seenTakeoff = false;
    let seenLand = false;
    let warnedTakeoffBeforeUnlock = false;
    let warnedMoveBeforeTakeoff = false;
    let warnedCeiling = false;
    let warnedUint16 = false;
    let warnedServo = false;

    const visit = (blk) => {
      let cur = blk;
      while (cur) {
        if (cur.type === 'drone_unlock_drone') {
          seenUnlock = true;
        } else if (cur.type === 'drone_take_off') {
          if (!seenUnlock && !warnedTakeoffBeforeUnlock) {
            warnedTakeoffBeforeUnlock = true;
            issues.push({
              severity: 'warning',
              message: isZh
                ? '「起飞」之前未检测到「无人机解锁怠速」，真机需先解锁进入飞行模式才能起飞'
                : '"Take Off" appears before "Unlock Drone". Real drone must arm first.',
            });
          }
          seenTakeoff = true;
          const h = readNumericInput(cur, 'HEIGHT');
          if (h !== null && h > 300 && !warnedCeiling) {
            warnedCeiling = true;
            issues.push({
              severity: 'warning',
              message: isZh
                ? `起飞高度设为 ${h} cm，超过飞控室内限高 300 cm`
                : `Takeoff height (${h} cm) exceeds firmware 300 cm ceiling.`,
            });
          }
        } else if (cur.type === 'drone_land_drone' || cur.type === 'drone_emergency_stop') {
          seenLand = true;
        } else if (
          cur.type === 'drone_fly_direction' ||
          cur.type === 'drone_rotate_drone' ||
          cur.type === 'drone_flip_drone' ||
          cur.type.startsWith('drone_stunt_')
        ) {
          if (!seenTakeoff && !warnedMoveBeforeTakeoff) {
            warnedMoveBeforeTakeoff = true;
            issues.push({
              severity: 'warning',
              message: isZh
                ? '移动/旋转/特技积木之前未检测到「起飞」积木，真机需先起飞'
                : 'Move/Rotate/Stunt appears before any "Take Off" block.',
            });
          }
          if (cur.type === 'drone_fly_direction') {
            const d = readNumericInput(cur, 'DISTANCE');
            if (d !== null && d > 65535 && !warnedUint16) {
              warnedUint16 = true;
              issues.push({
                severity: 'warning',
                message: isZh
                  ? `移动距离 ${d} cm 超过单次协议上限 65535 cm，请分段飞行`
                  : `Move distance (${d} cm) exceeds single-command 65535 cm limit.`,
              });
            }
          }
        } else if (cur.type === 'drone_control_drone_servo') {
          const ang = readNumericInput(cur, 'ANGLE');
          if (ang !== null && (ang < 0 || ang > 180) && !warnedServo) {
            warnedServo = true;
            issues.push({
              severity: 'warning',
              message: isZh
                ? `舵机角度 ${ang}° 超出有效范围 0–180°`
                : `Servo angle (${ang}°) is outside 0–180°.`,
            });
          }
        }
        // Traverse nested statement inputs (loops / conditionals)
        for (const input of cur.inputList || []) {
          const child = input?.connection?.targetBlock?.();
          if (child && input.type === 3) visit(child);
        }
        cur = cur.getNextBlock?.();
      }
    };
    visit(runStack.getNextBlock());

    if (seenTakeoff && !seenLand) {
      issues.push({
        severity: 'warning',
        message: isZh
          ? '程序包含「起飞」但末尾缺少「降落」积木，任务结束后飞机将保持悬停'
          : 'Program takes off without a "Land" block at the end.',
      });
    }
    emit('preflightResult', { issues, voltage });
  }

  editor.initBlockly(container, new URL('media/', editorAsset).href);
  const restored = projects.restoreActiveProject();
  if (!restored && (editor.blocklyWorkspace.value?.getAllBlocks(false)?.length ?? 0) === 0) {
    // 首次进入自动放置一份可直接点「模拟试飞」的入门示例（起飞 → 悬停 → 降落）
    editor.loadTemplate('basic');
    editor.blocklyWorkspace.value?.clearUndo?.();
    projects.syncActiveWorkspace();
  }
  let dirtyWhileDragging = false;
  editor.blocklyWorkspace.value.addChangeListener(event => {
    const ws = editor.blocklyWorkspace.value;
    if (event.type === 'drag') {
      if (event.isStart) {
        document.body?.classList?.add('edu-blockly-dragging');
      } else {
        document.body?.classList?.remove('edu-blockly-dragging');
        if (dirtyWhileDragging) {
          dirtyWhileDragging = false;
          editor.scheduleAutoSave();
          scheduleProjectSync();
          update();
        }
      }
      return;
    }
    if (!event.isUiEvent) {
      // 拖动积木过程中暂缓全画布序列化与跨桥通知，避免拆块瞬间掉帧卡顿
      if (ws?.isDragging?.()) {
        dirtyWhileDragging = true;
      } else {
        editor.scheduleAutoSave();
        scheduleProjectSync();
        update();
      }
    }
    if (state.connectedDevice.value && !state.flightRunLocked.value) {
      execution.handleBlockClick(event);
    } else if (event.type === 'click' && event.blockId) {
      const clicked = ws?.getBlockById?.(event.blockId);
      const top = clicked?.getRootBlock?.();
      if (top?.type === 'drone_when_clicked') {
        const next = top.getNextBlock?.();
        if (next) void simulator.simulateProgram(next);
      }
    }
  });

  const recentKeys = new Map();
  const triggerKey = (rawKey, { allowSpaceFallbackSim = false, isVirtual = false } = {}) => {
    if (virtualRcActive) return false;
    const key = normalizeKey(rawKey);
    if (!key) return false;
    const now = Date.now();
    if (now - (recentKeys.get(key) || 0) < 120) return false;
    recentKeys.set(key, now);

    // 1. 若当前有运行中的程序（真机或模拟）正在「等待按下 [按键]」，优先唤醒该过程事件
    if (keyEvents.notifyKeyDown(key, isVirtual)) {
      return true;
    }

    const ws = editor.blocklyWorkspace.value;
    const keyStack = ws?.getTopBlocks?.(true)?.find(
      b => b.type === 'drone_when_key_pressed' && normalizeKey(b.getFieldValue('KEY')) === key,
    );

    // 2. 已连接真机、实机运行已解锁且未处于模拟模式 -> 真机执行按键事件
    if (state.connectedDevice.value && !state.flightRunLocked.value && !state.isSimulating.value) {
      if (keyStack) {
        execution.syncRealPoseToView?.();
        void execution.handleKeyPress({ key, repeat: false, target: null });
        return true;
      }
      return false;
    }

    // 3. 离线或模拟模式 -> 3D 连续模拟执行按键事件（保持当前悬停高度与坐标，不坠机）
    if (keyStack) {
      const next = keyStack.getNextBlock?.();
      if (next) {
        void simulator.simulateProgram(next);
        return true;
      }
      return false;
    }
    if (allowSpaceFallbackSim && key === ' ') {
      void simulator.simulateProgram();
      return true;
    }
    return false;
  };

  const isEditableTarget = (el) =>
    Boolean(el?.closest?.('input, textarea, select, [contenteditable="true"]'));

  const handleGlobalKeyUp = event => {
    keyEvents.notifyKeyUp(resolveEventKey(event));
  };

  const handleGlobalKeyDown = event => {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 's') {
      event.preventDefault();
      Promise.resolve(editor.saveWorkspaceToFile()).catch(error => showStatus(error.message, 'error'));
      return;
    }
    // 自定义按键弹窗 / 数字键盘 / 文本弹窗打开时，把所有按键让给弹窗自身处理，避免触发飞机或吞掉方向键
    if (isCustomDialogOpen()) return;
    // 虚拟遥控器模式开启时，由 Flutter 遥控 HUD 独占键盘输入（WASD + 方向键 + 空格/L/F/Esc）
    if (virtualRcActive) return;
    // When a Flutter modal overlay (e.g. Fullscreen 3D Arena) is open on Web,
    // Flutter's HardwareKeyboard handler forwards keys via actions.keyPress to avoid double triggers.
    if (document.body?.classList?.contains('edu-modal-open')) return;
    if (isEditableTarget(event.target) || isEditableTarget(document.activeElement)) return;
    const resolved = resolveEventKey(event);
    if (!resolved) return;
    if (event.repeat) {
      // 长按等待中或运行中的按键时阻止事件冒泡，避免误触有焦点的 Flutter 按钮（如空格误点“停止模拟”）
      if (keyEvents.getWaitingKey() === resolved || ((state.isSimulating.value || state.isExecuting.value) && resolved === ' ')) {
        event.preventDefault();
        event.stopImmediatePropagation();
      }
      return;
    }
    const handled = triggerKey(resolved);
    if (handled || ((state.isSimulating.value || state.isExecuting.value) && resolved === ' ')) {
      event.preventDefault();
      event.stopImmediatePropagation();
    }
  };
  // 使用捕获阶段优先于 Flutter Web <flt-glass-pane> 与 Blockly 内部导航接收按键
  window.addEventListener('keydown', handleGlobalKeyDown, true);
  window.addEventListener('keyup', handleGlobalKeyUp, true);
  update();

  const actions = {
    open: editor.loadWorkspaceFromFile,
    save: editor.saveWorkspaceToFile,
    clear() {
      if (!state.isExecuting.value) {
        simulator.resetSimulator(true);
      } else {
        simulator.stopSimulation(true);
      }
      editor.clearProgram();
      state.updateVision({ simCameraMode: 'tag' });
      editor.scheduleAutoSave();
      projects.syncActiveWorkspace();
      update();
    },
    undo() {
      editor.undo();
      update();
    },
    redo() {
      editor.redo();
      update();
    },
    cleanup() {
      editor.cleanUpWorkspace();
    },
    template(id) {
      simulator.stopSimulation(true);
      editor.loadTemplate(id);
      if (id === 'vision_tag') {
        state.updateVision({ demoTagId: visionDemoTagId, simCameraMode: 'tag' });
      } else if (id === 'vision_line_lab') {
        state.updateVision({ simCameraMode: 'line', simLineLab: lineLabDefaults });
      } else {
        state.updateVision({ simCameraMode: 'tag' });
      }
      editor.scheduleAutoSave();
      projects.syncActiveWorkspace();
      update();
    },
    previewCode() {
      const code = editor.generatePreviewCode();
      emit('codePreview', { code });
    },
    preflightCheck() {
      if (state.vision.photoStatus === 'receiving') return showStatus(t('vision.photoBusy'), 'warning');
      if (state.vision.modeSwitching) return showStatus(t('vision.modeBusy'), 'warning');
      runPreflightCheck();
    },
    setGroundCameraMode: execution.setGroundCameraMode,
    setGroundLineLab: value => execution.setGroundLineLab(JSON.parse(value)),
    setSimLineLab(value) {
      const simLineLab = JSON.parse(value);
      if (!validLineLab(simLineLab)) throw new Error(t('vision.invalidLineLab'));
      state.updateVision({ simLineLab });
      emitTelemetry();
    },
    setSimCameraMode(simCameraMode) {
      if (simulator.isSimulating()) return;
      if (simCameraMode !== 'line' && simCameraMode !== 'tag') return;
      state.updateVision({ simCameraMode });
      emitTelemetry();
    },
    capturePhoto: () => execution.capturePhoto(),
    cancelPhoto: () => execution.cancelPhoto(),
    savePhoto: execution.saveLastPhoto,
    setVisionDemoTag(value) {
      if (!/^(?:-1|\d{1,3})$/.test(value)) return;
      const demoTagId = Number(value);
      if (demoTagId > maxVisionDemoTagId) return;
      state.updateVision({ demoTagId });
      emitTelemetry();
    },
    simulate: simulator.simulateProgram,
    pause() {
      if (simulator.isSimulating()) simulator.pauseSimulation();
      else if (state.isExecuting.value) execution.pauseExecution();
    },
    resume() {
      if (simulator.isSimulating()) simulator.resumeSimulation();
      else if (state.isExecuting.value) execution.resumeExecution();
    },
    step() {
      if (simulator.isSimulating()) simulator.stepSimulation();
      else if (state.isExecuting.value) execution.stepExecution();
    },
    resetSim() {
      if (!state.isExecuting.value) {
        execution.resetRealPose?.();
        simulator.resetSimulator(false);
      }
    },
    simTimeScale(value) {
      simulator.setTimeScale(value);
    },
    scan: bluetooth.scan,
    connect(deviceId) {
      simulator.stopSimulation(true);
      state.flightRunLocked.value = true;
      update();
      return execution.connectDevice(deviceId);
    },
    reconnectLast() {
      simulator.stopSimulation(true);
      state.flightRunLocked.value = true;
      update();
      return execution.reconnectLast();
    },
    setFlightRunLocked(value) {
      const nextLocked = value === true || value === 'true' || value === '1';
      state.flightRunLocked.value = nextLocked;
      showStatus(
        nextLocked
          ? { zh: '🔒 实机运行已锁定（当前仅允许 3D 仿真，防止误触）', en: 'Real-flight locked (simulation only)' }
          : { zh: '🔓 实机运行已解锁（可以向真机发送飞行指令）', en: 'Real-flight unlocked' },
        nextLocked ? 'info' : 'warning',
      );
      update();
    },
    forgetLastDevice() {
      bluetooth.forgetLastDevice();
    },
    disconnect: bluetooth.disconnectDevice,
    deviceUnlock(pin) {
      return bluetooth.unlockDevice(pin);
    },
    deviceSetPin(pin) {
      return bluetooth.setDevicePassword(pin);
    },
    deviceRename(payload) {
      try {
        const parsed = typeof payload === 'string' ? JSON.parse(payload) : payload;
        return bluetooth.renameDevice(parsed);
      } catch (err) {
        showStatus(err.message || '改名参数无效', 'error');
      }
    },
    deviceAuthPrompt() {
      bluetooth.requestAuthPrompt();
    },
    run() {
      simulator.stopSimulation(true);
      execution.syncRealPoseToView?.();
      return execution.executeProgram();
    },
    emergencyStop() {
      if (state.flightRunLocked.value && !state.isExecuting.value && !state.flightStatus.isArmed) {
        showStatus({ zh: '🔒 实机已锁定（仅仿真），请先解锁实机', en: 'Real-flight locked (simulation only)' }, 'warning');
        return;
      }
      simulator.stopSimulation(true);
      return execution.stopMotors();
    },
    language(code) {
      locale.value = code;
      editor.updateToolbox();
      update();
    },
    dismissPopups() {
      editor.dismissPopups();
    },
    keyPress(key) {
      triggerKey(key, { allowSpaceFallbackSim: true, isVirtual: true });
    },
    keyDown(key) {
      if (isKeyPickerOpen()) {
        feedKeyToActiveKeyPicker(key);
        return;
      }
      if (isCustomDialogOpen()) return;
      triggerKey(key, { allowSpaceFallbackSim: false, isVirtual: false });
    },
    keyUp(key) {
      keyEvents.notifyKeyUp(key);
    },
    setVirtualRcMode(value) {
      const next = value === true || value === 'true' || value === '1';
      virtualRcActive = next;
      if (!next) {
        simulator.stopRcSimAnim?.();
        void execution.sendRcStick?.({ active: false });
        simulator.rcSimStep?.({ active: false });
      }
      update();
    },
    rcStick(payload) {
      let parsed = payload;
      if (typeof payload === 'string') {
        try {
          parsed = JSON.parse(payload);
        } catch {
          return;
        }
      }
      if (!parsed || typeof parsed !== 'object') return;
      const useReal =
        Boolean(state.connectedDevice.value) &&
        !state.flightRunLocked.value &&
        !bluetooth.snapshot().deviceSecurity.locked;
      if (useReal) {
        return execution.sendRcStick?.(parsed);
      }
      simulator.rcSimStep?.(parsed);
    },
    rcAction(actionName) {
      const act = String(actionName || '');
      const useReal =
        Boolean(state.connectedDevice.value) &&
        !state.flightRunLocked.value &&
        !bluetooth.snapshot().deviceSecurity.locked;
      if (act === 'stop') {
        simulator.stopRcSimAnim?.();
        simulator.stopSimulation(true);
        if (useReal || state.flightStatus.isArmed || state.isExecuting.value) {
          return execution.stopMotors();
        }
        simulator.rcSimLand?.();
        return;
      }
      if (act === 'takeoff') {
        return useReal ? execution.rcTakeoff(90) : simulator.rcSimTakeoff(90);
      }
      if (act === 'land') {
        return useReal ? execution.rcLand(30) : simulator.rcSimLand();
      }
      if (act.startsWith('flip_')) {
        const dir = act.slice(5) || 'back';
        return useReal ? execution.rcFlip(dir) : simulator.rcSimFlip(dir);
      }
    },
    projectCreate(name) {
      simulator.stopSimulation(true);
      projects.createProject(name, false);
    },
    projectSaveAs(name) {
      projects.createProject(name, true);
    },
    projectOpen(id) {
      simulator.stopSimulation(true);
      projects.openProject(id);
    },
    projectRename(payload) {
      try {
        const parsed = typeof payload === 'string' ? JSON.parse(payload) : payload;
        projects.renameProject(parsed.id, parsed.name);
      } catch {}
    },
    projectDuplicate(id) {
      projects.duplicateProject(id);
    },
    projectDelete(id) {
      simulator.stopSimulation(true);
      projects.deleteProject(id);
    },
  };

  return {
    invoke(action, value) {
      try {
        Promise.resolve(actions[action](value)).catch(error => showStatus(error.message, 'error'));
      } catch (error) {
        showStatus(error.message, 'error');
      }
    },
    dispose() {
      active = false;
      virtualRcActive = false;
      clearTimeout(projectSyncTimer);
      simulator.stopRcSimAnim?.();
      simulator.stopSimulation(true);
      window.removeEventListener('keydown', handleGlobalKeyDown, true);
      window.removeEventListener('keyup', handleGlobalKeyUp, true);
      for (const timer of virtualKeyTimers.values()) clearTimeout(timer);
      virtualKeyTimers.clear();
      pressedKeys.clear();
      const device = state.connectedDevice.value;
      if (device) void bluetooth.disconnectDevice(device.id);
      execution.dispose();
      editor.disposeBlockly();
    },
  };
}

window.droneEduEditor = { mount };
