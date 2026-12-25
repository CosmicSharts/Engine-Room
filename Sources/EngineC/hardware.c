//  hardware.c
//  Clocks, power and memory bandwidth from the chip's own reporting channels (IOReport).
//  The library is loaded by name so a future macOS without it only loses these figures.

#include "internal.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <stdio.h>
#include <math.h>

typedef struct IOReportSubscription *SubscriptionRef;
static struct {
    CFDictionaryRef (*channels_in_group)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
    CFDictionaryRef (*all_channels)(uint64_t, uint64_t);
    SubscriptionRef (*subscribe)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
    CFDictionaryRef (*samples)(SubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
    CFStringRef (*group)(CFDictionaryRef);
    CFStringRef (*subgroup)(CFDictionaryRef);
    CFStringRef (*name)(CFDictionaryRef);
    CFStringRef (*unit)(CFDictionaryRef);
    int64_t (*integer)(CFDictionaryRef, int32_t);
    int32_t (*state_count)(CFDictionaryRef);
    CFStringRef (*state_name)(CFDictionaryRef, int32_t);
    int64_t (*residency)(CFDictionaryRef, int32_t);
} R;

static bool load(void) {
    void *h = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
    if (!h) return false;
    #define GET(field, symbol) if (!(R.field = dlsym(h, symbol))) return false
    GET(channels_in_group, "IOReportCopyChannelsInGroup"); GET(subscribe, "IOReportCreateSubscription");
    GET(samples, "IOReportCreateSamples");
    GET(group, "IOReportChannelGetGroup"); GET(subgroup, "IOReportChannelGetSubGroup");
    GET(name, "IOReportChannelGetChannelName"); GET(unit, "IOReportChannelGetUnitLabel");
    GET(integer, "IOReportSimpleGetIntegerValue"); GET(state_count, "IOReportStateGetCount");
    GET(state_name, "IOReportStateGetNameForIndex"); GET(residency, "IOReportStateGetResidency");
    #undef GET
    R.all_channels = dlsym(h, "IOReportCopyAllChannels");
    return true;
}

static void text(CFStringRef s, char *buf, size_t cap) {
    buf[0] = 0;
    if (s) CFStringGetCString(s, buf, (CFIndex)cap, kCFStringEncodingUTF8);
}

static bool wanted(const char *group, const char *sub, const char *name) {
    if (!strcmp(group, "CPU Stats")) return !strcmp(sub, "CPU Core Performance States");
    if (!strcmp(group, "GPU Stats")) return !strcmp(sub, "GPU Performance States");
    if (!strcmp(group, "Energy Model"))
        return !strcmp(name, "CPU Energy") || !strcmp(name, "GPU Energy") || !strncmp(name, "ANE", 3) || !strncmp(name, "DRAM", 4);
    if (!strncmp(group, "PMP", 3)) {
        if (!strcmp(sub, "Energy")) return !strncmp(name, "MACC", 4) || !strncmp(name, "PACC", 4) || !strncmp(name, "EACC", 4);
        if (!strcmp(sub, "DCS BW")) {
            size_t n = strlen(name);
            bool rd = n > 3 && !strcmp(name + n - 3, " RD"), wr = n > 3 && !strcmp(name + n - 3, " WR") ;
            return rd || (wr && (n < 6 || strcmp(name + n - 6, " RD+WR")));
        }
    }
    return false;
}

static er_core cores[ER_MAX_CORES]; static int core_count;
typedef struct { int cluster; char type; uint32_t mhz[64]; int n; } clock_table;
static clock_table tables[16]; static int table_count;
static uint32_t gpu_mhz[64]; static int gpu_n;

// Everything about a channel that never changes, worked out on the first pass so that later passes
// only read numbers. value[] is what each state is worth: a clock in MHz, or the middle of a bin.
enum { CORE_CLOCK, GPU_CLOCK, ENERGY, HISTOGRAM };
enum { SLOT_CPU, SLOT_GPU, SLOT_ANE, SLOT_DRAM, CLUSTER_POWER, READ_ALL, WRITE_ALL, READ_FINE, WRITE_FINE };
typedef struct {
    int kind, slot, core, states;
    double scale, width;
    float value[80]; bool asleep[80];
    int64_t last[80];
    uint64_t moved; float held;                                 // when an energy counter last moved, and the power that made
} channel;

#define GROUPS 3                                                // GPU, clocks, power: see ER_HW_*
typedef struct {
    SubscriptionRef subscription; CFMutableDictionaryRef subscribed;
    channel *channels; int count; uint64_t last_ns; bool usable;
} group;
static group groups[GROUPS];

// Which group a channel belongs in, or -1 for the thousands that are of no use here. The processor's driver takes about 4 ms to
// answer whatever it is asked, so everything it publishes shares one group and the GPU, which answers in half a millisecond, has its own.
static int place(const char *group, const char *sub, const char *name) {
    if (!wanted(group, sub, name)) return -1;
    if (!strcmp(group, "GPU Stats") || !strcmp(name, "GPU Energy")) return 0;
    return !strncmp(group, "PMP", 3) ? 2 : 1;
}
static void collect(CFDictionaryRef found, CFMutableArrayRef into[GROUPS]) {
    CFArrayRef list = found ? CFDictionaryGetValue(found, CFSTR("IOReportChannels")) : NULL;
    if (list) for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(list, i);
        char g[64], s[64], n[64];
        text(R.group(c), g, sizeof g); if (!strchr("CGEP", g[0])) continue;
        text(R.subgroup(c), s, sizeof s); text(R.name(c), n, sizeof n);
        int at = place(g, s, n); if (at >= 0) CFArrayAppendValue(into[at], c);
    }
}

// Keeps only the energy channels whose counters have ever moved since boot.
static void drop_dead(CFMutableArrayRef list) {
    CFMutableDictionaryRef want = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks), sub = NULL;
    CFDictionarySetValue(want, CFSTR("IOReportChannels"), list);
    SubscriptionRef s = R.subscribe(NULL, want, &sub, 0, NULL);
    CFDictionaryRef now = s && sub ? R.samples(s, sub, NULL) : NULL;
    CFArrayRef got = now ? CFDictionaryGetValue(now, CFSTR("IOReportChannels")) : NULL;
    char dead[64][64]; int n = 0;
    for (CFIndex i = 0; got && i < CFArrayGetCount(got) && n < 64; i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(got, i); char g[64]; text(R.group(c), g, sizeof g);
        if (!strcmp(g, "Energy Model") && R.integer(c, 0) == 0) text(R.name(c), dead[n++], 64);
    }
    for (CFIndex i = CFArrayGetCount(list) - 1; i >= 0; i--) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(list, i); char g[64], name[64]; text(R.group(c), g, sizeof g); text(R.name(c), name, sizeof name);
        if (strcmp(g, "Energy Model")) continue;
        for (int k = 0; k < n; k++) if (!strcmp(name, dead[k])) { CFArrayRemoveValueAtIndex(list, i); break; }
    }
    if (now) CFRelease(now);
    if (sub) CFRelease(sub);
    if (s) CFRelease((CFTypeRef)s);
    CFRelease(want);
}

static bool start(void) {
    static bool tried, ok;
    if (tried) return ok;
    tried = true;
    if (!load()) return false;
    core_count = er_topology(cores, ER_MAX_CORES);
    for (int i = 0; i < core_count; i++) {
        bool have = false;
        for (int t = 0; t < table_count; t++) if (tables[t].cluster == cores[i].cluster) have = true;
        if (!have && table_count < 16) {
            clock_table *t = &tables[table_count++];
            t->cluster = cores[i].cluster; t->type = cores[i].type;
            t->n = er_cluster_clocks(t->cluster, t->type, t->mhz, 64);
        }
    }
    gpu_n = er_gpu_clocks(gpu_mhz, 64);

    // Looking for channels means walking every device in the Mac, about 50 ms each time, so one walk serves them all.
    CFMutableArrayRef lists[GROUPS]; for (int i = 0; i < GROUPS; i++) lists[i] = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFDictionaryRef found = R.all_channels ? R.all_channels(0, 0) : NULL;
    if (found) { collect(found, lists); CFRelease(found); }
    else {
        const CFStringRef names[] = {CFSTR("GPU Stats"), CFSTR("Energy Model"), CFSTR("CPU Stats"), CFSTR("PMP0"), CFSTR("PMP")};
        for (int k = 0; k < 5; k++) if ((found = R.channels_in_group(names[k], NULL, 0, 0, 0))) { collect(found, lists); CFRelease(found); }
    }
    drop_dead(lists[1]);
    for (int i = 0; i < GROUPS; i++) {
        CFMutableArrayRef list = lists[i];
        if (CFArrayGetCount(list) > 0) {
            CFMutableDictionaryRef want = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
            CFDictionarySetValue(want, CFSTR("IOReportChannels"), list);
            groups[i].subscription = R.subscribe(NULL, want, &groups[i].subscribed, 0, NULL);
            groups[i].usable = groups[i].subscription && groups[i].subscribed; ok |= groups[i].usable;
            CFRelease(want);
        }
        CFRelease(list);
    }
    return ok;
}

static int core_for(const char *n, int fallback) {
    // Channels are named by type, cluster and position (MCPU13, PCPU4), in the same order as the cores.
    char type = n[0]; const char *q = n; while (*q && (*q < '0' || *q > '9')) q++;
    int digits = (int)strlen(q), slot = digits ? q[digits - 1] - '0' : 0, cl = digits >= 2 ? q[digits - 2] - '0' : 0;
    if (digits >= 3) { cl = q[digits - 3] - '0'; slot = q[digits - 2] - '0'; }
    int nth = -1, last = -1;                                    // the cl-th cluster of this type
    for (int k = 0; k < core_count; k++) if (cores[k].type == type && cores[k].cluster != last) { last = cores[k].cluster; if (++nth == cl) break; }
    for (int k = 0; k < core_count; k++) if (cores[k].type == type && cores[k].cluster == last && cores[k].slot == slot) return k;
    return fallback < core_count ? fallback : -1;
}

static void prepare(group *gr, CFArrayRef list) {
    gr->count = (int)CFArrayGetCount(list);
    gr->channels = calloc((size_t)gr->count, sizeof *gr->channels);
    int seen = 0;
    for (int i = 0; i < gr->count; i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(list, i); channel *ch = &gr->channels[i];
        char g[64], n[64], sub[64]; text(R.group(c), g, sizeof g); text(R.name(c), n, sizeof n); text(R.subgroup(c), sub, sizeof sub);
        if (!strcmp(g, "Energy Model")) {
            char u[16]; text(R.unit(c), u, sizeof u);
            ch->kind = ENERGY; ch->scale = strstr(u, "nJ") ? 1e-9 : strstr(u, "uJ") ? 1e-6 : 1e-3;
            ch->slot = !strcmp(n, "CPU Energy") ? SLOT_CPU : !strcmp(n, "GPU Energy") ? SLOT_GPU : !strncmp(n, "ANE", 3) ? SLOT_ANE : SLOT_DRAM;
            continue;
        }
        ch->states = R.state_count(c); if (ch->states > 80) ch->states = 80;
        if (!strcmp(g, "CPU Stats") || !strcmp(g, "GPU Stats")) {
            bool gpu = g[0] == 'G'; const uint32_t *mhz = gpu_mhz; int count = gpu_n, step = 0;
            ch->kind = gpu ? GPU_CLOCK : CORE_CLOCK; ch->core = -1;
            if (!gpu) {
                ch->core = core_for(n, seen++);
                for (int k = 0; ch->core >= 0 && k < table_count; k++) if (tables[k].cluster == cores[ch->core].cluster) { mhz = tables[k].mhz; count = tables[k].n; }
            }
            for (int s = 0; s < ch->states; s++) {
                char sn[32]; text(R.state_name(c, s), sn, sizeof sn);
                ch->asleep[s] = !strcmp(sn, "OFF") || !strcmp(sn, "IDLE") || !strcmp(sn, "DOWN");
                if (ch->asleep[s]) continue;
                int at = gpu && count > 0 && mhz[0] == 0 ? step + 1 : step;      // the GPU table opens with a zero
                if (at >= count) at = count - 1;
                ch->value[s] = at >= 0 && count > 0 ? (float)mhz[at] : 0; step++;
            }
        } else {
            // A histogram whose states are named by their upper edge, such as "16GB/s" or "2W".
            ch->kind = HISTOGRAM; double prev = 0;
            for (int s = 0; s < ch->states; s++) {
                char sn[48]; text(R.state_name(c, s), sn, sizeof sn); double top = atof(sn);
                if (s == 0) ch->width = top;
                ch->value[s] = (float)((top + prev) / 2); prev = top;
            }
            bool read = strstr(n, " RD") != NULL;
            ch->slot = !strcmp(sub, "Energy") ? CLUSTER_POWER : !strncmp(n, "AMCC", 4) ? (read ? READ_ALL : WRITE_ALL) : (read ? READ_FINE : WRITE_FINE);
        }
    }
}

static bool sample_group(int index, er_hw *out) {
    group *gr = &groups[index];
    if (!gr->usable) return false;
    CFDictionaryRef now = R.samples(gr->subscription, gr->subscribed, NULL);
    if (!now) return false;
    uint64_t t = er_now_ns();
    CFArrayRef list = CFDictionaryGetValue(now, CFSTR("IOReportChannels"));
    if (!list) { CFRelease(now); return false; }
    bool first = gr->channels == NULL;
    if (first) prepare(gr, list);
    if ((int)CFArrayGetCount(list) != gr->count) { CFRelease(now); return false; }
    double secs = (double)(t - gr->last_ns) / 1e9; gr->last_ns = t;
    if (!first) {
        if (index == 0) out->gpu_watts = -1;
        if (index == 1) out->ane_watts = out->dram_watts = -1;
        if (index == 2) out->mem_read_gbs = out->mem_write_gbs = -1;
    }
    float cpu_w = -1;
    double cluster_w = 0, read_all = -1, write_all = -1, read_fine = 0, write_fine = 0; bool any_cluster = false;

    er_hw scratch = {0}; er_hw *full = out; if (first) out = &scratch;      // the first reading is a total since boot, not a rate
    for (int i = 0; i < gr->count; i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(list, i); channel *ch = &gr->channels[i];
        if (ch->kind == ENERGY) {
            int64_t v = R.integer(c, 0), d = v - ch->last[0]; ch->last[0] = v;
            if (first) { ch->moved = t; ch->held = -1; continue; }
            // The GPU's counter is written on a beat of its own: a quick look can find it where it was, and the next one
            // twice as far along. Its power is worked out from one movement to the next, and held for a moment in between.
            double since = (double)(t - ch->moved) / 1e9, over = ch->slot == SLOT_GPU && since < 1.6 ? since : secs;
            float w = over > 0 ? (float)((double)d * ch->scale / over) : 0; bool moved = d > 0;
            if (moved) { ch->moved = t; ch->held = w; }
            else if (ch->slot == SLOT_GPU && ch->held >= 0) { if (since >= 1.6) ch->held = 0; w = ch->held; moved = true; }
            float *slot = ch->slot == SLOT_CPU ? &cpu_w : ch->slot == SLOT_GPU ? &out->gpu_watts : ch->slot == SLOT_ANE ? &out->ane_watts : &out->dram_watts;
            // Some chips publish a channel and never move it, and that is no reading at all. The Neural Engine's is
            // different: it moves whenever there is work, so standing still means it is resting.
            if (moved || (ch->slot == SLOT_ANE && v > 0)) *slot = (*slot < 0 ? 0 : *slot) + (moved ? w : 0);
            continue;
        }
        double sum = 0, awake = 0, total = 0;
        for (int s = 0; s < ch->states; s++) {
            int64_t v = R.residency(c, s); double d = (double)(v - ch->last[s]); ch->last[s] = v;
            if (d <= 0) continue;
            total += d;
            if (ch->asleep[s]) continue;
            awake += d; sum += d * ch->value[s];
        }
        if (total <= 0) continue;                               // no time has passed for this one: nothing new to say
        double mean = awake > 0 ? sum / awake : 0;
        if (ch->kind == GPU_CLOCK) { out->gpu_mhz = (float)mean; out->gpu_active = (float)(awake / total); }
        else if (ch->kind == CORE_CLOCK) {
            if (ch->core < 0 || cores[ch->core].index >= ER_MAX_CORES) continue;
            out->core_mhz[cores[ch->core].index] = (float)mean; out->core_active[cores[ch->core].index] = (float)(awake / total);
        } else switch (ch->slot) {
            case CLUSTER_POWER: cluster_w += mean; any_cluster = true; break;
            case READ_ALL: read_all = mean; break;
            case WRITE_ALL: write_all = mean; break;
            case READ_FINE: if (ch->width <= 2 && mean > ch->width / 2 + 0.01) read_fine += mean; break;
            default: if (ch->width <= 2 && mean > ch->width / 2 + 0.01) write_fine += mean; break;
        }
    }
    CFRelease(now);
    out = full;
    if (first || secs <= 0) return false;
    if (index == 1) out->core_count = core_count;
    static bool published;                                      // where the chip publishes it, prefer it
    if (cpu_w >= 0) { published = true; out->cpu_watts = cpu_w; }
    else if (any_cluster && !published) out->cpu_watts = (float)cluster_w;
    // The total comes in coarse 16 GB/s steps. When it is stuck in the lowest one, the per-client figures are finer.
    if (read_all >= 0) out->mem_read_gbs = (float)(read_all <= 8.5 ? fmin(read_all, read_fine) : read_all);
    if (write_all >= 0) out->mem_write_gbs = (float)(write_all <= 8.5 ? fmin(write_all, write_fine) : write_all);
    return true;
}

int er_hw_sample(int which, er_hw *inout) {
    if (!start()) return 0;
    int done = 0;
    for (int i = 0; i < GROUPS; i++) if ((which & (1 << i)) && sample_group(i, inout)) done |= 1 << i;
    return done;
}
