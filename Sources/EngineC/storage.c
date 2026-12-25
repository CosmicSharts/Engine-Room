//  storage.c
//  Physical disks, mounted volumes and the health of the internal SSD.

#include "internal.h"
#include <unistd.h>
#include <stdlib.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOBSD.h>
#include <IOKit/storage/IOBlockStorageDriver.h>
#include <IOKit/storage/IOMedia.h>
#include <IOKit/IOCFPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <sys/param.h>
#include <sys/mount.h>
#include <stdlib.h>
#include <stdio.h>

static uint64_t stat_value(CFDictionaryRef d, CFStringRef key) {
    CFNumberRef n = CFDictionaryGetValue(d, key); int64_t v = 0;
    if (n) CFNumberGetValue(n, kCFNumberSInt64Type, &v);
    return (uint64_t)v;
}
static void search_string(io_registry_entry_t e, CFStringRef dict, CFStringRef key, char *buf, size_t cap) {
    buf[0] = 0;
    CFTypeRef d = IORegistryEntrySearchCFProperty(e, kIOServicePlane, dict, NULL, kIORegistryIterateRecursively | kIORegistryIterateParents);
    if (!d) return;
    if (CFGetTypeID(d) == CFDictionaryGetTypeID()) {
        CFTypeRef s = CFDictionaryGetValue(d, key);
        if (s && CFGetTypeID(s) == CFStringGetTypeID()) CFStringGetCString(s, buf, (CFIndex)cap, kCFStringEncodingUTF8);
    }
    CFRelease(d);
    size_t n = strlen(buf); while (n && buf[n - 1] == ' ') buf[--n] = 0;
}

// What a disk is never changes, so it is only read the first time. A card put into the same reader counts as another disk.
static struct { uint64_t id; er_disk facts; } known[32]; static int known_next;

int er_disks(er_disk *out, int capacity) {
    io_iterator_t it; int k = 0;
    if (IOServiceGetMatchingServices(0, IOServiceMatching(kIOBlockStorageDriverClass), &it) != KERN_SUCCESS) return 0;
    io_registry_entry_t drive;
    while ((drive = IOIteratorNext(it))) {
        io_registry_entry_t media = 0;
        if (k < capacity && IORegistryEntryGetChildEntry(drive, kIOServicePlane, &media) == KERN_SUCCESS) {
            uint64_t id = 0; IORegistryEntryGetRegistryEntryID(media, &id); int j = 0; while (j < 32 && (known[j].id != id || !id)) j++;
            er_disk *o = &out[k]; memset(o, 0, sizeof *o); if (j < 32) { *o = known[j].facts; goto counts; }
            CFTypeRef bsd = IORegistryEntryCreateCFProperty(media, CFSTR(kIOBSDNameKey), NULL, 0);
            if (bsd) { CFStringGetCString(bsd, o->bsd, sizeof o->bsd, kCFStringEncodingUTF8); CFRelease(bsd); }
            CFTypeRef size = IORegistryEntryCreateCFProperty(media, CFSTR(kIOMediaSizeKey), NULL, 0);
            if (size) { int64_t v = 0; CFNumberGetValue(size, kCFNumberSInt64Type, &v); o->size = (uint64_t)v; CFRelease(size); }
            search_string(drive, CFSTR("Device Characteristics"), CFSTR("Product Name"), o->name, sizeof o->name);
            char where[32], medium[32];
            search_string(drive, CFSTR("Protocol Characteristics"), CFSTR("Physical Interconnect Location"), where, sizeof where);
            search_string(drive, CFSTR("Device Characteristics"), CFSTR("Medium Type"), medium, sizeof medium);
            o->internal = !strcmp(where, "Internal"); o->ssd = !strcmp(medium, "Solid State");
            search_string(drive, CFSTR("Protocol Characteristics"), CFSTR("Physical Interconnect"), where, sizeof where);
            o->image = !strcmp(where, "Virtual Interface");
            if (id && o->size) { known[known_next].id = id; known[known_next].facts = *o; known_next = (known_next + 1) % 32; }
        counts:;
            CFDictionaryRef s = IORegistryEntryCreateCFProperty(drive, CFSTR(kIOBlockStorageDriverStatisticsKey), NULL, 0);
            if (s) {
                o->read_bytes = stat_value(s, CFSTR(kIOBlockStorageDriverStatisticsBytesReadKey));
                o->write_bytes = stat_value(s, CFSTR(kIOBlockStorageDriverStatisticsBytesWrittenKey));
                o->read_ops = stat_value(s, CFSTR(kIOBlockStorageDriverStatisticsReadsKey));
                o->write_ops = stat_value(s, CFSTR(kIOBlockStorageDriverStatisticsWritesKey));
                o->read_ns = stat_value(s, CFSTR(kIOBlockStorageDriverStatisticsTotalReadTimeKey));
                o->write_ns = stat_value(s, CFSTR(kIOBlockStorageDriverStatisticsTotalWriteTimeKey));
                CFRelease(s);
            }
            if (o->size > 0) k++;
        }
        if (media) IOObjectRelease(media);
        IOObjectRelease(drive);
    }
    IOObjectRelease(it);
    return k;
}

int er_volumes(er_volume *out, int capacity) {
    struct statfs *list = NULL;
    int n = getmntinfo(&list, MNT_NOWAIT), k = 0;               // never waits on a sleeping share
    for (int i = 0; i < n && k < capacity; i++) {
        const struct statfs *f = &list[i];
        bool hidden = (f->f_flags & MNT_DONTBROWSE) != 0 || !strcmp(f->f_fstypename, "devfs") || !strcmp(f->f_fstypename, "autofs");
        er_volume *o = &out[k++]; memset(o, 0, sizeof *o);
        er_copy(o->mount, f->f_mntonname, sizeof o->mount);
        er_copy(o->device, f->f_mntfromname, sizeof o->device);
        er_copy(o->fs, f->f_fstypename, sizeof o->fs);
        o->total = (uint64_t)f->f_blocks * f->f_bsize; o->free = (uint64_t)f->f_bavail * f->f_bsize;
        o->local = (f->f_flags & MNT_LOCAL) != 0; o->readonly_ = (f->f_flags & MNT_RDONLY) != 0; o->hidden = hidden;
    }
    return k;
}

// MARK: SSD health, through the same plug-in smartctl uses

typedef struct __attribute__((packed)) {
    uint8_t critical; uint8_t temperature[2]; uint8_t spare, spare_threshold, percent_used, reserved[26];
    uint8_t units_read[16], units_written[16], host_reads[16], host_writes[16], busy_minutes[16];
    uint8_t power_cycles[16], power_hours[16], unsafe_shutdowns[16], media_errors[16], error_entries[16];
    uint8_t rest[320];
} smart_log;

typedef struct {
    IUNKNOWN_C_GUTS;
    UInt16 version, revision;
    IOReturn (*SMARTReadData)(void *self, smart_log *data);
    void *rest[8];
} smart_interface;

static uint64_t le(const uint8_t *b) { uint64_t v = 0; for (int i = 7; i >= 0; i--) v = (v << 8) | b[i]; return v; }

static bool ask_ssd(er_ssd_health *out, bool *there) {
    memset(out, 0, sizeof *out);
    CFUUIDRef client = CFUUIDGetConstantUUIDWithBytes(NULL, 0xAA, 0x0F, 0xA6, 0xF9, 0xC2, 0xD6, 0x45, 0x7F, 0xB1, 0x0B, 0x59, 0xA1, 0x32, 0x53, 0x29, 0x2F);
    CFUUIDRef iface = CFUUIDGetConstantUUIDWithBytes(NULL, 0xCC, 0xD1, 0xDB, 0x19, 0xFD, 0x9A, 0x4D, 0xAF, 0xBF, 0x95, 0x12, 0x45, 0x4B, 0x23, 0x0A, 0xB6);
    CFMutableDictionaryRef match = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFMutableDictionaryRef prop = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(prop, CFSTR("NVMe SMART Capable"), kCFBooleanTrue);
    CFDictionarySetValue(match, CFSTR(kIOPropertyMatchKey), prop); CFRelease(prop);
    io_iterator_t it;
    if (IOServiceGetMatchingServices(0, match, &it) != KERN_SUCCESS) return false;
    io_service_t s; bool ok = false;
    while ((s = IOIteratorNext(it))) {
        *there = true; IOCFPlugInInterface **plug = NULL; SInt32 score;
        if (!ok && IOCreatePlugInInterfaceForService(s, client, kIOCFPlugInInterfaceID, &plug, &score) == KERN_SUCCESS && plug) {
            smart_interface **smart = NULL;
            (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(iface), (LPVOID *)&smart);
            if (smart) {
                smart_log log; memset(&log, 0, sizeof log);
                if ((*smart)->SMARTReadData(smart, &log) == kIOReturnSuccess) {
                    ok = true; out->valid = true;
                    out->percent_used = log.percent_used; out->spare = log.spare; out->spare_threshold = log.spare_threshold; out->critical = log.critical;
                    out->celsius = (int32_t)(log.temperature[0] | (log.temperature[1] << 8)) - 273;
                    out->bytes_read = le(log.units_read) * 512000ull; out->bytes_written = le(log.units_written) * 512000ull;
                    out->power_cycles = le(log.power_cycles); out->power_hours = le(log.power_hours);
                    out->unsafe_shutdowns = le(log.unsafe_shutdowns); out->media_errors = le(log.media_errors);
                }
                (*smart)->Release(smart);
            }
            IODestroyPlugInInterface(plug);
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    return ok;
}

// The drive answers one program at a time and turns the others away, so a refusal is worth another try.
bool er_ssd(er_ssd_health *out) {
    for (int k = 0; k < 7; k++) {
        bool there = false; if (ask_ssd(out, &there)) return true;
        if (!there) return false;
        usleep((useconds_t)(20000 * (k + 1)) + arc4random_uniform(40000));
    }
    return false;
}
