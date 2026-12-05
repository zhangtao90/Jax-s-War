# Jax's War

一款使用 Godot 4.6.3 开发的 PICO 混合现实战术射击游戏。带领兔侦察员 Jax 穿过守卫据点，活着抵达撤离区。

预设关卡包含沙漠、雨林和雪山三张 50 × 50 游戏米的战区。实景扫描模式在 PICO 设备本机读取房间网格，生成地形、街区、楼梯和撤离路线。两种模式都支持简单 / 地狱难度、移动、瞄准射击、换弹、蹲伏和冲刺。

![Jax's War](release-materials/images/poster-wide-2560x1440.jpg)

## 获取 APK

正式 APK 将通过本仓库的 [GitHub Releases](https://github.com/zhangtao90/Jax-s-War/releases) 提供。当前源码准备版本为 `1.0.0`；尚未发布 Release 时，该页面没有安装包。

头显版面向支持当前 PICO 空间网格扩展的 Swan 设备；普通 Android 手机不能代替头显运行。预设关卡使用持续 VST 透视背景，实景扫描模式需要系统空间数据授权。其它 PICO 型号尚未验证。

## PC 试玩

安装 [Godot 4.6.3 Standard](https://godotengine.org/download/archive/4.6.3-stable/)，打开根目录的 `project.godot`，按 F5。Linux 也可执行：

```bash
GODOT_BIN=/path/to/godot bash tools/play_pc.sh
```

PC 与头显共用关卡和任务逻辑。PC 实景扫描模式使用固定的人工测试地形，仓库不包含真实房间扫描。

| 输入 | 操作 |
|---|---|
| WASD | 按当前镜头方向移动 |
| 按住鼠标右键 | 瞄准光标命中的场景表面 |
| 鼠标左键 | 射击；按住连发 |
| R | 换弹，空弹匣自动换弹 |
| C / Shift | 切换蹲伏 / 冲刺 |
| 方向键、滚轮 | 调整观察相机 |
| Home | 重置相机 |
| Esc / F5 / F6 | 返回、重开、实景扫描选择 |
| M | 开关背景音乐 |

无需消灭全部守卫。地狱难度增加听觉、同伙通报、分散搜索和试射机制。

## 头显操作

左摇杆控制移动，右手柄射线选择菜单并瞄准；右扳机射击。游戏内提供手柄操作图。

实景扫描模式先确认数据用途，再按系统提示授权。右 A 固化并计算地形；双击右扳机打开主题选择；场景生成后再次双击右扳机开始任务。左菜单键逐级返回。

## 构建与说明

- [Android 构建与 APK 签名](docs/building.md)
- [隐私与本地数据](docs/privacy.md)
- [资产来源与第三方许可](docs/credits.md)
- [Godot Android Vulkan 修复](android/godot-vulkan-fix/README.md)

本项目用 Godot 开发。在 Vibe Lab 作为作品展示，并通过 GitHub Release 提供 APK 获取方式；Vibe Lab 的直接体验 / 云端构建不适用于本项目。发布入口说明见 [PICO 官方指南](https://developer-cn.picoxr.com/document/distribute/upload-to-vibelab/)。

源码和游戏资源的许可分别说明于 [LICENSE](LICENSE)；公开仓库不代表全部资源均为开源许可。
