(() => {
  const devices = new Map();
  let session;
  let startRequested = false;

  async function call(method, payload = null) {
    const result = await window.flutter_inappwebview.callHandler('eduNative', method, payload);
    if (!result?.ok) throw new Error(result?.error || 'Platform bridge unavailable');
    return result.value;
  }

  function deviceFromRecord(record) {
    const { id, name } = record;
    const previous = devices.get(id);
    if (previous) return previous.device;

    const device = Object.assign(new EventTarget(), { id, name });
    const characteristic = Object.assign(new EventTarget(), {
      startNotifications: () => call('notifications', true),
      stopNotifications: () => call('notifications', false),
      writeValue: bytes => call('write', Array.from(bytes)),
    });
    const gatt = {
      connected: false,
      async connect() {
        await call('connect', id);
        this.connected = true;
        return this;
      },
      async getPrimaryService() {
        return { getCharacteristic: async () => characteristic };
      },
      async disconnect() {
        try {
          await call('disconnect');
        } finally {
          this.connected = false;
        }
      },
    };
    device.gatt = gatt;
    devices.set(id, { device, characteristic });
    return device;
  }

  async function discover() {
    const records = await call('scan');
    const ids = new Set(records.map(record => record.id));
    for (const [id, { device }] of devices) {
      if (!device.gatt.connected && !ids.has(id)) devices.delete(id);
    }
    return records.map(deviceFromRecord);
  }

  function download(blob, filename) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onerror = () => reject(reader.error);
      reader.onload = () => {
        const base64 = reader.result.split(',', 2)[1];
        call('saveFile', { filename, base64 }).then(resolve, reject);
      };
      reader.readAsDataURL(blob);
    });
  }

  let mountRetryTimer = null;

  function mountEditor() {
    if (!startRequested || session) return;
    if (!window.flutter_inappwebview?.callHandler || !window.droneEduEditor?.mount) {
      if (!mountRetryTimer && typeof setInterval === 'function') {
        let attempts = 0;
        mountRetryTimer = setInterval(() => {
          attempts++;
          if (session || attempts > 50) {
            clearInterval(mountRetryTimer);
            mountRetryTimer = null;
            return;
          }
          if (window.flutter_inappwebview?.callHandler && window.droneEduEditor?.mount) {
            clearInterval(mountRetryTimer);
            mountRetryTimer = null;
            mountEditor();
          }
        }, 100);
      }
      return;
    }
    try {
      session = window.droneEduEditor.mount(document.getElementById('editor'), data => {
        window.flutter_inappwebview.callHandler('eduEvent', data).catch(console.error);
      }, { bluetooth: { discover }, pickFile: () => call('openFile'), download });
    } catch (err) {
      console.error('EDU Blockly mount error:', err);
      const msg = String(err?.message || err);
      window.flutter_inappwebview.callHandler(
        'eduEvent',
        JSON.stringify({ event: 'error', message: msg }),
      ).catch(console.error);
    }
  }

  window.addEventListener('flutterInAppWebViewPlatformReady', mountEditor);
  window.droneEduHost = {
    start() {
      startRequested = true;
      mountEditor();
    },
    invoke(action, value) {
      session?.invoke(action, value);
    },
    receive(message) {
      const record = devices.get(message.id);
      if (!record) return;
      const { device, characteristic } = record;
      if (message.type === 'packet' && device.gatt.connected) {
        characteristic.value = new DataView(Uint8Array.from(message.bytes).buffer);
        characteristic.dispatchEvent(new Event('characteristicvaluechanged'));
      }
      if (message.type === 'disconnect' && device.gatt.connected) {
        device.gatt.connected = false;
        device.dispatchEvent(new Event('gattserverdisconnected'));
      }
    },
  };
})();
