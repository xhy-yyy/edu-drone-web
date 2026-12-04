# EDU 小飞机（上位机 + 飞控源码）

本仓库仅包含源码，分为两个目录：

- `drone_edu_flutter/` — 跨平台积木编程上位机源码（Flutter + Blockly 12.2.0，支持 Web / Windows / Android）
- `acfly-edu-firmware/` — ACFly EDU 飞控源码（Keil MDK `ACFly.uvprojx`，STM32H743）

## 上位机运行与构建

进入 `drone_edu_flutter/` 目录执行（Windows 建议放在较短英文路径）：

```powershell
cd drone_edu_flutter
flutter pub get

# Web
flutter run -d chrome
flutter build web --release --no-web-resources-cdn

# Windows
flutter run -d windows
flutter build windows --release

# Android
flutter run -d <android-device-id>
flutter build apk --debug
```

修改 `drone_edu_flutter/editor/src/` 后重新打包并验证：

```powershell
cd drone_edu_flutter
npm --prefix editor ci
npm --prefix editor run build
npm --prefix editor test
flutter analyze
flutter test
```

## 飞控编译

使用 Keil MDK-ARM 打开 `acfly-edu-firmware/ACFly.uvprojx` 编译。
