#include "LocalCodecs.h"
#include <webp/encode.h>

void lc_webp_free(void *bytes) { WebPFree(bytes); }

static int keep_encoding(int percent, const WebPPicture *picture) {
    (void)percent;
    LCCancel cancel = *(LCCancel *)picture->user_data;
    return !cancel();
}

uint8_t *lc_webp(const uint8_t *pixels, int width, int height, bool alpha,
                 float quality, LCCancel cancel, size_t *size) {
    WebPConfig config;
    WebPPicture picture;
    WebPMemoryWriter writer;
    if (!WebPConfigInit(&config) || !WebPPictureInit(&picture)) return NULL;
    config.quality = quality;
    config.method = 4;
    config.alpha_quality = 100;
    if (!WebPValidateConfig(&config)) return NULL;

    WebPMemoryWriterInit(&writer);
    picture.width = width;
    picture.height = height;
    picture.writer = WebPMemoryWrite;
    picture.custom_ptr = &writer;
    picture.progress_hook = keep_encoding;
    picture.user_data = &cancel;
    // 输入始终为四字节步长。不透明图使用忽略第四字节的 RGBX 导入。
    int imported = alpha ? WebPPictureImportRGBA(&picture, pixels, width * 4)
                         : WebPPictureImportRGBX(&picture, pixels, width * 4);
    int success = imported && !cancel() && WebPEncode(&config, &picture);
    WebPPictureFree(&picture);
    if (!success) {
        WebPMemoryWriterClear(&writer);
        return NULL;
    }
    *size = writer.size;
    return writer.mem;
}
