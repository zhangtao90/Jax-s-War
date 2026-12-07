# 资产来源与许可

## 游戏内容

关卡布局、交互、角色绑定与动画适配、程序化守卫、植被、游戏图标和自制音效属于本项目制作内容。兔身和卡宾枪使用创作者提供的 AI Studio 辅助模型；兔身的四张输入参考图由创作者独立绘制。菜单与结算使用创作者提供的高精度兔子模型。生成来源和权利确认材料由创作者保存在本地。

仓库提供当前游戏使用的成品 GLB、贴图和音频，不包含未采用的模型候选、私人签署材料或真实房间数据。未另行标注的项目内容保留权利。

## 音频

菜单、沙漠、雨林和雪山使用创作者提供的四首独立配乐。敌人使用 22 句英语战斗语音，每句包含中距离与远距离版本；完整台词及触发语义见 [`台词索引.tsv`](../assets/audio/voice/台词索引.tsv)。这些音频的生成或录制记录与发布权利证明由创作者在仓库外归档。

枪声、脚步、冲击、换弹、消声手枪、结算音效以及开场的直升机、风声和雪地摩托音效为本项目制作内容。

## 贴图与字体

- 地面 / 墙面贴图来自 Poly Haven 的 [Gravelly Sand](https://polyhaven.com/a/gravelly_sand) 和 [Yellow Plaster 02](https://polyhaven.com/a/yellow_plaster_02)，均为 CC0。
- `assets/fonts/swan_chinese.ttf` 是未修改、仅改文件名的 Droid Sans Fallback。字体由 Google 提供，Apache-2.0 许可，来源为 Debian 的 `fonts-droid-fallback`。原始版权声明见 [Droid-font-copyright.txt](../licenses/Droid-font-copyright.txt)，完整许可见 [Apache-2.0.txt](../licenses/Apache-2.0.txt)。字体 SHA-256 为 `acb6440a713d880a13a21b468ba7cd43f5a2b2934972e51be791c880730777b8`。

## 引擎和空间网格桥接

Godot Engine 为 MIT 许可，见 [Godot-MIT.txt](../licenses/Godot-MIT.txt)、[作者列表](../licenses/Godot-AUTHORS.md) 和 [引擎第三方组件说明](../licenses/Godot-third-party.txt)。仓库中 Android AAR 包含修复后的 Godot 4.6.3；补丁和重建说明位于 `android/godot-vulkan-fix/`。

空间网格桥接使用 godot-cpp 10.0.0-stable（MIT）和 Khronos OpenXR-SDK 1.1.63 的头文件（Apache-2.0 OR MIT，桥接选用 MIT）。头文件归属和完整 MIT 文本见 [桥接说明](../native/swan_mesh/THIRD_PARTY_NOTICES.txt)，另提供 [godot-cpp 许可](../licenses/godot-cpp-MIT.md) 与 [OpenXR SDK 仓库默认许可](../licenses/OpenXR-SDK-Apache-2.0.txt)。仓库带有 Linux x86_64 与 Android arm64 成品桥接库，同时提供重建源代码。
