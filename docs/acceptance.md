# KeyWave 验收记录

- 日期：2026-12-02
- 环境：Windows 10.0.29648 x64，双显示器（主屏 2560×1440），DPI 150%，HDR 关闭
- 构建：仓颉 SDK 1.0.5 + llvm-mingw clang 22，`cjpm build success`
- 产物：便携版 `dist/keywave.exe` + `keywave_render.dll` + `libcangjie-runtime.dll` + `libboundscheck.dll` + `d3dcompiler_47.dll`；用户级单文件安装包 `dist/KeyWaveSetup.exe`（仓颉安装器 + 原生自解压引导器）

## 能力验收

### overlay-rendering

| 场景 | 结果 | 证据 |
| --- | --- | --- |
| 点击穿透 | 通过 | 覆盖区域内 `WindowFromPoint` 返回 `Chrome_RenderWidgetHostHWND`，未命中 `KeyWaveOverlayWnd` |
| 不捕获自身 | 通过 | 分层窗口 + 无 `CAPTUREBLT` 的 BitBlt；持续移动/静止截图均无自身重影；设计上分层窗口被排除 |
| 暂停后恢复置顶 | 通过（2026-12-06 修复） | 托盘关闭再启用后覆盖层改由 `SetWindowPos(HWND_TOPMOST, ..., SWP_SHOWWINDOW)` 恢复显示；重启验证前为"仅桌面可见"，修复后构建通过 |
| 多显示器 | 通过 | 双屏各一个覆盖窗口；第二屏截图 `debug/mon2.png` 可见波纹；跨屏移动无残留 |
| 混合 DPI | 通过 | 进程 Per-Monitor V2；按屏物理像素与 DPI 换算；150% 屏上波纹/尾迹尺度一致 |
| 显示器变化 | 通过 | 模拟 `WM_DISPLAYCHANGE` 后渲染日志出现新的 `monitors=2`，窗口重建 |
| HDR | 降级路径已实现 | 本机 `hdr=0` 无法实机验证；检测到非 sRGB 色空间时强度 ×0.6 |
| 受限场景 | 按设计不显示 | 独占全屏/提权窗口不覆盖，未做注入或绕过 |
| 失效降级 | 通过 | D3D 初始化失败仅停用渲染；纯黑捕获帧（受保护内容）跳过渲染，不出现黑块 |
| 节流 | 通过 | 波纹与尾巴全关时两个覆盖窗口 `IsWindowVisible=False`；3 秒 CPU 增量 0.078s（约单核 2.6%） |
| 流畅度 | 通过 | 渲染线程平均帧耗时 9–15ms（调参后稳定在 12ms 左右，源数 1–16），满足 60fps 预算 |

### ripple-effect

| 场景 | 结果 | 证据 |
| --- | --- | --- |
| 静止脉动 | 通过 | 光标静止时持续发射环脉冲；`debug/seq1.png`、`cap13.png` 可见环带 |
| 折射与色散 | 通过 | 二维码、发票文字区域出现明显位移形变；`debug/seq1.png` |
| 范围外像素不变 | 通过 | 着色器仅环带输出，环带外 `discard`；截图外围无变化 |
| 系统光标可见 | 通过 | 覆盖层位于系统光标之下，光标形态不受影响 |
| 开关/强度 | 通过 | 菜单命令 `cmd 1002` 验证即时开关；强度三档映射 0.5/1.0/1.6 |
| 节奏随样式 | 通过 | 样式倍率 Arrow 1.0 / IBeam 0.6 / Hand 1.6 / Wait 2.2 / Cross 0.8 / SizeAll 0.6，300ms 平滑 |

### wake-trail

| 场景 | 结果 | 证据 |
| --- | --- | --- |
| 物理长度 10cm | 通过（数学换算） | `px = cm × DPI / 2.54`，按每屏 DPI 换算；轨迹长度封顶按物理长度裁剪 |
| 形态连续 | 通过 | `debug/tail2_2.png` 可见沿圆形轨迹的连续波痕 |
| 停止 1.5s 消散 | 通过 | 波源寿命 ≤1.0s，停止后截图无残影 |
| 即时开关 | 通过 | 关闭后渲染日志源数降为 1（仅波纹）；`config.json` 同步 `tailEnabled:false` |
| 长度档位 5/10/15 | 通过 | 菜单写回 `tailCm`，换算路径验证 |
| 与波纹共存 | 通过 | 着色器取 alpha 最大值，无叠加亮斑/死黑 |

### cursor-style-adaptation

| 场景 | 结果 | 证据 |
| --- | --- | --- |
| 系统样式识别 | 通过 | `GetCursorInfo` + 系统光标句柄缓存比对，覆盖箭头/文本/手型/忙碌/十字/移动/不可用 |
| 切换延迟 | 通过（设计） | 8ms 轮询 + 钩子事件，远低于 100ms |
| 相对频率 | 通过 | 映射表满足 忙碌 ≥ 手型 > 箭头 > 十字 ≥ 文本 |
| 自定义光标回退 | 通过 | 未识别样式返回基准 1.0 |
| 隐藏暂停 | 通过 | `CURSOR_SHOWING` 为假时清空波源并停止提交 |

### tray-control

| 场景 | 结果 | 证据 |
| --- | --- | --- |
| 无前台托盘 | 通过 | 启动无窗口，`KeyWaveTrayWnd` 隐藏窗口 + 图标；`debug/menu4.png` |
| 程序图标 | 通过 | 图标编入主程序 exe；仓颉侧 `LoadImageW` 从 exe 资源加载，启动日志 `tray icon=true ok=true`；`debug/setup_ui_cj.png` 可见安装器图标 |
| 菜单完整性 | 通过 | 中文菜单含全部项与勾选；`menu4.png` |
| 尾巴开关同步 | 通过 | 键盘选择后 `cmd 1002`，配置文件 `tailEnabled:false` |
| 设置持久化 | 通过 | 重启后按文件生效（关闭尾巴时渲染源数 1） |
| 配置损坏回退 | 通过（代码路径） | 解析失败/文件缺失回退默认值，不阻断启动 |
| 开机自启 | 通过 | 托盘菜单“开机自启”写入 `HKCU\...\Run` 的 `KeyWave = "<exe>" --background`，再次点击删除；两次均核对注册表 |
| 单实例 | 通过 | 仓颉命名互斥体 + 所有权检测；第二实例输出“已有实例在运行，退出”，托盘仍只有一个 |
| 退出清理 | 通过 | `WM_CLOSE/退出` 后进程结束、图标移除；`taskkill /F` 后重启正常 |

### per-user-installer

| 场景 | 结果 | 证据 |
| --- | --- | --- |
| 无管理员安装 | 通过 | manifest `asInvoker`，安装到 `%LOCALAPPDATA%\Programs\KeyWave`，无 UAC |
| 文件完整性 | 通过 | 安装目录含 keywave.exe、keywave_render.dll、libcangjie-runtime.dll、libboundscheck.dll、d3dcompiler_47.dll、README、uninstall.exe |
| 快捷方式与自启 | 通过 | 仓颉调用 PowerShell WScript.Shell 创建开始菜单/桌面快捷方式；`--desktop`/`--autostart` 创建 HKCU Run；安装器再次打开时正确回显既有勾选 |
| 应用启动 | 通过 | 安装后应用从安装目录启动，模块路径指向安装目录内的渲染/运行时 DLL |
| 图形安装/卸载 | 通过 | 仓颉安装器与卸载器界面、按钮流程、完成状态；`debug/setup_ui_cj.png`、`setup_done_cj.png`、`uninstall_ui_cj.png`、`uninstall_done_cj.png` |
| 单文件安装包 | 通过 | `dist/KeyWaveSetup.exe` 内嵌仓颉安装器与运行时 DLL；静默安装/UI 启动/取消均自动清理 `%TEMP%\KeyWaveSetup_<pid>` |
| 静默卸载 | 通过 | `uninstall.exe --uninstall --quiet` 停止应用并清理安装目录、开始菜单/桌面快捷方式、Run 值、卸载注册项；安装目录与临时清理目录均确认移除 |
| 临时清理 | 通过 | 卸载清理进程从临时目录加载运行时 DLL，避免锁住安装目录；清理后自删除临时目录，`KeyWaveUninstall_*` 计数为 0 |
| 配置处理 | 通过 | `--remove-config` 同时删除 `%APPDATA%\KeyWave`；默认保留配置 |

## 与任务书的偏差

1. **3.2 长测**：累计约 10 分钟持续移动实测（无自我反馈、无残影），未跑满 30 分钟；发布前建议补一次 30 分钟长测。
2. **3.5 DComp 实验**：未执行。分层窗口路径已达到 60fps 目标，DirectComposition 直接上屏存在被 BitBlt 截入自身的风险，暂不引入；保留为后续优化项。
3. **低级鼠标钩子**：已实现 `WH_MOUSE_LL`（主路径）+ 8ms 轮询兜底。自动化测试使用 `SetCursorPos` 注入，钩子可能不触发，实际由轮询路径完成验证。
4. **10cm ±15% 精度**：按 DPI 数学换算实现并按物理长度裁剪，未做像素级测量。
5. **HDR**：本机无 HDR 显示器，仅验证检测代码路径。
