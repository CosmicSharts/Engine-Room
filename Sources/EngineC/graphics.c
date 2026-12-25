//  graphics.c
//  Whole-GPU load, and how much GPU time each process has used.

#include "internal.h"
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <stdio.h>

static io_service_t accelerator(void) {
    static io_service_t s;
    if (!s) s = IOServiceGetMatchingService(0, IOServiceMatching("IOAccelerator"));
    return s;
}
static int64_t number(CFDictionaryRef d, CFStringRef key) {
    CFNumberRef n = d ? CFDictionaryGetValue(d, key) : NULL; int64_t v = 0;
    if (n && CFGetTypeID(n) == CFNumberGetTypeID()) CFNumberGetValue(n, kCFNumberSInt64Type, &v);
    return v;
}

bool er_gpu_status(er_gpu *out) {
    memset(out, 0, sizeof *out);
    io_service_t a = accelerator(); if (!a) return false;
    CFDictionaryRef d = IORegistryEntryCreateCFProperty(a, CFSTR("PerformanceStatistics"), NULL, 0);
    if (!d) return false;
    out->utilization = (float)number(d, CFSTR("Device Utilization %"));
    out->renderer = (float)number(d, CFSTR("Renderer Utilization %"));
    out->tiler = (float)number(d, CFSTR("Tiler Utilization %"));
    out->in_use = (uint64_t)number(d, CFSTR("In use system memory"));
    out->allocated = (uint64_t)number(d, CFSTR("Alloc system memory"));
    CFRelease(d);
    static int32_t cores = -1; static char model[64];
    if (cores < 0) {
        cores = 0;
        CFTypeRef n = IORegistryEntrySearchCFProperty(a, kIOServicePlane, CFSTR("gpu-core-count"), NULL, kIORegistryIterateRecursively);
        if (n) { if (CFGetTypeID(n) == CFNumberGetTypeID()) CFNumberGetValue(n, kCFNumberSInt32Type, &cores); CFRelease(n); }
        CFTypeRef m = IORegistryEntryCreateCFProperty(a, CFSTR("model"), NULL, 0);
        if (m) {
            if (CFGetTypeID(m) == CFStringGetTypeID()) CFStringGetCString(m, model, sizeof model, kCFStringEncodingUTF8);
            else if (CFGetTypeID(m) == CFDataGetTypeID()) er_copy(model, (const char *)CFDataGetBytePtr(m), sizeof model);
            CFRelease(m);
        }
    }
    out->cores = cores; er_copy(out->model, model, sizeof out->model);
    return true;
}

int er_gpu_clients(er_gpu_client *out, int capacity) {
    io_service_t a = accelerator(); if (!a) return 0;
    io_iterator_t it; int k = 0;
    if (IORegistryEntryGetChildIterator(a, kIOServicePlane, &it) != KERN_SUCCESS) return 0;
    io_object_t o;
    while ((o = IOIteratorNext(it))) {
        CFArrayRef usage = IORegistryEntryCreateCFProperty(o, CFSTR("AppUsage"), NULL, 0);
        if (usage) {
            uint64_t total = 0;
            if (CFGetTypeID(usage) == CFArrayGetTypeID())
                for (CFIndex i = 0; i < CFArrayGetCount(usage); i++) total += (uint64_t)number(CFArrayGetValueAtIndex(usage, i), CFSTR("accumulatedGPUTime"));
            CFRelease(usage);
            CFStringRef who = total ? IORegistryEntryCreateCFProperty(o, CFSTR("IOUserClientCreator"), NULL, 0) : NULL;
            if (who) {
                char s[128]; int pid = 0;
                if (CFStringGetCString(who, s, sizeof s, kCFStringEncodingUTF8) && sscanf(s, "pid %d", &pid) == 1) {
                    int j = 0; while (j < k && out[j].pid != pid) j++;
                    if (j < k) out[j].gpu_ns += total;
                    else if (k < capacity) out[k++] = (er_gpu_client){pid, total};
                }
                CFRelease(who);
            }
        }
        IOObjectRelease(o);
    }
    IOObjectRelease(it);
    return k;
}
