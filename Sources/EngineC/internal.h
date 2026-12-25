#ifndef ENGINE_INTERNAL_H
#define ENGINE_INTERNAL_H
#include "EngineC.h"
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <string.h>

static inline double er_tick_to_ns(void) {
    static double f = 0;
    if (f == 0) { mach_timebase_info_data_t tb; mach_timebase_info(&tb); f = (double)tb.numer / (double)tb.denom; }
    return f;
}
static inline uint64_t er_ns(uint64_t ticks) { return (uint64_t)((double)ticks * er_tick_to_ns()); }

static inline void er_copy(char *dst, const char *src, size_t cap) {
    if (cap == 0) return;
    if (!src) { dst[0] = 0; return; }
    strlcpy(dst, src, cap);
}
#endif
