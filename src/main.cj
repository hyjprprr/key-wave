package keywave

import std.env.*
import std.fs.*

let APP = AppState()

func debugLog(step: String): Unit {
    var dir = "."
    if (let Some(v) <- getVariable("TEMP")) {
        dir = v
    }
    try {
        File.appendTo(dir + "\\keywave-run.log", (step + "\n").toArray())
    } catch (e: Exception) {
        /* 调试日志失败不影响运行 */
    }
}

@C
func windowProc(hwnd: CPointer<Unit>, msg: UInt32, wparam: UIntNative, lparam: IntNative): IntNative {
    if (msg == WM_TRAYICON) {
        if (lparam == IntNative(WM_RBUTTONUP)) {
            showTrayMenu(APP)
        }
        return 0
    }
    if (msg == WM_DISPLAYCHANGE) {
        unsafe { kw_layout() }
        return 0
    }
    if (msg == WM_DESTROY) {
        unsafe { PostQuitMessage(0) }
        return 0
    }
    return unsafe { DefWindowProcA(hwnd, msg, wparam, lparam) }
}

main(): Int64 {
    unsafe { SetProcessDpiAwarenessContext(-4) }
    debugLog("1 dpi-aware")

    if (kw_single_instance() == 1) {
        debugLog("[keywave] 已有实例在运行，退出")
        return 0
    }
    debugLog("2 single-instance ok")

    if (sizeOf<KwSource>() != 28) {
        debugLog("[keywave] KwSource ABI 尺寸异常: ${sizeOf<KwSource>()}")
        debugLog("abi mismatch ${sizeOf<KwSource>()}")
        return 1
    }
    debugLog("2b abi ok")

    APP.loadSettings()
    debugLog("3 config loaded")
    debugLog("[keywave] 配置: ripple=${APP.snapshot().rippleEnabled} tail=${APP.snapshot().tailEnabled}")

    let className = unsafe { LibC.mallocCString("KeyWaveTrayWnd") }
    let instance = unsafe { GetModuleHandleA(CPointer<UInt8>()) }
    var wc = WinWndClassExA()
    wc.cbSize = UInt32(sizeOf<WinWndClassExA>())
    wc.lpfnWndProc = CPointer<UInt8>(windowProc)
    wc.hInstance = instance
    wc.lpszClassName = className.getChars()
    let atom = unsafe { RegisterClassExA(inout wc) }
    if (atom == 0) {
        debugLog("[keywave] RegisterClassExA 失败: ${unsafe { GetLastError() }}")
        return 1
    }
    debugLog("4 class registered")

    let hwnd = unsafe {
        CreateWindowExA(0, className.getChars(), className.getChars(), 0, 0, 0, 0, 0,
            CPointer<Unit>(), CPointer<Unit>(), instance, CPointer<Unit>())
    }
    if (hwnd.isNull()) {
        debugLog("[keywave] CreateWindowExA 失败: ${unsafe { GetLastError() }}")
        return 1
    }
    APP.hwnd = hwnd
    debugLog("5 window ${hwnd.toUIntNative()}")

    APP.hook = unsafe { SetWindowsHookExA(WH_MOUSE_LL, mouseHookProc, instance, 0) }
    if (APP.hook.isNull()) {
        debugLog("[keywave] 鼠标钩子安装失败，使用轮询兜底")
    } else {
        debugLog("5b mouse hook ok")
    }

    let trayOk = trayAdd(APP)
    if (!trayOk) {
        debugLog("[keywave] 托盘图标添加失败")
    } else {
        debugLog("[keywave] 托盘已就绪")
    }
    debugLog("6 tray ${trayOk}")

    unsafe { kw_start() }
    let worker = spawn { runEffects(APP) }
    debugLog("7 loop entered")

    var msg = WinMsg()
    while (unsafe { GetMessageA(inout msg, CPointer<Unit>(), 0, 0) } > 0) {
        unsafe { TranslateMessage(inout msg) }
        unsafe { DispatchMessageA(inout msg) }
    }

    unsafe { kw_stop() }
    if (!APP.hook.isNull()) {
        unsafe { UnhookWindowsHookEx(APP.hook) }
    }
    APP.requestStop()
    worker.get()
    trayRemove(APP)
    debugLog("[keywave] 已退出")
    return 0
}
