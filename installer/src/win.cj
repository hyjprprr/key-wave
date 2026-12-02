package keywave_setup

@C
struct WinRect {
    var left: Int32 = 0
    var top: Int32 = 0
    var right: Int32 = 0
    var bottom: Int32 = 0
}

@C
struct WinStartupInfoW {
    var cb: UInt32 = 0
    var lpReserved: CPointer<UInt16> = CPointer<UInt16>()
    var lpDesktop: CPointer<UInt16> = CPointer<UInt16>()
    var lpTitle: CPointer<UInt16> = CPointer<UInt16>()
    var dwX: UInt32 = 0
    var dwY: UInt32 = 0
    var dwXSize: UInt32 = 0
    var dwYSize: UInt32 = 0
    var dwXCountChars: UInt32 = 0
    var dwYCountChars: UInt32 = 0
    var dwFillAttribute: UInt32 = 0
    var dwFlags: UInt32 = 0
    var wShowWindow: UInt16 = 0
    var cbReserved2: UInt16 = 0
    var lpReserved2: CPointer<UInt8> = CPointer<UInt8>()
    var hStdInput: CPointer<Unit> = CPointer<Unit>()
    var hStdOutput: CPointer<Unit> = CPointer<Unit>()
    var hStdError: CPointer<Unit> = CPointer<Unit>()
}

@C
struct WinProcessInformation {
    var hProcess: CPointer<Unit> = CPointer<Unit>()
    var hThread: CPointer<Unit> = CPointer<Unit>()
    var dwProcessId: UInt32 = 0
    var dwThreadId: UInt32 = 0
}

@C
struct Guid {
    var data1: UInt32 = 0
    var data2: UInt16 = 0
    var data3: UInt16 = 0
    var data4: VArray<UInt8, $8> = VArray<UInt8, $8>(repeat: 0)
}

foreign func GetModuleHandleW(lpModuleName: CPointer<UInt16>): CPointer<Unit>

foreign func GetLastError(): UInt32

foreign func CloseHandle(hObject: CPointer<Unit>): Int32

foreign func WaitForSingleObject(hHandle: CPointer<Unit>, dwMilliseconds: UInt32): UInt32

foreign func GetExitCodeProcess(hProcess: CPointer<Unit>, lpExitCode: CPointer<UInt32>): Int32

foreign func CreateProcessW(
    lpApplicationName: CPointer<UInt16>,
    lpCommandLine: CPointer<UInt16>,
    lpProcessAttributes: CPointer<Unit>,
    lpThreadAttributes: CPointer<Unit>,
    bInheritHandles: Int32,
    dwCreationFlags: UInt32,
    lpEnvironment: CPointer<Unit>,
    lpCurrentDirectory: CPointer<UInt16>,
    lpStartupInfo: CPointer<WinStartupInfoW>,
    lpProcessInformation: CPointer<WinProcessInformation>
): Int32

foreign func FindResourceW(hModule: CPointer<Unit>, lpName: IntNative, lpType: IntNative): CPointer<Unit>

foreign func SizeofResource(hModule: CPointer<Unit>, hResInfo: CPointer<Unit>): UInt32

foreign func LoadResource(hModule: CPointer<Unit>, hResInfo: CPointer<Unit>): CPointer<Unit>

foreign func LockResource(hResData: CPointer<Unit>): CPointer<UInt8>

foreign func MultiByteToWideChar(
    codePage: UInt32,
    flags: UInt32,
    src: CPointer<UInt8>,
    srcLen: Int32,
    dst: CPointer<UInt16>,
    dstLen: Int32
): Int32

foreign func WideCharToMultiByte(
    codePage: UInt32,
    flags: UInt32,
    src: CPointer<UInt16>,
    srcLen: Int32,
    dst: CPointer<UInt8>,
    dstLen: Int32,
    defaultChar: CPointer<UInt8>,
    usedDefault: CPointer<UInt8>
): Int32

foreign func LoadImageW(
    hInstance: CPointer<Unit>,
    name: IntNative,
    imageType: UInt32,
    cx: Int32,
    cy: Int32,
    fuLoad: UInt32
): CPointer<Unit>

foreign func GetSystemMetrics(nIndex: Int32): Int32

foreign func SetWindowTextW(hWnd: CPointer<Unit>, text: CPointer<UInt16>): Int32

foreign func SetDlgItemTextW(hDlg: CPointer<Unit>, nIDDlgItem: Int32, text: CPointer<UInt16>): Int32

foreign func GetDlgItem(hDlg: CPointer<Unit>, nIDDlgItem: Int32): CPointer<Unit>

foreign func EnableWindow(hWnd: CPointer<Unit>, bEnable: Int32): Int32

foreign func IsDlgButtonChecked(hDlg: CPointer<Unit>, nIDButton: Int32): UInt32

foreign func CheckDlgButton(hDlg: CPointer<Unit>, nIDButton: Int32, uCheck: UInt32): Int32

foreign func SendDlgItemMessageW(
    hDlg: CPointer<Unit>,
    nIDDlgItem: Int32,
    msg: UInt32,
    wParam: UIntNative,
    lParam: IntNative
): IntNative

foreign func SendMessageW(hWnd: CPointer<Unit>, msg: UInt32, wParam: UIntNative, lParam: IntNative): IntNative

foreign func SetFocus(hWnd: CPointer<Unit>): CPointer<Unit>

foreign func PostMessageW(hWnd: CPointer<Unit>, msg: UInt32, wParam: UIntNative, lParam: IntNative): Int32

foreign func UpdateWindow(hWnd: CPointer<Unit>): Int32

foreign func EndDialog(hDlg: CPointer<Unit>, nResult: IntNative): Int32

foreign func DialogBoxParamW(
    hInstance: CPointer<Unit>,
    lpTemplateName: IntNative,
    hWndParent: CPointer<Unit>,
    lpDialogFunc: CPointer<UInt8>,
    dwInitParam: IntNative
): IntNative

foreign func GetWindowRect(hWnd: CPointer<Unit>, lpRect: CPointer<WinRect>): Int32

foreign func SetWindowPos(
    hWnd: CPointer<Unit>,
    hWndInsertAfter: CPointer<Unit>,
    x: Int32,
    y: Int32,
    cx: Int32,
    cy: Int32,
    uFlags: UInt32
): Int32

foreign func MessageBoxW(hWnd: CPointer<Unit>, text: CPointer<UInt16>, caption: CPointer<UInt16>,
    uType: UInt32): Int32

foreign func SHGetKnownFolderPath(
    rfid: CPointer<Guid>,
    dwFlags: UInt32,
    hToken: CPointer<Unit>,
    ppszPath: CPointer<CPointer<UInt16>>
): Int32

foreign func CoInitializeEx(pvReserved: CPointer<Unit>, dwCoInit: UInt32): Int32

foreign func CoUninitialize(): Unit

foreign func CoTaskMemFree(pv: CPointer<UInt16>): Unit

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

foreign func RegDeleteKeyW(hKey: IntNative, lpSubKey: CPointer<UInt16>): Int32

let WM_INITDIALOG: UInt32 = 0x0110
let WM_COMMAND: UInt32 = 0x0111
let WM_CLOSE: UInt32 = 0x0010
let WM_SETICON: UInt32 = 0x0080
let WM_APP_READY: UInt32 = 0x8001

let IDOK: Int32 = 1
let IDCANCEL: Int32 = 2
let IDD_SETUP: IntNative = 100
let IDD_UNINSTALL: IntNative = 101
let IDI_KEYWAVE: IntNative = 101

let IDC_PATH: Int32 = 1000
let IDC_DESKTOP: Int32 = 1001
let IDC_AUTOSTART: Int32 = 1002
let IDC_STATUS: Int32 = 1003
let IDC_REMOVE_CONFIG: Int32 = 1004
let IDC_TITLE: Int32 = 1005
let IDC_SUBTITLE: Int32 = 1006
let IDC_LABEL: Int32 = 1007

let RES_APP: Int32 = 201
let RES_RENDER: Int32 = 202
let RES_D3D: Int32 = 203
let RES_README: Int32 = 204
let RES_RUNTIME: Int32 = 206
let RES_BOUNDSCHECK: Int32 = 207

let BST_CHECKED: UInt32 = 1
let BST_UNCHECKED: UInt32 = 0
let ICON_SMALL: UIntNative = 0
let ICON_BIG: UIntNative = 1
let IMAGE_ICON: UInt32 = 1
let SM_CXSCREEN: Int32 = 0
let SM_CYSCREEN: Int32 = 1
let SM_CXICON: Int32 = 11
let SM_CYICON: Int32 = 12
let SM_CXSMICON: Int32 = 49
let SM_CYSMICON: Int32 = 50
let SWP_NOSIZE: UInt32 = 0x0001
let SWP_NOZORDER: UInt32 = 0x0004
let SWP_NOACTIVATE: UInt32 = 0x0010
let EM_SETSEL: UInt32 = 0x00B1

let CREATE_NO_WINDOW: UInt32 = 0x08000000
let INFINITE: UInt32 = 0xFFFFFFFF
let RT_RCDATA: IntNative = 10
let CP_UTF8: UInt32 = 65001
let COINIT_APARTMENTTHREADED: UInt32 = 2

let HKEY_CURRENT_USER: IntNative = 0x80000001
let ERROR_SUCCESS: Int32 = 0
let ERROR_FILE_NOT_FOUND: Int32 = 2
let KEY_SET_VALUE: UInt32 = 0x0002
let KEY_QUERY_VALUE: UInt32 = 0x0001
let KEY_WRITE: UInt32 = 0x20006
let REG_SZ: UInt32 = 1
