#ifndef LOCAL_CODECS_H
#define LOCAL_CODECS_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// 使用与编码器对应的释放函数回收结果。取消回调返回 true 时尽快停止。
typedef bool (*LCCancel)(void);
uint8_t *lc_webp(const uint8_t *pixels, int width, int height, bool alpha,
                 float quality, LCCancel cancel, size_t *size);
uint8_t *lc_png(const uint8_t *rgba, int width, int height, int colors, int quality, float dither,
                const uint8_t *icc, size_t icc_size, LCCancel cancel, size_t *size);
void lc_png_free(void *bytes);
void lc_webp_free(void *bytes);
#endif
