#include "keywave_render.h"

#include <windows.h>
#include <d3d11.h>
#include <dxgi1_6.h>
#include <d3dcompiler.h>

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <exception>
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

/* rlog：把一行诊断信息追加到 %TEMP%\keywave-render.log。
   渲染线程是完全无 UI 的后台路径，出问题只能靠日志定位，所以关键分支都要留痕；
   同时这里"失败即静默返回"——日志本身绝不允许影响渲染或抛异常。 */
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

/* 平台辅助已迁移至仓颉侧（src/platform.cj）。 */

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

/* 顶点着色器：不传顶点缓冲，按 SV_VertexID 现算一个覆盖整个视口的大三角形。
   顶点取 (-1,-1)/(3,-1)/(-1,3)，裁剪后正好铺满屏幕，比两个三角形少一条对角线接缝。
   uv 用 y 取反，让纹理原点落在左上角，与 BitBlt 抓屏的行序一致，省掉额外翻转。 */
const char* kVsSrc = R"(
struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };
VSOut VSMain(uint id : SV_VertexID) {   // id 0..2 各对应全屏三角形的一个角
    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    VSOut o;
    o.pos = float4(p[id], 0.0, 1.0);
    o.uv = p[id] * float2(0.5, -0.5) + 0.5;
    return o;
}
)";

/* 像素着色器：把所有波源叠加成环形波，并对采样坐标做径向位移。
   ring 是到波前的平滑包络（决定环有多"实"），wave 是环内的正弦位移；
   位移方向沿"波源→像素"的径向，再叠加轻微 RGB 分离制造折射色散感。
   输出预乘 alpha（col * alpha），配合 AC_SRC_ALPHA 直接叠到桌面上。
   注意：src/src2 的数组长度必须与 C++ 侧 FrameCB 里的 kMaxSources 一致。 */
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
    float2 origin = originSize.xy;          // bbox 左上角的屏幕坐标
    float2 size = originSize.zw;            // bbox 尺寸，用于把局部 uv 还原成屏幕坐标
    float2 p = i.uv * size + origin;        // 当前像素的屏幕坐标（波源坐标同一空间）

    float2 disp = float2(0.0, 0.0);         // 累加的采样位移（像素）
    float alpha = 0.0;

    for (int k = 0; k < count; ++k) {       // 逐波源叠加，count 由 CPU 侧填好
        float2 c = src[k].xy;               // 波源中心
        float rad = src[k].z;               // 当前波前半径（逐帧增长）
        float amp = src[k].w;               // 幅值，衰减到阈值以下即被丢弃
        float band = max(src2[k].y, 1.0);   // 环宽，兜底 1 避免除零
        float kind = src2[k].x;             // 波源类型（键击/鼠标），决定基础不透明度

        float2 d = p - c;
        float dist = length(d);
        float ring = 1.0 - saturate(abs(dist - rad) / band);  // 到波前的距离归一化
        ring = ring * ring * (3.0 - 2.0 * ring);              // smoothstep，让环边缘柔和

        float wave = sin((dist - rad) * 0.35) * ring;         // 环内的正弦扰动
        float2 dir = d / max(dist, 0.001);                    // 径向单位向量，dist=0 时防炸
        disp += dir * wave * amp * 34.0;                      // 位移幅度上限约 34px
        alpha = max(alpha, ring * amp * (kind > 0.5 ? 0.7 : 0.85));
    }

    alpha = saturate(alpha * strength);     // strength 是全局强度（HDR 屏会额外压低）
    if (alpha <= 0.004) discard;            // 几乎透明的像素直接丢弃，省混合带宽

    float2 uv2 = (p + disp - origin) / size;                 // 位移后的采样坐标
    float2 ca = disp * float2(0.06, 0.06);                   // 色散偏移，制造折射感
    float3 col;
    col.r = cap.Sample(samp, (p + disp + ca - origin) / size).r;  // 三通道错位采样
    col.g = cap.Sample(samp, uv2).g;
    col.b = cap.Sample(samp, (p + disp - ca - origin) / size).b;

    return float4(col * alpha, alpha);      // 预乘 alpha，直接用于 ULW_ALPHA 混合
}
)";

/* safeRelease：释放 COM 引用并把指针置空的模板。
   D3D 资源是引用计数的，Release 后置空才能让 dispose* 系列安全地重复调用
   （切显示器、设备丢失重建都会把释放流程再走一遍）。 */
template <typename T>
void safeRelease(T*& p) {
    if (p != nullptr) {
        p->Release();
        p = nullptr;
    }
}

/* disposeTextures：释放单个显示器持有的全部 D3D 资源与 CPU 上传缓冲。
   texW/texH 必须一并归零：ensureTextures 正是靠这两个字段判断"现有容量够不够"，
   只清指针不清记录，下次就会误判容量充足而拿到空纹理。 */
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

/* disposeMonitor：彻底销毁一台显示器的上下文。
   顺序是 D3D 资源 → 内存 DC → DIB → 覆盖窗口 → 对象本身：
   先放掉依赖设备的资源，再拆 GDI 对象，最后销毁窗口。
   注意 HBITMAP 删除后 bits 立即失效（它指向 DIB 内部像素），必须同步置空。 */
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

/* disposeMonitors：销毁所有显示器上下文并清空列表。
   显示器增删、分辨率变化（WM_DISPLAYCHANGE）与程序退出都走这里；
   窗口句柄随之全部失效，g_anyWindow 一并清空。 */
void disposeMonitors() {
    for (auto* m : g_monitors) {
        disposeMonitor(m);
    }
    g_monitors.clear();
    g_anyWindow = nullptr;
}

/* disposeDevice：释放 D3D 设备与整条管线上的对象。
   纹理挂在设备上，必须先 disposeTextures 再放设备，否则设备仍持有子资源引用。
   释放顺序按依赖倒序：光栅化/常量缓冲/采样器/着色器 → 上下文 → 设备。 */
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

/* OverlayProc：覆盖层窗口的消息处理。
   - WM_NCHITTEST 一律返回 HTTRANSPARENT：点击直接穿透到下面的真实窗口，覆盖层绝不能挡住操作；
   - WM_DISPLAYCHANGE：显示器/分辨率变了，置位让渲染线程在下一帧重建，不能在这里直接拆资源；
   - WM_MOUSEACTIVATE 返回 MA_NOACTIVATE：即使被点到也不抢焦点。
   窗口是 WS_EX_NOACTIVATE 的纯展示层，所以不处理 WM_PAINT，绘制全部走 UpdateLayeredWindow。 */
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

/* createDevice：建立 D3D11 设备与整条渲染管线，并顺带探测 HDR。
   步骤：建设备（硬件失败退回 WARP 软件光栅，慢但总比效果直接消失好）
        → 编译内嵌 VS/PS → 建采样器/常量缓冲/光栅化状态 → 枚举输出查 HDR。
   返回 false 表示渲染不可用，调用方应停掉渲染线程，而不是继续空转。 */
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

/* ensureTextures：保证本显示器的纹理容量不小于 w×h，容量不够才重建。
   三张纹理各司其职：capTex 存抓到的桌面背景、rtTex 是离屏渲染目标、
   stage 是 STAGING 回读用的中转；upload 是喂给 UpdateSubresource 的 CPU 缓冲。 */
void ensureTextures(MonitorCtx& m, int w, int h) {
    /* 波纹半径逐帧变化，bbox 尺寸几乎每帧都不同。按 64px 向上取整做“只增不减”的容量，
       避免每帧销毁/重建 D3D 纹理和 MB 级上传缓冲（卡顿与内存抖动的来源）。 */
    int capW = (w + 63) & ~63;
    int capH = (h + 63) & ~63;
    if (m.capTex != nullptr && m.texW >= capW && m.texH >= capH) return;
    disposeTextures(m);
    m.texW = capW;
    m.texH = capH;

    D3D11_TEXTURE2D_DESC td{};
    td.Width = static_cast<UINT>(capW);
    td.Height = static_cast<UINT>(capH);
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

    m.upload.resize(static_cast<size_t>(capW) * capH * 4);
    rlog("[render] tex %dx%d cap=%.1fMB (3 textures + upload)", capW, capH,
         static_cast<double>(m.upload.size() * 4) / 1048576.0);
}

/* createMonitorWindow：为一台显示器建立全屏覆盖窗口。
   关键样式：LAYERED（配合 UpdateLayeredWindow 做逐像素 alpha）、
            TRANSPARENT（鼠标穿透）、TOPMOST（压在所有窗口之上）、
            TOOLWINDOW + NOACTIVATE（不进任务栏、不抢焦点）。
   建好先隐藏，等真有波纹要画时再由 renderFrame 显示，避免一个空窗口挡住抓屏。 */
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

/* EnumProc：EnumDisplayMonitors 的回调，为每台显示器建一份独立上下文。
   每屏各自持有"整屏 DIB + memDC + 覆盖窗口"：UpdateLayeredWindow 只能按窗口提交，
   跨屏没法共用一张位图。DIB 用负高度（top-down），与抓屏/D3D 的行序一致，省掉翻转。
   任一步失败就 disposeMonitor 并返回 TRUE 继续枚举，不能让一块屏坏掉就放弃其他屏。 */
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
    int monW = m->rect.right - m->rect.left;
    int monH = m->rect.bottom - m->rect.top;
    ZeroMemory(m->bits, static_cast<size_t>(monW) * monH * 4);
    rlog("[render] monitor %dx%d dib=%.1fMB", monW, monH,
         static_cast<double>(static_cast<size_t>(monW) * monH * 4) / 1048576.0);
    g_monitors.push_back(m);
    return TRUE;
}

/* rebuildMonitors：整体重建显示器列表（先全拆、再枚举）。
   显示器插拔、分辨率切换、设备丢失恢复后都走这条路。
   做法很粗暴——全部推倒重来——但状态不会残留，是这类常驻覆盖层最不容易出错的选择。 */
void rebuildMonitors() {
    disposeMonitors();
    EnumDisplayMonitors(nullptr, nullptr, EnumProc, 0);
    rlog("[render] monitors=%zu", g_monitors.size());
}

/* clearRect：把 DIB 中指定矩形清零，坐标是显示器内的相对坐标。
   先按显示器边界裁剪，再逐行 ZeroMemory——波纹位置每帧都在变，
   上一帧的像素不擦掉就会留下拖影。 */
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

/* updateLayered：把整张 DIB 通过 UpdateLayeredWindow 一次性提交到屏幕。
   用 ULW_ALPHA 做逐像素混合，位图里的 alpha 就是叠加透明度；
   SourceConstantAlpha 设为 255，透明度完全由像素本身决定。
   dirtyWin 为历史参数，实际提交粒度是整窗（GDI 没有局部提交的能力）。 */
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

/* hideMonitor：隐藏本显示器的覆盖层并清空位图。
   清空位图是必须的：窗口下次 ShowWindow 会立刻呈现旧内容，
   不清就会闪一帧上一轮残留的波纹；prevValid 也要清掉，防止拿过期脏区去擦。 */
void hideMonitor(MonitorCtx& m) {
    if (!m.visible) return;
    ZeroMemory(m.bits, static_cast<size_t>(m.rect.right - m.rect.left) *
                            (m.rect.bottom - m.rect.top) * 4);
    ShowWindow(m.hwnd, SW_HIDE);
    m.visible = false;
    m.prevValid = false;
}

/* renderFrame：渲染一帧，逐显示器完成整套流程。
   流程：算波源并集 bbox → 擦上一帧脏区 → BitBlt 抓屏 → 上传纹理 → 填常量缓冲
        → 离屏着色（波纹径向位移 + 轻微色差）→ CopyResource 回读 → 提交分层窗口。
   这是最热的路径，任何一步失败都只 hideMonitor 后跳过本屏，
   绝不让异常或空指针中断其他显示器的渲染。
   参数 sources 是调用方传入的快照，本函数不碰全局波源列表，避免持锁渲染。 */
void renderFrame(const std::vector<KwSource>& sources, float strength, float timeSec) {
    if (g_device == nullptr) return;

    /* 系统模态对话框（文件选择/上传弹窗等）期间暂停渲染：
       这类窗口会让 BitBlt/UpdateLayeredWindow 成本骤增，且覆盖层压在弹窗上并无意义。 */
    HWND fg = GetForegroundWindow();
    if (fg != nullptr) {
        wchar_t cls[64] = {0};
        GetClassNameW(fg, cls, 64);
        if (wcscmp(cls, L"#32770") == 0 ||      /* 标准对话框（含文件选择） */
            wcscmp(cls, L"CabinetWClass") == 0 || /* 资源管理器式文件对话框 */
            wcscmp(cls, L"ExploreWClass") == 0) {
            for (auto* m : g_monitors) hideMonitor(*m);
            return;
        }
    }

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
        size_t texPitch = static_cast<size_t>(m->texW) * 4;
        bool anyNonBlack = false;
        for (int y = 0; y < bh; ++y) {
            const uint8_t* srcRow = m->bits + ((static_cast<size_t>(offY + y) * monW + offX) * 4);
            memcpy(m->upload.data() + static_cast<size_t>(y) * texPitch, srcRow, rowBytes);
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
                                     static_cast<UINT>(texPitch), 0);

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
            /* 重新显示时必须重申 HWND_TOPMOST：SW_HIDE 会把窗口从 z-order 摘下，
               仅用 SW_SHOWNOACTIVATE 恢复时窗口虽仍带 WS_EX_TOPMOST 样式位，
               却可能排在其它置顶窗口之后，表现为效果只在桌面可见、被应用窗口盖住。
               SetWindowPos 一次完成“显示 + 置顶”，NOACTIVATE 保证不抢焦点。 */
            SetWindowPos(m->hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                         SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
            m->visible = true;
        }
        BOOL ok = updateLayered(*m, unionDirty);
        (void)ok;
    }
}

/* frameLoopImpl：渲染线程主体，含初始化与 ~60fps 主循环。
   每轮顺序：泵窗口消息 → 处理重建请求 → 设备健康检查（每 120 帧探一次是否被移除）
            → 加锁取波源快照 → 渲染一帧 → 按固定节拍休眠。
   帧率靠"目标时间戳累加"控制而非固定 Sleep(16)：把每帧误差摊平，
   避免定时器精度误差累积导致越跑越慢。 */
void frameLoopImpl() {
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
}

/* frameLoop：渲染线程入口，只做两件事——兜住所有异常、统一收尾。
   背景：任何 C++ 异常逃出线程函数都会 std::terminate → abort → 整个进程闪退，
   而这是个常驻托盘应用，闪退等于功能凭空消失且用户毫无提示，所以这里必须全捕获。
   无论正常退出还是异常退出，都在这里释放显示器与设备，不留后台残留。 */
void frameLoop() {
    /* 任何 C++ 异常都不得逃出渲染线程，否则 std::terminate -> abort -> 整个进程闪退。 */
    try {
        frameLoopImpl();
    } catch (const std::exception& e) {
        rlog("[render] fatal exception: %s", e.what());
    } catch (...) {
        rlog("[render] fatal unknown exception");
    }
    g_running.store(false);
    disposeMonitors();
    disposeDevice();
    rlog("[render] loop exit");
}

}  // namespace

/* kw_start：启动渲染线程（幂等，已在运行则直接返回 0）。
   由仓颉侧在应用启动时调用；线程与调用方解耦，这里不等任何初始化完成。 */
extern "C" int kw_start(void) {
    if (g_running.load()) return 0;
    g_running.store(true);
    g_thread = std::thread(frameLoop);
    return 0;
}

/* kw_stop：停止渲染线程并阻塞等待其退出。
   用 compare_exchange 保证只有"把 running 从 true 翻成 false"的那一方去 join，
   重复调用只会空转返回，不会二次 join（对不可 join 的线程再 join 会抛异常）。 */
extern "C" void kw_stop(void) {
    bool expected = true;
    if (g_running.compare_exchange_strong(expected, false)) {
        if (g_thread.joinable()) g_thread.join();
    }
}

/* kw_submit：提交本帧的波源列表与整体强度，由仓颉侧每帧调用。
   加锁拷一份而不是共享指针：渲染线程在另一线程遍历，就地共享会读到半更新的状态。
   数量在这里先按 kMaxSources 截断，与着色器常量缓冲的数组长度严格对齐，
   否则越界的 src[] 会让 GPU 读到垃圾数据。 */
extern "C" void kw_submit(const KwSource* sources, int32_t count, float strength) {
    std::lock_guard<std::mutex> lock(g_srcMutex);
    g_sources.clear();
    if (sources != nullptr && count > 0) {
        int n = count > kMaxSources ? kMaxSources : count;
        g_sources.assign(sources, sources + n);
    }
    g_strength = strength;
}

/* kw_layout：请求重建显示器布局（显示器插拔/分辨率变化时由仓颉侧调用）。
   只置标志位、立即返回，真正的重建留给渲染线程下一帧——
   窗口和 GDI 对象都必须在创建它们的线程上操作，跨线程碰它们就是随机崩溃。 */
extern "C" int kw_layout(void) {
    g_rebuild.store(true);
    return 0;
}
