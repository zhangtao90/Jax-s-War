# 独立构建

Godot 项目根目录就是仓库根目录。完整运行资源已提交；不需要下载私有开发资料或另一个项目。以下 Android 构建脚本面向 Linux x86_64。

## 工具链

1. 安装 Godot 4.6.3 Standard 及匹配的官方 Android 导出模板。
2. 安装 JDK 17、Python 3（带 venv / pip）、Git、C++ 编译器、ripgrep。
3. 通过 Android SDK Manager 安装 `platform-tools`、`platforms;android-36`、`build-tools;36.1.0`、`ndk;29.0.14206865` 和 command-line tools。
4. 设置环境变量，然后准备公开、固定版本的原生依赖：

```bash
export GODOT_BIN=/absolute/path/to/godot
export JAVA_HOME=/absolute/path/to/jdk-17
export ANDROID_HOME=/absolute/path/to/android-sdk
python3 tools/setup_native.py
```

`setup_native.py` 从公开 GitHub 仓库获取 godot-cpp 和 OpenXR-SDK，并校验固定 commit；SCons 固定为 `4.11.1`。版本记录在根目录 `dependencies.json`。默认依赖目录为 `.toolchain/`，已排除 Git；可设置 `SWAN_TOOLCHAIN_DIR` 覆盖。若 pip 下载缓慢，可按本地网络配置 `PIP_INDEX_URL`。

官方模板默认读取 `~/.local/share/godot/export_templates/4.6.3.stable/`，可用 `GODOT_EXPORT_TEMPLATES_DIR` 指向匹配版本的模板目录。仓库的 Vulkan 修复 AAR 经 SHA-256 校验后替换 Gradle 模板中的对应 Godot 库；完整源补丁和引擎许可一并提供。

## 检查与测试包

```bash
bash tools/check_release.sh
SWAN_BUILD_MODE=debug bash tools/build_swan.sh
```

debug 输出为 `builds/swan/jaxs-war-swan-debug.apk`，用于开发测试。构建时自动编译空间网格桥接、导入资源、检查骨骼绑定和 Android manifest。

## 正式可安装 APK

外部下载的 APK 必须自行签名。发布密钥由创作者管理，存放在仓库外；升级同一应用须使用同一个密钥。通过以下 Godot 支持的环境变量配置：

```bash
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH=/outside/repository/release.jks
export GODOT_ANDROID_KEYSTORE_RELEASE_USER=release_alias
# 在本地安全设置 GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD，勿提交凭据。
SWAN_BUILD_MODE=release bash tools/build_swan.sh
```

默认输出 `builds/swan/jaxs-war-swan.apk`。可用 Android SDK 的 `apksigner verify --verbose` 验证签名。

未设置三个签名变量时，release 构建输出 `jaxs-war-vibelab-unsigned.apk`，仅作中间产物；它不能直接安装，也不能作为 GitHub Release 下载包。Godot 项目的外部 APK 不由 Vibe Lab 代签。

包名为 `com.swanvibe.dustoutpost`，版本 `1.0.1`，minSdk 29、targetSdk 36、仅 arm64-v8a。不同签名的旧 debug 包不能直接升级为正式包；首次切换签名时，需要自行卸载旧测试包后安装，卸载会清除应用本地设置。

## 指定设备安装

先用 `adb devices -l` 核实要操作的头显，再明确填写序列号：

```bash
adb -s YOUR_DEVICE_SERIAL install -r builds/swan/jaxs-war-swan.apk
adb -s YOUR_DEVICE_SERIAL shell am start -W \
  -n com.swanvibe.dustoutpost/com.godot.game.GodotAppLauncher
```

预设关卡需要 OpenXR 和 VST；房间扫描另外使用 PICO Spatial Data 权限。Godot 无法在普通手机或不支持当前厂商扩展的设备上提供同等扫描功能。

## GitHub / Vibe Lab

将源码推送到 GitHub；签名 APK 与 SHA-256 文本作为 GitHub Release 附件上传，勿把约 125 MB 的 APK 放进 Git 历史。Vibe Lab 表单填写公开仓库 URL、实际推送后的 40 位 commit SHA、`godot` 技术栈和 Release 下载链接。主要 AI 模型、内容标签与发布协议由创作者按实际情况填写。
