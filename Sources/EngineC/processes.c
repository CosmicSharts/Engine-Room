//  processes.c
//  One pass over every process on the Mac.
//
//  Your own processes are read exactly, through proc_pid_rusage. The kernel refuses that call for
//  processes owned by root and other system accounts, so those are read through their resource
//  coalition instead: launchd puts each daemon in a coalition of its own, and the kernel will total
//  a coalition for anyone who asks. The few coalitions that hold several processes (the kernel and
//  launchd share one) are split using CPU times from ps, which is allowed to see everything.

#include "internal.h"
#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <sys/resource.h>
#include <dlfcn.h>
#include <spawn.h>
#include <stdlib.h>
#include <stdio.h>
#include <unistd.h>
#include <errno.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/time.h>

extern char **environ;

#ifndef PROC_PIDCOALITIONINFO
#define PROC_PIDCOALITIONINFO 20
#endif

struct coalition_ids { uint64_t id[2]; uint64_t reserved[3]; };

// Mirrors the kernel's coalition_resource_usage. The kernel copies out as much as fits, so the
// padding keeps this safe if later systems add fields.
struct coalition_usage {
    uint64_t tasks_started, tasks_exited, time_nonempty, cpu_time;
    uint64_t interrupt_wakeups, platform_idle_wakeups;
    uint64_t bytes_read, bytes_written, gpu_time;
    uint64_t cpu_time_billed_to_me, cpu_time_billed_to_others, energy;
    uint64_t logical_writes[8];
    uint64_t energy_billed_to_me, energy_billed_to_others;
    uint64_t cpu_ptime, qos_len, qos[7];
    uint64_t instructions, cycles, fs_metadata_writes, pm_writes;
    uint64_t pinstructions, pcycles;
    uint64_t conclave_mem, ane_mach_time, ane_energy_nj, phys_footprint;
    uint64_t gpu_energy_nj, gpu_energy_billed_to_me, gpu_energy_billed_to_others, swapins;
    uint64_t pad[48];
};

typedef int (*coalition_usage_fn)(uint64_t cid, void *usage, size_t size);
static coalition_usage_fn coalition_usage_call(void) {
    static coalition_usage_fn fn; static bool looked;
    if (!looked) { looked = true; fn = (coalition_usage_fn)dlsym(RTLD_DEFAULT, "coalition_info_resource_usage"); }
    return fn;
}

uint64_t er_now_ns(void) { return er_ns(mach_absolute_time()); }
uint64_t er_continuous_ns(void) { return er_ns(mach_continuous_time()); }
double er_boot_epoch(void) {
    struct timeval tv = {0}; size_t len = sizeof tv; int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    if (sysctl(mib, 2, &tv, &len, NULL, 0) != 0) return 0;
    return (double)tv.tv_sec + tv.tv_usec / 1e6;
}

pid_t er_responsible(pid_t pid) {
    static pid_t (*fn)(pid_t); static bool looked;
    if (!looked) { looked = true; fn = (pid_t (*)(pid_t))dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid"); }
    if (!fn) return pid;
    pid_t r = fn(pid);
    return r > 0 ? r : pid;
}

// MARK: A whole job

uint64_t er_job_of(pid_t pid) {
    struct coalition_ids c = {{0}};
    return proc_pidinfo(pid, PROC_PIDCOALITIONINFO, 0, &c, sizeof c) > 0 ? c.id[0] : 0;
}
bool er_read_job(uint64_t group, er_job_usage *out) {
    coalition_usage_fn usage = coalition_usage_call(); struct coalition_usage u; memset(&u, 0, sizeof u);
    if (!usage || group == 0 || usage(group, &u, sizeof u) != 0) return false;
    *out = (er_job_usage){u.tasks_started, u.tasks_exited, er_ns(u.cpu_time), u.gpu_time, u.energy, u.bytes_read, u.bytes_written, u.phys_footprint};
    return true;
}

// MARK: Coalition ids, remembered per process

#define HASH_SIZE 8192
typedef struct { int32_t pid; uint64_t start; uint64_t cid; uint32_t epoch; } cid_entry;
static cid_entry cid_table[HASH_SIZE];
static uint32_t cid_epoch;

static uint64_t coalition_of(int32_t pid, uint64_t start) {
    uint32_t h = ((uint32_t)pid * 2654435761u) >> 19;         // 13 bits
    int free_slot = -1;
    for (int probe = 0; probe < 64; probe++) {
        cid_entry *e = &cid_table[(h + probe) & (HASH_SIZE - 1)];
        if (e->pid == pid && e->start == start && e->cid) { e->epoch = cid_epoch; return e->cid; }
        bool stale = e->cid == 0 || cid_epoch - e->epoch > 2;
        if (stale && free_slot < 0) free_slot = (h + probe) & (HASH_SIZE - 1);
        if (e->cid == 0) break;
    }
    struct coalition_ids c = {{0}};
    if (proc_pidinfo(pid, PROC_PIDCOALITIONINFO, 0, &c, sizeof c) <= 0) return 0;
    if (free_slot >= 0) cid_table[free_slot] = (cid_entry){pid, start, c.id[0], cid_epoch};
    return c.id[0];
}

// MARK: Processes we can only see through their coalition
//
// Each one gets running totals of our own, fed by what its coalition used since the last pass minus
// what the coalition's readable members used. Working on differences matters: a coalition keeps the
// totals of members that have exited, and those must not land on whoever is left.
//
// Where a hidden process has company that we can read (ps or sudo inside a terminal, say), short-lived
// commands that came and went between two passes also end up in that remainder. There ps decides how
// much of it was really the hidden process.

typedef struct { uint64_t cpu, fast, energy, dread, dwrite, gpu, instr, cycles, wakeups; } totals;
#define EACH(X) X(cpu) X(fast) X(energy) X(dread) X(dwrite) X(gpu) X(instr) X(cycles) X(wakeups)

#define MAX_HIDDEN 1024
typedef struct {
    int32_t pid; uint64_t start, cid; uint32_t epoch;
    bool crowded;                                             // shares its coalition, so ps has to help
    bool mixed;                                               // shares it with processes we can read
    bool asked;                                               // ps has been asked about it at least once
    uint64_t ps_cpu, ps_prev_cpu, ps_at, ps_prev_at, ps_rss;
    double share;
    totals sum;
} hidden_proc;
static hidden_proc hidden[MAX_HIDDEN];
static int hidden_count;

typedef struct { uint64_t cid; uint32_t epoch; totals last; uint64_t rest_cpu, rest_at_ps; } coalition_state;
static coalition_state states[MAX_HIDDEN];
static int state_count;

static uint64_t last_ps_ns, last_pass_ns;

static uint64_t minus(uint64_t a, uint64_t b) { return a > b ? a - b : 0; }
// macOS works out what was written as everything less what was read, and adds to the two one after the other. Asked in between, it can say
// a little less than nothing, which would read as eighteen million terabytes.
static inline uint64_t settled(uint64_t v) { return (int64_t)v < 0 ? 0 : v; }

// Runs ps for the processes that need it, or for every hidden one the first time. It is setuid root,
// so it can read what we cannot.
static void run_ps(bool all) {
    static char list[MAX_HIDDEN * 8], out[MAX_HIDDEN * 64]; int n = 0;
    for (int i = 0; i < hidden_count && n < (int)sizeof list - 12; i++) if (hidden[i].crowded || all) {
        hidden[i].asked = true;
        n += snprintf(list + n, sizeof list - (size_t)n, "%s%d", n ? "," : "", hidden[i].pid);
    }
    if (n == 0) return;
    int fds[2]; if (pipe(fds) != 0) return;
    posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fds[1], 1);
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addclose(&fa, fds[0]);
    posix_spawn_file_actions_addclose(&fa, fds[1]);
    char *argv[] = {"ps", "-o", "pid=,time=,rss=", "-p", list, NULL};
    pid_t child = 0;
    int err = posix_spawn(&child, "/bin/ps", &fa, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    close(fds[1]);
    if (err != 0) { close(fds[0]); return; }
    int used = 0;
    for (;;) {
        struct pollfd p = {fds[0], POLLIN, 0};
        if (poll(&p, 1, 1500) <= 0) break;
        ssize_t r = read(fds[0], out + used, sizeof out - 1 - (size_t)used);
        if (r <= 0) break;
        used += (int)r;
        if (used >= (int)sizeof out - 1) break;
    }
    out[used] = 0; close(fds[0]);
    int status; waitpid(child, &status, 0);
    uint64_t at = er_now_ns();
    char *save = NULL;
    for (char *line = strtok_r(out, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
        int pid; char t[32]; unsigned long long rss;
        if (sscanf(line, "%d %31s %llu", &pid, t, &rss) != 3) continue;
        double secs = 0; char *ts = NULL;                      // [[h:]m:]s.cc
        for (char *part = strtok_r(t, ":", &ts); part; part = strtok_r(NULL, ":", &ts)) secs = secs * 60 + atof(part);
        for (int i = 0; i < hidden_count; i++) if (hidden[i].pid == pid) {
            hidden_proc *h = &hidden[i];
            h->ps_prev_cpu = h->ps_cpu; h->ps_prev_at = h->ps_at;
            h->ps_cpu = (uint64_t)(secs * 1e9); h->ps_at = at;
            h->ps_rss = rss * 1024;
        }
    }
    // Turn the times into shares of what each coalition's hidden members used together. ps has no
    // figure for the kernel itself, so whatever the others did not use is the kernel's.
    for (int c = 0; c < state_count; c++) {
        coalition_state *g = &states[c];
        double known = 0; int members = 0, unknown = 0;
        bool first = g->rest_at_ps == 0;
        double total = (double)(first ? g->rest_cpu : minus(g->rest_cpu, g->rest_at_ps));
        for (int i = 0; i < hidden_count; i++) if (hidden[i].cid == g->cid && hidden[i].crowded && !hidden[i].mixed) {
            hidden_proc *h = &hidden[i]; members++;
            if (h->ps_cpu == 0) { unknown++; continue; }
            h->share = (double)(first || !h->ps_prev_cpu ? h->ps_cpu : minus(h->ps_cpu, h->ps_prev_cpu));
            known += h->share;
        }
        if (members == 0) continue;
        double whole = unknown && total > known ? total : known;
        for (int i = 0; i < hidden_count; i++) if (hidden[i].cid == g->cid && hidden[i].crowded && !hidden[i].mixed) {
            hidden_proc *h = &hidden[i];
            if (whole <= 0) h->share = 1.0 / members;
            else if (h->ps_cpu == 0) h->share = (whole - known) / whole / unknown;
            else h->share /= whole;
        }
        g->rest_at_ps = g->rest_cpu;
    }
}

static hidden_proc *hidden_for(int32_t pid, uint64_t start, uint64_t cid) {
    for (int i = 0; i < hidden_count; i++) if (hidden[i].pid == pid && hidden[i].start == start) return &hidden[i];
    if (hidden_count >= MAX_HIDDEN) return NULL;
    hidden_proc *h = &hidden[hidden_count++];
    memset(h, 0, sizeof *h);
    h->pid = pid; h->start = start; h->cid = cid;
    h->share = pid == 1 ? 0.05 : pid == 0 ? 0.95 : 0.5;        // until ps answers
    return h;
}
static coalition_state *state_for(uint64_t cid, bool *fresh) {
    *fresh = false;
    for (int i = 0; i < state_count; i++) if (states[i].cid == cid) return &states[i];
    if (state_count >= MAX_HIDDEN) return NULL;
    coalition_state *c = &states[state_count++];
    memset(c, 0, sizeof *c); c->cid = cid; *fresh = true;
    return c;
}

// MARK: The pass

// How many cores a process has been using, going by ps: between its last two answers, or over its whole life after only one.
static double pace_of(const hidden_proc *h, uint64_t wall_us) {
    if (h->ps_prev_at && h->ps_at > h->ps_prev_at) return (double)minus(h->ps_cpu, h->ps_prev_cpu) / (double)(h->ps_at - h->ps_prev_at);
    double age = (double)minus(wall_us, h->start) * 1000;
    return h->ps_cpu && age > 0 ? (double)h->ps_cpu / age : 0;
}

typedef struct { uint64_t cid; int32_t members, hidden, first; totals readable, readable_delta; uint64_t footprint; } cid_group;
static int32_t chain[4096];                                   // the next hidden process of the same coalition

// The previous pass, so readable members can be differenced and idle processes skipped.
static er_proc *before; static int before_count;
static int16_t before_slot[HASH_SIZE];
static const er_proc *previous_of(int32_t pid, uint64_t start) {
    uint32_t h = ((uint32_t)pid * 2654435761u) >> 19;
    for (int i = 0; i < 64; i++) {
        int at = before_slot[(h + (uint32_t)i) & (HASH_SIZE - 1)];
        if (at < 0) return NULL;
        if (before[at].pid == pid) return before[at].start_us == start ? &before[at] : NULL;
    }
    return NULL;
}
static void remember(const er_proc *list, int count) {
    if (!before) before = malloc(4096 * sizeof *before);
    if (!before) return;
    before_count = count < 4096 ? count : 4096;
    memcpy(before, list, (size_t)before_count * sizeof *before);
    memset(before_slot, 0xff, sizeof before_slot);
    for (int i = 0; i < before_count; i++) {
        uint32_t h = ((uint32_t)before[i].pid * 2654435761u) >> 19;
        while (before_slot[h & (HASH_SIZE - 1)] >= 0) h++;
        before_slot[h & (HASH_SIZE - 1)] = (int16_t)i;
    }
}
static totals totals_of(const er_proc *p) {
    return (totals){p->cpu_ns, p->fast_ns, p->energy_nj, p->disk_read, p->disk_written, 0, p->instructions, p->cycles, p->wakeups};
}

bool er_usage_of(pid_t pid, er_usage *out)
{
    struct rusage_info_v6 ri;
    memset(out, 0, sizeof *out);
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&ri) != 0) return false;
    out->cpu_ns = er_ns(ri.ri_user_time + ri.ri_system_time);
    out->reaped_ns = er_ns(ri.ri_child_user_time + ri.ri_child_system_time);
    out->energy_nj = ri.ri_energy_nj;
    out->disk_read = ri.ri_diskio_bytesread;
    out->disk_written = settled(ri.ri_diskio_byteswritten);
    return true;
}

int er_processes(er_proc *out, int capacity) {
    static struct kinfo_proc *list; static size_t list_cap;
    int mib[3] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    size_t len = list_cap;
    if (!list || sysctl(mib, 3, list, &len, NULL, 0) != 0) {
        len = 0;
        if (sysctl(mib, 3, NULL, &len, NULL, 0) != 0) return 0;
        list_cap = len + len / 4 + 64 * sizeof(struct kinfo_proc);
        list = realloc(list, list_cap);
        len = list_cap;
        if (!list || sysctl(mib, 3, list, &len, NULL, 0) != 0) return 0;
    }
    int count = (int)(len / sizeof(struct kinfo_proc));
    if (count > capacity) count = capacity;
    cid_epoch++;
    if (!before) memset(before_slot, 0xff, sizeof before_slot);

    int unreadable = 0;
    for (int i = 0; i < count; i++) {
        const struct kinfo_proc *k = &list[i];
        er_proc *p = &out[i];
        memset(p, 0, sizeof *p);
        p->pid = k->kp_proc.p_pid;
        p->ppid = k->kp_eproc.e_ppid;
        p->uid = k->kp_eproc.e_ucred.cr_uid;
        p->nice = k->kp_proc.p_nice;
        p->priority = k->kp_proc.p_priority;
        p->start_us = (uint64_t)k->kp_proc.p_starttime.tv_sec * 1000000ull + (uint64_t)k->kp_proc.p_starttime.tv_usec;
        er_copy(p->comm, k->kp_proc.p_comm, sizeof p->comm);
        p->threads = -1; p->running = -1;
        if (k->kp_proc.p_flag & P_TRANSLATED) p->flags |= ER_ROSETTA;
        if (k->kp_proc.p_stat == SZOMB) { p->flags |= ER_ZOMBIE; continue; }
        if (k->kp_proc.p_stat == SSTOP && !(k->kp_proc.p_flag & P_WEXIT)) p->flags |= ER_STOPPED;

        struct rusage_info_v6 ri;
        if (proc_pid_rusage(p->pid, RUSAGE_INFO_V6, (rusage_info_t *)&ri) == 0) {
            p->flags |= ER_READABLE;
            p->cpu_ns = er_ns(ri.ri_user_time + ri.ri_system_time);
            p->sys_ns = er_ns(ri.ri_system_time);
            p->fast_ns = er_ns(ri.ri_user_ptime + ri.ri_system_ptime);
            p->footprint = ri.ri_phys_footprint;
            p->peak = ri.ri_lifetime_max_phys_footprint;
            p->resident = ri.ri_resident_size;
            p->disk_read = ri.ri_diskio_bytesread;
            p->disk_written = settled(ri.ri_diskio_byteswritten);
            p->energy_nj = ri.ri_energy_nj;
            p->instructions = ri.ri_instructions;
            p->cycles = ri.ri_cycles;
            p->wakeups = ri.ri_pkg_idle_wkups + ri.ri_interrupt_wkups;
            p->pageins = ri.ri_pageins;
            const er_proc *old = previous_of(p->pid, p->start_us);
            struct proc_taskinfo ti;
            if (old && old->cpu_ns == p->cpu_ns && old->threads >= 0) {              // asleep since last time: nothing new to learn
                p->threads = old->threads; p->running = 0; p->priority = old->priority;
            } else if (proc_pidinfo(p->pid, PROC_PIDTASKINFO, 0, &ti, sizeof ti) == sizeof ti) {
                p->threads = ti.pti_threadnum;
                p->running = ti.pti_numrunning;
                p->priority = ti.pti_priority;
            }
        } else {
            unreadable++;
        }
        p->coalition = coalition_of(p->pid, p->start_us);
    }

    coalition_usage_fn usage = coalition_usage_call();
    if (!usage || unreadable == 0) { remember(out, count); return count; }

    // Gather the coalitions that hold at least one hidden process.
    static cid_group groups[MAX_HIDDEN];
    static int32_t slot[4096], tail[MAX_HIDDEN];                // hash of coalition id to group, and the last member found
    memset(slot, 0xff, sizeof slot);
    int group_count = 0;
    #define CID_HASH(c) ((uint32_t)(((c) * 11400714819323198485ull) >> 52))
    for (int i = 0; i < count && i < 4096; i++) {
        er_proc *p = &out[i];
        if (p->flags & (ER_READABLE | ER_ZOMBIE) || p->coalition == 0) continue;
        uint32_t h = CID_HASH(p->coalition);
        while (slot[h] >= 0 && groups[slot[h]].cid != p->coalition) h = (h + 1) & 4095;
        if (slot[h] < 0) {
            if (group_count >= MAX_HIDDEN) continue;
            slot[h] = group_count;
            groups[group_count++] = (cid_group){.cid = p->coalition, .first = i};
        } else chain[tail[slot[h]]] = i;
        chain[i] = -1; tail[slot[h]] = i;
        groups[slot[h]].hidden++; groups[slot[h]].members++;
    }
    for (int i = 0; i < count; i++) {
        er_proc *p = &out[i];
        if (!(p->flags & ER_READABLE) || p->coalition == 0) continue;
        uint32_t h = CID_HASH(p->coalition);
        while (slot[h] >= 0 && groups[slot[h]].cid != p->coalition) h = (h + 1) & 4095;
        if (slot[h] < 0) continue;
        cid_group *g = &groups[slot[h]];
        g->members++; g->footprint += p->footprint;
        totals now = totals_of(p), was = {0};
        const er_proc *old = previous_of(p->pid, p->start_us);
        if (old) was = totals_of(old);
        #define X(f) g->readable.f += now.f; g->readable_delta.f += minus(now.f, was.f);
        EACH(X)
        #undef X
    }

    // Meet the hidden processes, and ask ps about the ones that share a coalition: at once for those
    // that have just turned up and are staying, and every so often for the rest.
    uint64_t t = er_now_ns(); bool first_pass = last_pass_ns == 0; double dt = first_pass ? 0 : (double)(t - last_pass_ns); last_pass_ns = t;
    struct timeval tv; gettimeofday(&tv, NULL); uint64_t wall_us = (uint64_t)tv.tv_sec * 1000000ull + (uint64_t)tv.tv_usec;
    bool ask = first_pass, crowd = false;
    for (int gi = 0; gi < group_count; gi++) {
        cid_group *g = &groups[gi];
        for (int i = g->first; i >= 0; i = chain[i]) {
            hidden_proc *h = hidden_for(out[i].pid, out[i].start_us, g->cid); if (!h) continue;
            h->epoch = cid_epoch; h->mixed = g->members > g->hidden; h->crowded = g->members > 1;
            crowd |= h->crowded;
            if (h->crowded && !h->asked && wall_us > out[i].start_us + 2000000) ask = true;
        }
    }
    if (first_pass || (crowd && t - last_ps_ns > (ask ? 3ull : 20ull) * 1000000000ull)) { last_ps_ns = t; run_ps(first_pass); }

    for (int gi = 0; gi < group_count; gi++) {
        cid_group *g = &groups[gi];
        struct coalition_usage u; memset(&u, 0, sizeof u);
        if (usage(g->cid, &u, sizeof u) != 0) continue;
        totals now = {er_ns(u.cpu_time), er_ns(u.cpu_ptime), u.energy, u.bytes_read, settled(u.bytes_written), u.gpu_time,
                      u.instructions, u.cycles, u.platform_idle_wakeups + u.interrupt_wakeups};
        bool fresh; coalition_state *c = state_for(g->cid, &fresh);
        if (!c) continue;
        totals rest;                                            // what the hidden members used since last time
        #define X(f) rest.f = fresh ? minus(now.f, g->readable.f) : minus(minus(now.f, c->last.f), g->readable_delta.f);
        EACH(X)
        #undef X
        c->last = now; c->epoch = cid_epoch; c->rest_cpu += rest.cpu;

        hidden_proc *who[256]; int at[256], n = 0, rss_unknown = 0; double shares = 0, known = 0; uint64_t rss = 0; int silent = 0;
        for (int i = g->first; i >= 0 && n < 256; i = chain[i]) {
            hidden_proc *h = hidden_for(out[i].pid, out[i].start_us, g->cid); if (!h) continue;
            who[n] = h; at[n++] = i; shares += h->share; rss += h->ps_rss; rss_unknown += h->ps_rss == 0;
            if (h->ps_cpu) known += (double)h->ps_cpu; else silent++;
        }
        // ps says nothing about the kernel. Its company (launchd) keeps a steady pace of its own however hard the kernel works,
        // so that is taken off first and the kernel gets what is left.
        double claimed = 0; bool led = silent > 0 && silent < n && g->members == g->hidden;
        if (led) for (int k = 0; k < n; k++) claimed += pace_of(who[k], wall_us) * dt;
        double left = rest.cpu > 0 ? 1 - claimed / (double)rest.cpu : 0; if (left < 0) left = 0;
        uint64_t foot = minus(u.phys_footprint, g->footprint);
        for (int k = 0; k < n; k++) {
            hidden_proc *h = who[k]; er_proc *p = &out[at[k]];
            double share = 0;                                   // its part of `rest`
            if (fresh) {
                // At the start the lifetime figures come from ps. A process that turns up later begins at
                // nothing: what its coalition used before belongs to others.
                if (first_pass && rest.cpu > 0) {
                    double mine = h->ps_cpu ? (double)h->ps_cpu : g->members > g->hidden ? 0 : ((double)rest.cpu > known ? ((double)rest.cpu - known) / silent : 0);
                    share = mine / (double)rest.cpu; if (share > 1) share = 1;
                    h->share = share;
                    if (h->ps_cpu > h->sum.cpu) h->sum.cpu = h->ps_cpu - (uint64_t)((double)rest.cpu * share);
                }
                if (first_pass) c->rest_at_ps = c->rest_cpu;
            } else if (n == 1 && !h->mixed) share = 1;
            else if (led) share = !h->ps_cpu ? left / silent : rest.cpu > 0 ? (1 - left) * pace_of(h, wall_us) * dt / claimed : 0;
            else if (h->mixed) {
                if (h->ps_prev_at && h->ps_at > h->ps_prev_at && rest.cpu > 0) {
                    double pace = (double)minus(h->ps_cpu, h->ps_prev_cpu) / (double)(h->ps_at - h->ps_prev_at);
                    share = pace * dt / (double)rest.cpu; if (share > 1) share = 1;
                }
            } else share = shares > 0 ? h->share / shares : 1.0 / n;
            #define X(f) h->sum.f += (uint64_t)((double)rest.f * share);
            EACH(X)
            #undef X
            p->flags |= ER_COALITION | (g->members > 1 ? ER_SHARED : 0);
            p->cpu_ns = h->sum.cpu; p->fast_ns = h->sum.fast; p->energy_nj = h->sum.energy; p->gpu_ns = h->sum.gpu;
            p->disk_read = h->sum.dread; p->disk_written = h->sum.dwrite;
            p->instructions = h->sum.instr; p->cycles = h->sum.cycles; p->wakeups = h->sum.wakeups;
            if (n == 1) p->footprint = foot;
            else if (rss_unknown && rss < foot) p->footprint = h->ps_rss ? h->ps_rss : (foot - rss) / (uint64_t)rss_unknown;
            else p->footprint = rss ? (uint64_t)((double)foot * ((double)h->ps_rss / (double)rss)) : foot / (uint64_t)n;
        }
    }

    // Forget what has gone.
    int keep = 0;
    for (int i = 0; i < hidden_count; i++) if (cid_epoch - hidden[i].epoch <= 1) hidden[keep++] = hidden[i];
    hidden_count = keep; keep = 0;
    for (int i = 0; i < state_count; i++) if (cid_epoch - states[i].epoch <= 1) states[keep++] = states[i];
    state_count = keep;
    remember(out, count);
    return count;
}
