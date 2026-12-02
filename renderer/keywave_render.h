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
void kw_note_mouse(int x, int y, unsigned long long tick);
int  kw_hook_latest(int* x, int* y, unsigned long long* tick);

#ifdef __cplusplus
}
#endif
