import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';
import { setTimeout as sleep } from 'node:timers/promises';

const [url, chrome = process.env.CHROME_EXECUTABLE] = process.argv.slice(2);
if (!url || !chrome) throw new Error('Usage: node test/web-smoke.mjs <app-url> <chrome-path>');

async function waitFor(read, label, timeout = 25000) {
  const deadline = Date.now() + timeout;
  do {
    const result = await read();
    if (result) return result;
    await sleep(75);
  } while (Date.now() < deadline);
  throw new Error(`Timed out: ${label}`);
}

function installTestDevices() {
  const lastState = () => window.eduTest.events.findLast(item => item.event === 'state');
  const test = window.eduTest = { events: [], frames: [], downloads: [], lastState };
  const characteristic = new EventTarget();
  characteristic.startNotifications = async () => {};
  characteristic.stopNotifications = async () => {};
  function deliver(bytes) {
    const padded = new Uint8Array(bytes.length + 4);
    padded.set(bytes, 2);
    characteristic.value = new DataView(padded.buffer, 2, bytes.length);
    characteristic.dispatchEvent(new Event('characteristicvaluechanged'));
  }
  function ack(command, status) {
    const frame = new Uint8Array(16);
    frame.set([0xaa, 0xfa, command, status]);
    frame[15] = (command + status) & 0xff;
    return frame;
  }
  test.sendFirmwareSensorFrame = () => {
    const frame = new Uint8Array(72);
    frame.set([0xaa, 0xfa, 0x71]);
    const view = new DataView(frame.buffer);
    view.setFloat32(3, 4.125, true);
    view.setFloat32(51, 19, true);
    view.setFloat32(55, -2.5, true);
    view.setFloat32(59, 8.75, true);
    frame[71] = frame.subarray(2, 71).reduce((sum, byte) => (sum + byte) & 0xff, 0);
    deliver(frame.slice(0, 60));
    setTimeout(() => deliver(frame.slice(60)), 40);
  };
  characteristic.writeValue = async bytes => {
    test.frames.push(Array.from(bytes));
    if (bytes[2] === 0x71) {
      const frame = new Uint8Array(60);
      frame.set([0xaa, 0xfa, 0x71]);
      new DataView(frame.buffer).setFloat32(3, 3.9375, true);
      deliver(frame.slice(0, 1));
      deliver(frame.slice(1, 12));
      deliver(frame.slice(12));
    } else if (bytes[2] === 0x2c) {
      deliver(ack(0x2c, 0));
      const photo = [0xff, 0xd8, 0xff, 0xd9];
      const fragment = new Uint8Array(9 + photo.length);
      fragment.set([0xaa, 0xfa, 0x2c, 0, photo.length, 0, ...photo]);
      const checksum = fragment.subarray(2, 6 + photo.length).reduce((sum, byte) => sum + byte, 0);
      new DataView(fragment.buffer).setUint16(6 + photo.length, checksum, true);
      fragment[fragment.length - 1] = 0xfe;
      deliver(fragment.slice(0, 4));
      deliver(fragment.slice(4));
    } else if (bytes[2] === 0x2d) {
      deliver(ack(0x2d, 1));
    } else if ([0x22, 0x23, 0x25, 0x2f].includes(bytes[2])) {
      deliver(Uint8Array.from([...ack(bytes[2], 0), ...ack(bytes[2], 1)]));
    }
  };
  const device = new EventTarget();
  device.id = 'pz-simulator';
  device.name = 'PZ-Simulator';
  device.gatt = {
    connected: false,
    async connect() { this.connected = true; return this; },
    async getPrimaryService() { return { getCharacteristic: async () => characteristic }; },
    disconnect() {
      this.connected = false;
      device.dispatchEvent(new Event('gattserverdisconnected'));
    },
  };
  test.dropConnection = () => device.gatt.disconnect();
  test.cancelScan = false;
  Object.defineProperty(navigator, 'bluetooth', {
    configurable: true,
    value: {
      async requestDevice(options) {
        if (options.filters[0].namePrefix !== 'PZ-') throw Error('Missing PZ filter');
        if (test.cancelScan) throw new DOMException('Cancelled', 'NotFoundError');
        return device;
      },
    },
  });
  Object.defineProperty(window, 'droneEduEditor', {
    configurable: true,
    set(library) {
      this.currentEditor = {
        mount(host, callback) {
          test.host = host;
          return test.session = library.mount(host, event => {
            test.events.push(JSON.parse(event));
            callback(event);
          });
        },
      };
    },
    get() { return this.currentEditor; },
  });
  const click = HTMLInputElement.prototype.click;
  HTMLInputElement.prototype.click = function () {
    if (this.type !== 'file' || !test.nextFile) return click.call(this);
    const data = new DataTransfer();
    data.items.add(new File([test.nextFile], 'legacy.json', { type: 'application/json' }));
    this.files = data.files;
    test.nextFile = null;
    this.dispatchEvent(new Event('change'));
  };
  const createObjectURL = URL.createObjectURL.bind(URL);
  URL.createObjectURL = function (blob) {
    if (blob.type === 'application/json' || blob.type === 'image/jpeg') {
      void blob.text().then(data => test.downloads.push({ data, type: blob.type }));
    }
    return createObjectURL(blob);
  };
}

const profile = await mkdtemp(join(tmpdir(), 'drone-edu-chrome-'));
const processHandle = spawn(chrome, [
  '--headless', '--disable-gpu', '--no-first-run', '--no-default-browser-check',
  '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--window-size=1280,900',
  'about:blank',
], { stdio: 'ignore', windowsHide: true });

let socket;
try {
  const portFile = await waitFor(async () => {
    try { return await readFile(join(profile, 'DevToolsActivePort'), 'utf8'); } catch { return null; }
  }, 'Chrome DevTools port');
  const port = Number(portFile.split('\n')[0]);
  const pages = await (await fetch(`http://localhost:${port}/json/list`)).json();
  socket = new WebSocket(pages.find(page => page.type === 'page').webSocketDebuggerUrl);
  await once(socket, 'open');
  let nextId = 0;
  const callbacks = new Map();
  const failures = [];
  socket.addEventListener('message', ({ data }) => {
    const message = JSON.parse(data);
    if (message.method === 'Runtime.exceptionThrown') {
      const { text, exception } = message.params.exceptionDetails;
      failures.push(exception?.description ?? text);
    }
    const callback = callbacks.get(message.id);
    if (callback) {
      callbacks.delete(message.id);
      if (message.error) callback.reject(new Error(message.error.message));
      else callback.resolve(message.result);
    }
  });
  const call = (method, params = {}) => new Promise((resolve, reject) => {
    const id = ++nextId;
    callbacks.set(id, { resolve, reject });
    socket.send(JSON.stringify({ id, method, params }));
  });
  const evaluate = async expression => {
    const data = await call('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
    if (data.exceptionDetails) throw new Error(data.exceptionDetails.exception?.description ?? data.exceptionDetails.text);
    return data.result.value;
  };
  const check = (expression, label, timeout) => waitFor(() => evaluate(expression), label, timeout);
  const invoke = (name, value = null) => evaluate(`eduTest.session.invoke(${JSON.stringify(name)}, ${JSON.stringify(value)})`);
  const statusContains = (pattern, start = 0) =>
    `eduTest.events.slice(${start}).some(e => e.event === 'status' && /${pattern}/i.test(e.message))`;
  const open = async state => {
    await evaluate(`eduTest.nextFile = ${JSON.stringify(JSON.stringify(state))}`);
    await invoke('open');
  };
  const capture = async suffix => {
    if (!process.env.EDU_SCREENSHOT) return;
    const screenshot = await call('Page.captureScreenshot', { format: 'png' });
    await writeFile(`${process.env.EDU_SCREENSHOT}-${suffix}.png`, Buffer.from(screenshot.data, 'base64'));
  };
  const clickAt = async location => {
    for (const type of ['mousePressed', 'mouseReleased']) {
      await call('Input.dispatchMouseEvent', { type, ...location, button: 'left', clickCount: 1 });
    }
  };
  const blockPosition = id => evaluate(`(() => {
    const box = eduTest.host.querySelector('[data-id="${id}"]').getBoundingClientRect();
    return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  })()`);

  await call('Page.enable');
  await call('Page.setDownloadBehavior', { behavior: 'deny' });
  await call('Runtime.enable');
  await call('Page.addScriptToEvaluateOnNewDocument', { source: `(${installTestDevices.toString()})();` });
  await call('Page.navigate', { url });
  await check('!!eduTest.lastState()?.compatible && !!eduTest.host.querySelector(".blocklySvg")', 'Flutter and Blockly initialized');
  assert.ok(await evaluate('eduTest.host.getBoundingClientRect().width > 500'));
  console.log('PASS Flutter Web mounted Blockly in Chrome');

  await invoke('template', 'vision_line_lab');
  await check('eduTest.lastState().vision.simCameraMode === "line"', 'line-following template loaded');
  const blackLinePreset = await evaluate('eduTest.lastState().vision.simLineLab');
  assert.deepEqual(blackLinePreset, [0, 35, -20, 20, -20, 20]);
  await invoke('simTimeScale', '4');
  const readLatest = 'eduTest.events.findLast(event => event.readings?.viewY != null)';
  await invoke('simulate');
  await check(`(() => {
    const { readings } = ${readLatest};
    return readings.viewAlt >= 0.99 && readings.viewY > 0.25 && readings.simLineDetected === 1;
  })()`, 'template took off and began following the line');
  await invoke('setSimLineLab', JSON.stringify([5, 12, -20, 20, -20, 20]));
  await check(`(() => {
    const { readings, simCommand } = ${readLatest};
    return readings.viewAlt >= 0.99 && readings.simSpeed === 0 && readings.simLineDetected === 0
      && /Line lost|丢失线路/.test(simCommand);
  })()`, 'missing the line stops forward flight without descending');
  const hoverY = await evaluate(`(${readLatest}).readings.viewY`);
  await sleep(400);
  assert.ok(Math.abs(await evaluate(`(${readLatest}).readings.viewY`) - hoverY) < 0.03);
  await invoke('setSimLineLab', JSON.stringify(blackLinePreset));
  await check(`(${readLatest}).readings.viewY > ${hoverY + 0.2}`, 'line recovery resumes forward flight');
  await check(`!eduTest.lastState().simulating && (() => {
    const { readings } = ${readLatest};
    return readings.viewAlt === 0 && readings.viewY >= 2.49;
  })()`, 'template reached the end of the line and landed');
  assert.deepEqual(await evaluate('eduTest.frames'), []);
  await invoke('simTimeScale', '1');
  console.log('PASS the Web line-following template takes off, hovers on line loss, resumes and lands');

  const fixture = {
    blocks: {
      languageVersion: 0,
      blocks: [
        { type: 'drone_sensor_voltage', id: 'voltage', x: 45, y: 65 },
        {
          type: 'drone_when_run_clicked', id: 'run', x: 150, y: 160,
          next: {
            block: {
              type: 'drone_wait', id: 'wait',
              inputs: { DURATION: { shadow: { type: 'math_number', id: 'duration', fields: { NUM: 0.15 } } } },
            },
          },
        },
      ],
    },
  };
  await open(fixture);
  await check('eduTest.lastState().sensors.some(s => s.key === "voltage")', 'legacy JSON loaded');
  await capture('desktop');
  await invoke('save');
  await check('eduTest.downloads.length === 1', 'JSON download started');
  const saved = JSON.parse(await evaluate('eduTest.downloads[0].data'));
  assert.deepEqual(saved.blocks.blocks.map(block => block.type).sort(), ['drone_sensor_voltage', 'drone_when_run_clicked']);

  await evaluate('eduTest.nextFile = "{ broken json"');
  await invoke('open');
  await check(statusContains('文件|JSON'), 'bad JSON reported');
  assert.equal(await evaluate('eduTest.lastState().sensors.length'), 1);
  await invoke('language', 'en-US');
  await check('eduTest.lastState().sensors[0].name.includes("Voltage")', 'English sensor label');
  assert.ok(await evaluate('eduTest.host.textContent.includes("Events")'));
  console.log('PASS legacy JSON import/export, bad JSON rollback and language switch');

  await evaluate('eduTest.cancelScan = true');
  await invoke('scan');
  await check(statusContains('no PZ device'), 'scan cancellation');
  await evaluate('eduTest.cancelScan = false');
  await invoke('scan');
  await check('eduTest.lastState().devices.some(d => d.name === "PZ-Simulator")', 'PZ scan');
  await invoke('connect', 'pz-simulator');
  await check('eduTest.lastState().connected === "PZ-Simulator"', 'PZ connected');
  await clickAt(await blockPosition('voltage'));
  await check('eduTest.lastState().readings.voltage === 3.9375', 'fragmented sensor response');
  await evaluate('eduTest.sendFirmwareSensorFrame()');
  await check(
    'eduTest.lastState().readings.voltage === 4.125 && eduTest.lastState().readings.qrCodeId === 19 && eduTest.lastState().readings.offsetX === -2.5 && eduTest.lastState().readings.offsetY === 8.75',
    'fragmented 72-byte firmware sensor response',
  );

  const start = await evaluate('eduTest.events.length');
  await invoke('run');
  await check(statusContains('program.*complete', start), 'wait program ran');
  assert.equal(await evaluate('eduTest.lastState().executing'), false);

  const program = structuredClone(fixture);
  const root = program.blocks.blocks.find(block => block.id === 'run');
  program.variables = [{ name: 'Seconds', id: 'seconds' }];
  root.next.block = {
    type: 'variables_set',
    id: 'set-seconds',
    fields: { VAR: { id: 'seconds' } },
    inputs: { VALUE: { block: { type: 'math_number', fields: { NUM: 0.04 } } } },
    next: {
      block: { type: 'procedures_callnoreturn', id: 'call', extraState: { name: 'Routine' } },
    },
  };
  program.blocks.blocks.push({
    type: 'procedures_defnoreturn', id: 'routine', x: 420, y: 160, fields: { NAME: 'Routine' },
    inputs: {
      STACK: {
        block: {
          type: 'controls_repeat_ext', id: 'repeat',
          inputs: {
            TIMES: { shadow: { type: 'math_number', fields: { NUM: 2 } } },
            DO: {
              block: {
                type: 'drone_wait',
                inputs: { DURATION: { block: { type: 'variables_get', fields: { VAR: { id: 'seconds' } } } } },
              },
            },
          },
        },
      },
    },
  });
  await open(program);
  await check('!!eduTest.host.querySelector(\'[data-id="routine"]\')', 'procedure imported');
  const procedureStart = await evaluate('eduTest.events.length');
  await invoke('run');
  await check(statusContains('program.*complete', procedureStart), 'procedure, variable and repeat ran');
  assert.equal(await evaluate('eduTest.lastState().executing'), false);

  root.next.block = {
    type: 'controls_whileUntil', id: 'forever',
    fields: { MODE: 'WHILE' },
    inputs: { BOOL: { block: { type: 'logic_boolean', fields: { BOOL: 'TRUE' } } } },
  };
  await open(program);
  await check('!!eduTest.host.querySelector(\'[data-id="forever"]\')', 'loop imported');
  await invoke('run');
  await check('eduTest.lastState().executing === true', 'loop running');
  await invoke('run');
  await check('eduTest.lastState().executing === false', 'running loop can be stopped');
  console.log('PASS procedure calls, variables, repeat blocks and stopping an active loop');

  await call('Emulation.setDeviceMetricsOverride', {
    width: 430, height: 780, deviceScaleFactor: 1, mobile: false,
  });
  await check(
    'eduTest.host.getBoundingClientRect().width > 350 && eduTest.host.getBoundingClientRect().width < 430 && !!eduTest.host.querySelector(\'[data-id="forever"]\')',
    'compact layout retains the editor and workspace',
  );
  await capture('compact');
  await call('Emulation.clearDeviceMetricsOverride');

  const commandProgram = structuredClone(fixture);
  const commandRoot = commandProgram.blocks.blocks[1];
  commandRoot.next.block = {
    type: 'drone_take_off', id: 'takeoff', next: {
      block: {
        type: 'drone_fly_direction', id: 'move', fields: { DIRECTION: 'forward' }, next: {
          block: { type: 'drone_land_drone', id: 'land' },
        },
      },
    },
  };
  commandProgram.blocks.blocks.push(
    {
      type: 'drone_when_clicked', id: 'photo-event', x: 430, y: 60,
      next: { block: { type: 'drone_take_photo_save_c_drive', id: 'photo' } },
    },
    {
      type: 'drone_when_key_pressed', id: 'key-event', x: 430, y: 180, fields: { KEY: 'a' },
      next: { block: { type: 'drone_wait', id: 'key-wait' } },
    },
  );
  await open(commandProgram);
  await check('!!eduTest.host.querySelector(\'[data-id="photo-event"]\')', 'command program imported');
  const flightStart = await evaluate('eduTest.events.length');
  await invoke('run');
  await check(statusContains('program.*complete', flightStart), 'simulated flight returned both ACK stages');
  assert.deepEqual(await evaluate('eduTest.frames.map(frame => frame[2]).filter(code => [0x22, 0x23, 0x2f].includes(code))'), [0x22, 0x23, 0x2f]);
  await clickAt(await blockPosition('photo-event'));
  await check('eduTest.downloads.some(file => file.type === "image/jpeg")', 'photo fragments downloaded');
  assert.ok(await evaluate('eduTest.frames.some(frame => frame[2] === 0x2d && frame[4] === 0)'));
  const keyStart = await evaluate('eduTest.events.length');
  await evaluate('document.dispatchEvent(new KeyboardEvent("keydown", { key: "a", bubbles: true }))');
  await check(statusContains('按下按键|key pressed', keyStart), 'keyboard event ran');
  await check('eduTest.lastState().executing === false', 'keyboard event completed');
  console.log('PASS simulated two-stage flight ACKs, click and keyboard events, and photo transfer');

  await invoke('emergencyStop');
  await check('eduTest.frames.some(frame => frame[2] === 0xf4)', 'emergency stop command');
  await evaluate('eduTest.dropConnection()');
  await check('eduTest.lastState().connected === null', 'unexpected disconnect');
  await invoke('clear');
  await check('eduTest.lastState().sensors.length === 0', 'clear workspace');
  assert.deepEqual(failures, []);
  console.log('PASS simulated BLE scan, connect, receive, program, emergency stop, disconnect and clear');
} finally {
  socket?.close();
  const exited = once(processHandle, 'exit').catch(() => {});
  processHandle.kill();
  await Promise.race([exited, sleep(1500)]);
  await rm(profile, { recursive: true, force: true, maxRetries: 3, retryDelay: 200 }).catch(() => {});
}
