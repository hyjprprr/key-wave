package keywave_setup

import std.collection.*
import std.env.*
import std.fs.*

let RUN_KEY = "Software\\Microsoft\\Windows\\CurrentVersion\\Run"
let UNINSTALL_KEY = "Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\KeyWave"
let APP_NAME = "KeyWave"
let APP_VERSION = "0.1.1"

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

func wideToUtf8(src: CPointer<UInt16>): String {
    if (src.isNull()) {
        return ""
    }
    unsafe {
        let need = WideCharToMultiByte(CP_UTF8, 0, src, -1, CPointer<UInt8>(), 0,
            CPointer<UInt8>(), CPointer<UInt8>())
        if (need <= 1) {
            return ""
        }
        let total = Int64(need)
        let buf = LibC.malloc<UInt8>(count: total)
        WideCharToMultiByte(CP_UTF8, 0, src, -1, buf, need, CPointer<UInt8>(), CPointer<UInt8>())
        let out = Array<UInt8>(total - 1, repeat: 0)
        var i = 0
        while (i < total - 1) {
            out[i] = buf.read(i)
            i += 1
        }
        LibC.free(buf)
        return String.fromUtf8(out)
    }
}

func join(a: String, b: String): String {
    if (a == "") {
        return b
    }
    if (b == "") {
        return a
    }
    let bytes = a.toArray()
    if (bytes.size > 0) {
        let last = bytes[bytes.size - 1]
        if (last == UInt8(92) || last == UInt8(47)) {
            return a + b
        }
    }
    return a + "\\" + b
}

func parentDir(p: String): String {
    let bytes = p.toArray()
    var i = bytes.size - 1
    while (i >= 0) {
        if (bytes[i] == UInt8(92) || bytes[i] == UInt8(47)) {
            let out = Array<UInt8>(i, repeat: 0)
            var j = 0
            while (j < i) {
                out[j] = bytes[j]
                j += 1
            }
            return String.fromUtf8(out)
        }
        i -= 1
    }
    return ""
}

func fileName(p: String): String {
    let bytes = p.toArray()
    var i = bytes.size - 1
    while (i >= 0) {
        if (bytes[i] == UInt8(92) || bytes[i] == UInt8(47)) {
            let n = bytes.size - i - 1
            let out = Array<UInt8>(n, repeat: 0)
            var j = 0
            while (j < n) {
                out[j] = bytes[i + 1 + j]
                j += 1
            }
            return String.fromUtf8(out)
        }
        i -= 1
    }
    return p
}

func endsWithIgnoreCase(s: String, suffix: String): Bool {
    let a = s.toArray()
    let b = suffix.toArray()
    if (b.size > a.size) {
        return false
    }
    var i = 0
    while (i < b.size) {
        var x = a[a.size - b.size + i]
        var y = b[i]
        if (x >= UInt8(65) && x <= UInt8(90)) {
            x = UInt8(x + 32)
        }
        if (y >= UInt8(65) && y <= UInt8(90)) {
            y = UInt8(y + 32)
        }
        if (x != y) {
            return false
        }
        i += 1
    }
    return true
}

func fileExists(p: String): Bool {
    return exists(Path(p))
}

func ensureDir(dir: String): Bool {
    if (dir == "") {
        return false
    }
    try {
        Directory.create(Path(dir), recursive: true)
    } catch (e: Exception) {
        /* 已存在 */
    }
    return exists(Path(dir))
}

func deleteFileQuiet(p: String): Unit {
    try {
        remove(Path(p))
    } catch (e: Exception) {
        /* 不存在或占用 */
    }
}

func deleteDirQuiet(p: String): Unit {
    try {
        remove(Path(p), recursive: true)
    } catch (e: Exception) {
        /* 不存在或占用 */
    }
}

func copyFile(src: String, dst: String): Bool {
    try {
        copy(Path(src), to: Path(dst), overwrite: true)
        return true
    } catch (e: Exception) {
        return false
    }
}

func fileSizeKB(p: String): UInt32 {
    try {
        let n = File.readFrom(Path(p)).size
        return UInt32((n + 1023) / 1024)
    } catch (e: Exception) {
        return 0
    }
}

func systemRoot(): String {
    if (let Some(v) <- getVariable("SystemRoot")) {
        if (v != "") {
            return v
        }
    }
    return "C:\\Windows"
}

func powershellPath(): String {
    let p = systemRoot() + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
    if (fileExists(p)) {
        return p
    }
    return "powershell.exe"
}

func getExePath(): String {
    return getCommand()
}

func getExeDir(): String {
    return parentDir(getExePath())
}

func getTempDir(): String {
    return getTempDirectory().toString()
}

func getProcessIdText(): String {
    return getProcessId().toString()
}

func folderLocalAppData(): Guid {
    var g = Guid()
    g.data1 = 0xF1B32785
    g.data2 = 0x6FBA
    g.data3 = 0x4FCF
    g.data4[0] = 0x9D
    g.data4[1] = 0x55
    g.data4[2] = 0x7B
    g.data4[3] = 0x8E
    g.data4[4] = 0x7F
    g.data4[5] = 0x15
    g.data4[6] = 0x70
    g.data4[7] = 0x91
    return g
}

func folderRoamingAppData(): Guid {
    var g = Guid()
    g.data1 = 0x3EB685DB
    g.data2 = 0x65F9
    g.data3 = 0x4CF6
    g.data4[0] = 0xA0
    g.data4[1] = 0x3A
    g.data4[2] = 0xE3
    g.data4[3] = 0xEF
    g.data4[4] = 0x65
    g.data4[5] = 0x72
    g.data4[6] = 0x9F
    g.data4[7] = 0x3D
    return g
}

func folderPrograms(): Guid {
    var g = Guid()
    g.data1 = 0xA77F5D77
    g.data2 = 0x2E2B
    g.data3 = 0x44C3
    g.data4[0] = 0xA6
    g.data4[1] = 0xA2
    g.data4[2] = 0xAB
    g.data4[3] = 0xA6
    g.data4[4] = 0x01
    g.data4[5] = 0x05
    g.data4[6] = 0x4A
    g.data4[7] = 0x51
    return g
}

func folderDesktop(): Guid {
    var g = Guid()
    g.data1 = 0xB4BFCC3A
    g.data2 = 0xDB2C
    g.data3 = 0x424C
    g.data4[0] = 0xB0
    g.data4[1] = 0x29
    g.data4[2] = 0x7F
    g.data4[3] = 0xE9
    g.data4[4] = 0x9A
    g.data4[5] = 0x87
    g.data4[6] = 0xC6
    g.data4[7] = 0x41
    return g
}

func knownFolder(g: Guid): String {
    var rg = g
    var path: CPointer<UInt16> = CPointer<UInt16>()
    let hr = unsafe { SHGetKnownFolderPath(inout rg, 0, CPointer<Unit>(), inout path) }
    if (hr != 0 || path.isNull()) {
        return ""
    }
    let out = wideToUtf8(path)
    unsafe { CoTaskMemFree(path) }
    return out
}

func envOrFolder(g: Guid, name: String): String {
    let p = knownFolder(g)
    if (p != "") {
        return p
    }
    if (let Some(v) <- getVariable(name)) {
        return v
    }
    return ""
}

func getInstallDir(): String {
    let local = envOrFolder(folderLocalAppData(), "LOCALAPPDATA")
    if (local == "") {
        return ""
    }
    return join(join(local, "Programs"), "KeyWave")
}

func getStartMenuShortcut(): String {
    let programs = envOrFolder(folderPrograms(), "APPDATA")
    if (programs == "") {
        return ""
    }
    return join(programs, "KeyWave.lnk")
}

func getDesktopShortcut(): String {
    let desktop = envOrFolder(folderDesktop(), "USERPROFILE")
    if (desktop == "") {
        return ""
    }
    return join(desktop, "KeyWave.lnk")
}

func getConfigDir(): String {
    let roaming = envOrFolder(folderRoamingAppData(), "APPDATA")
    if (roaming == "") {
        return ""
    }
    return join(roaming, "KeyWave")
}

func psQuote(s: String): String {
    let bytes = s.toArray()
    var out = ArrayList<UInt8>()
    out.add(UInt8(39))
    for (b in bytes) {
        if (b == UInt8(39)) {
            out.add(UInt8(39))
            out.add(UInt8(39))
        } else {
            out.add(b)
        }
    }
    out.add(UInt8(39))
    return String.fromUtf8(out.toArray())
}

func createShortcut(lnk: String, target: String, workDir: String): Bool {
    if (lnk == "") {
        return false
    }
    let parent = parentDir(lnk)
    if (parent != "" && !ensureDir(parent)) {
        return false
    }
    let script = "\$s=(New-Object -ComObject WScript.Shell).CreateShortcut(" + psQuote(lnk) +
        ");\$s.TargetPath=" + psQuote(target) +
        ";\$s.Arguments='--background';\$s.WorkingDirectory=" + psQuote(workDir) +
        ";\$s.Description='KeyWave';\$s.IconLocation=" + psQuote(target + ",0") + ";\$s.Save()"
    let args = "-NoProfile -NonInteractive -WindowStyle Hidden -Command \"" + script + "\""
    return runHidden(powershellPath(), args, "") == 0
}

func deleteShortcuts(): Unit {
    deleteFileQuiet(getStartMenuShortcut())
    deleteFileQuiet(getDesktopShortcut())
}

func spawnProgram(exe: String, args: String, workDir: String, wait: Bool): Int32 {
    if (exe == "") {
        return -1
    }
    let wExe = utf8WideBuffer(exe)
    var cmd = "\"" + exe + "\""
    if (args != "") {
        cmd += " " + args
    }
    let wCmd = utf8WideBuffer(cmd)
    var wDir = CPointer<UInt16>()
    if (workDir != "") {
        wDir = utf8WideBuffer(workDir)
    }
    var si = WinStartupInfoW()
    si.cb = UInt32(sizeOf<WinStartupInfoW>())
    var pi = WinProcessInformation()
    let ok = unsafe {
        CreateProcessW(wExe, wCmd, CPointer<Unit>(), CPointer<Unit>(), 0, CREATE_NO_WINDOW,
            CPointer<Unit>(), wDir, inout si, inout pi)
    }
    if (!wExe.isNull()) {
        unsafe { LibC.free(wExe) }
    }
    if (!wCmd.isNull()) {
        unsafe { LibC.free(wCmd) }
    }
    if (!wDir.isNull()) {
        unsafe { LibC.free(wDir) }
    }
    if (ok == 0) {
        return -1
    }
    var code: UInt32 = 0
    if (wait) {
        unsafe { WaitForSingleObject(pi.hProcess, INFINITE) }
        unsafe { GetExitCodeProcess(pi.hProcess, inout code) }
    }
    unsafe { CloseHandle(pi.hThread) }
    unsafe { CloseHandle(pi.hProcess) }
    return Int32(code)
}

func spawnHidden(exe: String, args: String, workDir: String): Bool {
    return spawnProgram(exe, args, workDir, false) != -1
}

func runHidden(exe: String, args: String, workDir: String): Int32 {
    return spawnProgram(exe, args, workDir, true)
}

func stopApp(): Unit {
    let tk = join(systemRoot(), "System32\\taskkill.exe")
    if (fileExists(tk)) {
        runHidden(tk, "/IM keywave.exe /F", "")
    }
    sleep(Duration.millisecond * 300)
}

func regCreate(keyPath: String, access: UInt32): IntNative {
    let sub = utf8WideBuffer(keyPath)
    var key: IntNative = 0
    let rc = unsafe {
        RegCreateKeyExW(HKEY_CURRENT_USER, sub, 0, CPointer<UInt16>(), 0, access,
            CPointer<Unit>(), inout key, CPointer<UInt32>())
    }
    if (!sub.isNull()) {
        unsafe { LibC.free(sub) }
    }
    if (rc != ERROR_SUCCESS) {
        return 0
    }
    return key
}

func regSetString(key: IntNative, name: String, value: String): Bool {
    let wName = utf8WideBuffer(name)
    let wValue = utf8WideBuffer(value)
    if (wName.isNull() || wValue.isNull()) {
        if (!wName.isNull()) {
            unsafe { LibC.free(wName) }
        }
        if (!wValue.isNull()) {
            unsafe { LibC.free(wValue) }
        }
        return false
    }
    var n = 0
    while (unsafe { wValue.read(n) } != UInt16(0)) {
        n += 1
    }
    let bytes = UInt32((n + 1) * 2)
    let rc = unsafe { RegSetValueExW(key, wName, 0, REG_SZ, wValue, bytes) }
    unsafe { LibC.free(wName) }
    unsafe { LibC.free(wValue) }
    return rc == ERROR_SUCCESS
}

func regDeleteValue(key: IntNative, name: String): Bool {
    let wName = utf8WideBuffer(name)
    let rc = unsafe { RegDeleteValueW(key, wName) }
    if (!wName.isNull()) {
        unsafe { LibC.free(wName) }
    }
    return rc == ERROR_SUCCESS || rc == ERROR_FILE_NOT_FOUND
}

func isAutostartEnabled(): Bool {
    let sub = utf8WideBuffer(RUN_KEY)
    let name = utf8WideBuffer(APP_NAME)
    var key: IntNative = 0
    let rc = unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, sub, 0, KEY_QUERY_VALUE, inout key) }
    var out = false
    if (rc == ERROR_SUCCESS) {
        var typ: UInt32 = 0
        var size: UInt32 = 0
        let q = unsafe {
            RegQueryValueExW(key, name, CPointer<UInt32>(), inout typ, CPointer<UInt8>(), inout size)
        }
        if (q == ERROR_SUCCESS && size > 0) {
            out = true
        }
        unsafe { RegCloseKey(key) }
    }
    if (!sub.isNull()) {
        unsafe { LibC.free(sub) }
    }
    if (!name.isNull()) {
        unsafe { LibC.free(name) }
    }
    return out
}

func setAutostart(enable: Bool, appPath: String): Bool {
    let key = regCreate(RUN_KEY, KEY_SET_VALUE | KEY_QUERY_VALUE)
    if (key == 0) {
        return false
    }
    var ok = false
    if (enable) {
        ok = regSetString(key, APP_NAME, "\"" + appPath + "\" --background")
    } else {
        ok = regDeleteValue(key, APP_NAME)
    }
    unsafe { RegCloseKey(key) }
    return ok
}

func writeUninstallRegistry(installDir: String, appPath: String, sizeKB: UInt32): Bool {
    let key = regCreate(UNINSTALL_KEY, KEY_WRITE)
    if (key == 0) {
        return false
    }
    let uninstaller = join(installDir, "uninstall.exe")
    var ok = true
    if (!regSetString(key, "DisplayName", APP_NAME)) {
        ok = false
    }
    if (!regSetString(key, "DisplayVersion", APP_VERSION)) {
        ok = false
    }
    if (!regSetString(key, "Publisher", APP_NAME)) {
        ok = false
    }
    if (!regSetString(key, "DisplayIcon", appPath)) {
        ok = false
    }
    if (!regSetString(key, "InstallLocation", installDir)) {
        ok = false
    }
    if (!regSetString(key, "UninstallString", "\"" + uninstaller + "\" --uninstall")) {
        ok = false
    }
    if (!regSetString(key, "QuietUninstallString", "\"" + uninstaller + "\" --uninstall --quiet")) {
        ok = false
    }
    unsafe { RegCloseKey(key) }
    // EstimatedSize 以 KB 计，写入失败不影响卸载入口
    let _size = sizeKB
    return ok
}

func removeUninstallRegistry(): Unit {
    let sub = utf8WideBuffer(UNINSTALL_KEY)
    unsafe { RegDeleteKeyW(HKEY_CURRENT_USER, sub) }
    if (!sub.isNull()) {
        unsafe { LibC.free(sub) }
    }
}

func extractResource(id: Int32, dest: String): (Bool, String) {
    let inst = unsafe { GetModuleHandleW(CPointer<UInt16>()) }
    let res = unsafe { FindResourceW(inst, IntNative(id), RT_RCDATA) }
    if (res.isNull()) {
        return (false, "安装包缺少资源：" + id.toString())
    }
    let size = Int64(unsafe { SizeofResource(inst, res) })
    let data = unsafe { LoadResource(inst, res) }
    if (data.isNull() || size <= 0) {
        return (false, "无法读取安装资源：" + id.toString())
    }
    let ptr = unsafe { LockResource(data) }
    if (ptr.isNull()) {
        return (false, "无法锁定安装资源：" + id.toString())
    }
    let bytes = Array<UInt8>(size, repeat: 0)
    var i = 0
    while (i < size) {
        bytes[i] = unsafe { ptr.read(i) }
        i += 1
    }

    var attempt = 0
    var ok = false
    while (attempt < 30 && !ok) {
        try {
            File.writeTo(Path(dest), bytes)
            ok = true
        } catch (e: Exception) {
            sleep(Duration.millisecond * 100)
        }
        attempt += 1
    }
    if (!ok) {
        return (false, "无法写入文件：" + dest)
    }
    return (true, "")
}

func spawnCleanup(installDir: String): Bool {
    let tempDir = join(getTempDir(), "KeyWaveUninstall_" + getProcessIdText())
    if (!ensureDir(tempDir)) {
        return false
    }
    let self = getExePath()
    let srcDir = getExeDir()
    let tempExe = join(tempDir, "uninstall.exe")
    if (!copyFile(self, tempExe)) {
        return false
    }
    if (!copyFile(join(srcDir, "libcangjie-runtime.dll"), join(tempDir, "libcangjie-runtime.dll"))) {
        return false
    }
    if (!copyFile(join(srcDir, "libboundscheck.dll"), join(tempDir, "libboundscheck.dll"))) {
        return false
    }
    return spawnHidden(tempExe, "--cleanup \"" + installDir + "\"", tempDir)
}

func spawnSelfDeleteDir(dir: String): Unit {
    if (dir == "") {
        return
    }
    let cmd = join(systemRoot(), "System32\\cmd.exe")
    let args = "/c timeout /t 1 /nobreak >nul & del /f /q \"" + dir + "\\*.*\" & rmdir \"" + dir + "\""
    spawnHidden(cmd, args, systemRoot())
}

func cleanupInstallDir(dir: String): Unit {
    if (dir == "") {
        return
    }
    var attempt = 0
    var done = false
    while (attempt < 50 && !done) {
        var entries = ArrayList<FileInfo>()
        try {
            for (e in Directory.readFrom(Path(dir))) {
                entries.add(e)
            }
        } catch (e: Exception) {
            /* 目录可能已删除 */
        }
        for (e in entries) {
            try {
                remove(e.path, recursive: true)
            } catch (err: Exception) {
                deleteFileQuiet(e.path.toString())
            }
        }
        try {
            remove(Path(dir), recursive: true)
            done = true
        } catch (e: Exception) {
            sleep(Duration.millisecond * 200)
        }
        attempt += 1
    }
    spawnSelfDeleteDir(getExeDir())
}
