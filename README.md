# 轻地铁 · Android

基于 Flutter 与 Android 系统 WebView。此移植以
[iOS native-26h 的 26C33](https://github.com/Andy-transport/Subway-Lite/commit/8f12a0dc13d9fabef303928cea9db70e85c8a35d)
为基准；打包默认锁定该 Git 提交，不从可变的 `test/structure` 取核心代码。

- **国内可用方向**：直接安装 APK，不要求 Google 账号、Google 地图、Google Play 商店或 Google Play 服务。附近站使用 Android 系统 LocationManager；需要系统定位和用户授权。
- **离线**：共用 iOS 的站点和路由核心，内置 51 份城市线网 SVG、74 张列车图及北京全天时刻表。部分规划图、实时简报等内容仍可能联网；不把“离线核心”称为“所有数据永不联网”。
- **导航**：乘车、线网地图、搜索、备忘录、设置。时刻表从搜索进入，线路详情可切换列表与通长。备忘录支持同城途经站、逐段查询和本地保存，暂未复刻 iOS 的固定线路等进阶选项。
- **液态玻璃**：设置 → 通用中的滑杆即时生效。Android 12+ 且非低内存、非地图页时尝试小范围折射；无硬件能力或开启减少动画／高对比度时使用静态半透明表面。不是 UIKit 的系统材质。
- **行程提示**：安卓标准本地行程通知，无推送服务；需授权。更新由运行中的网页引擎提供，系统挂起后不保证实时。
- **尚未对齐**：MapKit 的实景底图、iOS 灵动岛的系统呈现、Siri、Watch 版，以及全部 Swift 原生界面。需要在无 GMS 的实体机检查定位、手势和长时间运行表现。

## 构建和验证

GitHub Actions 的 **Build Android APK** 使用 Flutter 3.50.1 与 Java 21。
本地需另行安装 Android SDK（平台 36）、该版本 Flutter 及 Python 3：

```bash
bash tools/scaffold_android.sh
bash tools/prepare_web.sh
flutter pub get
flutter analyze
flutter build apk --debug --target-platform android-arm64
```

预览 APK 使用本地调试签名，不能覆盖不同签名的旧版。发布用的签名由仓库
现有 CI 管理，不随源码或测试 APK 交付。

网页核心离线冒烟测试（非 Android 真机）：

```bash
CHROMIUM_PATH=/path/to/chromium python tests/android_web_smoke.py
```
