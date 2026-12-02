#include "keywave_render.h"

#include <windows.h>
#include <shellscalingapi.h>
#include <d3d11.h>
#include <dxgi1_6.h>
#include <d3dcompiler.h>

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "d3dcompiler.lib")

/* ------------------------------------------------------------------ */
/* 日志（仅排障用，写到 %TEMP%\keywave-render.log）                      */
/* ------------------------------------------------------------------ */

static void rlog(const char* fmt, ...) {
    char path[MAX_PATH] = {0};
    DWORD n = GetTempPathA(MAX_PATH, path);
    if (n == 0 || n >= MAX_PATH) return;
    strncat(path, "keywave-render.log", MAX_PATH - strlen(path) - 1);
    FILE* f = fopen(path, "a");
    if (!f) return;
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fputc('\n', f);
    fclose(f);
}

/* ------------------------------------------------------------------ */
/* 平台辅助                                                             */
/* ------------------------------------------------------------------ */

extern "C" int kw_cursor_style(void) {
    CURSORINFO ci{};
    ci.cbSize = sizeof(ci);
    if (!GetCursorInfo(&ci)) return 7;
    if (ci.hCursor == nullptr) return 7;

    struct Entry { int style; HCURSOR handle; };
    static Entry cached[16];
    static int cachedCount = 0;
    if (cachedCount == 0) {
        static const int kIds[] = {
            32512, 32516, 32651, 32513, 32649, 32514, 32650, 32515,
            32646, 32645, 32644, 32642, 32643, 32648,
        };
        static const int kStyles[] = {0, 0, 0, 1, 2, 3, 3, 4, 5, 5, 5, 5, 5, 6};
        for (int i = 0; i < 14; ++i) {
            HCURSOR h = LoadCursorW(nullptr, MAKEINTRESOURCEW(kIds[i]));
            if (h != nullptr) {
                cached[cachedCount].style = kStyles[i];
                cached[cachedCount].handle = h;
                ++cachedCount;
            }
        }
    }
    for (int i = 0; i < cachedCount; ++i) {
        if (cached[i].handle == ci.hCursor) return cached[i].style;
    }
    return 7;
}

extern "C" int kw_dpi_at(int32_t x, int32_t y) {
    POINT p{x, y};
    HMONITOR mon = MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST);
    UINT dpiX = 96, dpiY = 96;
    if (SUCCEEDED(GetDpiForMonitor(mon, MDT_EFFECTIVE_DPI, &dpiX, &dpiY))) {
        return static_cast<int>(dpiX);
    }
    return 96;
}

#define KW_APP_ICON_RES 101

static const char kDllAnchor = 0;

static HICON loadTrayIcon() {
    HMODULE mod = nullptr;
    if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                               GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(&kDllAnchor), &mod)) {
        int cx = GetSystemMetrics(SM_CXSMICON);
        int cy = GetSystemMetrics(SM_CYSMICON);
        HICON icon = static_cast<HICON>(
            LoadImageW(mod, MAKEINTRESOURCEW(KW_APP_ICON_RES), IMAGE_ICON, cx, cy, 0));
        if (icon != nullptr) {
            rlog("app icon: embedded %dx%d", cx, cy);
            return icon;
        }
        rlog("app icon: embedded resource missing");
    }

    wchar_t exe[MAX_PATH] = {0};
    if (GetModuleFileNameW(nullptr, exe, MAX_PATH) != 0) {
        std::wstring path = exe;
        size_t slash = path.find_last_of(L"\\/");
        if (slash != std::wstring::npos) {
            path.resize(slash + 1);
            path += L"keywave.ico";
            HICON icon = static_cast<HICON>(LoadImageW(
                nullptr, path.c_str(), IMAGE_ICON, 0, 0, LR_LOADFROMFILE | LR_DEFAULTSIZE));
            if (icon != nullptr) {
                rlog("app icon: file fallback");
                return icon;
            }
        }
    }

    rlog("app icon: default fallback");
    return LoadIconW(nullptr, MAKEINTRESOURCEW(32512));
}

extern "C" void* kw_app_icon(void) {
    static HICON icon = loadTrayIcon();
    return static_cast<void*>(icon);
}

static const wchar_t* kRunKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
static const wchar_t* kRunValue = L"KeyWave";

static HANDLE g_instance_mutex = nullptr;

extern "C" int kw_single_instance(void) {
    if (g_instance_mutex != nullptr) return 0;
    g_instance_mutex = CreateMutexW(nullptr, FALSE, L"Local\\KeyWave_SingleInstance_5E0B");
    if (g_instance_mutex == nullptr) return -1;
    return (GetLastError() == ERROR_ALREADY_EXISTS) ? 1 : 0;
}

extern "C" int kw_autostart_set(int32_t enable) {
    wchar_t exe[MAX_PATH] = {0};
    if (GetModuleFileNameW(nullptr, exe, MAX_PATH) == 0) return -1;

    HKEY key = nullptr;
    LONG rc = RegCreateKeyExW(HKEY_CURRENT_USER, kRunKey, 0, nullptr, 0,
                              KEY_SET_VALUE | KEY_QUERY_VALUE, nullptr, &key, nullptr);
    if (rc != ERROR_SUCCESS) return -1;

    int out = 0;
    if (enable != 0) {
        std::wstring cmd = L"\"";
        cmd += exe;
        cmd += L"\" --background";
        rc = RegSetValueExW(key, kRunValue, 0, REG_SZ,
                            reinterpret_cast<const BYTE*>(cmd.c_str()),
                            static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t)));
        out = (rc == ERROR_SUCCESS) ? 0 : -1;
    } else {
        rc = RegDeleteValueW(key, kRunValue);
        out = (rc == ERROR_SUCCESS || rc == ERROR_FILE_NOT_FOUND) ? 0 : -1;
    }
    RegCloseKey(key);
    return out;
}

extern "C" int kw_autostart_get(void) {
    HKEY key = nullptr;
    LONG rc = RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0, KEY_QUERY_VALUE, &key);
    if (rc != ERROR_SUCCESS) return 0;
    DWORD type = 0, size = 0;
    rc = RegQueryValueExW(key, kRunValue, nullptr, &type, nullptr, &size);
    RegCloseKey(key);
    return (rc == ERROR_SUCCESS && size > 0) ? 1 : 0;
}

static std::wstring utf8_to_wide(const char* s) {
    if (s == nullptr || *s == '\0') return std::wstring();
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
    if (n <= 0) return std::wstring();
    std::wstring w(static_cast<size_t>(n - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s, -1, &w[0], n);
    return w;
}

extern "C" int kw_message_box_utf8(void* hwnd, const char* text_utf8,
                                   const char* caption_utf8, uint32_t flags) {
    std::wstring text = utf8_to_wide(text_utf8);
    std::wstring caption = utf8_to_wide(caption_utf8);
    return MessageBoxW(static_cast<HWND>(hwnd), text.c_str(), caption.c_str(), flags);
}

/* ------------------------------------------------------------------ */
/* 渲染实现                                                             */
/* ------------------------------------------------------------------ */

namespace {

constexpr int kMaxSources = 64;
constexpr float kDispScale = 12.0f;

struct FrameCB {
    float originSize[4]; /* xy=bbox 左上角屏幕坐标, zw=bbox 尺寸 */
    int32_t count;
    float strength;
    float time;
    float pad;
    float src[kMaxSources * 4];  /* xy=中心屏幕坐标, z=半径, w=幅值 */
    float src2[kMaxSources * 4]; /* x=kind, y=band, z=phase */
};

struct MonitorCtx {
    HMONITOR hmon{};
    RECT rect{};
    HWND hwnd{};
    HDC memDC{};
    HBITMAP dib{};
    uint8_t* bits{};
    RECT prevDirty{};
    bool prevValid{false};
    bool visible{false};

    int texW{0};
    int texH{0};
    ID3D11Texture2D* capTex{};
    ID3D11ShaderResourceView* capSrv{};
    ID3D11Texture2D* rtTex{};
    ID3D11RenderTargetView* rtv{};
    ID3D11Texture2D* stage{};
    std::vector<uint8_t> upload;
};

std::atomic<bool> g_running{false};
std::atomic<bool> g_rebuild{false};
std::thread g_thread;
std::mutex g_srcMutex;
std::vector<KwSource> g_sources;
float g_strength = 1.0f;
bool g_hdr = false;

ID3D11Device* g_device = nullptr;
ID3D11DeviceContext* g_context = nullptr;
ID3D11VertexShader* g_vs = nullptr;
ID3D11PixelShader* g_ps = nullptr;
ID3D11SamplerState* g_sampler = nullptr;
ID3D11Buffer* g_cb = nullptr;
ID3D11RasterizerState* g_raster = nullptr;
std::vector<MonitorCtx*> g_monitors;
HWND g_anyWindow = nullptr;

const char* kVsSrc = R"(
struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };
VSOut VSMain(uint id : SV_VertexID) {
    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    VSOut o;
    o.pos = float4(p[id], 0.0, 1.0);
    o.uv = p[id] * float2(0.5, -0.5) + 0.5;
    return o;
}
)";

const char* kPsSrc = R"(
cbuffer Params : register(b0) {
    float4 originSize;
    int count;
    float strength;
    float time;
    float pad;
    float4 src[64];
    float4 src2[64];
};
Texture2D cap : register(t0);
SamplerState samp : register(s0);

struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };

float4 PSMain(VSOut i) : SV_Target {
    float2 origin = originSize.xy;
    float2 size = originSize.zw;
    float2 p = i.uv * size + origin;

    float2 disp = float2(0.0, 0.0);
    float alpha = 0.0;

    for (int k = 0; k < count; ++k) {
        float2 c = src[k].xy;
        float rad = src[k].z;
        float amp = src[k].w;
        float band = max(src2[k].y, 1.0);
        float kind = src2[k].x;

        float2 d = p - c;
        float dist = length(d);
        float ring = 1.0 - saturate(abs(dist - rad) / band);
        ring = ring * ring * (3.0 - 2.0 * ring);

        float wave = sin((dist - rad) * 0.35) * ring;
        float2 dir = d / max(dist, 0.001);
        disp += dir * wave * amp * 34.0;
        alpha = max(alpha, ring * amp * (kind > 0.5 ? 0.7 : 0.85));
    }

    alpha = saturate(alpha * strength);
    if (alpha <= 0.004) discard;

    float2 uv2 = (p + disp - origin) / size;
    float2 ca = disp * float2(0.06, 0.06);
    float3 col;
    col.r = cap.Sample(samp, (p + disp + ca - origin) / size).r;
    col.g = cap.Sample(samp, uv2).g;
    col.b = cap.Sample(samp, (p + disp - ca - origin) / size).b;

    return float4(col * alpha, alpha);
}
)";

template <typename T>
void safeRelease(T*& p) {
    if (p != nullptr) {
        p->Release();
        p = nullptr;
    }
}

void disposeTextures(MonitorCtx& m) {
    safeRelease(m.capSrv);
    safeRelease(m.capTex);
    safeRelease(m.rtv);
    safeRelease(m.rtTex);
    safeRelease(m.stage);
    m.texW = 0;
    m.texH = 0;
    m.upload.clear();
}

void disposeMonitor(MonitorCtx* m) {
    if (m == nullptr) return;
    disposeTextures(*m);
    if (m->memDC != nullptr) {
        DeleteDC(m->memDC);
        m->memDC = nullptr;
    }
    if (m->dib != nullptr) {
        DeleteObject(m->dib);
        m->dib = nullptr;
        m->bits = nullptr;
    }
    if (m->hwnd != nullptr) {
        DestroyWindow(m->hwnd);
        m->hwnd = nullptr;
    }
    delete m;
}

void disposeMonitors() {
    for (auto* m : g_monitors) {
        disposeMonitor(m);
    }
    g_monitors.clear();
    g_anyWindow = nullptr;
}

void disposeDevice() {
    for (auto* m : g_monitors) {
        disposeTextures(*m);
    }
    safeRelease(g_raster);
    safeRelease(g_cb);
    safeRelease(g_sampler);
    safeRelease(g_ps);
    safeRelease(g_vs);
    safeRelease(g_context);
    safeRelease(g_device);
}

LRESULT CALLBACK OverlayProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
        case WM_NCHITTEST:
            return HTTRANSPARENT;
        case WM_DISPLAYCHANGE:
            g_rebuild.store(true);
            return 0;
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
        default:
            return DefWindowProcA(hwnd, msg, wp, lp);
    }
}

bool createDevice() {
    UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
    D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1};
    D3D_FEATURE_LEVEL got{};
    HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
                                   levels, 2, D3D11_SDK_VERSION, &g_device, &got, &g_context);
    if (FAILED(hr)) {
        hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags,
                               levels, 2, D3D11_SDK_VERSION, &g_device, &got, &g_context);
    }
    if (FAILED(hr) || g_device == nullptr) {
        rlog("[render] D3D11CreateDevice failed hr=0x%08lx", (unsigned long)hr);
        return false;
    }

    ID3DBlob* vsBlob = nullptr;
    ID3DBlob* psBlob = nullptr;
    ID3DBlob* err = nullptr;
    hr = D3DCompile(kVsSrc, strlen(kVsSrc), "keywave.vs", nullptr, nullptr, "VSMain", "vs_5_0",
                    0, 0, &vsBlob, &err);
    if (FAILED(hr)) {
        rlog("[render] VS compile failed: %s", err ? (const char*)err->GetBufferPointer() : "?");
        if (err) err->Release();
        return false;
    }
    hr = D3DCompile(kPsSrc, strlen(kPsSrc), "keywave.ps", nullptr, nullptr, "PSMain", "ps_5_0",
                    0, 0, &psBlob, &err);
    if (FAILED(hr)) {
        rlog("[render] PS compile failed: %s", err ? (const char*)err->GetBufferPointer() : "?");
        if (err) err->Release();
        if (vsBlob) vsBlob->Release();
        return false;
    }

    HRESULT hvs = g_device->CreateVertexShader(vsBlob->GetBufferPointer(), vsBlob->GetBufferSize(), nullptr, &g_vs);
    HRESULT hps = g_device->CreatePixelShader(psBlob->GetBufferPointer(), psBlob->GetBufferSize(), nullptr, &g_ps);
    vsBlob->Release();
    psBlob->Release();
    rlog("[render] shader create vs=0x%08lx ps=0x%08lx", (unsigned long)hvs, (unsigned long)hps);

    D3D11_SAMPLER_DESC sd{};
    sd.Filter = D3D11_FILTER_MIN_MAG_LINEAR_MIP_POINT;
    sd.AddressU = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.AddressV = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.MaxLOD = D3D11_FLOAT32_MAX;
    g_device->CreateSamplerState(&sd, &g_sampler);

    D3D11_BUFFER_DESC bd{};
    bd.ByteWidth = sizeof(FrameCB);
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    g_device->CreateBuffer(&bd, nullptr, &g_cb);

    D3D11_RASTERIZER_DESC rs{};
    rs.FillMode = D3D11_FILL_SOLID;
    rs.CullMode = D3D11_CULL_NONE;
    rs.DepthClipEnable = TRUE;
    g_device->CreateRasterizerState(&rs, &g_raster);

    /* HDR 检测：发现 HDR 输出时整体降低强度，避免 SDR 捕获观感突兀 */
    IDXGIFactory1* factory = nullptr;
    if (SUCCEEDED(CreateDXGIFactory1(__uuidof(IDXGIFactory1), (void**)&factory)) && factory) {
        IDXGIAdapter1* adapter = nullptr;
        for (UINT ai = 0; factory->EnumAdapters1(ai, &adapter) == S_OK; ++ai) {
            IDXGIOutput* output = nullptr;
            for (UINT oi = 0; adapter->EnumOutputs(oi, &output) == S_OK; ++oi) {
                IDXGIOutput6* out6 = nullptr;
                if (SUCCEEDED(output->QueryInterface(__uuidof(IDXGIOutput6), (void**)&out6)) && out6) {
                    DXGI_OUTPUT_DESC1 desc{};
                    if (SUCCEEDED(out6->GetDesc1(&desc))) {
                        if (desc.ColorSpace != DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709) {
                            g_hdr = true;
                        }
                    }
                    out6->Release();
                }
                output->Release();
            }
            adapter->Release();
        }
        factory->Release();
    }
    rlog("[render] device ok hdr=%d", g_hdr ? 1 : 0);
    return true;
}

void ensureTextures(MonitorCtx& m, int w, int h) {
    if (m.texW == w && m.texH == h && m.capTex != nullptr) return;
    disposeTextures(m);
    m.texW = w;
    m.texH = h;

    D3D11_TEXTURE2D_DESC td{};
    td.Width = static_cast<UINT>(w);
    td.Height = static_cast<UINT>(h);
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_DEFAULT;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    g_device->CreateTexture2D(&td, nullptr, &m.capTex);
    if (m.capTex) {
        g_device->CreateShaderResourceView(m.capTex, nullptr, &m.capSrv);
    }

    td.BindFlags = D3D11_BIND_RENDER_TARGET;
    g_device->CreateTexture2D(&td, nullptr, &m.rtTex);
    if (m.rtTex) {
        g_device->CreateRenderTargetView(m.rtTex, nullptr, &m.rtv);
    }

    td.BindFlags = 0;
    td.Usage = D3D11_USAGE_STAGING;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    g_device->CreateTexture2D(&td, nullptr, &m.stage);

    m.upload.resize(static_cast<size_t>(w) * h * 4);
}

void createMonitorWindow(MonitorCtx& m) {
    HINSTANCE inst = GetModuleHandleW(nullptr);
    m.hwnd = CreateWindowExA(
        WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
        "KeyWaveOverlayWnd", "", WS_POPUP,
        m.rect.left, m.rect.top, m.rect.right - m.rect.left, m.rect.bottom - m.rect.top,
        nullptr, nullptr, inst, nullptr);
    if (m.hwnd == nullptr) {
        rlog("[render] CreateWindowEx failed %lu", GetLastError());
        return;
    }
    SetWindowPos(m.hwnd, HWND_TOPMOST, m.rect.left, m.rect.top,
                 m.rect.right - m.rect.left, m.rect.bottom - m.rect.top,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
    ShowWindow(m.hwnd, SW_HIDE);
    g_anyWindow = m.hwnd;
}

BOOL CALLBACK EnumProc(HMONITOR hmon, HDC, LPRECT, LPARAM) {
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    if (!GetMonitorInfoW(hmon, &mi)) return TRUE;

    auto* m = new MonitorCtx();
    m->hmon = hmon;
    m->rect = mi.rcMonitor;

    HDC screen = GetDC(nullptr);
    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = m->rect.right - m->rect.left;
    bmi.bmiHeader.biHeight = -(m->rect.bottom - m->rect.top);
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;
    m->dib = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS,
                              reinterpret_cast<void**>(&m->bits), nullptr, 0);
    m->memDC = CreateCompatibleDC(screen);
    if (m->dib != nullptr) {
        SelectObject(m->memDC, m->dib);
    }
    ReleaseDC(nullptr, screen);

    createMonitorWindow(*m);
    if (m->hwnd == nullptr || m->memDC == nullptr || m->bits == nullptr) {
        disposeMonitor(m);
        return TRUE;
    }
    ZeroMemory(m->bits, static_cast<size_t>(m->rect.right - m->rect.left) *
                            (m->rect.bottom - m->rect.top) * 4);
    g_monitors.push_back(m);
    return TRUE;
}

void rebuildMonitors() {
    disposeMonitors();
    EnumDisplayMonitors(nullptr, nullptr, EnumProc, 0);
    rlog("[render] monitors=%zu", g_monitors.size());
}

void clearRect(MonitorCtx& m, const RECT& rcRel) {
    int w = rcRel.right - rcRel.left;
    if (w <= 0) return;
    int monW = m.rect.right - m.rect.left;
    int monH = m.rect.bottom - m.rect.top;
    LONGLONG y0 = rcRel.top < 0 ? 0 : rcRel.top;
    LONGLONG y1 = rcRel.bottom > monH ? monH : rcRel.bottom;
    LONGLONG x0 = rcRel.left < 0 ? 0 : rcRel.left;
    LONGLONG x1 = rcRel.right > monW ? monW : rcRel.right;
    if (x0 >= x1 || y0 >= y1) return;
    size_t rowBytes = static_cast<size_t>(x1 - x0) * 4;
    for (LONGLONG y = y0; y < y1; ++y) {
        uint8_t* row = m.bits + (static_cast<size_t>(y) * monW + static_cast<size_t>(x0)) * 4;
        ZeroMemory(row, rowBytes);
    }
}

BOOL updateLayered(MonitorCtx& m, const RECT& dirtyWin) {
    (void)dirtyWin;
    int monW = m.rect.right - m.rect.left;
    int monH = m.rect.bottom - m.rect.top;
    POINT ptDst{m.rect.left, m.rect.top};
    SIZE size{monW, monH};
    POINT ptSrc{0, 0};
    BLENDFUNCTION blend{};
    blend.BlendOp = AC_SRC_OVER;
    blend.SourceConstantAlpha = 255;
    blend.AlphaFormat = AC_SRC_ALPHA;
    return UpdateLayeredWindow(m.hwnd, nullptr, &ptDst, &size, m.memDC, &ptSrc, 0, &blend, ULW_ALPHA);
}

void hideMonitor(MonitorCtx& m) {
    if (!m.visible) return;
    ZeroMemory(m.bits, static_cast<size_t>(m.rect.right - m.rect.left) *
                            (m.rect.bottom - m.rect.top) * 4);
    ShowWindow(m.hwnd, SW_HIDE);
    m.visible = false;
    m.prevValid = false;
}

void renderFrame(const std::vector<KwSource>& sources, float strength, float timeSec) {
    if (g_device == nullptr) return;

    for (auto* m : g_monitors) {
        int monW = m->rect.right - m->rect.left;
        int monH = m->rect.bottom - m->rect.top;

        bool any = false;
        float left = 0, top = 0, right = 0, bottom = 0;
        for (const auto& s : sources) {
            if (s.amplitude <= 0.004f) continue;
            float r = s.radius + s.band_width + 24.0f;
            float l = s.x - r;
            float t = s.y - r;
            float rr = s.x + r;
            float b = s.y + r;
            if (rr <= m->rect.left || l >= m->rect.right || b <= m->rect.top || t >= m->rect.bottom) {
                continue;
            }
            if (!any) {
                left = l; top = t; right = rr; bottom = b;
                any = true;
            } else {
                if (l < left) left = l;
                if (t < top) top = t;
                if (rr > right) right = rr;
                if (b > bottom) bottom = b;
            }
        }

        if (!any) {
            hideMonitor(*m);
            continue;
        }

        int bx = static_cast<int>(std::floor(left));
        int by = static_cast<int>(std::floor(top));
        int bw = static_cast<int>(std::ceil(right)) - bx;
        int bh = static_cast<int>(std::ceil(bottom)) - by;
        if (bx < m->rect.left) bx = m->rect.left;
        if (by < m->rect.top) by = m->rect.top;
        if (bx + bw > m->rect.right) bw = m->rect.right - bx;
        if (by + bh > m->rect.bottom) bh = m->rect.bottom - by;
        if (bw <= 0 || bh <= 0) {
            hideMonitor(*m);
            continue;
        }

        ensureTextures(*m, bw, bh);
        if (m->capTex == nullptr || m->rtv == nullptr || m->stage == nullptr) {
            hideMonitor(*m);
            continue;
        }

        int offX = bx - m->rect.left;
        int offY = by - m->rect.top;

        /* 先清掉上一帧脏区（必须早于本帧抓屏与绘制，否则会抹掉新画面） */
        RECT newDirty{offX, offY, offX + bw, offY + bh};
        RECT unionDirty = newDirty;
        if (m->prevValid) {
            clearRect(*m, m->prevDirty);
            if (m->prevDirty.left < unionDirty.left) unionDirty.left = m->prevDirty.left;
            if (m->prevDirty.top < unionDirty.top) unionDirty.top = m->prevDirty.top;
            if (m->prevDirty.right > unionDirty.right) unionDirty.right = m->prevDirty.right;
            if (m->prevDirty.bottom > unionDirty.bottom) unionDirty.bottom = m->prevDirty.bottom;
        }

        /* 1. 抓取背景（不含本进程分层窗口） */
        HDC screen = GetDC(nullptr);
        if (screen != nullptr) {
            BitBlt(m->memDC, offX, offY, bw, bh, screen, bx, by, SRCCOPY);
            ReleaseDC(nullptr, screen);
        }

        /* 2. 上传捕获纹理（同时检测纯黑帧：受保护/硬件覆盖内容无法抓取时退化，避免黑块） */
        size_t rowBytes = static_cast<size_t>(bw) * 4;
        bool anyNonBlack = false;
        for (int y = 0; y < bh; ++y) {
            const uint8_t* srcRow = m->bits + ((static_cast<size_t>(offY + y) * monW + offX) * 4);
            memcpy(m->upload.data() + static_cast<size_t>(y) * rowBytes, srcRow, rowBytes);
            if (!anyNonBlack) {
                for (int x = 0; x < bw; ++x) {
                    const uint8_t* px = srcRow + static_cast<size_t>(x) * 4;
                    if (px[0] != 0 || px[1] != 0 || px[2] != 0) {
                        anyNonBlack = true;
                        break;
                    }
                }
            }
        }
        if (!anyNonBlack) {
            hideMonitor(*m);
            continue;
        }
        g_context->UpdateSubresource(m->capTex, 0, nullptr, m->upload.data(),
                                     static_cast<UINT>(rowBytes), 0);

        /* 3. 常量缓冲 */
        D3D11_MAPPED_SUBRESOURCE mapped{};
        if (FAILED(g_context->Map(g_cb, 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
            hideMonitor(*m);
            continue;
        }
        auto* cb = static_cast<FrameCB*>(mapped.pData);
        memset(cb, 0, sizeof(FrameCB));
        cb->originSize[0] = static_cast<float>(bx);
        cb->originSize[1] = static_cast<float>(by);
        cb->originSize[2] = static_cast<float>(bw);
        cb->originSize[3] = static_cast<float>(bh);
        int n = 0;
        for (const auto& s : sources) {
            if (n >= kMaxSources) break;
            if (s.amplitude <= 0.004f) continue;
            cb->src[n * 4 + 0] = s.x;
            cb->src[n * 4 + 1] = s.y;
            cb->src[n * 4 + 2] = s.radius;
            cb->src[n * 4 + 3] = s.amplitude;
            cb->src2[n * 4 + 0] = static_cast<float>(s.kind);
            cb->src2[n * 4 + 1] = s.band_width;
            cb->src2[n * 4 + 2] = 0.0f;
            ++n;
        }
        cb->count = n;
        cb->strength = strength * (g_hdr ? 0.6f : 1.0f);
        cb->time = timeSec;
        g_context->Unmap(g_cb, 0);

        /* 4. 离屏渲染 */
        g_context->RSSetState(g_raster);
        g_context->OMSetRenderTargets(1, &m->rtv, nullptr);
        D3D11_VIEWPORT vp{};
        vp.Width = static_cast<float>(bw);
        vp.Height = static_cast<float>(bh);
        vp.MaxDepth = 1.0f;
        g_context->RSSetViewports(1, &vp);
        const float clear[4] = {0.0f, 0.0f, 0.0f, 0.0f};
        g_context->ClearRenderTargetView(m->rtv, clear);
        ID3D11ShaderResourceView* srvs[] = {m->capSrv};
        g_context->PSSetShaderResources(0, 1, srvs);
        g_context->PSSetSamplers(0, 1, &g_sampler);
        g_context->PSSetConstantBuffers(0, 1, &g_cb);
        g_context->VSSetShader(g_vs, nullptr, 0);
        g_context->PSSetShader(g_ps, nullptr, 0);
        g_context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        g_context->Draw(3, 0);

        /* 5. 回读并写入分层窗口位图 */
        g_context->CopyResource(m->stage, m->rtTex);
        D3D11_MAPPED_SUBRESOURCE read{};
        if (FAILED(g_context->Map(m->stage, 0, D3D11_MAP_READ, 0, &read))) {
            hideMonitor(*m);
            continue;
        }
        for (int y = 0; y < bh; ++y) {
            uint8_t* dstRow = m->bits + ((static_cast<size_t>(offY + y) * monW + offX) * 4);
            memcpy(dstRow, static_cast<const uint8_t*>(read.pData) + static_cast<size_t>(y) * read.RowPitch,
                   rowBytes);
        }
        g_context->Unmap(m->stage, 0);

        /* 6. 提交（脏区已包含上一帧区域） */
        m->prevDirty = newDirty;
        m->prevValid = true;

        if (!m->visible) {
            ShowWindow(m->hwnd, SW_SHOWNOACTIVATE);
            m->visible = true;
        }
        BOOL ok = updateLayered(*m, unionDirty);
        (void)ok;
    }
}

void frameLoop() {
    if (!createDevice()) {
        rlog("[render] init failed, renderer disabled");
        return;
    }

    WNDCLASSEXA wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = OverlayProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = "KeyWaveOverlayWnd";
    RegisterClassExA(&wc);

    rebuildMonitors();

    using clock = std::chrono::steady_clock;
    auto next = clock::now();

    while (g_running.load()) {
        MSG msg;
        while (PeekMessageA(&msg, nullptr, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageA(&msg);
        }

        if (g_rebuild.exchange(false)) {
            rebuildMonitors();
        }

        {
            static int health = 0;
            ++health;
            if (g_device != nullptr && health % 120 == 0 &&
                FAILED(g_device->GetDeviceRemovedReason())) {
                rlog("[render] device removed, rebuilding");
                disposeMonitors();
                disposeDevice();
                if (!createDevice()) {
                    rlog("[render] rebuild device failed");
                    g_running.store(false);
                    break;
                }
                rebuildMonitors();
            }
        }

        std::vector<KwSource> snapshot;
        float strength = 1.0f;
        {
            std::lock_guard<std::mutex> lock(g_srcMutex);
            snapshot = g_sources;
            strength = g_strength;
        }
        static auto t0 = clock::now();
        float tsec = std::chrono::duration<float>(clock::now() - t0).count();
        auto frameStart = clock::now();
        renderFrame(snapshot, strength, tsec);
        {
            static int seq = 0;
            static double accMs = 0.0;
            accMs += std::chrono::duration<double, std::milli>(clock::now() - frameStart).count();
            ++seq;
            if (seq % 240 == 0) {
                rlog("[render] avg-frame=%.2fms sources=%zu", accMs / 240.0, snapshot.size());
                seq = 0;
                accMs = 0.0;
            }
        }

        next += std::chrono::milliseconds(16);
        auto now = clock::now();
        if (next > now) {
            auto wait = std::chrono::duration_cast<std::chrono::milliseconds>(next - now).count();
            if (wait > 0) Sleep(static_cast<DWORD>(wait));
        } else {
            next = now;
        }
    }

    disposeMonitors();
    disposeDevice();
    rlog("[render] loop exit");
}

}  // namespace

extern "C" int kw_start(void) {
    if (g_running.load()) return 0;
    g_running.store(true);
    g_thread = std::thread(frameLoop);
    return 0;
}

extern "C" void kw_stop(void) {
    bool expected = true;
    if (g_running.compare_exchange_strong(expected, false)) {
        if (g_thread.joinable()) g_thread.join();
    }
}

extern "C" void kw_submit(const KwSource* sources, int32_t count, float strength) {
    std::lock_guard<std::mutex> lock(g_srcMutex);
    g_sources.clear();
    if (sources != nullptr && count > 0) {
        int n = count > kMaxSources ? kMaxSources : count;
        g_sources.assign(sources, sources + n);
    }
    g_strength = strength;
}

extern "C" int kw_layout(void) {
    g_rebuild.store(true);
    return 0;
}
