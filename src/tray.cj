package keywave

func withCheck(flags: UInt32, on: Bool): UInt32 {
    if (on) {
        return flags | MF_CHECKED
    }
    return flags
}

func addMenuItem(menu: CPointer<Unit>, flags: UInt32, id: UInt32, label: String): Unit {
    let w = utf8WideBuffer(label)
    unsafe { AppendMenuW(menu, flags, UIntNative(id), w) }
    if (!w.isNull()) {
        unsafe { LibC.free(w) }
    }
}

func addSeparator(menu: CPointer<Unit>): Unit {
    unsafe { AppendMenuW(menu, MF_SEPARATOR, 0, CPointer<UInt16>()) }
}

func addSubMenu(menu: CPointer<Unit>, sub: CPointer<Unit>, label: String): Unit {
    let w = utf8WideBuffer(label)
    unsafe { AppendMenuW(menu, MF_POPUP, sub.toUIntNative(), w) }
    if (!w.isNull()) {
        unsafe { LibC.free(w) }
    }
}

func trayAdd(app: AppState): Bool {
    var nid = WinNotifyIconDataW()
    nid.cbSize = UInt32(sizeOf<WinNotifyIconDataW>())
    nid.hWnd = app.hwnd
    nid.uID = 1
    nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP
    nid.uCallbackMessage = WM_TRAYICON
    nid.hIcon = unsafe { kw_app_icon() }
    let tip = unsafe { LibC.mallocCString("KeyWave") }
    unsafe { MultiByteToWideChar(CP_UTF8, 0, tip.getChars(), -1, inout nid.szTip, 128) }
    unsafe { LibC.free(tip) }
    let ok = unsafe { Shell_NotifyIconW(NIM_ADD, inout nid) } != 0
    return ok
}

func trayRemove(app: AppState): Unit {
    var nid = WinNotifyIconDataW()
    nid.cbSize = UInt32(sizeOf<WinNotifyIconDataW>())
    nid.hWnd = app.hwnd
    nid.uID = 1
    unsafe { Shell_NotifyIconW(NIM_DELETE, inout nid) }
}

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
        if (unsafe { kw_autostart_set(flag) } == 0) {
            app.setAutostart(next)
        }
    } else if (cmd == IDM_ABOUT) {
        let text = unsafe { LibC.mallocCString("KeyWave 1.0\n光标水波纹美化\n\n右键托盘图标可开关尾巴与波纹。") }
        let caption = unsafe { LibC.mallocCString("关于 KeyWave") }
        unsafe { kw_message_box_utf8(app.hwnd, text, caption, 0x40) }
        unsafe { LibC.free(text) }
        unsafe { LibC.free(caption) }
    } else if (cmd == IDM_EXIT) {
        unsafe { DestroyWindow(app.hwnd) }
    }
}
