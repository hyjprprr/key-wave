#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * KeyWave 渲染组件 C ABI。
 * 仓颉主控通过 cjpm 链接 keywave_render.dll 导入库调用。
 */

typedef struct KwSource {
    float x;          /* 屏幕物理像素 x */
    float y;          /* 屏幕物理像素 y */
    float radius;     /* 环半径（px） */
    float amplitude;  /* 幅值 0..1 */
    float band_width; /* 环带宽度（px） */
    int32_t kind;     /* 0=涟漪脉冲 1=尾迹波源 */
    int32_t pad;
} KwSource;

int  kw_start(void);
void kw_stop(void);
void kw_submit(const KwSource* sources, int32_t count, float strength);
int  kw_layout(void);

/* 平台辅助：光标样式 0=arrow 1=ibeam 2=hand 3=wait 4=cross 5=sizeall 6=no 7=unknown */
int  kw_cursor_style(void);
/* 平台辅助：指定坐标所在显示器 DPI（96 基准） */
int  kw_dpi_at(int32_t x, int32_t y);
/* 平台辅助：托盘图标句柄（自定义资源，失败时回退系统默认图标） */
void* kw_app_icon(void);
/* 平台辅助：单实例检测。返回 1=已有实例 0=首个实例 -1=失败 */
int  kw_single_instance(void);
/* 平台辅助：开机自启（HKCU Run） */
int  kw_autostart_set(int32_t enable);
int  kw_autostart_get(void);
/* 平台辅助：UTF-8 文本消息框 */
int  kw_message_box_utf8(void* hwnd, const char* text_utf8, const char* caption_utf8, uint32_t flags);

#ifdef __cplusplus
}
#endif
