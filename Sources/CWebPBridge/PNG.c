#include "LocalCodecs.h"
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

void lc_png_free(void *bytes) { free(bytes); }

enum { BIN_COUNT = 1 << 20, MAX_COLORS = 256 };
typedef struct { uint64_t sum[4]; uint32_t count; uint8_t channel[4]; } Color;
typedef struct { int start, end, axis; double score, mass; } Box;
typedef struct { uint8_t *bytes; size_t length; } Buffer;

// 为全透明、全不透明保留独立的直方图槽，避免预聚合损失边界透明度。
static unsigned key(const uint8_t *rgba) {
    unsigned a = rgba[3] == 0 ? 0 : rgba[3] == 255 ? 31 : 1 + rgba[3] * 30 / 256;
    return (((rgba[0] >> 3) * 32 + (rgba[1] >> 3)) * 32 + (rgba[2] >> 3)) * 32 + a;
}

static Box measure(const Color *bins, int start, int end) {
    Box box = {start, end, 0, 0, 0};
    if (end - start < 2) return box;
    double mass = 0, sums[4] = {0}, squares[4] = {0};
    for (int i = start; i < end; i++) {
        mass += bins[i].count;
        for (int c = 0; c < 4; c++) {
            double value = bins[i].channel[c];
            sums[c] += value * bins[i].count;
            squares[c] += value * value * bins[i].count;
        }
    }
    box.mass = mass;
    for (int c = 0; c < 4; c++) {
        double score = (squares[c] - sums[c] * sums[c] / mass) * (c == 3 ? 3 : 1);
        if (score > box.score) {
            box.axis = c;
            box.score = score;
        }
    }
    return box;
}

// 按像素频数寻找中位数，再反复切分误差最大的色盒。
static int palette_from(Color *bins, int used, int limit, int quality,
                        uint8_t palette[][4], LCCancel cancel) {
    // 质量越高，允许停止细分的单通道均方误差越小。色数仍由档位上限约束。
    double tolerance = (100 - quality) * 0.055;
    double variance_limit = tolerance * tolerance;
    Box boxes[MAX_COLORS] = {{0}};
    int count = 0;
    // 单独保留透明像素和不透明像素的色盒，确保轮廓不会被量化成半透明。
    for (int start = 0; start < used;) {
        int end = start + 1;
        uint8_t alpha = bins[start].channel[3];
        while (end < used) {
            uint8_t next = bins[end].channel[3];
            if ((alpha == 0) != (next == 0) || (alpha == 255) != (next == 255)) break;
            end++;
        }
        boxes[count++] = measure(bins, start, end);
        start = end;
    }
    while (count < limit) {
        if (cancel()) return 0;
        int index = -1;
        double largest = 0;
        for (int i = 0; i < count; i++) {
            if (boxes[i].score > largest && boxes[i].score > variance_limit * boxes[i].mass) {
                index = i;
                largest = boxes[i].score;
            }
        }
        if (index < 0) break;
        Box box = boxes[index];
        qsort_b(bins + box.start, box.end - box.start, sizeof(*bins),
                ^int(const void *lhs, const void *rhs) {
            return (int)((const Color *)lhs)->channel[box.axis] -
                   (int)((const Color *)rhs)->channel[box.axis];
        });
        uint64_t mass = 0, left = 0;
        for (int i = box.start; i < box.end; i++) mass += bins[i].count;
        int split = box.start;
        do { left += bins[split++].count; }
        while (split < box.end - 1 && left * 2 < mass);
        boxes[index] = measure(bins, box.start, split);
        boxes[count++] = measure(bins, split, box.end);
    }
    for (int i = 0; i < count; i++) {
        uint64_t sum[4] = {0}, mass = 0;
        for (int j = boxes[i].start; j < boxes[i].end; j++) {
            mass += bins[j].count;
            for (int c = 0; c < 4; c++) sum[c] += bins[j].sum[c];
        }
        for (int c = 0; c < 4; c++) palette[i][c] = (sum[c] + mass / 2) / mass;
        if (bins[boxes[i].start].channel[3] > 0 && bins[boxes[i].start].channel[3] < 255)
            palette[i][3] = palette[i][3] == 0 ? 1 : palette[i][3] == 255 ? 254 : palette[i][3];
    }
    return count;
}

static int alpha_group(uint8_t alpha) { return alpha == 0 ? 0 : alpha == 255 ? 2 : 1; }

static bool index_pixels(const uint8_t *rgba, int width, int height, uint8_t palette[][4],
                         int count, float dither, uint8_t *indices, LCCancel cancel) {
    size_t pitch = ((size_t)width + 2) * 4;
    float *errors = calloc(pitch * 2, sizeof(float));
    uint16_t *lookup = calloc(BIN_COUNT, sizeof(*lookup));
    if (!errors || !lookup) { free(errors); free(lookup); return false; }
    float *row = errors, *next = errors + pitch;
    bool complete = true;
    for (int y = 0; y < height; y++) {
        if (cancel()) { complete = false; break; }
        size_t scan = (size_t)y * (width + 1u);
        indices[scan] = 0;
        for (int x = 0; x < width; x++) {
            const uint8_t *source = rgba + ((size_t)y * width + x) * 4;
            float *error = row + ((size_t)x + 1) * 4;
            uint8_t adjusted[4];
            int group = alpha_group(source[3]);
            for (int c = 0; c < 4; c++) {
                float value = source[c] + error[c];
                adjusted[c] = value < 0 ? 0 : value > 255 ? 255 : (uint8_t)(value + 0.5f);
            }
            if (group != 1) adjusted[3] = source[3];
            else adjusted[3] = adjusted[3] == 0 ? 1 : adjusted[3] == 255 ? 254 : adjusted[3];
            if (group == 0) memset(adjusted, 0, 4);
            unsigned bin = key(adjusted);
            int best = (int)lookup[bin] - 1;
            if (best < 0) {
                int best_distance = INT_MAX;
                for (int i = 0; i < count; i++) {
                    if (alpha_group(palette[i][3]) != group) continue;
                    int distance = 0;
                    for (int c = 0; c < 4; c++) {
                        int delta = (int)adjusted[c] - palette[i][c];
                        distance += delta * delta * (c == 3 ? 3 : 1);
                    }
                    if (distance < best_distance) { best = i; best_distance = distance; }
                }
                lookup[bin] = best + 1;
            }
            indices[scan + x + 1] = (uint8_t)best;
            // 标准 Floyd–Steinberg 权重，仅保留两行误差缓冲。
            for (int c = 0; c < 4; c++) {
                if (group == 0 || (c == 3 && group == 2)) continue;
                float residual = (adjusted[c] - (int)palette[best][c]) * (dither / 16);
                error[c + 4] += residual * 7;
                next[(size_t)x * 4 + c] += residual * 3;
                next[((size_t)x + 1) * 4 + c] += residual * 5;
                next[((size_t)x + 2) * 4 + c] += residual;
            }
        }
        float *swap = row; row = next; next = swap;
        memset(next, 0, pitch * sizeof(float));
    }
    free(errors);
    free(lookup);
    return complete;
}

static void be32(uint8_t *out, uint32_t value) {
    out[0] = value >> 24; out[1] = value >> 16; out[2] = value >> 8; out[3] = value;
}

static bool chunk(Buffer *out, const char type[4], const uint8_t *data, size_t size) {
    if (size > INT32_MAX) return false;
    uint8_t *bytes = realloc(out->bytes, out->length + size + 12);
    if (!bytes) return false;
    out->bytes = bytes;
    uint8_t *start = bytes + out->length;
    be32(start, (uint32_t)size);
    memcpy(start + 4, type, 4);
    if (size) memcpy(start + 8, data, size);
    be32(start + 8 + size, (uint32_t)crc32_z(0, start + 4, size + 4));
    out->length += size + 12;
    return true;
}

static bool compressed_chunk(Buffer *out, const char type[4], const uint8_t *data,
                             size_t size, const uint8_t *prefix, size_t prefix_size,
                             LCCancel cancel) {
    if (size > INT32_MAX || cancel()) return false;
    uLongf capacity = compressBound(size);
    uint8_t *bytes = malloc(capacity + prefix_size);
    if (!bytes) return false;
    if (prefix_size) memcpy(bytes, prefix, prefix_size);
    // 分块向同一个 Deflate 流供给数据，使旧任务可在压缩期间响应取消。
    z_stream stream = {0};
    int status = deflateInit(&stream, 9);
    if (status != Z_OK) { free(bytes); return false; }
    stream.next_out = bytes + prefix_size;
    stream.avail_out = (uInt)capacity;
    for (size_t offset = 0; offset < size && !cancel() && status == Z_OK;) {
        size_t remaining = size - offset;
        uInt block = remaining > 65536 ? 65536 : (uInt)remaining;
        stream.next_in = (Bytef *)(data + offset);
        stream.avail_in = block;
        offset += block;
        status = deflate(&stream, offset == size ? Z_FINISH : Z_NO_FLUSH);
    }
    bool ok = status == Z_STREAM_END && !cancel() &&
              chunk(out, type, bytes, stream.total_out + prefix_size);
    deflateEnd(&stream);
    free(bytes);
    return ok;
}

uint8_t *lc_png(const uint8_t *rgba, int width, int height, int colors, int quality, float dither,
                const uint8_t *icc, size_t icc_size, LCCancel cancel, size_t *size) {
    if (width <= 0 || height <= 0 || colors < 3 || colors > MAX_COLORS) return NULL;
    size_t pixels = (size_t)width * height, scan_size = ((size_t)width + 1) * height;
    if (scan_size > INT32_MAX) return NULL;
    // 先用紧凑映射聚合，再对实际使用的色槽做原位 Median-Cut。
    uint32_t *map = calloc(BIN_COUNT, sizeof(*map));
    Color *bins = calloc(pixels < BIN_COUNT ? pixels : BIN_COUNT, sizeof(*bins));
    int used = 0;
    if (!map || !bins) { free(map); free(bins); return NULL; }
    for (size_t i = 0; i < pixels; i++) {
        if ((i & 65535) == 0 && cancel()) { free(map); free(bins); return NULL; }
        const uint8_t *pixel = rgba + i * 4;
        unsigned k = pixel[3] ? key(pixel) : 0;
        if (!map[k]) map[k] = ++used;
        Color *bin = &bins[map[k] - 1];
        bin->count++;
        if (pixel[3]) for (int c = 0; c < 4; c++) bin->sum[c] += pixel[c];
    }
    free(map);
    for (int i = 0; i < used; i++)
        for (int c = 0; c < 4; c++) bins[i].channel[c] = (bins[i].sum[c] + bins[i].count / 2) / bins[i].count;
    qsort_b(bins, used, sizeof(*bins), ^int(const void *lhs, const void *rhs) {
        return alpha_group(((const Color *)lhs)->channel[3]) -
               alpha_group(((const Color *)rhs)->channel[3]);
    });
    uint8_t palette[MAX_COLORS][4];
    int count = palette_from(bins, used, colors, quality, palette, cancel);
    free(bins);
    if (!count) return NULL;
    uint8_t *scan = malloc(scan_size);
    if (!scan || !index_pixels(rgba, width, height, palette, count, dither, scan, cancel)) {
        free(scan); return NULL;
    }

    uint8_t header[13] = {0,0,0,0,0,0,0,0,8,3,0,0,0};
    be32(header, width); be32(header + 4, height);
    uint8_t rgb[MAX_COLORS * 3], alpha[MAX_COLORS];
    int alpha_count = 0;
    for (int i = 0; i < count; i++) {
        memcpy(rgb + i * 3, palette[i], 3);
        alpha[i] = palette[i][3];
        if (alpha[i] < 255) alpha_count = i + 1;
    }
    Buffer out = {malloc(8), 8};
    const uint8_t signature[] = {137, 80, 78, 71, 13, 10, 26, 10};
    const uint8_t profile_name[] = {'I','C','C',0,0};
    if (out.bytes) memcpy(out.bytes, signature, 8);
    bool success = out.bytes && chunk(&out, "IHDR", header, sizeof(header)) &&
        (!icc_size || compressed_chunk(&out, "iCCP", icc, icc_size, profile_name, sizeof(profile_name), cancel)) &&
        chunk(&out, "PLTE", rgb, count * 3) &&
        (!alpha_count || chunk(&out, "tRNS", alpha, alpha_count)) &&
        compressed_chunk(&out, "IDAT", scan, scan_size, NULL, 0, cancel) &&
        chunk(&out, "IEND", NULL, 0);
    free(scan);
    if (!success) { free(out.bytes); return NULL; }
    *size = out.length;
    return out.bytes;
}
