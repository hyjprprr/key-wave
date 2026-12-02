package keywave

import std.env.*

let RUN_KEY = "Software\\Microsoft\\Windows\\CurrentVersion\\Run"
let RUN_VALUE = "KeyWave"

class CursorCache {
    var ready = false
    var count = 0
    let handles = Array<CPointer<Unit>>(14, repeat: CPointer<Unit>())
    let styles = Array<Int32>(14, repeat: 0)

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

class IconCache {
    var loaded = false
    var icon: CPointer<Unit> = CPointer<Unit>()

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

class InstanceState {
    var mutex: CPointer<Unit> = CPointer<Unit>()
}

let INSTANCE = InstanceState()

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

func kw_app_icon(): CPointer<Unit> {
    return APP_ICON.get()
}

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
