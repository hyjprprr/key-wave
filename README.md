# KeyWave

KeyWave 是一个 Windows 平台的**光标水波纹美化工具**：常驻通知区域、没有前台窗口，在光标处渲染对桌面内容产生折射扭曲的水波纹，并在光标移动时留下约 10 厘米的水波尾迹。

- 主控：仓颉（消息循环、托盘、配置、鼠标钩子、效果状态机、平台辅助、安装/卸载）
- 渲染：`keywave_render.dll`（C++ / D3D11 像素着色器 + 分层窗口呈现）
- 安装包：仓颉安装器 + 小型原生自解压引导器（只负责解出安装器及其运行时 DLL）

## 功能

- 光标处**常驻水波纹**：静止时也按节奏持续扩散
- **折射扭曲**：波纹会扭曲下方的真实桌面内容，并带轻微 RGB 色散
- **水波尾迹**：快速移动时留下约 10cm（物理长度，按 DPI 换算）的尾迹，托盘可随时开关
- **频率随光标样式变化**：箭头 / 文本 / 手型 / 忙碌 / 十字 / 移动等样式有不同节奏，波速保持恒定
- **多显示器与混合 DPI**：每块屏独立覆盖层，尺寸按物理单位换算
- **HDR 自动降级**：检测到 HDR 输出时自动降低效果强度
- 托盘菜单即全部设置入口，配置持久化到 `%APPDATA%\KeyWave\config.json`
- 单实例、开机自启（当前用户登录启动项）
- 用户级安装/卸载：安装到 `%LOCALAPPDATA%\Programs\KeyWave`，无需管理员权限

## 构建

依赖（本机已验证的路径，可在 `build.bat` 中修改）：

- 仓颉 SDK 1.0.5（`CANGJIE_HOME=D:\tools\cangjie`）
- llvm-mingw（clang 22，`D:\tools\cangjie\mingw\llvm-mingw-20260602-ucrt-x86_64`）

```bat
build.bat                        :: 编译 renderer\keywave_render.dll 与仓颉主程序
pack.bat                         :: 产出便携版 dist\keywave.exe + 渲染/仓颉运行时 DLL
installer\build_installer.bat    :: 编译仓颉安装器并打包单文件 dist\KeyWaveSetup.exe
```

`installer\build_installer.bat` 会先刷新 `dist`，再用 windres 编入安装器资源，`cjpm` 构建仓颉安装器，最后用一个小型原生引导器把仓颉安装器与 `libcangjie-runtime.dll`、`libboundscheck.dll` 封装成单文件 `dist\KeyWaveSetup.exe`。Windows 上仓颉运行时没有可用的静态链接开关，因此这个引导器只做解压/启动，全部安装逻辑仍在仓颉侧。

构建要求 `PATH` 中包含仓颉 `bin`、`tools\bin`、运行时库目录、stdx（如需）以及 llvm-mingw 的 `bin`（`build.bat` 已处理）。运行时产物需要与 `keywave_render.dll` 同目录。

图标资源 `assets/keywave.ico`（多尺寸）由 `tools/build_icon.ps1` 从母版 PNG 生成，构建时通过 `renderer/keywave.rc` 编入主程序 exe，安装器、引导器与卸载器也各自嵌入同一图标。

`dist` 是自包含的便携目录，已包含 `keywave_render.dll`、`libcangjie-runtime.dll`、`libboundscheck.dll` 与 `d3dcompiler_47.dll`，运行时不需要仓颉 SDK 在 `PATH` 中。

## 安装

双击 `dist\KeyWaveSetup.exe` 即可安装到当前用户目录 `%LOCALAPPDATA%\Programs\KeyWave`，不会请求管理员权限，也不需要 UAC。安装器会创建开始菜单快捷方式，可选创建桌面快捷方式与开机自启。

卸载可以通过 Windows“设置 → 应用 → 已安装的应用”，或运行安装目录下的 `uninstall.exe`；卸载器会停止正在运行的 KeyWave，并清理快捷方式、自启项、卸载注册项与程序文件。安装包本身是单个 exe，内部已嵌入仓颉安装器、程序文件与全部运行时 DLL。


## 运行

双击 `dist\keywave.exe`（便携版，需同目录的 DLL，`dist` 已包含）或运行 `target\release\bin\main.exe`。程序不会显示窗口，只在通知区域出现图标。也可以运行 `dist\KeyWaveSetup.exe` 安装后再从开始菜单启动。

托盘右键菜单：

| 菜单项 | 说明 |
| --- | --- |
| 启用波纹 | 开关光标处的波纹 |
| 启用尾巴 | 开关移动尾迹（即时生效） |
| 波纹强度 | 轻 / 中 / 强 |
| 波纹频率 | 0.5x / 1x / 1.5x / 2x |
| 尾巴长度 | 5 / 10 / 15 cm |
| 开机自启 | 写入 `HKCU\...\Run`，登录后静默驻留托盘 |
| 关于 KeyWave | 版本与使用提示 |
| 退出 | 释放覆盖层并退出进程 |

## 架构要点

```
鼠标（WH_MOUSE_LL 钩子，8ms 轮询兜底）
        │ 位置 / 光标样式 / 是否隐藏
        ▼
仓颉效果状态机 ── 环脉冲 + wake 波源（≤64，10cm 长度封顶）
        │ C ABI: kw_submit(sources, count, strength)
        ▼
keywave_render.dll（渲染线程，约 60fps）
  1. 按效果包围盒 BitBlt 捕获（不带 CAPTUREBLT，自动排除分层窗口 → 不捕获自身）
  2. D3D11 像素着色器：径向波高度场梯度 → UV 偏移 + RGB 色散，只渲染环带
  3. staging 回读 → 每显示器分层窗口 UpdateLayeredWindow
```

- 每块显示器一个 `WS_EX_LAYERED | WS_TOPMOST | WS_EX_TOOLWINDOW` 覆盖窗口，命中测试返回 `HTTRANSPARENT`，点击穿透。
- 覆盖窗口全部是分层窗口，`BitBlt` 默认不包含分层窗口内容，因此不会把自身画面拍进折射纹理（无递归镜面反馈）。
- 纯黑捕获帧（受保护/硬件覆盖内容）会被检测并局部跳过，避免出现黑块。

## 已知限制

- 独占全屏游戏、反作弊环境：覆盖层不可见，且不建议在游戏中使用。
- UAC 安全桌面与管理员提权窗口上方：受 Windows 完整性层级限制，效果不可见。
- HDR 显示器：`BitBlt` 只能取得 SDR 映射内容，已自动降低效果强度，观感仍有差异。
- 受保护视频等硬件覆盖区域无法捕获，该区域效果自动退化。
- 没有完整设置窗口，所有设置通过托盘菜单完成。

## 调试

- 渲染日志：`%TEMP%\keywave-render.log`（初始化、帧耗时、设备重建）
- 启动步骤日志：`%TEMP%\keywave-run.log`
- 配置：`%APPDATA%\KeyWave\config.json`
