import assert from 'node:assert/strict';
import test from 'node:test';
import { createBluetooth } from '../src/bluetooth.js';
import * as protocol from '../src/drone-api.js';

function packet(command, payload = []) {
  const bytes = [0xaa, 0xfa, command, ...payload];
  while (bytes.length < 15) bytes.push(0);
  bytes.push(bytes.slice(2).reduce((sum, byte) => sum + byte, 0) & 0xff);
  return bytes;
}

test('PZ Bluetooth uses the original flight command frames and cleans up disconnects', async t => {
  t.mock.method(console, 'log', () => {});
  const sent = [];
  const characteristic = new EventTarget();
  let notifying = false;
  characteristic.startNotifications = async () => { notifying = true; };
  characteristic.stopNotifications = async () => { notifying = false; };
  characteristic.writeValue = async bytes => sent.push(Array.from(bytes));
  const device = new EventTarget();
  device.id = 'test-pz';
  device.name = 'PZ-test';
  device.gatt = {
    connected: false,
    async connect() {
      this.connected = true;
      return this;
    },
    async getPrimaryService(id) {
      assert.equal(id, '0000fff0-0000-1000-8000-00805f9b34fb');
      return {
        async getCharacteristic(id) {
          assert.equal(id, '0000ff01-0000-1000-8000-00805f9b34fb');
          return characteristic;
        },
      };
    },
    disconnect() {
      this.connected = false;
      notifying = false;
      device.dispatchEvent(new Event('gattserverdisconnected'));
    },
  };
  Object.defineProperty(globalThis, 'window', { configurable: true, value: { isSecureContext: true } });
  Object.defineProperty(navigator, 'bluetooth', {
    configurable: true,
    value: {
      async requestDevice(options) {
        assert.deepEqual(options.filters, [{ namePrefix: 'PZ-' }]);
        return device;
      },
    },
  });
  t.after(() => { delete globalThis.window; delete navigator.bluetooth; });

  const notices = [];
  const state = { connectedDevice: { value: null }, setIsExecuting() {} };
  const bluetooth = createBluetooth(state, () => {}, (message, type) => notices.push({ message, type }));
  await bluetooth.scan();
  assert.deepEqual(bluetooth.snapshot().devices, [{ id: device.id, name: device.name, connected: false }]);
  let events = 0;
  const receive = () => { events++; };
  await bluetooth.connectDevice(device.id, receive);
  assert.equal(state.connectedDevice.value, device);
  assert.equal(notifying, true);
  await protocol.requestSensorData();
  await protocol.takeOff(100);
  await protocol.flyDirection('forward', 50);
  await protocol.rotateDrone('counterclockwise', 90);
  await protocol.landDrone(30);
  await protocol.emergencyStop();
  assert.deepEqual(sent, [
    packet(0x71), packet(0x22, [0, 100]), packet(0x23, [3, 0, 50]),
    packet(0x25, [2, 0, 90]), packet(0x2f, [0, 30]), packet(0xf4),
  ]);

  // Verify firmware-aligned advanced commands (acfly-edu(slow)_20250606_test)
  sent.length = 0;
  await protocol.lineFollowingFlight('01');
  await protocol.lineFollowingFlight('right');
  await protocol.setProgrammingStationTakeoffHeight(120); // little-endian uint16: 0x78, 0x00
  await protocol.controlDroneServo(90); // little-endian uint16: 0x5A, 0x00
  await protocol.qrCodeCalibrationOffset(1.5, -2.25); // big-endian float32
  await protocol.fixedPointCurrentPositionHeight(150.0); // big-endian float32
  await protocol.setAircraftLightRgb(255, 128, 0); // scaled 0-255 -> firmware 0-100%
  await protocol.setAircraftLightRgb(300, -10, 64); // clamped & scaled
  await protocol.takeOff(500); // clamped to indoor max 300cm
  await protocol.takeOff(5); // clamped to safe min 20cm
  await protocol.landDrone(0); // clamped to safe min 10cm/s
  await protocol.setFlightSpeed(0); // clamped to safe min 5cm/s
  const beFloat = v => {
    const b = new ArrayBuffer(4);
    new DataView(b).setFloat32(0, v, false);
    return Array.from(new Uint8Array(b));
  };
  assert.deepEqual(sent, [
    packet(0x41, [0, 0, 0, 1]),
    packet(0x41, [0, 0, 0, 4]),
    packet(0xf7, [120, 0]),
    packet(0xf8, [90, 0]),
    packet(0xf5, [...beFloat(1.5), ...beFloat(-2.25)]),
    packet(0xa8, [...beFloat(150.0)]),
    packet(0x26, [0x14, 0, 0, 100, 50, 0]),
    packet(0x26, [0x14, 0, 0, 100, 0, 25]),
    packet(0x22, [0x01, 0x2c]),
    packet(0x22, [0x00, 0x14]),
    packet(0x2f, [0x00, 0x0a]),
    packet(0x28, [0x00, 0x05]),
  ]);

  characteristic.dispatchEvent(new Event('characteristicvaluechanged'));
  device.gatt.disconnect();
  characteristic.dispatchEvent(new Event('characteristicvaluechanged'));
  assert.equal(events, 1);
  assert.equal(state.connectedDevice.value, null);
  assert.equal(notices.at(-1).type, 'error');
  await assert.rejects(protocol.requestSensorData(), /蓝牙写入特征未设置/);

  await bluetooth.connectDevice(device.id, receive);
  characteristic.dispatchEvent(new Event('characteristicvaluechanged'));
  await bluetooth.disconnectDevice(device.id);
  assert.equal(events, 2);
  assert.equal(notifying, false);
  assert.equal(bluetooth.snapshot().devices[0].connected, false);
});
