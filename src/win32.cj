package keywave

/*
 * Win32 / 渲染组件的最小 FFI 面。
 * 约定：指针型句柄用 CPointer<Unit>，整型句柄/资源 ID 用对应的定长整数，避免整数转指针。
 */

@C
struct WinPoint {
    var x: Int32 = 0
    var y: Int32 = 0
}

@C
struct WinCursorInfo {
    var cbSize: UInt32 = 0
    var flags: UInt32 = 0
    var hCursor: CPointer<Unit> = CPointer<Unit>()
    var ptScreenPos: WinPoint = WinPoint()
}

@C
struct WinMsg {
    var hwnd: CPointer<Unit> = CPointer<Unit>()
    var message: UInt32 = 0
    var wParam: UIntNative = 0
    var lParam: IntNative = 0
    var time: UInt32 = 0
    var pt: WinPoint = WinPoint()
}

@C
struct WinMsllHook {
    var pt: WinPoint = WinPoint()
    var mouseData: UInt32 = 0
    var flags: UInt32 = 0
    var time: UInt32 = 0
    var extraInfo: UIntNative = 0
}

@C
struct WinWndClassExA {
    var cbSize: UInt32 = 0
    var style: UInt32 = 0
    var lpfnWndProc: CPointer<UInt8> = CPointer<UInt8>()
    var cbClsExtra: Int32 = 0
    var cbWndExtra: Int32 = 0
    var hInstance: CPointer<Unit> = CPointer<Unit>()
    var hIcon: CPointer<Unit> = CPointer<Unit>()
    var hCursor: CPointer<Unit> = CPointer<Unit>()
    var hbrBackground: CPointer<Unit> = CPointer<Unit>()
    var lpszMenuName: CPointer<UInt8> = CPointer<UInt8>()
    var lpszClassName: CPointer<UInt8> = CPointer<UInt8>()
    var hIconSm: CPointer<Unit> = CPointer<Unit>()
}

@C
struct WinNotifyIconDataW {
    var cbSize: UInt32 = 0
    var hWnd: CPointer<Unit> = CPointer<Unit>()
    var uID: UInt32 = 0
    var uFlags: UInt32 = 0
    var uCallbackMessage: UInt32 = 0
    var hIcon: CPointer<Unit> = CPointer<Unit>()
    var szTip: VArray<UInt16, $128> = VArray<UInt16, $128>(repeat: 0)
    var dwState: UInt32 = 0
    var dwStateMask: UInt32 = 0
    var szInfo: VArray<UInt16, $256> = VArray<UInt16, $256>(repeat: 0)
    var uVersion: UInt32 = 0
    var szInfoTitle: VArray<UInt16, $64> = VArray<UInt16, $64>(repeat: 0)
    var dwInfoFlags: UInt32 = 0
    var guidItem: VArray<UInt8, $16> = VArray<UInt8, $16>(repeat: 0)
    var hBalloonIcon: CPointer<Unit> = CPointer<Unit>()
}

/* ---- 与 keywave_render.h 保持完全一致的 ABI ---- */

@C
struct KwSource {
    var x: Float32 = 0.0
    var y: Float32 = 0.0
    var radius: Float32 = 0.0
    var amplitude: Float32 = 0.0
    var bandWidth: Float32 = 0.0
    var kind: Int32 = 0
    var pad: Int32 = 0
}

/* ---- kernel32 ---- */

foreign func GetModuleHandleA(lpModuleName: CPointer<UInt8>): CPointer<Unit>

foreign func GetTickCount64(): UInt64

foreign func Sleep(ms: UInt32): Unit

foreign func GetLastError(): UInt32

foreign func CloseHandle(hObject: CPointer<Unit>): Int32

foreign func WaitForSingleObject(hHandle: CPointer<Unit>, dwMilliseconds: UInt32): UInt32

/* ---- user32 ---- */

foreign func SetProcessDpiAwarenessContext(value: IntNative): Int32

foreign func SetWindowsHookExA(
    idHook: Int32,
    lpfn: CFunc<(Int32, UIntNative, CPointer<Unit>) -> IntNative>,
    hmod: CPointer<Unit>,
    threadId: UInt32
): CPointer<Unit>

foreign func CallNextHookEx(
    hhk: CPointer<Unit>,
    nCode: Int32,
    wParam: UIntNative,
    lParam: CPointer<Unit>
): IntNative

foreign func UnhookWindowsHookEx(hhk: CPointer<Unit>): Int32

foreign func RegisterClassExA(wc: CPointer<WinWndClassExA>): UInt16

foreign func CreateWindowExA(
    exStyle: UInt32,
    className: CPointer<UInt8>,
    windowName: CPointer<UInt8>,
    style: UInt32,
    x: Int32,
    y: Int32,
    w: Int32,
    h: Int32,
    parent: CPointer<Unit>,
    menu: CPointer<Unit>,
    inst: CPointer<Unit>,
    param: CPointer<Unit>
): CPointer<Unit>

foreign func DefWindowProcA(hwnd: CPointer<Unit>, msg: UInt32, wparam: UIntNative, lparam: IntNative): IntNative

foreign func DestroyWindow(hwnd: CPointer<Unit>): Int32

foreign func GetMessageA(msg: CPointer<WinMsg>, hwnd: CPointer<Unit>, min: UInt32, max: UInt32): Int32

foreign func TranslateMessage(msg: CPointer<WinMsg>): Int32

foreign func DispatchMessageA(msg: CPointer<WinMsg>): IntNative

foreign func PostQuitMessage(code: Int32): Unit

foreign func PostMessageA(hwnd: CPointer<Unit>, msg: UInt32, wparam: UIntNative, lparam: IntNative): Int32

foreign func SetForegroundWindow(hwnd: CPointer<Unit>): Int32

foreign func GetCursorPos(pt: CPointer<WinPoint>): Int32

foreign func GetCursorInfo(info: CPointer<WinCursorInfo>): Int32

foreign func CreatePopupMenu(): CPointer<Unit>

foreign func AppendMenuW(menu: CPointer<Unit>, flags: UInt32, id: UIntNative, text: CPointer<UInt16>): Int32

foreign func DestroyMenu(menu: CPointer<Unit>): Int32

foreign func TrackPopupMenu(
    menu: CPointer<Unit>,
    flags: UInt32,
    x: Int32,
    y: Int32,
    reserved: Int32,
    hwnd: CPointer<Unit>,
    rect: CPointer<Unit>
): UInt32

foreign func MultiByteToWideChar(
    codePage: UInt32,
    flags: UInt32,
    src: CPointer<UInt8>,
    srcLen: Int32,
    dst: CPointer<UInt16>,
    dstLen: Int32
): Int32

/* ---- shell32 ---- */

foreign func Shell_NotifyIconW(msg: UInt32, data: CPointer<WinNotifyIconDataW>): Int32

/* ---- keywave_render.dll ---- */

foreign func kw_start(): Int32

foreign func kw_stop(): Unit

foreign func kw_submit(sources: CPointer<KwSource>, count: Int32, strength: Float32): Unit

foreign func kw_layout(): Int32

/* 钩子回调只写无锁原子量，避免在系统输入关键路径上进入仓颉运行时。 */
foreign func kw_note_mouse(x: Int32, y: Int32, tick: UInt64): Unit
foreign func kw_hook_latest(x: CPointer<Int32>, y: CPointer<Int32>, tick: CPointer<UInt64>): Int32

/* ---- 平台辅助（仓颉侧实现）所需的 Win32 FFI ---- */

foreign func CreateMutexW(lpMutexAttributes: CPointer<Unit>, bInitialOwner: Int32, lpName: CPointer<UInt16>): CPointer<Unit>

foreign func LoadCursorW(hInstance: CPointer<Unit>, lpCursorName: IntNative): CPointer<Unit>

foreign func LoadIconW(hInstance: CPointer<Unit>, lpIconName: IntNative): CPointer<Unit>

foreign func LoadImageW(
    hInstance: CPointer<Unit>,
    name: IntNative,
    iconType: UInt32,
    cx: Int32,
    cy: Int32,
    fuLoad: UInt32
): CPointer<Unit>

foreign func GetModuleHandleW(lpModuleName: CPointer<UInt16>): CPointer<Unit>

foreign func GetSystemMetrics(nIndex: Int32): Int32

foreign func MonitorFromPoint(pt: WinPoint, dwFlags: UInt32): CPointer<Unit>

foreign func GetDpiForMonitor(
    hmonitor: CPointer<Unit>,
    dpiType: Int32,
    dpiX: CPointer<UInt32>,
    dpiY: CPointer<UInt32>
): Int32

foreign func MessageBoxW(hwnd: CPointer<Unit>, text: CPointer<UInt16>, caption: CPointer<UInt16>,
    flags: UInt32): Int32

foreign func RegCreateKeyExW(
    hKey: IntNative,
    lpSubKey: CPointer<UInt16>,
    reserved: UInt32,
    lpClass: CPointer<UInt16>,
    dwOptions: UInt32,
    samDesired: UInt32,
    lpSecurityAttributes: CPointer<Unit>,
    phkResult: CPointer<IntNative>,
    lpdwDisposition: CPointer<UInt32>
): Int32

foreign func RegOpenKeyExW(
    hKey: IntNative,
    lpSubKey: CPointer<UInt16>,
    ulOptions: UInt32,
    samDesired: UInt32,
    phkResult: CPointer<IntNative>
): Int32

foreign func RegSetValueExW(
    hKey: IntNative,
    lpValueName: CPointer<UInt16>,
    reserved: UInt32,
    dwType: UInt32,
    lpData: CPointer<UInt16>,
    cbData: UInt32
): Int32

foreign func RegDeleteValueW(hKey: IntNative, lpValueName: CPointer<UInt16>): Int32

foreign func RegQueryValueExW(
    hKey: IntNative,
    lpValueName: CPointer<UInt16>,
    lpReserved: CPointer<UInt32>,
    lpType: CPointer<UInt32>,
    lpData: CPointer<UInt8>,
    lpcbData: CPointer<UInt32>
): Int32

foreign func RegCloseKey(hKey: IntNative): Int32

/* ---- 常量 ---- */

let WM_DESTROY: UInt32 = 2
let WM_DISPLAYCHANGE: UInt32 = 0x7E
let WM_NULL: UInt32 = 0
let WM_RBUTTONUP: UInt32 = 0x205
let WM_TRAYICON: UInt32 = 0x8001

let NIM_ADD: UInt32 = 0
let NIM_DELETE: UInt32 = 2
let NIF_MESSAGE: UInt32 = 1
let NIF_ICON: UInt32 = 2
let NIF_TIP: UInt32 = 4

let MF_STRING: UInt32 = 0
let MF_POPUP: UInt32 = 0x10
let MF_CHECKED: UInt32 = 8
let MF_SEPARATOR: UInt32 = 0x800
let TPM_RIGHTBUTTON: UInt32 = 2
let TPM_RETURNCMD: UInt32 = 0x100
let TPM_NONOTIFY: UInt32 = 0x80

let IDM_RIPPLE: UInt32 = 1001
let IDM_TAIL: UInt32 = 1002
let IDM_STRENGTH_LIGHT: UInt32 = 1010
let IDM_STRENGTH_MID: UInt32 = 1011
let IDM_STRENGTH_STRONG: UInt32 = 1012
let IDM_FREQ_05: UInt32 = 1020
let IDM_FREQ_10: UInt32 = 1021
let IDM_FREQ_15: UInt32 = 1022
let IDM_FREQ_20: UInt32 = 1023
let IDM_TAIL_5: UInt32 = 1030
let IDM_TAIL_10: UInt32 = 1031
let IDM_TAIL_15: UInt32 = 1032
let IDM_AUTOSTART: UInt32 = 1040
let IDM_ABOUT: UInt32 = 1050
let IDM_EXIT: UInt32 = 1051

let CURSOR_SHOWING: UInt32 = 1
let CP_UTF8: UInt32 = 65001
let WH_MOUSE_LL: Int32 = 14

let HKEY_CURRENT_USER: IntNative = 0x80000001
let ERROR_SUCCESS: Int32 = 0
let ERROR_FILE_NOT_FOUND: Int32 = 2
let WAIT_OBJECT_0: UInt32 = 0
let WAIT_ABANDONED: UInt32 = 0x80
let WAIT_TIMEOUT: UInt32 = 0x102
let WAIT_FAILED: UInt32 = 0xFFFFFFFF
let KEY_SET_VALUE: UInt32 = 0x0002
let KEY_QUERY_VALUE: UInt32 = 0x0001
let REG_SZ: UInt32 = 1
let SM_CXSMICON: Int32 = 49
let SM_CYSMICON: Int32 = 50
let IMAGE_ICON: UInt32 = 1
let MONITOR_DEFAULTTONEAREST: UInt32 = 2
let MDT_EFFECTIVE_DPI: Int32 = 0
let KW_APP_ICON_RES: IntNative = 101
let IDC_ARROW: IntNative = 32512

func utf8WideBuffer(s: String): CPointer<UInt16> {
    unsafe {
        let cs = LibC.mallocCString(s)
        let need = MultiByteToWideChar(CP_UTF8, 0, cs.getChars(), -1, CPointer<UInt16>(), 0)
        var buf = CPointer<UInt16>()
        if (need > 0) {
            buf = LibC.malloc<UInt16>(count: Int64(need))
            MultiByteToWideChar(CP_UTF8, 0, cs.getChars(), -1, buf, need)
        }
        LibC.free(cs)
        return buf
    }
}
