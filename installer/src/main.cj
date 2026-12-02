package keywave_setup

import std.env.*

main(): Int64 {
    let argv = getCommandLine()
    var cleanup = false
    var cleanupDir = ""
    var quiet = false
    var silent = false
    var desktop = false
    var autostart = false
    var removeConfig = false
    var uninstallFlag = false

    var i = 1
    while (i < argv.size) {
        let a = argv[i]
        if (a == "--cleanup" && i + 1 < argv.size) {
            cleanup = true
            i += 1
            cleanupDir = argv[i]
        } else if (a == "--quiet") {
            quiet = true
        } else if (a == "--silent") {
            silent = true
        } else if (a == "--desktop") {
            desktop = true
        } else if (a == "--autostart") {
            autostart = true
        } else if (a == "--remove-config") {
            removeConfig = true
        } else if (a == "--uninstall") {
            uninstallFlag = true
        }
        i += 1
    }

    if (cleanup) {
        cleanupInstallDir(cleanupDir)
        return 0
    }

    let comHr = unsafe { CoInitializeEx(CPointer<Unit>(), COINIT_APARTMENTTHREADED) }
    let comOk = comHr >= 0
    let inst = unsafe { GetModuleHandleW(CPointer<UInt16>()) }
    let uninstaller = uninstallFlag || endsWithIgnoreCase(fileName(getExePath()), "uninstall.exe")

    var result: Int32 = 0
    if (uninstaller) {
        if (quiet) {
            var ok = doUninstall(removeConfig)
            if (ok) {
                ok = spawnCleanup(getExeDir())
            }
            result = if (ok) { 0 } else { 1 }
        } else {
            unsafe {
                DialogBoxParamW(inst, IDD_UNINSTALL, CPointer<Unit>(),
                    CPointer<UInt8>(uninstallDlgProc), 0)
            }
        }
    } else {
        if (silent) {
            let (ok, _) = doInstall(desktop, autostart)
            result = if (ok) { 0 } else { 1 }
        } else {
            unsafe {
                DialogBoxParamW(inst, IDD_SETUP, CPointer<Unit>(),
                    CPointer<UInt8>(setupDlgProc), 0)
            }
        }
    }

    if (comOk) {
        unsafe { CoUninitialize() }
    }
    return Int64(result)
}
