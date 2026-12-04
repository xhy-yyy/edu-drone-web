import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

test('native Blockly bridge opens and saves files and relays BLE packets', async () => {
  const source = await readFile(new URL('../../web/editor/native.js', import.meta.url), 'utf8');
  const requests = [];
  const events = {};
  let platform;
  let editorAction;
  const window = {
    addEventListener(name, callback) { events[name] = callback; },
    droneEduEditor: {
      mount(element, emit, adapters) {
        assert.equal(element.id, 'editor');
        platform = adapters;
        emit('state');
        return { invoke(action, value) { editorAction = [action, value]; } };
      },
    },
  };
  const document = { getElementById: id => ({ id }) };
  class FileReader {
    readAsDataURL() {
      this.result = 'data:application/json;base64,e30=';
      this.onload();
    }
  }
  runInNewContext(source, { window, document, FileReader, EventTarget, Event, DataView, Uint8Array, console });
  const host = window.droneEduHost;
  host.start();
  assert.equal(platform, undefined);

  window.flutter_inappwebview = {
    async callHandler(channel, method, value) {
      requests.push({ channel, method, value });
      switch (method) {
        case 'scan': return { ok: true, value: [{ id: 'PZ1', name: 'PZ-Bridge' }] };
        case 'openFile': return { ok: true, value: '{}' };
        case 'saveFile': return { ok: true, value: true };
        default: return { ok: true };
      }
    },
  };
  events.flutterInAppWebViewPlatformReady();
  assert.equal(requests[0].channel, 'eduEvent');
  host.invoke('language', 'en-US');
  assert.deepEqual(editorAction, ['language', 'en-US']);
  assert.equal(await platform.pickFile(), '{}');
  assert.equal(await platform.download({}, 'workspace.json'), true);
  assert.equal(requests.find(request => request.method === 'saveFile').value.base64, 'e30=');

  const [device] = await platform.bluetooth.discover();
  assert.equal(device.name, 'PZ-Bridge');
  const gatt = await device.gatt.connect();
  const characteristic = await (await gatt.getPrimaryService()).getCharacteristic();
  await characteristic.startNotifications();
  let received;
  characteristic.addEventListener('characteristicvaluechanged', ({ target }) => {
    received = [...new Uint8Array(target.value.buffer)];
  });
  host.receive({ type: 'packet', id: 'PZ1', bytes: [0xaa, 0xfa, 0x71] });
  assert.deepEqual(received, [0xaa, 0xfa, 0x71]);
  await characteristic.writeValue(new Uint8Array([0xaa, 0xfa, 0x71]));
  assert.deepEqual(Array.from(requests.find(request => request.method === 'write').value), received);
  let disconnected = false;
  device.addEventListener('gattserverdisconnected', () => { disconnected = true; });
  host.receive({ type: 'disconnect', id: 'PZ1' });
  assert.equal(gatt.connected, false);
  assert.equal(disconnected, true);
});
