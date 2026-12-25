//  power.c
//  Battery and charger.

#include "internal.h"
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>

static bool num(CFDictionaryRef d, CFStringRef key, int64_t *out) {
    CFTypeRef n = d ? CFDictionaryGetValue(d, key) : NULL;
    if (!n) return false;
    if (CFGetTypeID(n) == CFNumberGetTypeID()) return CFNumberGetValue(n, kCFNumberSInt64Type, out);
    if (CFGetTypeID(n) == CFBooleanGetTypeID()) { *out = CFBooleanGetValue(n); return true; }
    return false;
}

bool er_read_battery(er_battery *b) {
    memset(b, 0, sizeof *b); b->minutes_left = -1;
    io_service_t s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSmartBattery"));
    if (!s) return false;
    CFMutableDictionaryRef d = NULL;
    kern_return_t r = IORegistryEntryCreateCFProperties(s, &d, NULL, 0);
    IOObjectRelease(s);
    if (r != KERN_SUCCESS || !d) return false;
    int64_t v = 0;
    b->present = num(d, CFSTR("BatteryInstalled"), &v) ? v != 0 : true;
    b->charging = num(d, CFSTR("IsCharging"), &v) && v;
    b->plugged = num(d, CFSTR("ExternalConnected"), &v) && v;
    b->full = num(d, CFSTR("FullyCharged"), &v) && v;
    if (num(d, CFSTR("CurrentCapacity"), &v)) b->percent = (int32_t)v;
    if (num(d, CFSTR("CycleCount"), &v)) b->cycles = (int32_t)v;
    CFDictionaryRef inner = CFDictionaryGetValue(d, CFSTR("BatteryData"));
    if (inner && CFGetTypeID(inner) != CFDictionaryGetTypeID()) inner = NULL;
    #define EITHER(key, field) if (num(d, CFSTR(key), &v) || num(inner, CFSTR(key), &v)) b->field = (int32_t)v
    EITHER("DesignCapacity", design_mah);
    EITHER("NominalChargeCapacity", max_mah);
    if (!b->max_mah) EITHER("AppleRawMaxCapacity", max_mah);
    EITHER("AppleRawCurrentCapacity", now_mah);
    #undef EITHER
    if (num(d, CFSTR("Voltage"), &v)) b->volts = (float)v / 1000;
    if (num(d, CFSTR("InstantAmperage"), &v) || num(d, CFSTR("Amperage"), &v)) b->amps = (float)v / 1000;
    b->watts = b->volts * b->amps;
    if (num(d, CFSTR("Temperature"), &v) || num(inner, CFSTR("Temperature"), &v)) b->celsius = (float)v / 100;
    if (b->celsius <= 0) { float t = er_smc_float("TB0T"); if (t > 0 && t < 90) b->celsius = t; }
    int64_t left = 65535;
    num(d, b->charging ? CFSTR("AvgTimeToFull") : CFSTR("AvgTimeToEmpty"), &left);
    if (left > 0 && left < 65535 && (b->charging || !b->plugged)) b->minutes_left = (int32_t)left;
    CFDictionaryRef a = CFDictionaryGetValue(d, CFSTR("AdapterDetails"));
    if (a && CFGetTypeID(a) == CFDictionaryGetTypeID()) {
        if (num(a, CFSTR("Watts"), &v)) b->adapter_watts = (int32_t)v;
        CFTypeRef n = CFDictionaryGetValue(a, CFSTR("Name"));
        if (n && CFGetTypeID(n) == CFStringGetTypeID()) CFStringGetCString(n, b->adapter, sizeof b->adapter, kCFStringEncodingUTF8);
    }
    CFDictionaryRef p = CFDictionaryGetValue(d, CFSTR("PowerTelemetryData"));
    if (p && CFGetTypeID(p) == CFDictionaryGetTypeID() && num(p, CFSTR("SystemPowerIn"), &v)) b->system_watts_in = (float)v / 1000;
    CFRelease(d);
    return true;
}
