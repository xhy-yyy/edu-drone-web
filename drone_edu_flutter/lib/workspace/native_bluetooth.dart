import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

class NativeBluetooth {
  NativeBluetooth(this.emit, {this.onPermissionChanged})
    : _manager = CentralManager() {
    _connections = _manager.connectionStateChanged.listen((event) {
      final active = _peripheral;
      if (active?.uuid != event.peripheral.uuid ||
          event.state != ConnectionState.disconnected) {
        return;
      }
      _peripheral = null;
      _characteristic = null;
      _maxWriteLength = _defaultWriteLength;
      emit({'type': 'disconnect', 'id': event.peripheral.uuid.toString()});
    });
    _notifications = _manager.characteristicNotified.listen((event) {
      if (event.peripheral.uuid != _peripheral?.uuid ||
          event.characteristic.uuid != _characteristic?.uuid) {
        return;
      }
      emit({
        'type': 'packet',
        'id': event.peripheral.uuid.toString(),
        'bytes': event.value,
      });
    });
    if (Platform.isAndroid || Platform.isWindows) {
      _mtuChanges = _manager.mtuChanged.listen((event) {
        if (event.peripheral.uuid != _peripheral?.uuid) return;
        _maxWriteLength = (event.mtu - 3).clamp(_defaultWriteLength, 512);
      });
    }
  }

  final void Function(Map<String, Object>) emit;
  final void Function(bool denied)? onPermissionChanged;
  final CentralManager _manager;
  final _closed = Completer<void>();
  final _discovered = <String, Peripheral>{};
  late final StreamSubscription<PeripheralConnectionStateChangedEventArgs>
  _connections;
  late final StreamSubscription<GATTCharacteristicNotifiedEventArgs>
  _notifications;
  StreamSubscription<PeripheralMTUChangedEventArgs>? _mtuChanges;
  Peripheral? _peripheral;
  GATTCharacteristic? _characteristic;
  bool _scanning = false;
  int _maxWriteLength = _defaultWriteLength;

  static const _defaultWriteLength = 20;
  static const _preferredAndroidMtu = 512;
  static final _serviceId = UUID.short(0xfff0);
  static final _characteristicId = UUID.short(0xff01);

  Future<void> openAppSettings() async {
    if (Platform.isAndroid) {
      await _manager.showAppSettings();
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', 'ms-settings:bluetooth']);
    }
  }

  Future<void> _requireBluetooth() async {
    var state = _manager.state;
    if (state == BluetoothLowEnergyState.unknown) {
      try {
        state = await _manager.stateChanged
            .map((event) => event.state)
            .firstWhere((state) => state != BluetoothLowEnergyState.unknown)
            .timeout(const Duration(seconds: 5));
      } on TimeoutException {
        state = _manager.state;
      }
    }

    if (Platform.isAndroid && state == BluetoothLowEnergyState.unauthorized) {
      final granted = await _manager.authorize();
      if (!granted) {
        onPermissionChanged?.call(true);
        throw StateError(
          '蓝牙权限被拒绝，请在系统应用设置中允许“附近设备”（Android 11 及以下需允许定位权限）。',
        );
      }
      onPermissionChanged?.call(false);
      state = _manager.state;
      if (state == BluetoothLowEnergyState.unauthorized ||
          state == BluetoothLowEnergyState.unknown) {
        // On Android, CentralManagerImpl refreshes state on Activity resume;
        // wait briefly without failing if the ROM did not pause/resume.
        try {
          state = await _manager.stateChanged
              .map((event) => event.state)
              .firstWhere(
                (next) =>
                    next == BluetoothLowEnergyState.poweredOn ||
                    next == BluetoothLowEnergyState.poweredOff ||
                    next == BluetoothLowEnergyState.unsupported,
              )
              .timeout(const Duration(seconds: 2));
        } on TimeoutException {
          state = _manager.state;
        }
      }
      // Permission was just granted, allow proceeding if adapter state has not
      // emitted yet on some Android ROMs.
      if (state == BluetoothLowEnergyState.unauthorized) {
        return;
      }
    }

    switch (state) {
      case BluetoothLowEnergyState.poweredOn:
        onPermissionChanged?.call(false);
        return;
      case BluetoothLowEnergyState.poweredOff:
        throw StateError('手机或电脑蓝牙未开启，请先打开系统蓝牙。');
      case BluetoothLowEnergyState.unauthorized:
        onPermissionChanged?.call(true);
        throw StateError('缺少蓝牙权限，请在系统设置中开启权限后重试。');
      case BluetoothLowEnergyState.unsupported:
        throw StateError('当前设备不支持低功耗蓝牙 (BLE)。');
      case BluetoothLowEnergyState.unknown:
        throw StateError('无法获取蓝牙状态，请确认系统蓝牙已开启后重试。');
    }
  }

  Future<void> _stopDiscoveryIfNeeded() async {
    if (!_scanning) return;
    _scanning = false;
    try {
      await _manager.stopDiscovery();
    } catch (_) {
      // Ignore stopDiscovery errors when adapter state changed mid-scan.
    }
  }

  Future<List<Map<String, String>>> scan() async {
    await _requireBluetooth();
    if (_closed.isCompleted) return [];
    await _stopDiscoveryIfNeeded();

    final names = <String, String>{};
    final activeId = _peripheral?.uuid.toString();
    _discovered.removeWhere((id, _) => id != activeId);

    final subscription = _manager.discovered.listen((event) {
      final id = event.peripheral.uuid.toString();
      final name = event.advertisement.name?.trim();
      if (name != null && name.startsWith('PZ-')) {
        names[id] = name;
        _discovered[id] = event.peripheral;
      }
    });
    try {
      await _manager.startDiscovery();
      _scanning = true;
      await Future.any([
        _closed.future,
        Future<void>.delayed(const Duration(seconds: 5)),
      ]);
      return [
        for (final entry in names.entries)
          {'id': entry.key, 'name': entry.value},
      ];
    } finally {
      await subscription.cancel();
      await _stopDiscoveryIfNeeded();
    }
  }

  Future<void> connect(String id) async {
    await _requireBluetooth();
    // Stop scanning before GATT connect to avoid Android status 133 failures.
    await _stopDiscoveryIfNeeded();

    final peripheral = _discovered[id];
    if (_closed.isCompleted || peripheral == null || _peripheral != null) {
      throw StateError('请先重新搜索 PZ 无人机后再连接。');
    }
    _peripheral = peripheral;
    _maxWriteLength = _defaultWriteLength;
    try {
      await _manager.connect(peripheral).timeout(const Duration(seconds: 20));
      if (Platform.isAndroid) {
        try {
          await _manager
              .requestMTU(peripheral, mtu: _preferredAndroidMtu)
              .timeout(const Duration(seconds: 3));
        } catch (_) {
          // Some BLE modules reject MTU negotiation; continue with default MTU.
        }
      }
      final services = await _manager
          .discoverGATT(peripheral)
          .timeout(const Duration(seconds: 15));
      final candidates = services
          .where((service) => service.uuid == _serviceId)
          .expand((service) => service.characteristics)
          .where((characteristic) => characteristic.uuid == _characteristicId);
      final characteristic = candidates.firstOrNull;
      if (_peripheral?.uuid != peripheral.uuid || characteristic == null) {
        throw StateError('未找到无人机蓝牙数据通道 (0xFFF0 / 0xFF01)。');
      }
      _characteristic = characteristic;
      await _refreshMaxWriteLength(peripheral, characteristic);
    } catch (_) {
      try {
        await disconnect();
      } catch (_) {
        // Preserve the original connection error for the UI.
      }
      rethrow;
    }
  }

  GATTCharacteristicWriteType _writeTypeFor(GATTCharacteristic characteristic) {
    if (characteristic.properties.contains(
      GATTCharacteristicProperty.writeWithoutResponse,
    )) {
      return GATTCharacteristicWriteType.withoutResponse;
    }
    if (characteristic.properties.contains(GATTCharacteristicProperty.write)) {
      return GATTCharacteristicWriteType.withResponse;
    }
    return GATTCharacteristicWriteType.withoutResponse;
  }

  Future<void> _refreshMaxWriteLength(
    Peripheral peripheral,
    GATTCharacteristic characteristic,
  ) async {
    try {
      final maxLen = await _manager
          .getMaximumWriteLength(peripheral, type: _writeTypeFor(characteristic))
          .timeout(const Duration(seconds: 3));
      if (maxLen >= _defaultWriteLength) {
        _maxWriteLength = maxLen;
      }
    } catch (_) {
      _maxWriteLength = _defaultWriteLength;
    }
  }

  Future<void> notifications(bool enabled) async {
    final (peripheral, characteristic) = _channel();
    await _manager
        .setCharacteristicNotifyState(
          peripheral,
          characteristic,
          state: enabled,
        )
        .timeout(const Duration(seconds: 8));
  }

  Future<void> write(Uint8List bytes) async {
    final (peripheral, characteristic) = _channel();
    final type = _writeTypeFor(characteristic);
    final chunkSize = _maxWriteLength >= _defaultWriteLength
        ? _maxWriteLength
        : _defaultWriteLength;
    if (bytes.length <= chunkSize) {
      await _manager
          .writeCharacteristic(
            peripheral,
            characteristic,
            value: bytes,
            type: type,
          )
          .timeout(const Duration(seconds: 8));
      return;
    }
    for (var offset = 0; offset < bytes.length; offset += chunkSize) {
      final end = (offset + chunkSize).clamp(0, bytes.length);
      final chunk = Uint8List.sublistView(bytes, offset, end);
      await _manager
          .writeCharacteristic(
            peripheral,
            characteristic,
            value: chunk,
            type: type,
          )
          .timeout(const Duration(seconds: 8));
    }
  }

  (Peripheral, GATTCharacteristic) _channel() {
    final peripheral = _peripheral;
    final characteristic = _characteristic;
    if (peripheral == null || characteristic == null) {
      throw StateError('无人机蓝牙连接已断开。');
    }
    return (peripheral, characteristic);
  }

  Future<void> disconnect() async {
    final peripheral = _peripheral;
    _peripheral = null;
    _characteristic = null;
    _maxWriteLength = _defaultWriteLength;
    if (peripheral != null) {
      await _manager.disconnect(peripheral).timeout(const Duration(seconds: 8));
    }
  }

  Future<void> dispose() async {
    if (!_closed.isCompleted) {
      _closed.complete();
    }
    await _stopDiscoveryIfNeeded();
    await _mtuChanges?.cancel();
    await _connections.cancel();
    await _notifications.cancel();
    try {
      await disconnect();
    } catch (_) {
      // Best-effort disconnect on teardown.
    }
  }
}
