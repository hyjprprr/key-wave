package keywave

/* withCheck：按开关状态决定菜单项要不要带勾选标记。
   菜单每次弹出都重建，勾选态直接由配置现算，不保存任何"菜单状态"。 */
func withCheck(flags: UInt32, on: Bool): UInt32 {
    if (on) {
        return flags | MF_CHECKED
    }
    return flags
}

/* addMenuItem：向菜单追加一个普通项。
   标签要 UTF-8 → UTF-16 转一次，AppendMenuW 只在本次调用内使用这块缓冲，
   用完立刻释放，不留悬挂指针。 */
func addMenuItem(menu: CPointer<Unit>, flags: UInt32, id: UInt32, label: String): Unit {
    let w = utf8WideBuffer(label)
    unsafe { AppendMenuW(menu, flags, UIntNative(id), w) }
    if (!w.isNull()) {
        unsafe { LibC.free(w) }
    }
}

/* addSeparator：追加一条分隔线（无文本、无 id，传空指针即可）。 */
func addSeparator(menu: CPointer<Unit>): Unit {
    unsafe { AppendMenuW(menu, MF_SEPARATOR, 0, CPointer<UInt16>()) }
}

/* addSubMenu：把一个已建好的弹出菜单挂到父菜单上。
   注意 MF_POPUP 时 id 位置放的是子菜单句柄，不是命令 ID。 */
func addSubMenu(menu: CPointer<Unit>, sub: CPointer<Unit>, label: String): Unit {
    let w = utf8WideBuffer(label)
    unsafe { AppendMenuW(menu, MF_POPUP, sub.toUIntNative(), w) }
    if (!w.isNull()) {
        unsafe { LibC.free(w) }
    }
}

/* trayAdd：把图标注册进任务栏通知区，点击/右键回调消息用自定义的 WM_TRAYICON。
   图标句柄和提示文字任一项无效都会导致"添加返回成功但托盘里看不见"，所以日志里把两者都记下来。
   提示文字用 MultiByteToWideChar 直接写进 szTip（固定 128 宽字符），不额外分配。 */
func trayAdd(app: AppState): Bool {
    var nid = WinNotifyIconDataW()
    nid.cbSize = UInt32(sizeOf<WinNotifyIconDataW>())
    nid.hWnd = app.hwnd
    nid.uID = 1
    nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP
    nid.uCallbackMessage = WM_TRAYICON
    nid.hIcon = kw_app_icon()
    let tip = unsafe { LibC.mallocCString("KeyWave") }
    unsafe { MultiByteToWideChar(CP_UTF8, 0, tip.getChars(), -1, inout nid.szTip, 128) }
    unsafe { LibC.free(tip) }
    let ok = unsafe { Shell_NotifyIconW(NIM_ADD, inout nid) } != 0
    debugLog("tray icon=${!nid.hIcon.isNull()} ok=${ok}")
    return ok
}

/* trayRemove：退出时注销托盘图标。
   不做的话任务栏会留下一个点不动的死图标，直到用户把鼠标划过去才消失。 */
func trayRemove(app: AppState): Unit {
    var nid = WinNotifyIconDataW()
    nid.cbSize = UInt32(sizeOf<WinNotifyIconDataW>())
    nid.hWnd = app.hwnd
    nid.uID = 1
    unsafe { Shell_NotifyIconW(NIM_DELETE, inout nid) }
}

/* showTrayMenu：在光标位置弹出托盘菜单，并按当前配置实时构建勾选态。
   两个容易踩的点：
   1) TrackPopupMenu 之前先 SetForegroundWindow、之后再 PostMessage(WM_NULL)，
      这是托盘菜单的经典套路，漏了这两步菜单点外面不会消失；
   2) 用 TPM_RETURNCMD 直接拿到命令 ID 自行分发，不走 WM_COMMAND，
      省掉一份命令路由表，也让"菜单关闭后才能安全改配置"这件事更好控制。 */
func showTrayMenu(app: AppState): Unit {
    debugLog("menu: enter")
    let cfg = app.snapshot()
    let menu = unsafe { CreatePopupMenu() }
    if (menu.isNull()) {
        return
    }

    addMenuItem(menu, withCheck(MF_STRING, cfg.rippleEnabled), IDM_RIPPLE, "启用波纹")
    addMenuItem(menu, withCheck(MF_STRING, cfg.tailEnabled), IDM_TAIL, "启用尾巴")
    addSeparator(menu)

    let strengthMenu = unsafe { CreatePopupMenu() }
    addMenuItem(strengthMenu, withCheck(MF_STRING, cfg.strength == 0), IDM_STRENGTH_LIGHT, "轻")
    addMenuItem(strengthMenu, withCheck(MF_STRING, cfg.strength == 1), IDM_STRENGTH_MID, "中")
    addMenuItem(strengthMenu, withCheck(MF_STRING, cfg.strength == 2), IDM_STRENGTH_STRONG, "强")
    addSubMenu(menu, strengthMenu, "波纹强度")

    let freqMenu = unsafe { CreatePopupMenu() }
    addMenuItem(freqMenu, withCheck(MF_STRING, cfg.freqScale == 0.5), IDM_FREQ_05, "0.5x")
    addMenuItem(freqMenu, withCheck(MF_STRING, cfg.freqScale == 1.0), IDM_FREQ_10, "1x")
    addMenuItem(freqMenu, withCheck(MF_STRING, cfg.freqScale == 1.5), IDM_FREQ_15, "1.5x")
    addMenuItem(freqMenu, withCheck(MF_STRING, cfg.freqScale == 2.0), IDM_FREQ_20, "2x")
    addSubMenu(menu, freqMenu, "波纹频率")

    let tailMenu = unsafe { CreatePopupMenu() }
    addMenuItem(tailMenu, withCheck(MF_STRING, cfg.tailCm == 5.0), IDM_TAIL_5, "5 cm")
    addMenuItem(tailMenu, withCheck(MF_STRING, cfg.tailCm == 10.0), IDM_TAIL_10, "10 cm")
    addMenuItem(tailMenu, withCheck(MF_STRING, cfg.tailCm == 15.0), IDM_TAIL_15, "15 cm")
    addSubMenu(menu, tailMenu, "尾巴长度")

    addSeparator(menu)
    addMenuItem(menu, withCheck(MF_STRING, cfg.autostart), IDM_AUTOSTART, "开机自启")
    addSeparator(menu)
    addMenuItem(menu, MF_STRING, IDM_ABOUT, "关于 KeyWave")
    addMenuItem(menu, MF_STRING, IDM_EXIT, "退出")

    var pt = WinPoint()
    unsafe { GetCursorPos(inout pt) }
    unsafe { SetForegroundWindow(app.hwnd) }
    let cmd = unsafe {
        TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_NONOTIFY, pt.x, pt.y, 0, app.hwnd,
            CPointer<Unit>())
    }
    unsafe { PostMessageA(app.hwnd, WM_NULL, 0, 0) }
    unsafe { DestroyMenu(menu) }
    debugLog("menu: cmd ${cmd}")
    if (cmd != 0) {
        handleMenuCommand(app, cmd)
    }
}

/* handleMenuCommand：把菜单命令 ID 分派到具体动作。
   开关类项都先读当前值再取反，而不是写入固定状态——
   否则一旦菜单显示和配置不同步，用户就会越点越迷惑。
   自启项额外要求注册表写入成功才更新配置，避免"界面显示已开、实际没写进去"。
   退出项走 DestroyWindow → WM_DESTROY → PostQuitMessage，让消息循环自然收敛。 */
func handleMenuCommand(app: AppState, cmd: UInt32): Unit {
    if (cmd == IDM_RIPPLE) {
        app.setRipple(!app.snapshot().rippleEnabled)
    } else if (cmd == IDM_TAIL) {
        app.setTail(!app.snapshot().tailEnabled)
    } else if (cmd == IDM_STRENGTH_LIGHT) {
        app.setStrength(0)
    } else if (cmd == IDM_STRENGTH_MID) {
        app.setStrength(1)
    } else if (cmd == IDM_STRENGTH_STRONG) {
        app.setStrength(2)
    } else if (cmd == IDM_FREQ_05) {
        app.setFreqScale(0.5)
    } else if (cmd == IDM_FREQ_10) {
        app.setFreqScale(1.0)
    } else if (cmd == IDM_FREQ_15) {
        app.setFreqScale(1.5)
    } else if (cmd == IDM_FREQ_20) {
        app.setFreqScale(2.0)
    } else if (cmd == IDM_TAIL_5) {
        app.setTailCm(5.0)
    } else if (cmd == IDM_TAIL_10) {
        app.setTailCm(10.0)
    } else if (cmd == IDM_TAIL_15) {
        app.setTailCm(15.0)
    } else if (cmd == IDM_AUTOSTART) {
        let next = !app.snapshot().autostart
        let flag = if (next) { Int32(1) } else { Int32(0) }
        if (kw_autostart_set(flag) == 0) {
            app.setAutostart(next)
        }
    } else if (cmd == IDM_ABOUT) {
        kw_message_box_utf8(app.hwnd, "KeyWave 1.0\n光标水波纹美化\n\n右键托盘图标可开关尾巴与波纹。",
            "关于 KeyWave", 0x40)
    } else if (cmd == IDM_EXIT) {
        unsafe { DestroyWindow(app.hwnd) }
    }
}
