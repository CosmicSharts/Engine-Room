//  host.c
//  Processor load, core layout, clock tables and memory.

#include "internal.h"
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/processor_info.h>
#include <mach/mach_host.h>
#include <sys/sysctl.h>
#include <stdlib.h>
#include <stdio.h>
#include <math.h>

int er_cpu_ticks(er_ticks *out, int capacity) {
    static mach_port_t host; if (!host) host = mach_host_self();
    natural_t n = 0; processor_info_array_t info = NULL; mach_msg_type_number_t len = 0;
    if (host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &n, &info, &len) != KERN_SUCCESS) return 0;
    int k = 0;
    for (natural_t i = 0; i < n && k < capacity; i++, k++) {
        const integer_t *t = info + CPU_STATE_MAX * i;
        out[k] = (er_ticks){(uint32_t)t[CPU_STATE_USER], (uint32_t)t[CPU_STATE_SYSTEM], (uint32_t)t[CPU_STATE_IDLE], (uint32_t)t[CPU_STATE_NICE]};
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, len * sizeof(integer_t));
    return k;
}

int64_t er_sysctl_int(const char *name, int64_t fallback) {
    char raw[16] = {0}; size_t len = sizeof raw;
    if (sysctlbyname(name, raw, &len, NULL, 0) != 0) return fallback;
    if (len == 4) { int32_t v; memcpy(&v, raw, 4); return v; }
    if (len == 8) { int64_t v; memcpy(&v, raw, 8); return v; }
    return fallback;
}
int er_sysctl_string(const char *name, char *buf, int capacity) {
    size_t len = (size_t)capacity;
    if (sysctlbyname(name, buf, &len, NULL, 0) != 0) { if (capacity) buf[0] = 0; return 0; }
    buf[capacity - 1] = 0;
    return (int)strlen(buf);
}
void er_load(double out[3]) { if (getloadavg(out, 3) != 3) out[0] = out[1] = out[2] = 0; }

static int32_t number_property(io_registry_entry_t e, CFStringRef key, int32_t fallback) {
    CFTypeRef v = IORegistryEntryCreateCFProperty(e, key, NULL, 0);
    if (!v) return fallback;
    int32_t r = fallback;
    if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberSInt32Type, &r);
    else if (CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength(v) >= 4) memcpy(&r, CFDataGetBytePtr(v), 4);
    CFRelease(v);
    return r;
}

int er_topology(er_core *out, int capacity) {
    io_registry_entry_t cpus = IORegistryEntryFromPath(0, "IODeviceTree:/cpus");
    int k = 0;
    if (cpus) {
        io_iterator_t it;
        if (IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &it) == KERN_SUCCESS) {
            io_registry_entry_t e;
            while ((e = IOIteratorNext(it))) {
                if (k < capacity) {
                    er_core c = {0};
                    c.index = number_property(e, CFSTR("logical-cpu-id"), -1);
                    if (c.index < 0) c.index = number_property(e, CFSTR("cpu-id"), k);
                    c.cluster = number_property(e, CFSTR("cluster-id"), 0);
                    c.type = 'P';
                    CFTypeRef t = IORegistryEntryCreateCFProperty(e, CFSTR("cluster-type"), NULL, 0);
                    if (t) {
                        if (CFGetTypeID(t) == CFDataGetTypeID() && CFDataGetLength(t) > 0) c.type = (char)CFDataGetBytePtr(t)[0];
                        CFRelease(t);
                    }
                    out[k++] = c;
                }
                IOObjectRelease(e);
            }
            IOObjectRelease(it);
        }
        IOObjectRelease(cpus);
    }
    if (k == 0) {                                               // no device tree: treat every cpu alike
        int n = (int)er_sysctl_int("hw.logicalcpu", 1);
        for (; k < n && k < capacity; k++) out[k] = (er_core){k, 0, k, 'P'};
        return k;
    }
    for (int i = 1; i < k; i++) {                               // sort by logical cpu
        er_core c = out[i]; int j = i - 1;
        while (j >= 0 && out[j].index > c.index) { out[j + 1] = out[j]; j--; }
        out[j + 1] = c;
    }
    for (int i = 0; i < k; i++) {
        int s = 0;
        for (int j = 0; j < i; j++) if (out[j].cluster == out[i].cluster) s++;
        out[i].slot = s;
    }
    return k;
}

// MARK: Clock tables, from the power manager's device tree node

static io_registry_entry_t power_manager(void) {
    static io_registry_entry_t found;
    if (found) return found;
    io_iterator_t it;
    if (IOServiceGetMatchingServices(0, IOServiceMatching("AppleARMIODevice"), &it) != KERN_SUCCESS) return 0;
    io_registry_entry_t e;
    while ((e = IOIteratorNext(it))) {
        io_name_t name;
        if (!found && IORegistryEntryGetName(e, name) == KERN_SUCCESS && strcmp(name, "pmgr") == 0) found = e;
        else IOObjectRelease(e);
    }
    IOObjectRelease(it);
    return found;
}

// Pairs of (clock, voltage). Older chips give hertz, newer ones kilohertz.
static int clocks_from(const char *property, uint32_t *mhz, int capacity) {
    io_registry_entry_t pm = power_manager(); if (!pm) return 0;
    CFStringRef key = CFStringCreateWithCString(NULL, property, kCFStringEncodingUTF8);
    CFTypeRef v = IORegistryEntryCreateCFProperty(pm, key, NULL, 0);
    CFRelease(key);
    if (!v) return 0;
    int k = 0;
    if (CFGetTypeID(v) == CFDataGetTypeID()) {
        const uint8_t *b = CFDataGetBytePtr(v); int n = (int)CFDataGetLength(v) / 8;
        for (int i = 0; i < n && k < capacity; i++) {
            uint32_t f; memcpy(&f, b + i * 8, 4);
            mhz[k++] = f > 50000000 ? f / 1000000 : f / 1000;
        }
    }
    CFRelease(v);
    return k;
}

int er_cluster_clocks(int cluster, char type, uint32_t *mhz, int capacity) {
    // Newer chips say which table belongs to which cluster.
    io_registry_entry_t pm = power_manager();
    if (pm) {
        CFTypeRef v = IORegistryEntryCreateCFProperty(pm, CFSTR("acc-clusters"), NULL, 0);
        if (v) {
            int table = -1;
            if (CFGetTypeID(v) == CFDataGetTypeID()) {
                const uint8_t *b = CFDataGetBytePtr(v); int n = (int)CFDataGetLength(v) / 8;
                for (int i = 0; i < n; i++) if (b[i * 8 + 1] == cluster) table = b[i * 8];
            }
            CFRelease(v);
            if (table >= 0) {
                char name[48]; snprintf(name, sizeof name, "voltage-states%d-sram", table);
                int k = clocks_from(name, mhz, capacity);
                if (k > 0 && mhz[k - 1] > 600) return k;
            }
        }
    }
    return clocks_from(type == 'E' ? "voltage-states1-sram" : "voltage-states5-sram", mhz, capacity);
}
int er_gpu_clocks(uint32_t *mhz, int capacity) { return clocks_from("voltage-states9-sram", mhz, capacity); }

// MARK: Memory

void er_read_memory(er_memory *m) {
    memset(m, 0, sizeof *m);
    static mach_port_t host; if (!host) host = mach_host_self();
    static uint64_t total; if (!total) total = (uint64_t)er_sysctl_int("hw.memsize", 0);
    vm_statistics64_data_t s; mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    m->total = total;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&s, &n) == KERN_SUCCESS) {
        uint64_t page = vm_kernel_page_size;
        m->app = (uint64_t)(s.internal_page_count > s.purgeable_count ? s.internal_page_count - s.purgeable_count : 0) * page;
        m->wired = (uint64_t)s.wire_count * page;
        m->compressed = (uint64_t)s.compressor_page_count * page;
        m->cached = ((uint64_t)s.external_page_count + s.purgeable_count) * page;
        m->compressor_holds = s.total_uncompressed_pages_in_compressor * page;
        uint64_t used = m->app + m->wired + m->compressed + m->cached;
        m->free = total > used ? total - used : 0;
        m->swapins = s.swapins * page; m->swapouts = s.swapouts * page;
        m->pageins = s.pageins * page; m->pageouts = s.pageouts * page;
    }
    struct xsw_usage sw; size_t len = sizeof sw;
    if (sysctlbyname("vm.swapusage", &sw, &len, NULL, 0) == 0) { m->swap_used = sw.xsu_used; m->swap_total = sw.xsu_total; }
    m->pressure = (int32_t)er_sysctl_int("kern.memorystatus_vm_pressure_level", 1);
    m->available_percent = (int32_t)er_sysctl_int("kern.memorystatus_level", -1);
}
