# 资产来源与许可

## 游戏内容

关卡布局、交互、角色绑定与动画适配、程序化守卫、植被、游戏图标和自制音效属于本项目制作内容。兔身和卡宾枪使用创作者提供的 AI Studio 辅助模型；兔身的四张输入参考图由创作者独立绘制。生成来源和权利确认材料由创作者保存在本地。

仓库提供当前游戏使用的成品 GLB、贴图和音频，不包含未采用的模型候选、私人签署材料或真实房间数据。未另行标注的项目内容保留权利。

## 音频

配乐《The Wire at Dawn》为本项目编排的 80 秒循环，使用 S. Christian Collins 的 [GeneralUser GS](https://github.com/mrbumpy409/GeneralUser-GS) 音色和 FluidSynth 离线渲染。遵循 [GeneralUser GS 音色许可](https://github.com/mrbumpy409/GeneralUser-GS/blob/main/documentation/LICENSE.txt)。仓库提供混音后的 Ogg，不分发音色库。

英语接敌 / 搜索录音归属 vortexxian 和 Unvanquished 团队，按 CC BY-SA 4.0 使用；受伤 / 倒下录音来自 Tremulous / Unvanquished，Chris McCarthy 配音，按 CC BY-SA 2.5 使用。处理包括裁去静音、单声道转换、淡入淡出、轻微饱和及电平调整；改编录音仍按各自原许可提供。

完整原文件名、固定源版本、归属和许可链接见 [voice/credits.txt](../assets/audio/voice/credits.txt)。该说明随 APK 打包。枪声、脚步、冲击和换弹为自制音效。

## 贴图与字体

- 地面 / 墙面贴图来自 Poly Haven 的 [Gravelly Sand](https://polyhaven.com/a/gravelly_sand) 和 [Yellow Plaster 02](https://polyhaven.com/a/yellow_plaster_02)，均为 CC0。
- `assets/fonts/swan_chinese.ttf` 是未修改、仅改文件名的 Droid Sans Fallback。字体由 Google 提供，Apache-2.0 许可，来源为 Debian 的 `fonts-droid-fallback`。原始版权声明见 [Droid-font-copyright.txt](../licenses/Droid-font-copyright.txt)，完整许可见 [Apache-2.0.txt](../licenses/Apache-2.0.txt)。字体 SHA-256 为 `acb6440a713d880a13a21b468ba7cd43f5a2b2934972e51be791c880730777b8`。

## 引擎和空间网格桥接

Godot Engine 为 MIT 许可，见 [Godot-MIT.txt](../licenses/Godot-MIT.txt)、[作者列表](../licenses/Godot-AUTHORS.md) 和 [引擎第三方组件说明](../licenses/Godot-third-party.txt)。仓库中 Android AAR 包含修复后的 Godot 4.6.3；补丁和重建说明位于 `android/godot-vulkan-fix/`。

空间网格桥接使用 godot-cpp 10.0.0-stable（MIT）和 Khronos OpenXR-SDK 1.1.63 的头文件（Apache-2.0 OR MIT，桥接选用 MIT）。头文件归属和完整 MIT 文本见 [桥接说明](../native/swan_mesh/THIRD_PARTY_NOTICES.txt)，另提供 [godot-cpp 许可](../licenses/godot-cpp-MIT.md) 与 [OpenXR SDK 仓库默认许可](../licenses/OpenXR-SDK-Apache-2.0.txt)。仓库带有 Linux x86_64 与 Android arm64 成品桥接库，同时提供重建源代码。
