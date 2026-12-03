package keywave

import std.env.*

let RUN_KEY = "Software\\Microsoft\\Windows\\CurrentVersion\\Run"
let RUN_VALUE = "KeyWave"

/* CursorCache：系统光标句柄 → 内部语义类型 的映射表。
   Win32 没有"当前光标是什么类型"这种查询，只能先 LoadCursor 把一组标准光标句柄拿到手，
   运行时再拿 GetCursorInfo 返回的句柄去表里比对。
   标准光标句柄是系统级共享的，跨进程同值，所以直接比数值是可靠的。 */
class CursorCache {
    var ready = false
    var count = 0
    let handles = Array<CPointer<Unit>>(14, repeat: CPointer<Unit>())
    let styles = Array<Int32>(14, repeat: 0)

    /* ensure：惰性建表，只做一次（ready 先置位，并发下最坏也只是重复加载几百字节）。
       ids 是 IDC_* 资源 ID，kinds 是本程序内部的语义分类，索引一一对应。
       加载失败的光标直接跳过——不同 Windows 版本可用的标准光标并不完全一致，
       硬要求"14 个必须全成功"只会让某些系统上直接没效果。 */
    func ensure(): Unit {
        if (ready) {
            return
        }
        ready = true
        let ids = Array<Int32>(14, repeat: 0)
        ids[0] = 32512
        ids[1] = 32516
        ids[2] = 32651
        ids[3] = 32513
        ids[4] = 32649
        ids[5] = 32514
        ids[6] = 32650
        ids[7] = 32515
        ids[8] = 32646
        ids[9] = 32645
        ids[10] = 32644
        ids[11] = 32642
        ids[12] = 32643
        ids[13] = 32648

        let kinds = Array<Int32>(14, repeat: 0)
        kinds[0] = 0
        kinds[1] = 0
        kinds[2] = 0
        kinds[3] = 1
        kinds[4] = 2
        kinds[5] = 3
        kinds[6] = 3
        kinds[7] = 4
        kinds[8] = 5
        kinds[9] = 5
        kinds[10] = 5
        kinds[11] = 5
        kinds[12] = 5
        kinds[13] = 6

        var i = 0
        while (i < 14) {
            let h = unsafe { LoadCursorW(CPointer<Unit>(), IntNative(ids[i])) }
            if (!h.isNull()) {
                handles[count] = h
                styles[count] = kinds[i]
                count += 1
            }
            i += 1
        }
    }

    /* styleOf：查句柄对应的语义类型，查不到（第三方光标、应用自定义光标）返回 7。
       用 toUIntNative 比数值而不是 CPointer 判等，避开运行时对指针相等的额外语义。 */
    func styleOf(h: CPointer<Unit>): Int32 {
        ensure()
        var i = 0
        while (i < count) {
            if (handles[i].toUIntNative() == h.toUIntNative()) {
                return styles[i]
            }
            i += 1
        }
        return 7
    }
}

let CURSORS = CursorCache()

/* IconCache：进程图标缓存。LoadImageW 每次调用都会新建一个句柄，
   而托盘项在资源管理器重绘、菜单弹出时会被反复取用，缓存一份足够，
   也避免把句柄泄漏给系统（这些句柄本进程内不销毁）。 */
class IconCache {
    var loaded = false
    var icon: CPointer<Unit> = CPointer<Unit>()

    /* get：首次调用时从本模块资源里加载小图标（资源 ID 101，尺寸取系统小图标），
       加载不到就退回系统箭头图标——没有任何图标的托盘项会被系统直接丢弃，
       "托盘不显示"十有八九是这里拿到了空句柄。 */
    func get(): CPointer<Unit> {
        if (loaded) {
            return icon
        }
        loaded = true
        let module = unsafe { GetModuleHandleW(CPointer<UInt16>()) }
        let cx = unsafe { GetSystemMetrics(SM_CXSMICON) }
        let cy = unsafe { GetSystemMetrics(SM_CYSMICON) }
        icon = unsafe { LoadImageW(module, KW_APP_ICON_RES, IMAGE_ICON, cx, cy, 0) }
        if (icon.isNull()) {
            icon = unsafe { LoadIconW(CPointer<Unit>(), IDC_ARROW) }
        }
        return icon
    }
}

let APP_ICON = IconCache()

/* InstanceState：单实例锁的句柄持有者。进程级单例，故意不释放句柄——
   命名互斥体靠"进程存活"维持占用，进程结束时由系统回收，
   手动 CloseHandle 反而会让第二个实例立刻挤进来。 */
class InstanceState {
    var mutex: CPointer<Unit> = CPointer<Unit>()
}

let INSTANCE = InstanceState()

/* kw_single_instance：用命名互斥体判定单实例。
   返回 0 = 本进程是首个实例（已持锁）、1 = 已有实例在跑、-1 = 创建或等待失败。
   名字放在 Local\ 命名空间下：每个登录会话一把锁，多用户同时登录互不干扰。
   用 WaitForSingleObject 带超时 0 探测而不是靠 GetLastError(ERROR_ALREADY_EXISTS)，
   WAIT_ABANDONED 也视为成功——上一个实例被强杀过，锁该由本进程接手。 */
func kw_single_instance(): Int32 {
    if (!INSTANCE.mutex.isNull()) {
        return 0
    }

    let name = utf8WideBuffer("Local\\KeyWave_SingleInstance_5E0B")
    let h = unsafe { CreateMutexW(CPointer<Unit>(), 1, name) }
    if (!name.isNull()) {
        unsafe { LibC.free(name) }
    }
    if (h.isNull()) {
        return -1
    }
    let wr = unsafe { WaitForSingleObject(h, 0) }
    if (wr == WAIT_TIMEOUT) {
        unsafe { CloseHandle(h) }
        return 1
    }
    if (wr == WAIT_FAILED) {
        unsafe { CloseHandle(h) }
        return -1
    }
    if (wr != WAIT_OBJECT_0 && wr != WAIT_ABANDONED) {
        unsafe { CloseHandle(h) }
        return -1
    }
    INSTANCE.mutex = h
    return 0
}

/* kw_cursor_style：取当前光标的语义类型；查询失败或句柄为空返回 7（未知）。
   效果线程每帧都会调它，所以这里不加锁——CursorCache 建表是幂等的、只写一次，
   最坏情况也只是同一帧里重复加载几个句柄。 */
func kw_cursor_style(): Int32 {
    var ci = WinCursorInfo()
    ci.cbSize = UInt32(sizeOf<WinCursorInfo>())
    if (unsafe { GetCursorInfo(inout ci) } == 0) {
        return 7
    }
    if (ci.hCursor.isNull()) {
        return 7
    }
    return CURSORS.styleOf(ci.hCursor)
}

/* kw_dpi_at：坐标点所在显示器的有效 DPI，失败回退 96。
   用 MonitorFromPoint + 每显示器 DPI，而不是全进程 DPI：
   多屏不同缩放时，只有按各自 DPI 缩放半径，波纹在每块屏上的物理大小才一致。
   进程已设 Per-Monitor 感知（见 main），这里拿到的才是真实值而非系统缩放后的值。 */
func kw_dpi_at(x: Int32, y: Int32): Int32 {
    var pt = WinPoint()
    pt.x = x
    pt.y = y
    let mon = unsafe { MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST) }
    var dx: UInt32 = 96
    var dy: UInt32 = 96
    let hr = unsafe { GetDpiForMonitor(mon, MDT_EFFECTIVE_DPI, inout dx, inout dy) }
    if (hr == 0) {
        return Int32(dx)
    }
    return 96
}

/* kw_app_icon：给托盘用的应用图标句柄（走缓存，不重复加载）。 */
func kw_app_icon(): CPointer<Unit> {
    return APP_ICON.get()
}

/* kw_autostart_set：写入或删除 HKCU\...\Run 下的自启项。
   写入值 = 带双引号的 exe 全路径 + --background：
   路径几乎必然含空格，不加引号登录时会被截断成 "C:\Program" 这种鬼东西；
   --background 让开机启动时不弹任何界面，直接进托盘。
   返回 0 表示注册表操作确实成功，调用方据此决定要不要把配置改成新状态。 */
func kw_autostart_set(enable: Int32): Int32 {
    let exe = getCommand()
    if (exe == "") {
        return -1
    }
    let sub = utf8WideBuffer(RUN_KEY)
    let val = utf8WideBuffer(RUN_VALUE)
    var key: IntNative = 0
    let rc = unsafe {
        RegCreateKeyExW(HKEY_CURRENT_USER, sub, 0, CPointer<UInt16>(), 0, KEY_SET_VALUE | KEY_QUERY_VALUE,
            CPointer<Unit>(), inout key, CPointer<UInt32>())
    }
    var out: Int32 = -1
    if (rc == ERROR_SUCCESS) {
        if (enable != 0) {
            let cmd = "\"" + exe + "\" --background"
            let w = utf8WideBuffer(cmd)
            if (!w.isNull()) {
                var n = 0
                while (unsafe { w.read(n) } != UInt16(0)) {
                    n += 1
                }
                let bytes = UInt32((n + 1) * 2)
                let sr = unsafe { RegSetValueExW(key, val, 0, REG_SZ, w, bytes) }
                if (sr == ERROR_SUCCESS) {
                    out = 0
                }
                unsafe { LibC.free(w) }
            }
        } else {
            let dr = unsafe { RegDeleteValueW(key, val) }
            if (dr == ERROR_SUCCESS || dr == ERROR_FILE_NOT_FOUND) {
                out = 0
            }
        }
        unsafe { RegCloseKey(key) }
    }
    if (!sub.isNull()) {
        unsafe { LibC.free(sub) }
    }
    if (!val.isNull()) {
        unsafe { LibC.free(val) }
    }
    return out
}

/* kw_autostart_get：以注册表为准查询自启是否开启（1 开 / 0 关）。
   这里以"值存在且长度 > 0"为准，而不是读回内容比对路径：
   用户可能手动改过路径（换目录、改参数），那是他的选择，仍算开启。
   读不到（键不存在、无权限）一律按关闭处理，不猜。 */
func kw_autostart_get(): Int32 {
    let sub = utf8WideBuffer(RUN_KEY)
    let val = utf8WideBuffer(RUN_VALUE)
    var key: IntNative = 0
    let rc = unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, sub, 0, KEY_QUERY_VALUE, inout key) }
    var out: Int32 = 0
    if (rc == ERROR_SUCCESS) {
        var typ: UInt32 = 0
        var size: UInt32 = 0
        let q = unsafe {
            RegQueryValueExW(key, val, CPointer<UInt32>(), inout typ, CPointer<UInt8>(), inout size)
        }
        if (q == ERROR_SUCCESS && size > 0) {
            out = 1
        }
        unsafe { RegCloseKey(key) }
    }
    if (!sub.isNull()) {
        unsafe { LibC.free(sub) }
    }
    if (!val.isNull()) {
        unsafe { LibC.free(val) }
    }
    return out
}

/* kw_message_box_utf8：把 UTF-8 文本与标题转成宽字符后弹系统消息框。
   两段临时缓冲用完即释放；弹不出来也只是少个提示，不影响其他功能，
   所以这里不做失败上报——它本身就是"最后一道提示"了。 */
func kw_message_box_utf8(hwnd: CPointer<Unit>, text: String, caption: String, flags: UInt32): Int32 {
    let wt = utf8WideBuffer(text)
    let wc = utf8WideBuffer(caption)
    let r = unsafe { MessageBoxW(hwnd, wt, wc, flags) }
    if (!wt.isNull()) {
        unsafe { LibC.free(wt) }
    }
    if (!wc.isNull()) {
        unsafe { LibC.free(wc) }
    }
    return r
}
