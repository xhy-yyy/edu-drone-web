import {
  bleAuthLogout,
  bleAuthQuery,
  bleAuthResetPin,
  bleAuthSetPin,
  bleAuthUnlock,
  bleRenameDevice,
  setProtocolWriteCharacteristic,
} from './drone-api.js';

const serviceId = '0000fff0-0000-1000-8000-00805f9b34fb';
const characteristicId = '0000ff01-0000-1000-8000-00805f9b34fb';
const LAST_BLE_KEY = 'edu_drone_last_ble_v1';
const DEVICE_PREFS_KEY = 'edu_drone_device_prefs_v1';

function readLastDeviceName() {
  try {
    if (typeof localStorage === 'undefined') return null;
    const raw = localStorage.getItem(LAST_BLE_KEY);
    return raw && raw.startsWith('PZ-') ? raw : null;
  } catch {
    return null;
  }
}

function writeLastDeviceName(name) {
  try {
    if (typeof localStorage === 'undefined') return;
    if (name) {
      localStorage.setItem(LAST_BLE_KEY, name);
    } else {
      localStorage.removeItem(LAST_BLE_KEY);
    }
  } catch {}
}

function readDevicePrefs() {
  try {
    if (typeof localStorage === 'undefined') return { aliases: {}, pins: {} };
    const raw = localStorage.getItem(DEVICE_PREFS_KEY);
    if (!raw) return { aliases: {}, pins: {} };
    const parsed = JSON.parse(raw);
    return {
      aliases: parsed && typeof parsed.aliases === 'object' && parsed.aliases ? parsed.aliases : {},
      pins: parsed && typeof parsed.pins === 'object' && parsed.pins ? parsed.pins : {},
    };
  } catch {
    return { aliases: {}, pins: {} };
  }
}

function writeDevicePrefs(prefs) {
  try {
    if (typeof localStorage === 'undefined') return;
    localStorage.setItem(DEVICE_PREFS_KEY, JSON.stringify(prefs));
  } catch {}
}

function verifyFrameChecksum(packet) {
  if (!packet || packet.length !== 16) return false;
  if (packet[0] !== 0xAA || packet[1] !== 0xFA) return false;
  let sum = 0;
  for (let i = 2; i <= 14; i++) sum = (sum + packet[i]) & 0xFF;
  return sum === packet[15];
}

export function createBluetooth(
  state,
  update,
  showStatus,
  onDisconnected = () => {},
  platform,
  securityCallbacks = {},
) {
  const devices = new Map();
  const prefs = readDevicePrefs();
  let connection;
  let busy = false;
  let lastDeviceName = readLastDeviceName();
  let pendingSecurityWaiters = [];

  const security = {
    supported: false,
    checking: false,
    pinSet: false,
    authed: true,
    customNameSet: false,
  };

  const resetSecurity = () => {
    security.supported = false;
    security.checking = false;
    security.pinSet = false;
    security.authed = true;
    security.customNameSet = false;
    for (const w of pendingSecurityWaiters) {
      clearTimeout(w.timer);
      w.resolve(null);
    }
    pendingSecurityWaiters = [];
  };

  const getAliasFor = (device) => {
    if (!device) return null;
    const byId = device.id ? prefs.aliases[`id:${device.id}`] : null;
    if (byId) return byId;
    const byName = device.name ? prefs.aliases[`name:${device.name}`] : null;
    return byName || null;
  };

  const setAliasFor = (device, alias) => {
    if (!device) return;
    const clean = String(alias ?? '').trim().slice(0, 24);
    if (clean) {
      if (device.id) prefs.aliases[`id:${device.id}`] = clean;
      if (device.name) prefs.aliases[`name:${device.name}`] = clean;
    } else {
      if (device.id) delete prefs.aliases[`id:${device.id}`];
      if (device.name) delete prefs.aliases[`name:${device.name}`];
    }
    writeDevicePrefs(prefs);
  };

  const getSavedPinFor = (device) => {
    if (!device) return null;
    const byId = device.id ? prefs.pins[`id:${device.id}`] : null;
    if (byId) return byId;
    const byName = device.name ? prefs.pins[`name:${device.name}`] : null;
    return byName || null;
  };

  const setSavedPinFor = (device, pin) => {
    if (!device) return;
    const clean = String(pin ?? '').trim();
    if (clean) {
      if (device.id) prefs.pins[`id:${device.id}`] = clean;
      if (device.name) prefs.pins[`name:${device.name}`] = clean;
    } else {
      if (device.id) delete prefs.pins[`id:${device.id}`];
      if (device.name) delete prefs.pins[`name:${device.name}`];
    }
    writeDevicePrefs(prefs);
  };

  const migratePrefsToName = (device, newBleName) => {
    if (!device || !newBleName) return;
    const curAlias = getAliasFor(device);
    const curPin = getSavedPinFor(device);
    if (curAlias) prefs.aliases[`name:${newBleName}`] = curAlias;
    if (curPin) prefs.pins[`name:${newBleName}`] = curPin;
    writeDevicePrefs(prefs);
  };

  const report = (zh, en, type) => showStatus({ zh, en }, type);
  const compatible = () => platform != null ||
    (window.isSecureContext && typeof navigator.bluetooth?.requestDevice === 'function');

  const isSessionLocked = () => Boolean(connection && security.supported && security.pinSet && !security.authed);

  const emitAuthPrompt = (reason = 'required') => {
    if (!connection) return;
    securityCallbacks.onAuthRequired?.({
      deviceId: connection.device.id,
      deviceName: connection.device.name,
      alias: getAliasFor(connection.device),
      reason,
    });
  };

  const emitSecurityResult = (payload) => {
    securityCallbacks.onSecurityResult?.(payload);
  };

  const waitSecurityPacket = (cmd, expectedSubcmd, timeoutMs = 1500) => new Promise((resolve) => {
    const entry = {
      cmd,
      expectedSubcmd,
      resolve: (pkt) => {
        clearTimeout(entry.timer);
        pendingSecurityWaiters = pendingSecurityWaiters.filter((w) => w !== entry);
        resolve(pkt);
      },
      timer: null,
    };
    entry.timer = setTimeout(() => {
      pendingSecurityWaiters = pendingSecurityWaiters.filter((w) => w !== entry);
      resolve(null);
    }, timeoutMs);
    pendingSecurityWaiters.push(entry);
  });

  function handleSecurityPacket(packet) {
    if (!verifyFrameChecksum(packet)) return false;
    const cmd = packet[2];
    if (cmd !== 0xE1 && cmd !== 0xE2) return false;

    const subcmd = packet[3];
    const idx = pendingSecurityWaiters.findIndex(
      (w) => w.cmd === cmd && (w.expectedSubcmd == null || w.expectedSubcmd === subcmd),
    );
    if (idx !== -1) {
      const waiter = pendingSecurityWaiters[idx];
      waiter.resolve(packet);
      return true;
    }

    // Unsolicited lock rejection from firmware (0xE1 subcmd=0x00 result=0x03)
    if (cmd === 0xE1 && subcmd === 0x00 && packet[4] === 0x03) {
      security.supported = true;
      security.pinSet = packet[5] === 1;
      security.authed = false;
      update();
      report('🔒 设备已加密，请先输入连接密码解锁', 'Device is password-protected. Please enter PIN.', 'warning');
      emitAuthPrompt('locked');
      return true;
    }
    return true;
  }

  const snapshot = () => {
    const activeDev = connection?.device ?? null;
    const activeAlias = getAliasFor(activeDev);
    const lastAlias = lastDeviceName ? (prefs.aliases[`name:${lastDeviceName}`] || null) : null;
    return {
      busy,
      compatible: compatible(),
      lastDeviceName,
      lastDeviceAlias: lastAlias,
      deviceSecurity: {
        supported: security.supported,
        checking: security.checking,
        pinSet: security.pinSet,
        authed: security.authed,
        locked: isSessionLocked(),
        customNameSet: security.customNameSet,
        rawName: activeDev?.name ?? null,
        alias: activeAlias,
      },
      devices: Array.from(devices.values(), (dev) => {
        const alias = getAliasFor(dev);
        return alias
          ? { id: dev.id, name: dev.name, alias, connected: dev.id === activeDev?.id }
          : { id: dev.id, name: dev.name, connected: dev.id === activeDev?.id };
      }),
    };
  };

  async function scan() {
    if (busy || !compatible()) return;
    busy = true;
    update();
    try {
      const options = {
        filters: [{ namePrefix: 'PZ-' }],
        optionalServices: ['battery_service', 'device_information', 'generic_access', serviceId, '6e400001-b5a3-f393-e0a9-e50e24dcca9e'],
      };
      const discovered = platform
        ? await platform.discover()
        : [await navigator.bluetooth.requestDevice(options)];
      for (const [id] of devices) {
        if (id !== connection?.device.id) devices.delete(id);
      }
      for (const device of discovered) {
        if (!device.name?.startsWith('PZ-') || device.id === connection?.device.id) continue;
        devices.set(device.id, device);
        const alias = getAliasFor(device);
        const label = alias ? `${alias} (${device.name})` : device.name;
        report(`发现设备 ${label}`, `Found ${label}`, 'success');
      }
      if (discovered.length === 0) {
        report('没有发现 PZ 设备', 'No PZ devices found', 'info');
      }
    } catch (error) {
      if (error.name === 'NotFoundError') {
        report('未找到 PZ 设备或已取消选择', 'No PZ device was selected', 'info');
      } else {
        report(`搜索失败 ${error.message}`, `Search failed: ${error.message}`, 'error');
      }
    } finally {
      busy = false;
      update();
    }
  }

  function detach() {
    if (!connection) return;
    const { device, characteristic, onData, onDisconnect } = connection;
    connection = undefined;
    resetSecurity();
    characteristic.removeEventListener('characteristicvaluechanged', onData);
    device.removeEventListener('gattserverdisconnected', onDisconnect);
    setProtocolWriteCharacteristic(null);
    state.connectedDevice.value = null;
    state.setIsExecuting(false);
    onDisconnected();
    update();
  }

  async function probeSecurityAndAutoUnlock(device) {
    security.checking = true;
    update();
    try {
      const replyPromise = waitSecurityPacket(0xE1, 0x01, 900);
      await bleAuthQuery(true);
      const reply = await replyPromise;
      if (!connection || connection.device.id !== device.id) return;

      if (!reply) {
        // 原厂固件不响应 0xE1：自动兼容，仅启用本地备注名
        security.supported = false;
        security.pinSet = false;
        security.authed = true;
        security.customNameSet = false;
        return;
      }

      security.supported = true;
      security.pinSet = reply[5] === 1;
      security.authed = reply[6] === 1;
      security.customNameSet = reply[7] === 1;

      if (security.pinSet && !security.authed) {
        const savedPin = getSavedPinFor(device);
        if (savedPin) {
          const unlockPromise = waitSecurityPacket(0xE1, 0x02, 1200);
          await bleAuthUnlock(savedPin);
          const unlockReply = await unlockPromise;
          if (!connection || connection.device.id !== device.id) return;
          if (unlockReply && unlockReply[4] === 0x01) {
            security.authed = true;
            report(
              `🔓 已自动通过密码认证 (${getAliasFor(device) || device.name})`,
              `Auto-unlocked ${getAliasFor(device) || device.name}`,
              'success',
            );
            return;
          }
          // 密码已被其他设备修改：清除旧缓存并弹窗要求输入新密码
          setSavedPinFor(device, '');
          security.authed = false;
          report('🔒 设备密码已变更，请输入新密码', 'Device PIN changed. Please enter new PIN.', 'warning');
          emitAuthPrompt('changed');
          return;
        }
        report('🔒 该设备已设置连接密码，请输入密码解锁', 'Device requires PIN to unlock.', 'warning');
        emitAuthPrompt('required');
      }
    } catch {
      security.supported = false;
      security.pinSet = false;
      security.authed = true;
    } finally {
      security.checking = false;
      update();
    }
  }

  async function connectDevice(id, onData) {
    const device = devices.get(id);
    if (!device || busy || connection) return;
    busy = true;
    resetSecurity();
    update();
    let characteristic;
    let onDisconnect;
    try {
      const label = getAliasFor(device) || device.name;
      report(`正在连接 ${label}`, `Connecting to ${label}`, 'info');
      const gatt = await device.gatt.connect();
      const service = await gatt.getPrimaryService(serviceId);
      characteristic = await service.getCharacteristic(characteristicId);
      onDisconnect = () => {
        detach();
        report(`蓝牙已断开 ${device.name}`, `Disconnected from ${device.name}`, 'error');
      };
      device.addEventListener('gattserverdisconnected', onDisconnect);
      characteristic.addEventListener('characteristicvaluechanged', onData);
      await characteristic.startNotifications();
      if (!gatt.connected) throw new Error('GATT disconnected');
      connection = { device, characteristic, onData, onDisconnect };
      state.connectedDevice.value = device;
      setProtocolWriteCharacteristic(characteristic);
      if (device.name?.startsWith('PZ-')) {
        lastDeviceName = device.name;
        writeLastDeviceName(lastDeviceName);
      }
      report(`已连接 ${label}`, `Connected to ${label}`, 'success');
      update();
    } catch (error) {
      characteristic?.removeEventListener('characteristicvaluechanged', onData);
      if (onDisconnect) device.removeEventListener('gattserverdisconnected', onDisconnect);
      try {
        await device.gatt?.disconnect();
      } catch (disconnectError) {
        console.debug(disconnectError);
      }
      report(`连接失败 ${error.message}`, `Connection failed: ${error.message}`, 'error');
    } finally {
      busy = false;
      update();
    }
  }

  async function disconnectDevice(id) {
    const targetId = id || connection?.device.id;
    if (!connection || (targetId && connection.device.id !== targetId) || busy) return;
    const { device, characteristic } = connection;
    const shouldLogout = security.supported && security.pinSet && security.authed;
    busy = true;
    if (shouldLogout) {
      try {
        await bleAuthLogout();
        await new Promise((r) => setTimeout(r, 60));
      } catch {}
    }
    detach();
    try {
      await characteristic.stopNotifications();
    } catch (error) {
      console.debug(error);
    } finally {
      try {
        await device.gatt.disconnect();
        report(`已断开连接 ${device.name}`, `Disconnected from ${device.name}`, 'info');
      } finally {
        busy = false;
        update();
      }
    }
  }

  async function unlockDevice(pin) {
    if (!connection) {
      emitSecurityResult({ action: 'unlock', ok: false, message: '设备未连接' });
      return;
    }
    const clean = String(pin ?? '').trim();
    if (clean === '0000000000') {
      try {
        const replyPromise = waitSecurityPacket(0xE1, 0x06, 2200);
        await bleAuthResetPin();
        const reply = await replyPromise;
        if (!reply) {
          emitSecurityResult({ action: 'unlock', ok: false, message: '未收到飞控重置回复，请重试' });
          return;
        }
        if (reply[4] === 0x01) {
          security.pinSet = false;
          security.authed = true;
          setSavedPinFor(connection.device, '');
          update();
          report('🔓 已通过倒扣校验重置并清除蓝牙密码', 'PIN reset via inverted check.', 'success');
          emitSecurityResult({ action: 'unlock', ok: true, pinSet: false, message: '已重置并清除蓝牙密码' });
        } else if (reply[4] === 0x06) {
          emitSecurityResult({
            action: 'unlock',
            ok: false,
            message: '检测到飞机未倒扣：请先将未解锁的飞机翻面（机腹朝上），再输入 10 个 0 确认重置',
          });
        } else if (reply[4] === 0x05) {
          emitSecurityResult({
            action: 'unlock',
            ok: false,
            message: '请先确保飞机落地且处于未解锁状态，再倒扣重置密码',
          });
        } else {
          emitSecurityResult({
            action: 'unlock',
            ok: false,
            message: '当前飞控固件暂不支持快捷重置，请刷入最新固件或在地面站将 BleSec_PinSet 设为 0',
          });
        }
      } catch (err) {
        emitSecurityResult({ action: 'unlock', ok: false, message: err.message || '重置失败' });
      }
      return;
    }
    if (!/^\d{4,6}$/.test(clean)) {
      emitSecurityResult({ action: 'unlock', ok: false, wrongPin: true, message: '请输入 4-6 位数字密码' });
      return;
    }
    try {
      const replyPromise = waitSecurityPacket(0xE1, 0x02, 1800);
      await bleAuthUnlock(clean);
      const reply = await replyPromise;
      if (!reply) {
        emitSecurityResult({ action: 'unlock', ok: false, message: '未收到飞控认证回复，请重试' });
        return;
      }
      if (reply[4] === 0x01) {
        security.pinSet = reply[5] === 1;
        security.authed = true;
        setSavedPinFor(connection.device, clean);
        update();
        report('🔓 密码验证通过，已解锁控制权限', 'PIN verified. Device unlocked.', 'success');
        emitSecurityResult({ action: 'unlock', ok: true, message: '密码验证通过' });
      } else {
        security.authed = false;
        update();
        emitSecurityResult({ action: 'unlock', ok: false, wrongPin: true, message: '密码错误，请重新输入' });
      }
    } catch (err) {
      emitSecurityResult({ action: 'unlock', ok: false, message: err.message || '验证失败' });
    }
  }

  async function setDevicePassword(pin = '') {
    if (!connection) {
      emitSecurityResult({ action: 'setPin', ok: false, message: '请先连接飞机' });
      return;
    }
    if (!security.supported) {
      emitSecurityResult({
        action: 'setPin',
        ok: false,
        message: '当前飞控为原厂固件，需刷入实验固件后才支持设置设备密码',
      });
      return;
    }
    if (isSessionLocked()) {
      emitSecurityResult({ action: 'setPin', ok: false, message: '请先输入原密码解锁后再修改' });
      emitAuthPrompt('locked');
      return;
    }
    const clean = String(pin ?? '').trim();
    if (clean.length > 0 && !/^\d{4,6}$/.test(clean)) {
      emitSecurityResult({ action: 'setPin', ok: false, message: '密码必须为 4-6 位数字' });
      return;
    }
    try {
      const replyPromise = waitSecurityPacket(0xE1, 0x03, 2200);
      await bleAuthSetPin(clean);
      const reply = await replyPromise;
      if (!reply) {
        emitSecurityResult({ action: 'setPin', ok: false, message: '飞控未响应，请重试' });
        return;
      }
      if (reply[4] === 0x01) {
        security.pinSet = reply[5] === 1;
        security.authed = true;
        setSavedPinFor(connection.device, clean);
        update();
        const msg = clean
          ? '🔐 连接密码已保存到飞机！本机已记住，其他设备连接需输入密码'
          : '🔓 已清除飞机连接密码';
        report(msg, clean ? 'Device PIN saved' : 'Device PIN cleared', 'success');
        emitSecurityResult({ action: 'setPin', ok: true, pinSet: security.pinSet, message: msg });
      } else if (reply[4] === 0x03) {
        emitSecurityResult({ action: 'setPin', ok: false, message: '未通过身份验证，请先输入原密码' });
      } else {
        emitSecurityResult({ action: 'setPin', ok: false, message: '密码格式无效（需 4-6 位数字）' });
      }
    } catch (err) {
      emitSecurityResult({ action: 'setPin', ok: false, message: err.message || '设置密码失败' });
    }
  }

  async function renameDevice(payload = {}) {
    if (!connection) {
      emitSecurityResult({ action: 'rename', ok: false, message: '请先连接飞机' });
      return;
    }
    const { localAlias, bleSuffix, updateBroadcast } = payload || {};
    if (typeof localAlias === 'string') {
      setAliasFor(connection.device, localAlias);
      update();
    }

    if (!updateBroadcast) {
      report('已更新本机设备备注名', 'Device alias updated', 'success');
      emitSecurityResult({ action: 'rename', ok: true, willDisconnect: false, message: '本机设备名已更新' });
      return;
    }

    if (!security.supported) {
      report('已更新本机备注名（原厂固件不支持修改蓝牙广播名）', 'Local alias saved (stock firmware)', 'info');
      emitSecurityResult({
        action: 'rename',
        ok: true,
        willDisconnect: false,
        message: '已更新本机备注名（如需所有设备搜到新名称，请刷入实验固件）',
      });
      return;
    }

    if (isSessionLocked()) {
      emitSecurityResult({ action: 'rename', ok: false, message: '请先输入密码解锁后再改名' });
      emitAuthPrompt('locked');
      return;
    }

    const cleanSuffix = String(bleSuffix ?? '').trim();
    if (cleanSuffix.length > 0 && !/^[A-Za-z0-9_-]{1,11}$/.test(cleanSuffix)) {
      emitSecurityResult({
        action: 'rename',
        ok: false,
        message: '蓝牙广播名后缀仅支持 1-11 位英文字母、数字、- 或 _',
      });
      return;
    }

    try {
      const replyPromise = waitSecurityPacket(0xE2, null, 2200);
      await bleRenameDevice(cleanSuffix);
      const reply = await replyPromise;
      if (!reply) {
        emitSecurityResult({ action: 'rename', ok: false, message: '飞控未响应改名指令，请重试' });
        return;
      }
      const resCode = reply[3];
      if (resCode === 0x01) {
        const newBleName = cleanSuffix ? `PZ-${cleanSuffix}` : null;
        security.customNameSet = reply[4] === 1;
        if (newBleName) {
          migratePrefsToName(connection.device, newBleName);
          lastDeviceName = newBleName;
          writeLastDeviceName(newBleName);
        }
        const msg = newBleName
          ? `✅ 蓝牙广播名已改为 ${newBleName}，蓝牙模块正在重启，请重新搜索连接`
          : '✅ 已恢复出厂蓝牙名，蓝牙模块正在重启，请重新搜索连接';
        report(msg, newBleName ? `Renamed to ${newBleName}. Reconnect.` : 'Factory name restored.', 'success');
        emitSecurityResult({
          action: 'rename',
          ok: true,
          willDisconnect: true,
          newName: newBleName,
          message: msg,
        });
        // 主动断开让 KT6368A 立即进入 AT 模式应用新广播名并重启
        const devId = connection.device.id;
        setTimeout(() => {
          void disconnectDevice(devId);
        }, 80);
      } else if (resCode === 0x05) {
        emitSecurityResult({ action: 'rename', ok: false, message: '飞行中禁止修改蓝牙广播名，请先降落' });
      } else if (resCode === 0x03) {
        emitSecurityResult({ action: 'rename', ok: false, message: '未通过身份验证，请先解锁' });
      } else {
        emitSecurityResult({ action: 'rename', ok: false, message: '名称格式不合法' });
      }
    } catch (err) {
      emitSecurityResult({ action: 'rename', ok: false, message: err.message || '改名失败' });
    }
  }

  function forgetLastDevice() {
    lastDeviceName = null;
    writeLastDeviceName(null);
    update();
  }

  async function reconnectLast(onData) {
    if (!lastDeviceName || busy || connection || !compatible()) return;
    const findCached = () =>
      Array.from(devices.values()).find((d) => d.name === lastDeviceName);
    let target = findCached();
    if (!target) {
      report(`正在寻找上次设备 ${lastDeviceName}…`, `Looking for ${lastDeviceName}…`, 'info');
      await scan();
      target = findCached();
    }
    if (target) {
      await connectDevice(target.id, onData);
    } else {
      report(
        `未搜索到上次设备 ${lastDeviceName}，请确认飞机已开机`,
        `Could not find ${lastDeviceName}. Check drone power.`,
        'warning',
      );
    }
  }

  return {
    snapshot,
    scan,
    connectDevice,
    disconnectDevice,
    reconnectLast,
    forgetLastDevice,
    handleSecurityPacket,
    probeSecurity: () => (connection ? probeSecurityAndAutoUnlock(connection.device) : Promise.resolve()),
    isSessionLocked,
    requestAuthPrompt: () => emitAuthPrompt('locked'),
    unlockDevice,
    setDevicePassword,
    renameDevice,
  };
}
