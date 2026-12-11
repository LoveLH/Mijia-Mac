# MijiaBar (Mijia-Mac)

**原生 macOS 菜单栏米家智能设备控制端**，采用 SwiftUI + AppKit 与 Apple Control Center 风格的 Liquid Glass 磨砂玻璃界面，底层通过本地 JSON-RPC 桥接复用 [`mijiaAPI`](https://pypi.org/project/mijiaAPI/)。

> A native macOS Menu Bar client for Xiaomi Mi Home (Mijia) with a Liquid Glass Control Center interface, powered by SwiftUI + AppKit and a local `mijiaAPI` 5.x JSON-RPC bridge.

---

## 功能特性

- **菜单栏常驻（`LSUIElement`）**：不占用底部 Dock，左键点击顶部菜单栏图标在正下方弹出液态玻璃浮窗，右键弹出快捷菜单，支持置顶与 `Esc` 逐层返回。
- **米家 APP 扫码登录**：内置原生 CoreImage 二维码生成，无需命令行扫码，登录状态直接持久化。
- **全品类 MIoT 设备控制**：自动读取云端设备 `spec_type`，卡片直接支持一键开关；点击卡片进入控制中心下钻详情页，自动渲染布尔开关、分段模式/多挡位矩阵按钮以及粗胶囊数值滑块（亮度、色温、延时关机等）。
- **多家庭 & 房间筛选**：支持多家庭切换与按房间快速筛选。
- **手动场景执行**：支持一键触发米家 APP「智能 - 手动控制」场景。
- **小爱音箱文字指令**：检测到小爱音箱后，底部自动出现指令输入框（支持多音箱切换）。

## 运行环境

- **系统**：macOS 14.0 (Sonoma) 及以上
- **编译工具**：Xcode 或 Xcode Command Line Tools（Swift 5.10+）
- **Python**：Python 3.10+（推荐使用 [`uv`](https://docs.astral.sh/uv/) 管理虚拟环境）

## 快速开始

```bash
git clone https://github.com/Tswatery/Mijia-Mac.git
cd Mijia-Mac

# 1. 创建 Python 虚拟环境并安装依赖
uv venv .venv
uv pip install --python .venv/bin/python -r backend/requirements.txt

# 2. 编译并打包为 MijiaBar.app
bash scripts/build_app.sh

# 3. 启动菜单栏应用
open build/MijiaBar.app
```

> 如需指定自定义 Python 解释器，可通过环境变量 `MIJIABAR_PYTHON=/path/to/python` 启动。

## 隐私与安全声明

- 本项目为非官方开源客户端，与小米及米家官方没有任何隶属关系。
- 登录凭据（`auth.json`）与设备规格缓存仅保存在本机 `~/.config/mijia-api/` 目录中，所有控制请求直接与米家云端交互，不经过任何第三方中转服务器。

## 致谢

- [`mijiaAPI`](https://pypi.org/project/mijiaAPI/)：提供米家云端登录与 MIoT 设备控制 SDK。
- [`MijiaDeck`](https://github.com/Songmanual/MijiaDeck)：Windows 桌面端米家控制方案与设备适配思路参考。

## License

[MIT](LICENSE)
