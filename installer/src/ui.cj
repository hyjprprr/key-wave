package keywave_setup

class DialogState {
    var busy = false
    var done = false
    var cleanupSpawned = false
}

let STATE = DialogState()

func setItem(hDlg: CPointer<Unit>, id: Int32, text: String): Unit {
    let w = utf8WideBuffer(text)
    unsafe { SetDlgItemTextW(hDlg, id, w) }
    if (!w.isNull()) {
        unsafe { LibC.free(w) }
    }
}

func setWindowText(hDlg: CPointer<Unit>, text: String): Unit {
    let w = utf8WideBuffer(text)
    unsafe { SetWindowTextW(hDlg, w) }
    if (!w.isNull()) {
        unsafe { LibC.free(w) }
    }
}

func showError(hDlg: CPointer<Unit>, text: String, caption: String): Unit {
    let wt = utf8WideBuffer(text)
    let wc = utf8WideBuffer(caption)
    unsafe { MessageBoxW(hDlg, wt, wc, 0x10) }
    if (!wt.isNull()) {
        unsafe { LibC.free(wt) }
    }
    if (!wc.isNull()) {
        unsafe { LibC.free(wc) }
    }
}

func setDialogIcon(hDlg: CPointer<Unit>): Unit {
    let inst = unsafe { GetModuleHandleW(CPointer<UInt16>()) }
    let big = unsafe {
        LoadImageW(inst, IDI_KEYWAVE, IMAGE_ICON, GetSystemMetrics(SM_CXICON),
            GetSystemMetrics(SM_CYICON), 0)
    }
    let small = unsafe {
        LoadImageW(inst, IDI_KEYWAVE, IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
            GetSystemMetrics(SM_CYSMICON), 0)
    }
    if (!big.isNull()) {
        unsafe { SendMessageW(hDlg, WM_SETICON, ICON_BIG, IntNative(big.toUIntNative())) }
    }
    if (!small.isNull()) {
        unsafe { SendMessageW(hDlg, WM_SETICON, ICON_SMALL, IntNative(small.toUIntNative())) }
    }
}

func centerDialog(hDlg: CPointer<Unit>): Unit {
    var r = WinRect()
    unsafe { GetWindowRect(hDlg, inout r) }
    let w = r.right - r.left
    let h = r.bottom - r.top
    let sw = unsafe { GetSystemMetrics(SM_CXSCREEN) }
    let sh = unsafe { GetSystemMetrics(SM_CYSCREEN) }
    unsafe {
        SetWindowPos(hDlg, CPointer<Unit>(), (sw - w) / 2, (sh - h) / 2, 0, 0,
            SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)
    }
}

func doInstall(makeDesktop: Bool, enableAutostart: Bool): (Bool, String) {
    stopApp()
    let dir = getInstallDir()
    if (dir == "") {
        return (false, "无法确定安装目录。")
    }
    if (!ensureDir(dir)) {
        return (false, "无法创建安装目录：" + dir)
    }

    let items: Array<(Int32, String)> = [
        (RES_APP, "keywave.exe"),
        (RES_RENDER, "keywave_render.dll"),
        (RES_D3D, "d3dcompiler_47.dll"),
        (RES_RUNTIME, "libcangjie-runtime.dll"),
        (RES_BOUNDSCHECK, "libboundscheck.dll"),
        (RES_README, "README.md"),
    ]
    var totalKB: UInt32 = 0
    for (item in items) {
        let dest = join(dir, item[1])
        let (ok, err) = extractResource(item[0], dest)
        if (!ok) {
            return (false, err)
        }
        totalKB += fileSizeKB(dest)
    }

    let appPath = join(dir, "keywave.exe")
    if (!copyFile(getExePath(), join(dir, "uninstall.exe"))) {
        return (false, "无法安装卸载程序。")
    }
    if (!createShortcut(getStartMenuShortcut(), appPath, dir)) {
        return (false, "无法创建开始菜单快捷方式。")
    }
    if (makeDesktop) {
        createShortcut(getDesktopShortcut(), appPath, dir)
    }
    setAutostart(enableAutostart, appPath)
    if (!writeUninstallRegistry(dir, appPath, totalKB)) {
        return (false, "无法写入卸载信息。")
    }
    spawnHidden(appPath, "--background", dir)
    return (true, "")
}

func doUninstall(removeConfig: Bool): Bool {
    stopApp()
    setAutostart(false, "")
    deleteShortcuts()
    removeUninstallRegistry()
    if (removeConfig) {
        let cfgDir = getConfigDir()
        if (cfgDir != "") {
            deleteFileQuiet(join(cfgDir, "config.json"))
            deleteDirQuiet(cfgDir)
        }
    }
    return true
}

@C
func setupDlgProc(hDlg: CPointer<Unit>, msg: UInt32, wParam: UIntNative,
    _lParam: IntNative): IntNative {
    if (msg == WM_INITDIALOG) {
        setDialogIcon(hDlg)
        setWindowText(hDlg, "KeyWave 安装程序")
        setItem(hDlg, IDC_TITLE, "KeyWave")
        setItem(hDlg, IDC_SUBTITLE, "光标水波纹美化 · 当前用户安装，无需管理员权限")
        setItem(hDlg, IDC_LABEL, "安装位置：")
        setItem(hDlg, IDC_PATH, getInstallDir())
        unsafe { SendDlgItemMessageW(hDlg, IDC_PATH, EM_SETSEL, 0, 0) }
        setItem(hDlg, IDC_DESKTOP, "创建桌面快捷方式")
        setItem(hDlg, IDC_AUTOSTART, "开机自动启动")
        let desktop = if (fileExists(getDesktopShortcut())) { BST_CHECKED } else { BST_UNCHECKED }
        let autostart = if (isAutostartEnabled()) { BST_CHECKED } else { BST_UNCHECKED }
        unsafe { CheckDlgButton(hDlg, IDC_DESKTOP, desktop) }
        unsafe { CheckDlgButton(hDlg, IDC_AUTOSTART, autostart) }
        setItem(hDlg, IDC_STATUS, "安装到当前用户目录，安装包不会请求管理员权限。")
        setItem(hDlg, IDOK, "安装")
        setItem(hDlg, IDCANCEL, "取消")
        unsafe { SetFocus(GetDlgItem(hDlg, IDOK)) }
        centerDialog(hDlg)
        unsafe { PostMessageW(hDlg, WM_APP_READY, 0, 0) }
        return 1
    }
    if (msg == WM_APP_READY) {
        unsafe { SetFocus(GetDlgItem(hDlg, IDOK)) }
        return 1
    }
    if (msg == WM_COMMAND) {
        let id = Int32(wParam & UIntNative(0xFFFF))
        if (id == IDOK) {
            if (STATE.done) {
                unsafe { EndDialog(hDlg, IntNative(IDOK)) }
                return 1
            }
            if (STATE.busy) {
                return 1
            }
            STATE.busy = true
            unsafe {
                EnableWindow(GetDlgItem(hDlg, IDOK), 0)
                EnableWindow(GetDlgItem(hDlg, IDCANCEL), 0)
                EnableWindow(GetDlgItem(hDlg, IDC_DESKTOP), 0)
                EnableWindow(GetDlgItem(hDlg, IDC_AUTOSTART), 0)
            }
            setItem(hDlg, IDC_STATUS, "正在安装，请稍候...")
            unsafe { UpdateWindow(hDlg) }

            let desktop = unsafe { IsDlgButtonChecked(hDlg, IDC_DESKTOP) } == BST_CHECKED
            let autostart = unsafe { IsDlgButtonChecked(hDlg, IDC_AUTOSTART) } == BST_CHECKED
            let (ok, err) = doInstall(desktop, autostart)
            STATE.busy = false
            if (ok) {
                STATE.done = true
                setItem(hDlg, IDC_STATUS, "安装完成，KeyWave 已启动，图标位于通知区域。")
                setItem(hDlg, IDOK, "完成")
                unsafe { EnableWindow(GetDlgItem(hDlg, IDOK), 1) }
                unsafe { SetFocus(GetDlgItem(hDlg, IDOK)) }
            } else {
                setItem(hDlg, IDC_STATUS, "安装失败。")
                showError(hDlg, err, "KeyWave 安装失败")
                unsafe {
                    EnableWindow(GetDlgItem(hDlg, IDOK), 1)
                    EnableWindow(GetDlgItem(hDlg, IDCANCEL), 1)
                    EnableWindow(GetDlgItem(hDlg, IDC_DESKTOP), 1)
                    EnableWindow(GetDlgItem(hDlg, IDC_AUTOSTART), 1)
                }
            }
            return 1
        }
        if (id == IDCANCEL) {
            if (!STATE.busy) {
                unsafe { EndDialog(hDlg, IntNative(IDCANCEL)) }
            }
            return 1
        }
        return 0
    }
    if (msg == WM_CLOSE) {
        if (!STATE.busy) {
            unsafe { EndDialog(hDlg, IntNative(IDCANCEL)) }
        }
        return 1
    }
    return 0
}

@C
func uninstallDlgProc(hDlg: CPointer<Unit>, msg: UInt32, wParam: UIntNative,
    _lParam: IntNative): IntNative {
    if (msg == WM_INITDIALOG) {
        setDialogIcon(hDlg)
        setWindowText(hDlg, "KeyWave 卸载程序")
        setItem(hDlg, IDC_TITLE, "卸载 KeyWave")
        setItem(hDlg, IDC_SUBTITLE, "将从当前用户目录移除 KeyWave，程序和快捷方式会被删除。")
        setItem(hDlg, IDC_LABEL, "安装目录：")
        setItem(hDlg, IDC_PATH, getExeDir())
        unsafe { SendDlgItemMessageW(hDlg, IDC_PATH, EM_SETSEL, 0, 0) }
        setItem(hDlg, IDC_REMOVE_CONFIG, "同时删除配置文件（%APPDATA%\\KeyWave）")
        setItem(hDlg, IDC_STATUS, "点击“卸载”开始。")
        setItem(hDlg, IDOK, "卸载")
        setItem(hDlg, IDCANCEL, "取消")
        unsafe { CheckDlgButton(hDlg, IDC_REMOVE_CONFIG, BST_UNCHECKED) }
        unsafe { SetFocus(GetDlgItem(hDlg, IDOK)) }
        centerDialog(hDlg)
        unsafe { PostMessageW(hDlg, WM_APP_READY, 0, 0) }
        return 1
    }
    if (msg == WM_APP_READY) {
        unsafe { SetFocus(GetDlgItem(hDlg, IDOK)) }
        return 1
    }
    if (msg == WM_COMMAND) {
        let id = Int32(wParam & UIntNative(0xFFFF))
        if (id == IDOK) {
            if (STATE.done) {
                if (!STATE.cleanupSpawned) {
                    if (!spawnCleanup(getExeDir())) {
                        showError(hDlg, "无法启动卸载清理程序。", "KeyWave 卸载")
                    }
                    STATE.cleanupSpawned = true
                }
                unsafe { EndDialog(hDlg, IntNative(IDOK)) }
                return 1
            }
            if (STATE.busy) {
                return 1
            }
            STATE.busy = true
            unsafe {
                EnableWindow(GetDlgItem(hDlg, IDOK), 0)
                EnableWindow(GetDlgItem(hDlg, IDCANCEL), 0)
                EnableWindow(GetDlgItem(hDlg, IDC_REMOVE_CONFIG), 0)
            }
            setItem(hDlg, IDC_STATUS, "正在卸载...")
            unsafe { UpdateWindow(hDlg) }

            let removeConfig = unsafe { IsDlgButtonChecked(hDlg, IDC_REMOVE_CONFIG) } == BST_CHECKED
            let ok = doUninstall(removeConfig)
            STATE.busy = false
            if (ok) {
                STATE.done = true
                setItem(hDlg, IDC_STATUS, "卸载完成，点击“关闭”后清理程序文件。")
                setItem(hDlg, IDOK, "关闭")
                unsafe { EnableWindow(GetDlgItem(hDlg, IDOK), 1) }
                unsafe { SetFocus(GetDlgItem(hDlg, IDOK)) }
            } else {
                setItem(hDlg, IDC_STATUS, "卸载失败。")
                showError(hDlg, "无法完成卸载。", "KeyWave 卸载失败")
                unsafe {
                    EnableWindow(GetDlgItem(hDlg, IDOK), 1)
                    EnableWindow(GetDlgItem(hDlg, IDCANCEL), 1)
                    EnableWindow(GetDlgItem(hDlg, IDC_REMOVE_CONFIG), 1)
                }
            }
            return 1
        }
        if (id == IDCANCEL) {
            if (!STATE.busy) {
                unsafe { EndDialog(hDlg, IntNative(IDCANCEL)) }
            }
            return 1
        }
        return 0
    }
    if (msg == WM_CLOSE) {
        if (!STATE.busy) {
            if (STATE.done && !STATE.cleanupSpawned) {
                spawnCleanup(getExeDir())
                STATE.cleanupSpawned = true
            }
            var result: IntNative = IntNative(IDCANCEL)
            if (STATE.done) {
                result = IntNative(IDOK)
            }
            unsafe { EndDialog(hDlg, result) }
        }
        return 1
    }
    return 0
}
