import assert from 'node:assert/strict';
import test from 'node:test';
import { createBluetooth } from '../src/bluetooth.js';
import { createExecution } from '../src/Execution.js';
import * as protocol from '../src/drone-api.js';
import { TEMPLATE_WORKSPACES } from '../src/templates.js';
import { buildStuntCommandPayload } from '../src/stunts.js';
import { lineLabDefaults, lineLabKeys, readSimVision } from '../src/vision.js';

function packet(command, payload = []) {
  const bytes = [0xaa, 0xfa, command, ...payload];
  while (bytes.length < 15) bytes.push(0);
  bytes.push(bytes.slice(2).reduce((sum, byte) => sum + byte, 0) & 0xff);
  return bytes;
}

test('ground photo uses live telemetry and completes a split JPEG transfer', async t => {
  t.mock.method(console, 'log', () => {});
  t.mock.method(console, 'error', () => {});
  const writes = [];
  const photos = [];
  const saved = [];
  const sensorData = {};
  const flightStatus = {};
  const vision = {};
  const connectedDevice = { value: null };
  let receive;
  let failImageAck = false;
  const execution = createExecution({
    isExecuting: { value: false }, connectedDevice, sensorData, flightStatus,
    sensorPromiseResolver: { value: null },
    updateSensorData: patch => Object.assign(sensorData, patch),
    updateFlightStatus: patch => Object.assign(flightStatus, patch),
    updateVision: patch => Object.assign(vision, patch),
  }, { blocklyWorkspace: { value: null } }, {
    async connectDevice(id, handler) {
      connectedDevice.value = { id };
      receive = bytes => handler({ target: { value: new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength) } });
      protocol.setProtocolWriteCharacteristic({
        async writeValue(bytes) {
          if (failImageAck && bytes[2] === 0x2d) throw new Error('GATT write failed');
          writes.push(Array.from(bytes));
        },
      });
    },
  }, () => {}, (blob, filename) => saved.push({ blob, filename }), photo => photos.push(photo));
  t.after(() => {
    execution.dispose();
    protocol.setProtocolWriteCharacteristic(null);
  });

  await execution.connectDevice('camera');
  // Connected & disarmed allows photo capture even when held off the ground (e.g. handheld testing)
  const telemetry = new Uint8Array(72);
  telemetry.set([0xaa, 0xfa, 0x71]);
  const view = new DataView(telemetry.buffer);
  const sendTelemetry = (height, tagId) => {
    view.setFloat32(19, height, true);
    view.setFloat32(51, tagId, true);
    telemetry[71] = telemetry.subarray(2, 71).reduce((sum, byte) => (sum + byte) & 0xff, 0);
    receive(telemetry);
  };
  // Lifting a disarmed drone in hand (100cm) must NOT falsely arm it or block photo capture
  sendTelemetry(100, 4);
  sendTelemetry(100, 4);
  assert.equal(flightStatus.isArmed, false);
  // Armed/flying motors still block photo capture for flight safety
  flightStatus.isArmed = true;
  await assert.rejects(execution.capturePhoto(), /电机未解锁/);
  flightStatus.isArmed = false;
  sendTelemetry(0, 0);
  assert.equal(vision.tagId, 0);
  assert.equal(sensorData.qrCodeId, 0);
  sendTelemetry(0, -1);
  assert.equal(vision.tagId, null);
  assert.equal(vision.telemetry, 'available');

  const chunk = (index, bytes) => {
    const frame = new Uint8Array(bytes.length + 9);
    frame.set([0xaa, 0xfa, 0x2c, index, bytes.length, 0, ...bytes]);
    const sum = frame.subarray(2, 6 + bytes.length).reduce((total, byte) => total + byte, 0);
    new DataView(frame.buffer).setUint16(6 + bytes.length, sum, true);
    return frame;
  };
  const jpeg = new Uint8Array(128);
  jpeg.set([0xff, 0xd8]);
  jpeg.set([0xff, 0xd9], jpeg.length - 2);
  const fragment = chunk(0, jpeg);
  const damaged = fragment.slice();
  damaged[6] ^= 1;

  const capture = execution.capturePhoto();
  assert.equal(vision.photoStatus, 'receiving');
  await assert.rejects(execution.capturePhoto(), /正在传输/);
  sendTelemetry(0, 24);
  assert.equal(vision.tagId, null);
  assert.equal(sensorData.qrCodeId, -1);
  receive(damaged);
  receive(fragment.slice(0, 17));
  receive(fragment.slice(17));
  receive(Uint8Array.from([...chunk(1, []), ...packet(0x2d, [1])]));
  await capture;
  await execution.saveLastPhoto(photos[0].filename);
  await new Promise(setImmediate);
  assert.deepEqual(writes.map(frame => frame.slice(2, 5)), [
    [0x2c, 0, 0], [0x2d, 0, 1], [0x2d, 0, 0], [0x2d, 1, 0],
  ]);
  assert.equal(vision.photoStatus, 'complete');
  assert.equal(photos[0].bytes, jpeg.length);
  assert.deepEqual(new Uint8Array(await saved[0].blob.arrayBuffer()), jpeg);
  assert.equal(vision.telemetry, 'waiting');
  sendTelemetry(0, 4);
  assert.equal(vision.tagId, 4);

  const incomplete = assert.rejects(execution.capturePhoto(), /JPEG 数据不完整/);
  receive(chunk(1, jpeg));
  receive(Uint8Array.from(packet(0x2d, [1])));
  await incomplete;
  await new Promise(setImmediate);
  assert.equal(vision.photoStatus, 'error');
  assert.equal(vision.groundReported, false);
  assert.equal(photos.length, 1);

  sendTelemetry(0, 4);
  receive(Uint8Array.from([...telemetry.slice(0, 60), ...packet(0x20, [1])]));
  assert.equal(vision.telemetry, 'unsupported');
  assert.equal(sensorData.qrCodeId, -1);

  const disconnected = assert.rejects(execution.capturePhoto(), /蓝牙已断开/);
  await new Promise(setImmediate);
  execution.dispose();
  await disconnected;
  assert.equal(vision.groundReported, false);

  t.mock.timers.enable({ apis: ['setTimeout'] });
  try {
    await execution.connectDevice('camera');
    sendTelemetry(0, 4);
    await new Promise(setImmediate);
    t.mock.timers.tick(4500);
    assert.equal(vision.telemetry, 'stale');
    assert.equal(sensorData.qrCodeId, -1);
    sendTelemetry(0, 4);
    const timedOut = assert.rejects(execution.capturePhoto(), /未收到飞控的拍照确认/);
    t.mock.timers.tick(15000);
    await timedOut;
    assert.equal(vision.photoStatus, 'error');
    assert.equal(photos.length, 1);

    sendTelemetry(0, 4);
    const noImage = assert.rejects(execution.capturePhoto(), /飞控已确认拍照请求/);
    receive(Uint8Array.from(packet(0x2c, [0])));
    assert.equal(vision.photoStage, 'capturing');
    t.mock.timers.tick(15000);
    await noImage;

    sendTelemetry(0, 4);
    const slowCapture = execution.capturePhoto();
    receive(Uint8Array.from(packet(0x2c, [0])));
    t.mock.timers.tick(12000);
    receive(fragment);
    t.mock.timers.tick(7000);
    assert.equal(vision.photoStatus, 'receiving');
    receive(chunk(1, []));
    receive(Uint8Array.from(packet(0x2d, [1])));
    await slowCapture;
    assert.equal(photos.length, 2);

    // Partial BLE notification drop triggers automatic partial-fragment flush + NACK recovery
    writes.length = 0;
    const partialRecovery = execution.capturePhoto();
    receive(Uint8Array.from(packet(0x2c, [0])));
    receive(fragment.slice(0, 40)); // truncated BLE notification!
    t.mock.timers.tick(700);
    await new Promise(setImmediate);
    assert.ok(writes.some(frame => frame[2] === 0x2d && frame[3] === 0 && frame[4] === 1));
    receive(fragment);
    receive(chunk(1, []));
    receive(Uint8Array.from(packet(0x2d, [1])));
    await partialRecovery;
    assert.equal(photos.length, 3);

    // Lost final 0x2D 0x01 completion packet recovers verified JPEG automatically
    const smallJpeg = Uint8Array.from([0xff, 0xd8, 0x01, 0x02, 0xff, 0xd9, 0x00, 0x00]);
    const lostFinalAck = execution.capturePhoto();
    receive(Uint8Array.from(packet(0x2c, [0])));
    receive(chunk(0, smallJpeg));
    t.mock.timers.tick(1500); // re-sends ACK for final fragment
    await new Promise(setImmediate);
    t.mock.timers.tick(1500); // completes verified JPEG (trimmed trailing zeros)
    await lostFinalAck;
    assert.equal(photos.length, 4);
    assert.equal(photos[3].bytes, 6);

    // Cancel photo cleanly aborts and sends 0xA0 0x01 to unstick firmware openmvmode
    writes.length = 0;
    const cancelled = execution.capturePhoto();
    receive(Uint8Array.from(packet(0x2c, [0])));
    execution.cancelPhoto();
    await cancelled;
    await new Promise(setImmediate);
    assert.equal(vision.photoStatus, 'idle');
    assert.ok(writes.some(frame => frame[2] === 0xa0 && frame[3] === 1));

    sendTelemetry(0, 4);
    const stalled = assert.rejects(execution.capturePhoto(), /传输中断，已收到 1 片/);
    receive(fragment);
    t.mock.timers.tick(7000);
    receive(fragment);
    t.mock.timers.tick(2500);
    await stalled;
    assert.equal(vision.photoStatus, 'error');
    assert.equal(vision.photoFragments, 1);

    sendTelemetry(0, 4);
    writes.length = 0;
    const cameraFailed = assert.rejects(execution.capturePhoto(), /飞控等待 8 秒未收到下视 OpenMV 照片/);
    const firmwareFailure = Uint8Array.from(packet(0x2d, [0xff]));
    firmwareFailure[15] = 0xfe;
    receive(firmwareFailure);
    await cameraFailed;
    await new Promise(setImmediate);
    assert.ok(writes.some(frame => frame[2] === 0xa0 && frame[3] === 1));

    await new Promise(setImmediate);
    failImageAck = true;
    sendTelemetry(0, 4);
    const ackFailed = assert.rejects(execution.capturePhoto(), /无法通过蓝牙确认照片分片/);
    receive(fragment);
    await ackFailed;
  } finally {
    execution.dispose();
    t.mock.timers.reset();
  }
});

test('ground vision modes require disarmed motors and a checksummed completion reply', async t => {
  t.mock.method(console, 'log', () => {});
  const writes = [];
  const vision = {};
  const flightStatus = {};
  const connectedDevice = { value: null };
  let receive;
  const execution = createExecution({
    isExecuting: { value: false }, connectedDevice, sensorData: {}, flightStatus,
    sensorPromiseResolver: { value: null }, updateSensorData() {},
    updateFlightStatus: patch => Object.assign(flightStatus, patch),
    updateVision: patch => Object.assign(vision, patch),
  }, { blocklyWorkspace: { value: null } }, {
    async connectDevice(id, handler) {
      connectedDevice.value = { id };
      receive = bytes => handler({ target: { value: new DataView(Uint8Array.from(bytes).buffer) } });
      protocol.setProtocolWriteCharacteristic({ writeValue: async bytes => writes.push(Array.from(bytes)) });
    },
  }, () => {}, () => {});
  t.after(() => {
    execution.dispose();
    protocol.setProtocolWriteCharacteristic(null);
  });

  const sendVision = (tag, front) => {
    const reading = new Uint8Array(72);
    reading.set([0xaa, 0xfa, 0x71]);
    const view = new DataView(reading.buffer);
    view.setFloat32(51, tag, true);
    view.setFloat32(63, front, true);
    reading[71] = reading.subarray(2, 71).reduce((sum, byte) => (sum + byte) & 0xff, 0);
    receive(reading);
  };
  await execution.connectDevice('camera');
  sendVision(4, -1);
  assert.equal(vision.frontValue, null);
  flightStatus.isArmed = true;
  await assert.rejects(execution.setGroundCameraMode('downLine'), /电机未解锁/);
  await assert.rejects(execution.setGroundLineLab(lineLabDefaults), /电机未解锁/);
  flightStatus.isArmed = false;
  await assert.rejects(execution.setGroundLineLab([36, 35, -20, 20, -20, 20]), /LAB 范围/);
  assert.deepEqual(writes, []);

  const down = execution.setGroundCameraMode('downLine');
  receive(packet(0xa0, [0]));
  const corrupted = packet(0xa0, [1]);
  corrupted[15] ^= 1;
  receive(corrupted);
  receive(packet(0xa1, [1]));
  assert.equal(vision.modeSwitching, true);
  assert.equal(vision.downMode, null);
  await assert.rejects(execution.capturePhoto(), /正在切换相机模式/);
  receive(packet(0xa0, [1]));
  await down;
  assert.equal(vision.modeSwitching, false);
  assert.equal(vision.downMode, 'line');

  sendVision(-1, 21);
  assert.equal(vision.frontValue, 21);
  const front = execution.setGroundCameraMode('frontColor');
  sendVision(-1, 21);
  assert.equal(vision.frontValue, null);
  receive(packet(0xa1, [1]));
  await front;
  sendVision(-1, 0);
  assert.equal(vision.frontValue, 0);
  assert.equal(vision.frontMode, 'color');
  await new Promise(setImmediate);
  const lab = execution.setGroundLineLab(lineLabDefaults);
  receive(packet(0xf2, [0]));
  assert.equal(vision.modeSwitching, true);
  assert.equal(vision.lineLab, null);
  receive(packet(0xf2, [1]));
  await lab;
  assert.deepEqual(vision.lineLab, lineLabDefaults);
  assert.equal(vision.downMode, 'line');
  await new Promise(setImmediate);
  assert.deepEqual(writes, [
    packet(0xa0, [3]),
    packet(0xa1, [2]),
    packet(0xf2, [0, 0, 0, 35, 255, 236, 0, 20, 255, 236, 0, 20]),
  ]);

  t.mock.timers.enable({ apis: ['setTimeout'] });
  const timedOut = assert.rejects(execution.setGroundCameraMode('downTag'), /未确认相机模式/);
  assert.equal(vision.downMode, 'line');
  t.mock.timers.tick(3000);
  await timedOut;
  assert.equal(vision.modeSwitching, false);
  assert.equal(vision.downMode, 'line');
  t.mock.timers.reset();

  sendVision(-1, 0);
  const interrupted = assert.rejects(execution.setGroundCameraMode('frontTag'), /蓝牙已断开/);
  execution.dispose();
  await interrupted;
  assert.equal(vision.modeSwitching, false);
  assert.equal(vision.frontMode, null);
  assert.equal(vision.frontValue, null);
  assert.equal(vision.lineLab, null);
});

test('the simulated down-camera uses target position, mode and LAB thresholds', () => {
  const pose = { viewX: 0, viewY: 0, viewAlt: 1 };
  const vision = { demoTagId: 4, simCameraMode: 'tag' };
  assert.deepEqual(readSimVision(vision, pose), { qrCodeId: 4, simLineDetected: 0 });
  assert.equal(readSimVision(vision, { ...pose, viewX: 1 }).qrCodeId, -1);
  vision.simCameraMode = 'line';
  assert.deepEqual(readSimVision(vision, pose), { qrCodeId: -1, simLineDetected: 1 });
  assert.equal(readSimVision(vision, { ...pose, viewY: 4 }).simLineDetected, 0);
  vision.simLineLab = [5, 10, -5, 5, -5, 5];
  assert.equal(readSimVision(vision, pose).simLineDetected, 0);
});

test('the LAB classroom template starts from the simulator and follows the line after takeoff', () => {
  const event = TEMPLATE_WORKSPACES.vision_line_lab.state.blocks.blocks[0];
  assert.equal(event.type, 'drone_when_simulate_clicked');
  const blocks = [];
  for (let block = event.next.block; block; block = block.next?.block) {
    blocks.push(block);
  }
  assert.deepEqual(blocks.map(block => block.type), [
    'drone_switch_open_mv_mode', 'drone_set_line_following_lab_threshold',
    'drone_take_off', 'drone_wait', 'drone_line_following_flight', 'drone_wait',
    'drone_land_drone',
  ]);
  assert.equal(blocks[0].fields.MODE, '03');
  assert.equal(blocks[4].fields.DIRECTION, '01');

  const simLineLab = lineLabKeys.map(key => blocks[1].inputs[key].shadow.fields.NUM);
  const viewAlt = blocks[2].inputs.HEIGHT.shadow.fields.NUM / 100;
  assert.equal(viewAlt, 1);
  assert.equal(readSimVision({ simCameraMode: 'line', simLineLab }, { viewX: 0, viewY: 0, viewAlt }).simLineDetected, 1);
});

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

test('0x2A continuous stunt protocol encodes all 6 stunt types and safety clamps correctly', async t => {
  t.mock.method(console, 'log', () => {});
  const sent = [];
  protocol.setProtocolWriteCharacteristic({
    async writeValue(bytes) {
      sent.push(Array.from(bytes));
    },
  });
  t.after(() => protocol.setProtocolWriteCharacteristic(null));

  const cases = [
    ['stunt_circle', { DIRECTION: 'clockwise', RADIUS: 60 }, 100, 50, [1, 1, 0, 60, 0, 0, 0, 50]],
    ['stunt_circle', { DIRECTION: 'counterclockwise', RADIUS: 120 }, 100, 60, [1, 2, 0, 120, 0, 0, 0, 60]],
    ['stunt_figure_eight', { RADIUS: 50 }, 100, 55, [2, 1, 0, 50, 0, 0, 0, 55]],
    ['stunt_wave', { DISTANCE: 120, HEIGHT: 30 }, 100, 50, [3, 1, 0, 120, 0, 30, 0, 50]],
    ['stunt_helix', { DIRECTION: 'up', RADIUS: 50, HEIGHT: 60 }, 100, 50, [4, 1, 0, 50, 0, 60, 0, 50]],
    ['stunt_helix', { DIRECTION: 'down', RADIUS: 50, HEIGHT: 80 }, 60, 50, [4, 2, 0, 50, 0, 35, 0, 50]],
    ['stunt_diamond', { SIZE: 60 }, 100, 50, [5, 1, 0, 60, 0, 0, 0, 50]],
    ['stunt_spin_show', { TURNS: 2 }, 100, 50, [6, 1, 0, 2, 0, 0, 0, 50]],
  ];

  for (const [id, params, altCm, spdCm, expectedPayload] of cases) {
    const payload = buildStuntCommandPayload(id, params, altCm, spdCm);
    assert.ok(payload && payload.EST_MS >= 2000, `Expected valid payload for ${id}`);
    await protocol.stuntAction(payload.TYPE, payload.DIR, payload.P1, payload.P2, payload.SPEED);
    assert.deepEqual(sent.at(-1), packet(0x2a, expectedPayload));
  }

  await protocol.bleAuthResetPin();
  assert.deepEqual(sent.at(-1), packet(0xe1, [0x06, 10, ...Array(10).fill(0x30)]));

  // 0x27 Virtual RC signed int8 stick encoding, clamping & stop flag
  await protocol.sendVirtualRc(100, -100, 50, -50, 95, 60, 70, true);
  assert.deepEqual(sent.at(-1), packet(0x27, [100, 156, 50, 206, 95, 60, 70, 1]));
  await protocol.sendVirtualRc(250, -300, 0, 0, 500, 5, 120, false);
  assert.deepEqual(sent.at(-1), packet(0x27, [100, 156, 0, 0, 120, 20, 90, 0]));
});
