import { setProtocolWriteCharacteristic } from './drone-api.js';

const serviceId = '0000fff0-0000-1000-8000-00805f9b34fb';
const characteristicId = '0000ff01-0000-1000-8000-00805f9b34fb';
const LAST_BLE_KEY = 'edu_drone_last_ble_v1';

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

export function createBluetooth(state, update, showStatus, onDisconnected = () => {}, platform) {
  const devices = new Map();
  let connection;
  let busy = false;
  let lastDeviceName = readLastDeviceName();

  const report = (zh, en, type) => showStatus({ zh, en }, type);
  const compatible = () => platform != null ||
    (window.isSecureContext && typeof navigator.bluetooth?.requestDevice === 'function');
  const snapshot = () => ({
    busy,
    compatible: compatible(),
    lastDeviceName,
    devices: Array.from(devices.values(), ({ id, name }) => ({ id, name, connected: id === connection?.device.id })),
  });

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
        report(`发现设备 ${device.name}`, `Found ${device.name}`, 'success');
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
    characteristic.removeEventListener('characteristicvaluechanged', onData);
    device.removeEventListener('gattserverdisconnected', onDisconnect);
    setProtocolWriteCharacteristic(null);
    state.connectedDevice.value = null;
    state.setIsExecuting(false);
    onDisconnected();
    update();
  }

  async function connectDevice(id, onData) {
    const device = devices.get(id);
    if (!device || busy || connection) return;
    busy = true;
    update();
    let characteristic;
    let onDisconnect;
    try {
      report(`正在连接 ${device.name}`, `Connecting to ${device.name}`, 'info');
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
      report(`已连接 ${device.name}`, `Connected to ${device.name}`, 'success');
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
    if (connection?.device.id !== id || busy) return;
    const { device, characteristic } = connection;
    busy = true;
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

  return { snapshot, scan, connectDevice, disconnectDevice, reconnectLast, forgetLastDevice };
}
