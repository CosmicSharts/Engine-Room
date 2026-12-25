//  smc.c
//  Temperatures, fans and whole-machine power from the system management controller.

#include "internal.h"
#include <IOKit/IOKitLib.h>
#include <notify.h>
#include <stdlib.h>
#include <math.h>

typedef struct { char major, minor, build, reserved; uint16_t release; } smc_version;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } smc_limits;
typedef struct { uint32_t size, type; char attributes; } smc_info;
typedef struct {
    uint32_t key; smc_version version; smc_limits limits; smc_info info;
    char result, status, command; uint32_t index; unsigned char bytes[32];
} smc_message;

static io_connect_t smc;
typedef struct { uint32_t key; smc_info info; } smc_key;
static smc_key temps[400]; static int temp_count;
static int fan_count;

static uint32_t code(const char *s) { return ((uint32_t)(uint8_t)s[0] << 24) | ((uint32_t)(uint8_t)s[1] << 16) | ((uint32_t)(uint8_t)s[2] << 8) | (uint8_t)s[3]; }
static void name_of(uint32_t k, char *s) { s[0] = (char)(k >> 24); s[1] = (char)(k >> 16); s[2] = (char)(k >> 8); s[3] = (char)k; s[4] = 0; }

static bool talk(smc_message *in, smc_message *out) {
    size_t n = sizeof *out;
    return IOConnectCallStructMethod(smc, 2, in, sizeof *in, out, &n) == KERN_SUCCESS && out->result == 0;
}
static bool describe(uint32_t key, smc_info *info) {
    smc_message in = {0}, out = {0}; in.key = key; in.command = 9;
    if (!talk(&in, &out)) return false;
    *info = out.info; return true;
}
static float read_value(uint32_t key, const smc_info *info) {
    smc_message in = {0}, out = {0}; in.key = key; in.info.size = info->size; in.command = 5;
    if (!talk(&in, &out)) return NAN;
    const unsigned char *b = out.bytes; char t[5]; name_of(info->type, t);
    if (!strcmp(t, "flt ")) { float f; memcpy(&f, b, 4); return f; }
    if (!strcmp(t, "ioft")) { int64_t v; memcpy(&v, b, 8); return (float)((double)v / 65536.0); }
    if (!strcmp(t, "ui8 ") || !strcmp(t, "flag")) return b[0];
    if (!strcmp(t, "ui16")) { uint16_t v; memcpy(&v, b, 2); return v; }
    if (!strcmp(t, "ui32")) { uint32_t v; memcpy(&v, b, 4); return v; }
    if (!strcmp(t, "sp78")) return (float)(int16_t)((b[0] << 8) | b[1]) / 256.0f;
    if (!strcmp(t, "fpe2")) return (float)((b[0] << 8) | b[1]) / 4.0f;
    return NAN;
}
static uint32_t key_at(uint32_t i) {
    smc_message in = {0}, out = {0}; in.command = 8; in.index = i;
    return talk(&in, &out) ? out.key : 0;
}

int er_smc_open(void) {
    if (smc) return temp_count;
    io_service_t s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSMC"));
    if (!s) return 0;
    kern_return_t r = IOServiceOpen(s, mach_task_self(), 0, &smc);
    IOObjectRelease(s);
    if (r != KERN_SUCCESS) { smc = 0; return 0; }
    float n = er_smc_float("FNum");
    fan_count = isnan(n) ? 0 : (int)n;
    // The controller keeps its keys sorted, so jump straight to the block that starts with T.
    smc_info info; if (!describe(code("#KEY"), &info)) return 0;
    smc_message in = {0}, out = {0}; in.key = code("#KEY"); in.info.size = info.size; in.command = 5;
    if (!talk(&in, &out)) return 0;
    uint32_t total = ((uint32_t)out.bytes[0] << 24) | ((uint32_t)out.bytes[1] << 16) | ((uint32_t)out.bytes[2] << 8) | out.bytes[3];
    uint32_t lo = 0, hi = total;
    while (lo < hi) { uint32_t mid = (lo + hi) / 2; if ((key_at(mid) >> 24) < 'T') lo = mid + 1; else hi = mid; }
    for (uint32_t i = lo; i < total && temp_count < 400; i++) {
        uint32_t k = key_at(i);
        if ((k >> 24) != 'T') break;
        smc_info ki; if (!describe(k, &ki)) continue;
        char t[5]; name_of(ki.type, t);
        if (strcmp(t, "flt ") && strcmp(t, "ioft") && strcmp(t, "sp78")) continue;
        float v = read_value(k, &ki);
        if (isnan(v) || v < 5 || v > 125) continue;            // empty sockets and set points
        temps[temp_count++] = (smc_key){k, ki};
    }
    return temp_count;
}

int er_temperatures(er_sensor *out, int capacity) {
    int k = 0;
    for (int i = 0; i < temp_count && k < capacity; i++) {
        float v = read_value(temps[i].key, &temps[i].info);
        if (isnan(v) || v < 1 || v > 130) continue;
        name_of(temps[i].key, out[k].key); out[k++].value = v;
    }
    return k;
}

float er_smc_float(const char key[4]) {
    if (!smc) return NAN;
    static smc_key cache[64]; static int cached;                // key descriptions never change
    uint32_t c = code(key);
    for (int i = 0; i < cached; i++) if (cache[i].key == c) return cache[i].info.size ? read_value(c, &cache[i].info) : NAN;
    smc_info info = {0}; bool ok = describe(c, &info);
    if (!ok) info.size = 0;
    if (cached < 64) cache[cached++] = (smc_key){c, info};
    return ok ? read_value(c, &info) : NAN;
}

int er_fans(er_fan *out, int capacity) {
    int k = 0;
    for (int i = 0; i < fan_count && k < capacity && i < 10; i++) {
        char key[5] = {'F', (char)('0' + i), 'A', 'c', 0};
        er_fan f; f.rpm = er_smc_float(key);
        if (isnan(f.rpm)) continue;
        key[2] = 'M'; key[3] = 'n'; f.min = er_smc_float(key);
        key[3] = 'x'; f.max = er_smc_float(key);
        key[2] = 'T'; key[3] = 'g'; f.target = er_smc_float(key);
        out[k++] = f;
    }
    return k;
}

int er_thermal_pressure(void) {
    static int token = -1; static bool tried;
    if (!tried) { tried = true; if (notify_register_check("com.apple.system.thermalpressurelevel", &token) != NOTIFY_STATUS_OK) token = -1; }
    if (token < 0) return 0;
    uint64_t state = 0; notify_get_state(token, &state);
    return (int)state;
}
