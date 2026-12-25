//  shade.c
//  Light and shadow laid over a picture row by row. Doing it here takes a fraction of what drawing a stretched picture over it would,
//  and leaves no bands: each value is rounded up or down by a fixed pattern, so that a slow fall of light stays even.

#include "EngineC.h"
#include <stddef.h>
#include <string.h>

static const uint8_t pattern[8][8] = {
    { 0, 32, 8, 40, 2, 34, 10, 42 }, { 48, 16, 56, 24, 50, 18, 58, 26 }, { 12, 44, 4, 36, 14, 46, 6, 38 }, { 60, 28, 52, 20, 62, 30, 54, 22 },
    { 3, 35, 11, 43, 1, 33, 9, 41 }, { 51, 19, 59, 27, 49, 17, 57, 25 }, { 15, 47, 7, 39, 13, 45, 5, 37 }, { 63, 31, 55, 23, 61, 29, 53, 21 } };

void er_shade_rows(uint8_t *px, size_t row, size_t width, size_t height, const uint16_t *keep, const uint16_t *add)
{
    for (size_t y = 0; y < height; y++) {
        const uint16_t k = keep[y]; if (k >= 256) continue;
        uint8_t *q = px + y * row; uint16_t t[32];
        for (int i = 0; i < 8; i++) { for (int j = 0; j < 3; j++) t[i * 4 + j] = (uint16_t)(add[y] + pattern[y & 7][i] * 4 + 2); t[i * 4 + 3] = (uint16_t)((256 - k) * 255 + 128); }
        size_t x = 0;
        for (; x + 8 <= width; x += 8, q += 32) for (int i = 0; i < 32; i++) q[i] = (uint8_t)((uint16_t)(q[i] * k + t[i]) >> 8);
        for (size_t i = 0; i < (width - x) * 4; i++) q[i] = (uint8_t)((uint16_t)(q[i] * k + t[i]) >> 8);
    }
}

void er_shade_side(uint8_t *px, size_t row, size_t width, size_t height, const uint16_t *keep)
{
    for (size_t y = 0; y < height; y++) {
        uint8_t *q = px + y * row;
        for (size_t x = 0; x < width; x++, q += 4) { const uint16_t k = keep[x], r = (uint16_t)(pattern[y & 7][x & 7] * 4 + 2); for (int j = 0; j < 3; j++) q[j] = (uint8_t)((uint16_t)(q[j] * k + r) >> 8); }
    }
}

void er_mix_row(uint8_t *out, const uint8_t *const *rows, const uint16_t *share, int count, size_t bytes)
{
    if (count == 1 && share[0] >= 256) { memcpy(out, rows[0], bytes); return; }
    for (size_t x = 0; x < bytes; x += 64) {
        const size_t n = bytes - x < 64 ? bytes - x : 64; uint16_t t[64]; for (int i = 0; i < 64; i++) t[i] = 128;
        for (int j = 0; j < count; j++) { const uint8_t *q = rows[j] + x; const uint16_t k = share[j]; for (size_t i = 0; i < n; i++) t[i] = (uint16_t)(t[i] + q[i] * k); }
        for (size_t i = 0; i < n; i++) out[x + i] = (uint8_t)(t[i] >> 8);
    }
}

void er_lay_row(uint8_t *out, const uint8_t *over, size_t bytes)
{
    for (size_t x = 0; x + 4 <= bytes; x += 4) {
        const unsigned a = over[x + 3]; if (!a) continue;
        for (int j = 0; j < 4; j++) { const unsigned t = out[x + j] * (255 - a) + 128; const unsigned v = over[x + j] + ((t + (t >> 8)) >> 8); out[x + j] = (uint8_t)(v > 255 ? 255 : v); }
    }
}
