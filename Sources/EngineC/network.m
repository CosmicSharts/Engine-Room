//  network.m
//  Interface totals, and per-connection counters from the NetworkStatistics framework
//  (the one nettop is built on). Loaded by name, so losing it only costs these figures.

#import <Foundation/Foundation.h>
#include "internal.h"
#include <dlfcn.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <sys/sysctl.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <libproc.h>
#include <sys/proc_info.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <objc/runtime.h>
#include <objc/message.h>

// The routing socket hands ordinary apps these counters cut to 32 bits, so they start again every
// 4 GB. The interface table netstat reads keeps all 64.
int er_interfaces(er_interface *out, int capacity) {
    int mib[6] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL};
    size_t len = 0; if (sysctl(mib, 6, NULL, &len, NULL, 0) != 0) return 0;
    len += 8 * sizeof(struct ifmibdata); struct ifmibdata *list = malloc(len);     // its own copy each time: two queues call this
    if (!list || sysctl(mib, 6, list, &len, NULL, 0) != 0) { free(list); return 0; }
    int n = (int)(len / sizeof *list), k = 0;
    for (int i = 0; i < n && k < capacity; i++) {
        const struct ifmibdata *m = &list[i]; if (!m->ifmd_name[0]) continue;
        er_interface *o = &out[k++]; memset(o, 0, sizeof *o);
        er_copy(o->name, m->ifmd_name, sizeof o->name);
        o->type = m->ifmd_data.ifi_type;
        o->up = (m->ifmd_flags & IFF_UP) && (m->ifmd_flags & IFF_RUNNING);
        o->loopback = m->ifmd_flags & IFF_LOOPBACK;
        o->rx = m->ifmd_data.ifi_ibytes; o->tx = m->ifmd_data.ifi_obytes;
        o->rx_packets = m->ifmd_data.ifi_ipackets; o->tx_packets = m->ifmd_data.ifi_opackets;
        o->rx_errors = m->ifmd_data.ifi_ierrors; o->tx_errors = m->ifmd_data.ifi_oerrors;
        o->baud = m->ifmd_data.ifi_baudrate;
    }
    free(list);
    return k;
}

// MARK: Connections

typedef void *Manager; typedef void *Source;
static struct {
    Manager (*create)(CFAllocatorRef, dispatch_queue_t, void (^)(Source));
    int (*tcp)(Manager, uint64_t, uint64_t);
    int (*udp)(Manager, uint64_t, uint64_t);
    void (*on_removed)(Source, void (^)(void));
    void (*on_counts)(Source, void (^)(CFDictionaryRef));
    void (*on_description)(Source, void (^)(CFDictionaryRef));
    int (*query)(Manager, void (^)(void));
    int (*query_descriptions)(Manager, void (^)(void));
} N;
static CFStringRef kPID, kName, kRx, kTx, kLocal, kRemote, kState, kProvider, kInterface, kLoop, kRTT, kReTx, kStart;

static dispatch_queue_t queue;
static Manager manager;

// The framework packs every reading into a dictionary of forty values, for five hundred sockets at a time. Each socket also keeps the
// kernel's own counters, which cost nothing to look at. They are used only while their layout is the one written here.
typedef struct { uint64_t rx_packets, rx, tx_packets, tx, by_link[6]; uint32_t rx_twice, rx_late, resent, tries, hits, rtt_least, rtt, rtt_spread; } counters;
static SEL counters_of; static Class source_class;
static const counters *peek(Source s) { return counters_of && [(id)s isKindOfClass:source_class] ? ((const counters *(*)(id, SEL))objc_msgSend)((id)s, counters_of) : NULL; }

typedef struct {
    Source source; bool described; er_connection c;
    uint64_t seen_rx, seen_tx;
    bool primed;                                                // false until a socket older than us has given its first reading
    bool asked;                                                 // there when the kernel was last asked, so its counters are filled in
} entry;
static entry *entries; static int entry_count, entry_cap;
static uint64_t next_id = 1;
static bool settled;                                            // true once the sockets already open have been listed
static uint64_t began;                                          // when the listening started

typedef struct { int32_t pid; uint64_t rx, tx, lrx, ltx; int32_t sockets; } tally;
static tally *tallies; static int tally_count, tally_cap;

static tally *tally_for(int32_t pid) {
    int lo = 0, hi = tally_count;                               // kept sorted by pid
    while (lo < hi) { int mid = (lo + hi) / 2; if (tallies[mid].pid < pid) lo = mid + 1; else hi = mid; }
    if (lo < tally_count && tallies[lo].pid == pid) return &tallies[lo];
    if (tally_count == tally_cap) { tally_cap = tally_cap ? tally_cap * 2 : 256; tallies = realloc(tallies, (size_t)tally_cap * sizeof *tallies); }
    memmove(&tallies[lo + 1], &tallies[lo], (size_t)(tally_count - lo) * sizeof *tallies);
    tallies[lo] = (tally){.pid = pid}; tally_count++;
    return &tallies[lo];
}
static entry *entry_for(Source s) {
    for (int i = 0; i < entry_count; i++) if (entries[i].source == s) return &entries[i];
    return NULL;
}
static int64_t integer(NSDictionary *d, CFStringRef key) { return key ? [[d objectForKey:(id)key] longLongValue] : 0; }

static void address(id value, char *text, uint16_t *port, int32_t *family) {
    text[0] = 0; *port = 0;
    if (![value isKindOfClass:[NSData class]] || [value length] < sizeof(struct sockaddr_in)) return;
    const struct sockaddr *a = [value bytes];
    if (a->sa_family == AF_INET) {
        const struct sockaddr_in *s = (const void *)a; *port = ntohs(s->sin_port); *family = 4;
        if (s->sin_addr.s_addr) inet_ntop(AF_INET, &s->sin_addr, text, 46);
    } else if (a->sa_family == AF_INET6 && [value length] >= sizeof(struct sockaddr_in6)) {
        const struct sockaddr_in6 *s = (const void *)a; *port = ntohs(s->sin6_port); *family = 6;
        static const struct in6_addr zero = IN6ADDR_ANY_INIT;
        if (IN6_IS_ADDR_V4MAPPED(&s->sin6_addr)) inet_ntop(AF_INET, &s->sin6_addr.s6_addr[12], text, 46);
        else if (memcmp(&s->sin6_addr, &zero, 16)) {
            struct in6_addr clean = s->sin6_addr;
            if (IN6_IS_ADDR_LINKLOCAL(&clean)) { clean.s6_addr[2] = 0; clean.s6_addr[3] = 0; }     // the kernel hides the scope here
            inet_ntop(AF_INET6, &clean, text, 46);
        }
    }
}

static void count(entry *e, uint64_t rx, uint64_t tx) {
    if (!e->primed) { e->primed = true; e->seen_rx = rx; e->seen_tx = tx; e->c.rx = rx; e->c.tx = tx; return; }
    if (rx == e->seen_rx && tx == e->seen_tx) return;
    tally *t = tally_for(e->c.pid);
    uint64_t drx = rx >= e->seen_rx ? rx - e->seen_rx : 0, dtx = tx >= e->seen_tx ? tx - e->seen_tx : 0;
    if (e->c.local_only) { t->lrx += drx; t->ltx += dtx; } else { t->rx += drx; t->tx += dtx; }
    e->seen_rx = rx; e->seen_tx = tx; e->c.rx = rx; e->c.tx = tx;
}
static bool look(entry *e) {
    const counters *k = peek(e->source); if (!k || !e->described) return false;
    e->c.rtt_ms = (float)k->rtt / 32; e->c.retransmitted = k->resent; count(e, k->rx, k->tx); return true;
}

static void absorb(Source s, NSDictionary *d, bool counts) {
    entry *e = entry_for(s); if (!e) return;
    int32_t pid = (int32_t)integer(d, kPID);
    if (!e->described || e->c.pid != pid) {
        e->c.start_mach = (uint64_t)integer(d, kStart);
        // On a busy Mac a socket that was open all along may only be reported after the first count. What it has carried
        // so far is not news.
        if (!e->described && e->c.start_mach && e->c.start_mach < began) e->primed = false;
        e->described = true; e->c.pid = pid;
        NSString *n = [d objectForKey:(id)kName];
        if ([n isKindOfClass:[NSString class]]) er_copy(e->c.process, [n UTF8String], sizeof e->c.process);
        NSString *p = [d objectForKey:(id)kProvider];
        e->c.proto = [p isKindOfClass:[NSString class]] && [p hasPrefix:@"TCP"] ? ER_TCP : ER_UDP;
    }
    address([d objectForKey:(id)kLocal], e->c.laddr, &e->c.lport, &e->c.family);
    address([d objectForKey:(id)kRemote], e->c.raddr, &e->c.rport, &e->c.family);
    e->c.ifindex = (uint32_t)integer(d, kInterface);
    if (kLoop) e->c.local_only = [[d objectForKey:(id)kLoop] boolValue];
    if (!e->c.local_only) e->c.local_only = !strncmp(e->c.raddr, "127.", 4) || !strcmp(e->c.raddr, "::1");
    NSString *st = kState ? [d objectForKey:(id)kState] : nil;
    if ([st isKindOfClass:[NSString class]]) er_copy(e->c.state, [st UTF8String], sizeof e->c.state);
    e->c.listening = !strncasecmp(e->c.state, "listen", 6);
    double rtt = kRTT ? [[d objectForKey:(id)kRTT] doubleValue] : 0;
    e->c.rtt_ms = (float)(rtt * 1000); e->c.retransmitted = (uint64_t)integer(d, kReTx);
    if (counts) count(e, (uint64_t)integer(d, kRx), (uint64_t)integer(d, kTx));
}

// MARK: Inherited sockets
//
// A program that forks into the background (ssh -f) leaves its sockets to a child, but the framework
// goes on naming the parent. When that parent has gone, look for the socket among the open files of
// the processes that share its name.

typedef struct { uint64_t id; int32_t pid; } heir;
static heir heirs[256]; static int heir_count;

static int32_t find_heir(const er_connection *c) {
    for (int i = 0; i < heir_count; i++) if (heirs[i].id == c->id) {
        if (heirs[i].pid <= 0 || kill(heirs[i].pid, 0) == 0) return heirs[i].pid;
        heirs[i] = heirs[--heir_count]; break;
    }
    int found = 0;
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_UID, (int)getuid()}; size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) == 0) {
        len += len / 8; struct kinfo_proc *list = malloc(len);
        if (list && sysctl(mib, 4, list, &len, NULL, 0) == 0) {
            int n = (int)(len / sizeof *list); struct proc_fdinfo *fds = malloc(4096 * sizeof *fds);
            for (int i = 0; i < n && !found && fds; i++) {
                if (strncmp(list[i].kp_proc.p_comm, c->process, 15)) continue;
                int pid = list[i].kp_proc.p_pid, bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, 4096 * (int)sizeof *fds);
                for (int j = 0; j < bytes / (int)sizeof *fds && !found; j++) {
                    if (fds[j].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
                    struct socket_fdinfo si;
                    if (proc_pidfdinfo(pid, fds[j].proc_fd, PROC_PIDFDSOCKETINFO, &si, sizeof si) != sizeof si || si.psi.soi_kind != SOCKINFO_TCP) continue;
                    const struct in_sockinfo *in = &si.psi.soi_proto.pri_tcp.tcpsi_ini;
                    if (ntohs((uint16_t)in->insi_lport) == c->lport && ntohs((uint16_t)in->insi_fport) == c->rport) found = pid;
                }
            }
            free(fds);
        }
        free(list);
    }
    if (heir_count < 256) heirs[heir_count++] = (heir){c->id, found};
    return found;
}

bool er_net_start(void) {
    if (manager) return true;
    static bool tried; if (tried) return false; tried = true;
    void *h = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_LAZY);
    if (!h) return false;
    #define GET(field, symbol) if (!(N.field = dlsym(h, symbol))) return false
    GET(create, "NStatManagerCreate"); GET(tcp, "NStatManagerAddAllTCPWithFilter"); GET(udp, "NStatManagerAddAllUDPWithFilter");
    GET(on_removed, "NStatSourceSetRemovedBlock"); GET(on_counts, "NStatSourceSetCountsBlock"); GET(on_description, "NStatSourceSetDescriptionBlock");
    GET(query, "NStatManagerQueryAllSources"); GET(query_descriptions, "NStatManagerQueryAllSourcesDescriptions");
    #undef GET
    #define KEY(var, symbol) { CFStringRef *p = dlsym(h, symbol); var = p ? *p : NULL; }
    KEY(kPID, "kNStatSrcKeyPID"); KEY(kName, "kNStatSrcKeyProcessName"); KEY(kRx, "kNStatSrcKeyRxBytes"); KEY(kTx, "kNStatSrcKeyTxBytes");
    KEY(kLocal, "kNStatSrcKeyLocal"); KEY(kRemote, "kNStatSrcKeyRemote"); KEY(kState, "kNStatSrcKeyTCPState"); KEY(kProvider, "kNStatSrcKeyProvider");
    KEY(kInterface, "kNStatSrcKeyInterface"); KEY(kLoop, "kNStatSrcKeyInterfaceTypeLoopback"); KEY(kRTT, "kNStatSrcKeyAvgRTT");
    KEY(kReTx, "kNStatSrcKeyTxReTx"); KEY(kStart, "kNStatSrcKeyStartAbsoluteTime");
    #undef KEY
    if (!kPID || !kRx || !kTx) return false;
    source_class = objc_getClass("NWStatisticsSource"); Method how = source_class ? class_getInstanceMethod(source_class, sel_registerName("_nstat_counts")) : NULL;
    const char *layout = how ? method_getTypeEncoding(how) : NULL;
    if (layout && !strcmp(layout, "r^{nstat_counts=QQQQQQQQQQIIIIIIII}16@0:8") && !getenv("ER_SLOW_NET")) counters_of = sel_registerName("_nstat_counts");
    queue = dispatch_queue_create("engine.network", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    began = mach_absolute_time();
    manager = N.create(kCFAllocatorDefault, queue, ^(Source s) {
        if (entry_count == entry_cap) { entry_cap = entry_cap ? entry_cap * 2 : 1024; entries = realloc(entries, (size_t)entry_cap * sizeof *entries); }
        memset(&entries[entry_count], 0, sizeof *entries);
        entries[entry_count].source = s; entries[entry_count].c.id = next_id++; entries[entry_count].primed = settled;
        entry_count++;
        if (!peek(s)) N.on_counts(s, ^(CFDictionaryRef d) { @autoreleasepool { absorb(s, (NSDictionary *)d, true); } });
        N.on_description(s, ^(CFDictionaryRef d) { @autoreleasepool { absorb(s, (NSDictionary *)d, false); } });
        N.on_removed(s, ^{ entry *e = entry_for(s); if (e) { if (e->asked || e->primed) look(e); *e = entries[--entry_count]; } });
    });
    if (!manager) return false;
    N.tcp(manager, 0, 0); N.udp(manager, 0, 0);
    return true;
}

static void ask(void) { dispatch_sync(queue, ^{ for (int i = 0; i < entry_count; i++) entries[i].asked = true; }); }
// Before the answers are in, a socket that was open all along still shows nothing, which must not be taken for its first reading.
static void look_all(bool answered) { if (counters_of) dispatch_sync(queue, ^{ for (int i = 0; i < entry_count; i++) if (entries[i].primed || (answered && entries[i].asked)) look(&entries[i]); }); }

void er_net_refresh(void) {
    if (!manager) return;
    static int turn;
    // Descriptions first, then counts, so the very first refresh leaves a complete baseline.
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    void (^finish)(void) = ^{ dispatch_semaphore_signal(done); };
    if (turn++ == 0) {
        N.query_descriptions(manager, finish);
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC));
        ask(); N.query(manager, finish);
        look_all(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC)) == 0);
        dispatch_sync(queue, ^{ settled = true; });
        return;                                                 // the semaphore may still be signalled late, so leave it be
    }
    // A listening socket is only known as one from its description, so ask for those again from time to time.
    if (turn % 10 == 0) N.query_descriptions(manager, ^{});
    ask(); N.query(manager, finish);
    bool answered = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC)) == 0;
    if (answered) dispatch_release(done); look_all(answered);
}

int er_net_processes(er_net_proc *out, int capacity) {
    if (!manager) return 0;
    __block int k = 0;
    dispatch_sync(queue, ^{
        for (int i = 0; i < tally_count; i++) tallies[i].sockets = 0;
        for (int i = 0; i < entry_count; i++) if (entries[i].described) tally_for(entries[i].c.pid)->sockets++;
        for (int i = 0; i < tally_count && k < capacity; i++) {
            tally *t = &tallies[i];
            out[k++] = (er_net_proc){t->pid, t->rx, t->tx, t->lrx, t->ltx, t->sockets};
        }
        if (tally_count > 3000) {                               // drop long-gone processes now and then
            int keep = 0;
            for (int i = 0; i < tally_count; i++) if (tallies[i].sockets) tallies[keep++] = tallies[i];
            tally_count = keep;
        }
    });
    return k;
}

int er_net_connections(er_connection *out, int capacity) {
    if (!manager) return 0;
    __block int k = 0;
    dispatch_sync(queue, ^{
        for (int i = 0; i < entry_count && k < capacity; i++) {
            entry *e = &entries[i];
            if (!e->described || (e->c.pid == 0 && !e->c.lport)) continue;       // the kernel's sockets arrive here without addresses
            out[k] = e->c;
            if (e->c.proto == ER_TCP && e->c.pid > 0 && kill(e->c.pid, 0) != 0 && errno == ESRCH) {
                int32_t h = find_heir(&e->c);
                if (h <= 0) continue;                           // nobody holds it any more
                out[k].pid = h;
            }
            k++;
        }
    });
    return k;
}
