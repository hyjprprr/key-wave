#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <string>

namespace {

const int RES_SETUP = 200;
const int RES_RUNTIME = 201;
const int RES_BOUNDSCHECK = 202;

std::wstring Join(const std::wstring& a, const std::wstring& b) {
    if (a.empty()) return b;
    if (b.empty()) return a;
    wchar_t last = a.back();
    if (last == L'\\' || last == L'/') return a + b;
    return a + L"\\" + b;
}

std::wstring ExePath() {
    wchar_t buf[MAX_PATH] = {0};
    DWORD n = GetModuleFileNameW(nullptr, buf, MAX_PATH);
    return std::wstring(buf, n);
}

std::wstring TempDir() {
    wchar_t buf[MAX_PATH] = {0};
    DWORD n = GetTempPathW(MAX_PATH, buf);
    if (n == 0 || n >= MAX_PATH) return L"";
    return std::wstring(buf, n);
}

std::wstring ArgsAfterProgram() {
    const wchar_t* p = GetCommandLineW();
    if (*p == L'"') {
        ++p;
        while (*p != L'\0' && *p != L'"') ++p;
        if (*p == L'"') ++p;
    } else {
        while (*p != L'\0' && *p != L' ' && *p != L'\t') ++p;
    }
    while (*p == L' ' || *p == L'\t') ++p;
    return std::wstring(p);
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
        err = L"无法写入临时文件：" + dest;
        return false;
    }
    DWORD written = 0;
    BOOL ok = WriteFile(file, ptr, size, &written, nullptr);
    CloseHandle(file);
    if (!ok || written != size) {
        err = L"写入临时文件失败：" + dest;
        return false;
    }
    return true;
}

void Cleanup(const std::wstring& dir) {
    DeleteFileW(Join(dir, L"KeyWaveSetupCj.exe").c_str());
    DeleteFileW(Join(dir, L"libcangjie-runtime.dll").c_str());
    DeleteFileW(Join(dir, L"libboundscheck.dll").c_str());
    RemoveDirectoryW(dir.c_str());
}

int ShowError(const std::wstring& text) {
    MessageBoxW(nullptr, text.c_str(), L"KeyWave 安装程序", MB_ICONERROR | MB_OK);
    return 1;
}

}  // namespace

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE, LPWSTR, int) {
    std::wstring temp = TempDir();
    if (temp.empty()) {
        return ShowError(L"无法获取临时目录。");
    }
    std::wstring dir = Join(temp, L"KeyWaveSetup_" + std::to_wstring(GetCurrentProcessId()));
    if (!CreateDirectoryW(dir.c_str(), nullptr) && GetLastError() != ERROR_ALREADY_EXISTS) {
        return ShowError(L"无法创建临时安装目录：" + dir);
    }

    HINSTANCE mod = GetModuleHandleW(nullptr);
    std::wstring setup = Join(dir, L"KeyWaveSetupCj.exe");
    std::wstring runtime = Join(dir, L"libcangjie-runtime.dll");
    std::wstring bounds = Join(dir, L"libboundscheck.dll");
    std::wstring err;
    if (!ExtractResource(mod, RES_SETUP, setup, err) ||
        !ExtractResource(mod, RES_RUNTIME, runtime, err) ||
        !ExtractResource(mod, RES_BOUNDSCHECK, bounds, err)) {
        Cleanup(dir);
        return ShowError(err);
    }

    std::wstring cmd = L"\"" + setup + L"\"";
    std::wstring extra = ArgsAfterProgram();
    if (!extra.empty()) {
        cmd += L" ";
        cmd += extra;
    }

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (!CreateProcessW(setup.c_str(), cmd.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW,
                        nullptr, dir.c_str(), &si, &pi)) {
        Cleanup(dir);
        return ShowError(L"无法启动安装程序。");
    }
    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD code = 1;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);

    Sleep(200);
    Cleanup(dir);
    return static_cast<int>(code);
}
