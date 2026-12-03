package keywave

import std.env.*
import std.fs.*

let APP = AppState()

/* debugLog：把执行阶段追加到 %TEMP%\keywave-run.log。
   这个进程没有控制台，崩溃后再也无从取证，所以启动流程每一步都留一行脚印；
   写日志失败必须静默吞掉——日志本身绝不允许把启动流程搞挂。 */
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

/* windowProc：托盘隐藏窗口的消息过程，只在 UI 线程上被调用。
   职责：托盘右键弹菜单、显示器变化转交渲染层重建、窗口销毁时退出消息循环。
   整个函数体包在 try 里：异常穿过 C 回调边界会变成 STATUS_FATAL_USER_CALLBACK_EXCEPTION 直接杀进程。 */
@C
func windowProc(hwnd: CPointer<Unit>, msg: UInt32, wparam: UIntNative, lparam: IntNative): IntNative {
    /* 窗口过程是 Windows 回调：异常逃出会变成 STATUS_FATAL_USER_CALLBACK_EXCEPTION。 */
    try {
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
    } catch (e: Exception) {
        debugLog("windowProc exception")
        return 0
    }
}

/* main：进程入口，按固定顺序装配整个应用——
   进程级 DPI 感知 → 单实例 → KwSource ABI 校验 → 读配置 → 注册窗口类/建隐藏窗口
   → 托盘图标 → 起渲染线程与效果线程 → 跑消息循环 → 逆序收尾。
   任一步失败都直接返回非 0 并留日志，不做"半启动"：
   图标在、功能全无、用户还不知道该重启哪个，是最难排查的故障形态。 */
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
    APP.requestStop()
    worker.get()
    trayRemove(APP)
    debugLog("[keywave] 已退出")
    return 0
}
