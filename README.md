# Codex 额度胶囊

一个轻量的 macOS 桌面悬浮窗，显示 Codex 本周剩余额度。

| 版本 | 桌面外观 | 下载 |
| --- | --- | --- |
| 椭圆版 v1.2.0 | 112 × 112 的正圆，百分比居中，外圈显示剩余额度。鼠标移入后圆面和边缘变亮。 | [下载椭圆版 ZIP](https://github.com/lebronfzc/Codex-Quota-Capsule/releases/download/v1.2.0/Codex-Quota-Capsule-v1.2.0-oval.zip) |
| 横版 v1.1.1 | 260 × 54 的长条，带 Codex 图标、PLUS 标识和底部进度条。 | [下载横版 ZIP](https://github.com/lebronfzc/Codex-Quota-Capsule/releases/download/v1.1.1/Codex-Quota-Capsule-v1.1.1-horizontal.zip) |

## 安装与使用

支持 macOS 13 及以上版本，兼容 Apple 芯片和 Intel 芯片。下载所选版本的 ZIP，解压后双击应用。切换版本前，先右键退出正在运行的胶囊。

- 拖动胶囊可移动位置。
- 单击可查看额度重置时间，约 3 秒后自动恢复显示百分比。
- 右键可退出应用。

胶囊每 10 秒检查本机 Codex 会话记录中的额度信息。Codex 写入新记录后，显示的剩余额度会随之更新。

## 自行编译

安装 Apple Command Line Tools 后运行 `./build.sh`。默认分支对应椭圆版，横版源码位于 `v1.1.1` 标签。

## 许可证

MIT
