#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <shellapi.h>

#include <string>

#ifndef KEYWAVE_UNINSTALLER
#define KEYWAVE_UNINSTALLER 0
#endif

namespace {

const wchar_t* kAppName = L"KeyWave";
const wchar_t* kVersion = L"0.1.0";
const wchar_t* kRunKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
const wchar_t* kUninstallKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\KeyWave";
const wchar_t* kWindowClass = L"KeyWaveTrayWnd";
const wchar_t* kWindowTitle = L"KeyWaveTrayWnd";

const int IDI_KEYWAVE = 101;
const int IDD_SETUP = 100;
const int IDD_UNINSTALL = 101;

const int IDC_PATH = 1000;
const int IDC_DESKTOP = 1001;
const int IDC_AUTOSTART = 1002;
const int IDC_STATUS = 1003;
const int IDC_REMOVE_CONFIG = 1004;
const int IDC_TITLE = 1005;
const int IDC_SUBTITLE = 1006;
const int IDC_LABEL = 1007;

const int RES_APP = 201;
const int RES_RENDER = 202;
const int RES_D3D = 203;
const int RES_README = 204;
const int RES_UNINSTALL = 205;
const int RES_RUNTIME = 206;
const int RES_BOUNDSCHECK = 207;

bool g_busy = false;
bool g_done = false;
bool g_cleanupSpawned = false;

std::wstring GetExePath() {
    wchar_t buf[MAX_PATH] = {0};
    DWORD n = GetModuleFileNameW(nullptr, buf, MAX_PATH);
    return std::wstring(buf, n);
}

std::wstring GetExeDir() {
    std::wstring p = GetExePath();
    size_t pos = p.find_last_of(L"\\/");
    return pos == std::wstring::npos ? p : p.substr(0, pos);
}

std::wstring ParentDir(const std::wstring& p) {
    size_t pos = p.find_last_of(L"\\/");
    return pos == std::wstring::npos ? L"" : p.substr(0, pos);
}

std::wstring Join(const std::wstring& a, const std::wstring& b) {
    if (a.empty()) return b;
    wchar_t last = a.back();
    if (last == L'\\' || last == L'/') return a + b;
    return a + L"\\" + b;
}

std::wstring KnownFolder(REFKNOWNFOLDERID id) {
    PWSTR p = nullptr;
    if (FAILED(SHGetKnownFolderPath(id, 0, nullptr, &p))) return L"";
    std::wstring s(p);
    CoTaskMemFree(p);
    return s;
}

std::wstring GetInstallDir() {
    std::wstring local = KnownFolder(FOLDERID_LocalAppData);
    return Join(Join(local, L"Programs"), L"KeyWave");
}

std::wstring GetStartMenuShortcut() {
    return Join(KnownFolder(FOLDERID_Programs), L"KeyWave.lnk");
}

std::wstring GetDesktopShortcut() {
    return Join(KnownFolder(FOLDERID_Desktop), L"KeyWave.lnk");
}

std::wstring GetConfigDir() {
    return Join(KnownFolder(FOLDERID_RoamingAppData), L"KeyWave");
}

bool FileExists(const std::wstring& p) {
    DWORD attr = GetFileAttributesW(p.c_str());
    return attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

bool EnsureDirectory(const std::wstring& dir) {
    int rc = SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
    return rc == ERROR_SUCCESS || rc == ERROR_ALREADY_EXISTS || rc == ERROR_FILE_EXISTS;
}

void StopApp() {
    HWND hwnd = FindWindowW(kWindowClass, kWindowTitle);
    if (hwnd != nullptr) {
        PostMessageW(hwnd, WM_CLOSE, 0, 0);
        for (int i = 0; i < 50 && IsWindow(hwnd); ++i) Sleep(100);
        if (IsWindow(hwnd)) {
            DWORD pid = 0;
            GetWindowThreadProcessId(hwnd, &pid);
            if (pid != 0) {
                HANDLE proc = OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, pid);
                if (proc != nullptr) {
                    TerminateProcess(proc, 1);
                    WaitForSingleObject(proc, 3000);
                    CloseHandle(proc);
                }
            }
        }
        Sleep(300);
    }
}

bool ExtractResource(HINSTANCE inst, int id, const std::wstring& dest, std::wstring& err) {
    HRSRC res = FindResourceW(inst, MAKEINTRESOURCEW(id), RT_RCDATA);
    if (res == nullptr) {
        err = L"安装包缺少资源：" + std::to_wstring(id);
        return false;
    }
    DWORD size = SizeofResource(inst, res);
    HGLOBAL data = LoadResource(inst, res);
    void* ptr = data == nullptr ? nullptr : LockResource(data);
    if (ptr == nullptr || size == 0) {
        err = L"无法读取安装资源：" + std::to_wstring(id);
        return false;
    }

    HANDLE file = INVALID_HANDLE_VALUE;
    for (int attempt = 0; attempt < 30; ++attempt) {
        file = CreateFileW(dest.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
        if (file != INVALID_HANDLE_VALUE) break;
        Sleep(100);
    }
    if (file == INVALID_HANDLE_VALUE) {
        err = L"无法写入文件：" + dest;
        return false;
    }
    DWORD written = 0;
    BOOL ok = WriteFile(file, ptr, size, &written, nullptr);
    CloseHandle(file);
    if (!ok || written != size) {
        err = L"写入文件失败：" + dest;
        return false;
    }
    return true;
}

DWORD FileSizeKB(const std::wstring& p) {
    HANDLE file = CreateFileW(p.c_str(), GENERIC_READ,
                              FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                              nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return 0;
    LARGE_INTEGER size{};
    GetFileSizeEx(file, &size);
    CloseHandle(file);
    return static_cast<DWORD>((size.QuadPart + 1023) / 1024);
}

bool CreateShortcut(const std::wstring& lnk, const std::wstring& target,
                    const std::wstring& workDir, const std::wstring& desc) {
    IShellLinkW* link = nullptr;
    HRESULT hr = CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                  IID_IShellLinkW, reinterpret_cast<void**>(&link));
    if (FAILED(hr)) return false;

    link->SetPath(target.c_str());
    link->SetArguments(L"--background");
    link->SetWorkingDirectory(workDir.c_str());
    link->SetDescription(desc.c_str());
    link->SetIconLocation(target.c_str(), 0);

    IPersistFile* pf = nullptr;
    bool ok = false;
    if (SUCCEEDED(link->QueryInterface(IID_IPersistFile, reinterpret_cast<void**>(&pf)))) {
        EnsureDirectory(ParentDir(lnk));
        ok = SUCCEEDED(pf->Save(lnk.c_str(), TRUE));
        pf->Release();
    }
    link->Release();
    return ok;
}

bool IsAutostartEnabled() {
    wchar_t buf[1024] = {0};
    DWORD size = sizeof(buf);
    LONG rc = RegGetValueW(HKEY_CURRENT_USER, kRunKey, kAppName, RRF_RT_REG_SZ,
                           nullptr, buf, &size);
    return rc == ERROR_SUCCESS && buf[0] != 0;
}

bool SetAutostart(bool enable, const std::wstring& appPath) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, kRunKey, 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
        return false;
    }
    bool ok = false;
    if (enable) {
        std::wstring cmd = L"\"" + appPath + L"\" --background";
        ok = RegSetValueExW(key, kAppName, 0, REG_SZ,
                            reinterpret_cast<const BYTE*>(cmd.c_str()),
                            static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
    } else {
        LONG rc = RegDeleteValueW(key, kAppName);
        ok = rc == ERROR_SUCCESS || rc == ERROR_FILE_NOT_FOUND;
    }
    RegCloseKey(key);
    return ok;
}

bool WriteUninstallRegistry(const std::wstring& installDir, const std::wstring& appPath,
                            DWORD sizeKB) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, kUninstallKey, 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
        return false;
    }
    auto setStr = [&](const wchar_t* name, const std::wstring& value) {
        RegSetValueExW(key, name, 0, REG_SZ,
                       reinterpret_cast<const BYTE*>(value.c_str()),
                       static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
    };
    setStr(L"DisplayName", L"KeyWave");
    setStr(L"DisplayVersion", kVersion);
    setStr(L"Publisher", L"KeyWave");
    setStr(L"DisplayIcon", appPath);
    setStr(L"InstallLocation", installDir);
    setStr(L"UninstallString", L"\"" + Join(installDir, L"uninstall.exe") + L"\"");
    setStr(L"QuietUninstallString", L"\"" + Join(installDir, L"uninstall.exe") + L"\" --quiet");
    DWORD one = 1;
    RegSetValueExW(key, L"NoModify", 0, REG_DWORD,
                   reinterpret_cast<const BYTE*>(&one), sizeof(one));
    RegSetValueExW(key, L"NoRepair", 0, REG_DWORD,
                   reinterpret_cast<const BYTE*>(&one), sizeof(one));
    RegSetValueExW(key, L"EstimatedSize", 0, REG_DWORD,
                   reinterpret_cast<const BYTE*>(&sizeKB), sizeof(sizeKB));
    RegCloseKey(key);
    return true;
}

void RemoveUninstallRegistry() {
    RegDeleteTreeW(HKEY_CURRENT_USER, kUninstallKey);
}

void DeleteShortcuts() {
    DeleteFileW(GetStartMenuShortcut().c_str());
    DeleteFileW(GetDesktopShortcut().c_str());
}

bool SpawnCleanup(const std::wstring& installDir, std::wstring& err);

bool DoInstall(bool makeDesktop, bool enableAutostart, std::wstring& err) {
    StopApp();

    std::wstring dir = GetInstallDir();
    if (dir.empty() || !EnsureDirectory(dir)) {
        err = L"无法创建安装目录：" + dir;
        return false;
    }

    struct Item {
        int id;
        const wchar_t* name;
    };
    static const Item kItems[] = {
        {RES_APP, L"keywave.exe"},
        {RES_RENDER, L"keywave_render.dll"},
        {RES_D3D, L"d3dcompiler_47.dll"},
        {RES_RUNTIME, L"libcangjie-runtime.dll"},
        {RES_BOUNDSCHECK, L"libboundscheck.dll"},
        {RES_README, L"README.md"},
        {RES_UNINSTALL, L"uninstall.exe"},
    };

    HINSTANCE inst = GetModuleHandleW(nullptr);
    DWORD totalKB = 0;
    for (const Item& item : kItems) {
        std::wstring dest = Join(dir, item.name);
        if (!ExtractResource(inst, item.id, dest, err)) return false;
        totalKB += FileSizeKB(dest);
    }

    std::wstring appPath = Join(dir, L"keywave.exe");
    if (!CreateShortcut(GetStartMenuShortcut(), appPath, dir,
                        L"KeyWave 光标水波纹")) {
        err = L"无法创建开始菜单快捷方式。";
        return false;
    }
    if (makeDesktop) {
        CreateShortcut(GetDesktopShortcut(), appPath, dir, L"KeyWave 光标水波纹");
    }
    SetAutostart(enableAutostart, appPath);
    if (!WriteUninstallRegistry(dir, appPath, totalKB)) {
        err = L"无法写入卸载信息。";
        return false;
    }

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    std::wstring cmd = L"\"" + appPath + L"\" --background";
    if (CreateProcessW(appPath.c_str(), cmd.data(), nullptr, nullptr, FALSE,
                       CREATE_NO_WINDOW, nullptr, dir.c_str(), &si, &pi)) {
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
    return true;
}

bool DoUninstall(bool removeConfig, std::wstring& err) {
    StopApp();
    SetAutostart(false, L"");
    DeleteShortcuts();
    RemoveUninstallRegistry();

    if (removeConfig) {
        std::wstring cfgDir = GetConfigDir();
        if (!cfgDir.empty()) {
            DeleteFileW(Join(cfgDir, L"config.json").c_str());
            RemoveDirectoryW(cfgDir.c_str());
        }
    }

    (void)err;
    return true;
}

bool SpawnCleanup(const std::wstring& installDir, std::wstring& err) {
    std::wstring self = GetExePath();
    wchar_t temp[MAX_PATH] = {0};
    DWORD n = GetTempPathW(MAX_PATH, temp);
    if (n == 0 || n >= MAX_PATH) {
        err = L"无法获取临时目录。";
        return false;
    }
    std::wstring tmp = Join(temp, L"KeyWaveUninstall_" +
                                      std::to_wstring(GetCurrentProcessId()) + L".exe");
    if (!CopyFileW(self.c_str(), tmp.c_str(), FALSE)) {
        err = L"无法创建卸载清理程序。";
        return false;
    }

    std::wstring cmd = L"\"" + tmp + L"\" --cleanup \"" + installDir + L"\"";
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (!CreateProcessW(tmp.c_str(), cmd.data(), nullptr, nullptr, FALSE,
                        CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
        DeleteFileW(tmp.c_str());
        err = L"无法启动卸载清理程序。";
        return false;
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return true;
}

void SpawnSelfDelete(const std::wstring& selfPath) {
    wchar_t sysDir[MAX_PATH] = {0};
    GetSystemDirectoryW(sysDir, MAX_PATH);
    std::wstring cmdPath = Join(sysDir, L"cmd.exe");
    std::wstring cmdLine = L"\"" + cmdPath +
                           L"\" /c timeout /t 1 /nobreak >nul & del /f /q \"" +
                           selfPath + L"\"";
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (CreateProcessW(cmdPath.c_str(), cmdLine.data(), nullptr, nullptr, FALSE,
                       CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
}

void CleanupInstallDir(const std::wstring& dir, const std::wstring& selfPath) {
    for (int attempt = 0; attempt < 40; ++attempt) {
        bool all = true;
        WIN32_FIND_DATAW fd{};
        HANDLE find = FindFirstFileW(Join(dir, L"*").c_str(), &fd);
        if (find != INVALID_HANDLE_VALUE) {
            do {
                if (wcscmp(fd.cFileName, L".") == 0 || wcscmp(fd.cFileName, L"..") == 0) {
                    continue;
                }
                std::wstring path = Join(dir, fd.cFileName);
                if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
                    if (!RemoveDirectoryW(path.c_str())) all = false;
                } else {
                    if (!DeleteFileW(path.c_str())) all = false;
                }
            } while (FindNextFileW(find, &fd));
            FindClose(find);
        }
        if (all && RemoveDirectoryW(dir.c_str())) break;
        Sleep(200);
    }
    SpawnSelfDelete(selfPath);
}

void SetDialogIcon(HWND hDlg) {
    HINSTANCE inst = GetModuleHandleW(nullptr);
    HICON big = static_cast<HICON>(LoadImageW(
        inst, MAKEINTRESOURCEW(IDI_KEYWAVE), IMAGE_ICON,
        GetSystemMetrics(SM_CXICON), GetSystemMetrics(SM_CYICON), 0));
    HICON small = static_cast<HICON>(LoadImageW(
        inst, MAKEINTRESOURCEW(IDI_KEYWAVE), IMAGE_ICON,
        GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
    if (big != nullptr) SendMessageW(hDlg, WM_SETICON, ICON_BIG,
                                     reinterpret_cast<LPARAM>(big));
    if (small != nullptr) SendMessageW(hDlg, WM_SETICON, ICON_SMALL,
                                       reinterpret_cast<LPARAM>(small));
}

void CenterDialog(HWND hDlg) {
    RECT r{};
    GetWindowRect(hDlg, &r);
    int w = r.right - r.left;
    int h = r.bottom - r.top;
    int sw = GetSystemMetrics(SM_CXSCREEN);
    int sh = GetSystemMetrics(SM_CYSCREEN);
    SetWindowPos(hDlg, nullptr, (sw - w) / 2, (sh - h) / 2, 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

INT_PTR CALLBACK SetupDlgProc(HWND hDlg, UINT msg, WPARAM wParam, LPARAM lParam) {
    (void)lParam;
    switch (msg) {
    case WM_INITDIALOG:
        SetDialogIcon(hDlg);
        SetWindowTextW(hDlg, L"KeyWave 安装程序");
        SetDlgItemTextW(hDlg, IDC_TITLE, L"KeyWave");
        SetDlgItemTextW(hDlg, IDC_SUBTITLE,
                        L"光标水波纹美化 · 当前用户安装，无需管理员权限");
        SetDlgItemTextW(hDlg, IDC_LABEL, L"安装位置：");
        SetDlgItemTextW(hDlg, IDC_PATH, GetInstallDir().c_str());
        SendDlgItemMessageW(hDlg, IDC_PATH, EM_SETSEL, 0, 0);
        SetDlgItemTextW(hDlg, IDC_DESKTOP, L"创建桌面快捷方式");
        SetDlgItemTextW(hDlg, IDC_AUTOSTART, L"开机自动启动");
        CheckDlgButton(hDlg, IDC_DESKTOP,
                       FileExists(GetDesktopShortcut()) ? BST_CHECKED : BST_UNCHECKED);
        CheckDlgButton(hDlg, IDC_AUTOSTART,
                       IsAutostartEnabled() ? BST_CHECKED : BST_UNCHECKED);
        SetDlgItemTextW(hDlg, IDC_STATUS,
                        L"安装到当前用户目录，安装包不会请求管理员权限。");
        SetDlgItemTextW(hDlg, IDOK, L"安装");
        SetDlgItemTextW(hDlg, IDCANCEL, L"取消");
        SetFocus(GetDlgItem(hDlg, IDOK));
        CenterDialog(hDlg);
        PostMessageW(hDlg, WM_APP + 1, 0, 0);
        return TRUE;

    case WM_APP + 1:
        SetFocus(GetDlgItem(hDlg, IDOK));
        return TRUE;

    case WM_COMMAND:
        switch (LOWORD(wParam)) {
        case IDOK: {
            if (g_done) {
                EndDialog(hDlg, IDOK);
                return TRUE;
            }
            if (g_busy) return TRUE;
            g_busy = true;
            EnableWindow(GetDlgItem(hDlg, IDOK), FALSE);
            EnableWindow(GetDlgItem(hDlg, IDCANCEL), FALSE);
            EnableWindow(GetDlgItem(hDlg, IDC_DESKTOP), FALSE);
            EnableWindow(GetDlgItem(hDlg, IDC_AUTOSTART), FALSE);
            SetDlgItemTextW(hDlg, IDC_STATUS, L"正在安装，请稍候...");
            UpdateWindow(hDlg);

            bool desktop = IsDlgButtonChecked(hDlg, IDC_DESKTOP) == BST_CHECKED;
            bool autostart = IsDlgButtonChecked(hDlg, IDC_AUTOSTART) == BST_CHECKED;
            std::wstring err;
            bool ok = DoInstall(desktop, autostart, err);
            g_busy = false;
            if (ok) {
                g_done = true;
                SetDlgItemTextW(hDlg, IDC_STATUS,
                                L"安装完成，KeyWave 已启动，图标位于通知区域。");
                SetDlgItemTextW(hDlg, IDOK, L"完成");
                EnableWindow(GetDlgItem(hDlg, IDOK), TRUE);
                SetFocus(GetDlgItem(hDlg, IDOK));
            } else {
                SetDlgItemTextW(hDlg, IDC_STATUS, L"安装失败。");
                MessageBoxW(hDlg, err.c_str(), L"KeyWave 安装失败",
                            MB_ICONERROR | MB_OK);
                EnableWindow(GetDlgItem(hDlg, IDOK), TRUE);
                EnableWindow(GetDlgItem(hDlg, IDCANCEL), TRUE);
                EnableWindow(GetDlgItem(hDlg, IDC_DESKTOP), TRUE);
                EnableWindow(GetDlgItem(hDlg, IDC_AUTOSTART), TRUE);
            }
            return TRUE;
        }
        case IDCANCEL:
            if (!g_busy) EndDialog(hDlg, IDCANCEL);
            return TRUE;
        }
        break;

    case WM_CLOSE:
        if (!g_busy) EndDialog(hDlg, IDCANCEL);
        return TRUE;
    }
    return FALSE;
}

INT_PTR CALLBACK UninstallDlgProc(HWND hDlg, UINT msg, WPARAM wParam, LPARAM lParam) {
    (void)lParam;
    switch (msg) {
    case WM_INITDIALOG:
        SetDialogIcon(hDlg);
        SetWindowTextW(hDlg, L"KeyWave 卸载程序");
        SetDlgItemTextW(hDlg, IDC_TITLE, L"卸载 KeyWave");
        SetDlgItemTextW(hDlg, IDC_SUBTITLE,
                        L"将从当前用户目录移除 KeyWave，程序和快捷方式会被删除。");
        SetDlgItemTextW(hDlg, IDC_LABEL, L"安装目录：");
        SetDlgItemTextW(hDlg, IDC_PATH, GetExeDir().c_str());
        SendDlgItemMessageW(hDlg, IDC_PATH, EM_SETSEL, 0, 0);
        SetDlgItemTextW(hDlg, IDC_REMOVE_CONFIG,
                        L"同时删除配置文件（%APPDATA%\\KeyWave）");
        SetDlgItemTextW(hDlg, IDC_STATUS, L"点击“卸载”开始。");
        SetDlgItemTextW(hDlg, IDOK, L"卸载");
        SetDlgItemTextW(hDlg, IDCANCEL, L"取消");
        SetFocus(GetDlgItem(hDlg, IDOK));
        CenterDialog(hDlg);
        PostMessageW(hDlg, WM_APP + 1, 0, 0);
        return TRUE;

    case WM_APP + 1:
        SetFocus(GetDlgItem(hDlg, IDOK));
        return TRUE;

    case WM_COMMAND:
        switch (LOWORD(wParam)) {
        case IDOK: {
            if (g_done) {
                if (!g_cleanupSpawned) {
                    std::wstring err;
                    if (!SpawnCleanup(GetExeDir(), err)) {
                        MessageBoxW(hDlg, err.c_str(), L"KeyWave 卸载",
                                    MB_ICONERROR | MB_OK);
                    }
                    g_cleanupSpawned = true;
                }
                EndDialog(hDlg, IDOK);
                return TRUE;
            }
            if (g_busy) return TRUE;
            g_busy = true;
            EnableWindow(GetDlgItem(hDlg, IDOK), FALSE);
            EnableWindow(GetDlgItem(hDlg, IDCANCEL), FALSE);
            EnableWindow(GetDlgItem(hDlg, IDC_REMOVE_CONFIG), FALSE);
            SetDlgItemTextW(hDlg, IDC_STATUS, L"正在卸载...");
            UpdateWindow(hDlg);

            bool removeConfig =
                IsDlgButtonChecked(hDlg, IDC_REMOVE_CONFIG) == BST_CHECKED;
            std::wstring err;
            bool ok = DoUninstall(removeConfig, err);
            g_busy = false;
            if (ok) {
                g_done = true;
                SetDlgItemTextW(hDlg, IDC_STATUS,
                                L"卸载完成，点击“关闭”后清理程序文件。");
                SetDlgItemTextW(hDlg, IDOK, L"关闭");
                EnableWindow(GetDlgItem(hDlg, IDOK), TRUE);
                SetFocus(GetDlgItem(hDlg, IDOK));
            } else {
                SetDlgItemTextW(hDlg, IDC_STATUS, L"卸载失败。");
                MessageBoxW(hDlg, err.c_str(), L"KeyWave 卸载失败",
                            MB_ICONERROR | MB_OK);
                EnableWindow(GetDlgItem(hDlg, IDOK), TRUE);
                EnableWindow(GetDlgItem(hDlg, IDCANCEL), TRUE);
                EnableWindow(GetDlgItem(hDlg, IDC_REMOVE_CONFIG), TRUE);
            }
            return TRUE;
        }
        case IDCANCEL:
            if (!g_busy) EndDialog(hDlg, IDCANCEL);
            return TRUE;
        }
        break;

    case WM_CLOSE:
        if (!g_busy) {
            if (g_done && !g_cleanupSpawned) {
                std::wstring err;
                SpawnCleanup(GetExeDir(), err);
                g_cleanupSpawned = true;
            }
            EndDialog(hDlg, g_done ? IDOK : IDCANCEL);
        }
        return TRUE;
    }
    return FALSE;
}

}  // namespace

int WINAPI wWinMain(HINSTANCE hInst, HINSTANCE, LPWSTR, int) {
    bool comInitialized =
        SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE));

    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    bool cleanup = false;
    bool quiet = false;
    bool silent = false;
    bool desktop = false;
    bool autostart = false;
    bool removeConfig = false;
    std::wstring cleanupDir;

    for (int i = 1; i < argc; ++i) {
        if (wcscmp(argv[i], L"--cleanup") == 0 && i + 1 < argc) {
            cleanup = true;
            cleanupDir = argv[++i];
        } else if (wcscmp(argv[i], L"--quiet") == 0) {
            quiet = true;
        } else if (wcscmp(argv[i], L"--silent") == 0) {
            silent = true;
        } else if (wcscmp(argv[i], L"--desktop") == 0) {
            desktop = true;
        } else if (wcscmp(argv[i], L"--autostart") == 0) {
            autostart = true;
        } else if (wcscmp(argv[i], L"--remove-config") == 0) {
            removeConfig = true;
        }
    }
    if (argv != nullptr) LocalFree(argv);

    int result = 0;
    if (cleanup) {
        if (!cleanupDir.empty()) CleanupInstallDir(cleanupDir, GetExePath());
    } else {
#if KEYWAVE_UNINSTALLER
        if (quiet) {
            std::wstring err;
            bool ok = DoUninstall(removeConfig, err);
            if (ok) {
                std::wstring err2;
                ok = SpawnCleanup(GetExeDir(), err2);
            }
            result = ok ? 0 : 1;
        } else {
            DialogBoxParamW(hInst, MAKEINTRESOURCEW(IDD_UNINSTALL), nullptr,
                            UninstallDlgProc, 0);
        }
#else
        if (silent) {
            std::wstring err;
            result = DoInstall(desktop, autostart, err) ? 0 : 1;
        } else {
            DialogBoxParamW(hInst, MAKEINTRESOURCEW(IDD_SETUP), nullptr,
                            SetupDlgProc, 0);
        }
#endif
    }

    if (comInitialized) CoUninitialize();
    return result;
}
