//  EngineC.h
//  Engine Room's sampling engine. Everything here runs as an ordinary user:
//  no root, no helper tool, no private entitlements.

#ifndef ENGINE_C_H
#define ENGINE_C_H

#include <stdint.h>
#include <stdbool.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

// MARK: Time

uint64_t er_now_ns(void);                 // monotonic, stops during sleep
uint64_t er_continuous_ns(void);          // monotonic, keeps counting during sleep
double   er_boot_epoch(void);             // seconds since 1970 at boot

// MARK: Processes

enum {
    ER_READABLE  = 1 << 0,   // exact figures from proc_pid_rusage
    ER_COALITION = 1 << 1,   // figures from the process's resource coalition (system processes)
    ER_SHARED    = 1 << 2,   // coalition shared with others, so its figures are apportioned
    ER_ROSETTA   = 1 << 3,
    ER_ZOMBIE    = 1 << 4,
    ER_STOPPED   = 1 << 5,
};

typedef struct er_proc {
    int32_t  pid;
    int32_t  ppid;
    uint32_t uid;
    uint32_t flags;
    int32_t  nice;
    int32_t  threads;        // -1 when unknown
    int32_t  running;        // threads running right now, -1 when unknown
    int32_t  priority;
    uint64_t start_us;       // epoch microseconds; pid + start_us identifies a process
    uint64_t cpu_ns;         // total CPU time, all cores
    uint64_t sys_ns;         // of which in the kernel
    uint64_t fast_ns;        // of which on the fastest core type
    uint64_t footprint;      // what Activity Monitor calls Memory
    uint64_t peak;           // highest footprint so far, 0 when unknown
    uint64_t resident;
    uint64_t disk_read;
    uint64_t disk_written;
    uint64_t energy_nj;      // CPU energy
    uint64_t gpu_ns;         // only filled in for coalition figures; see er_gpu_clients
    uint64_t instructions;
    uint64_t cycles;
    uint64_t wakeups;
    uint64_t pageins;
    uint64_t coalition;
    char     comm[20];
} er_proc;

int   er_processes(er_proc *out, int capacity);
/// What one process has used, and how much processor time the children it has waited for had used when they ended.
/// Also answers for a process that has just ended, until whoever started it takes note.
typedef struct er_usage { uint64_t cpu_ns, reaped_ns, energy_nj, disk_read, disk_written; } er_usage;
bool  er_usage_of(pid_t pid, er_usage *out);
pid_t er_responsible(pid_t pid);          // the app macOS holds responsible, or the pid itself

typedef struct er_job_usage {
    uint64_t started, ended;              // processes so far, and how many of them have ended
    uint64_t cpu_ns, gpu_ns, energy_nj, disk_read, disk_written, footprint;
} er_job_usage;
/// Everything one launchd job has used since it was handed over, all its runs and all they started together. The group is what `launchctl print` calls its resource coalition.
bool     er_read_job(uint64_t group, er_job_usage *out);
uint64_t er_job_of(pid_t pid);

// MARK: One process in depth

int er_proc_path(pid_t pid, char *buf, int capacity);
int er_proc_args(pid_t pid, char *buf, int capacity, int *argc);   // raw NUL-separated: exec path, padding, args, environment
int er_proc_cwd(pid_t pid, char *buf, int capacity);

typedef struct er_fd {
    int32_t  fd;
    int32_t  type;           // PROX_FDTYPE_*
    uint32_t openflags;
    int32_t  family;         // sockets only
    int32_t  proto;
    int32_t  state;
    uint16_t lport, rport;
    int64_t  offset;
    int64_t  size;
    char     name[1024];     // file path, socket address or kind
} er_fd;
int er_proc_fds(pid_t pid, er_fd *out, int capacity);

typedef struct er_user {
    pid_t    pid;
    uint32_t how;            // 1 has something open there, 2 for writing, 4 works there, 8 runs from there
    uint32_t files;
    char     path[1024];     // the most telling file: one being written if there is one
} er_user;
/// Every process that has something open at or below a place, works there or runs from there. Those of other users stay hidden, except where they run from.
int er_users(const char *place, er_user *out, int capacity);

typedef struct er_thread {
    uint64_t id;
    uint64_t user_ns, sys_ns;
    int32_t  cpu_usage;      // scaled by 1000
    int32_t  state;          // TH_STATE_*: 1 running, 2 stopped, 3 waiting, 4 uninterruptible, 5 halted
    int32_t  priority;
    int32_t  policy;
    char     name[64];
} er_thread;
int er_proc_threads(pid_t pid, er_thread *out, int capacity);

int er_set_background(pid_t pid, bool on);   // keep off the fast cores and yield disk access
int er_is_background(pid_t pid);             // 1 when somebody else asked for that, 2 when the process did it to itself

// MARK: Processor

typedef struct er_ticks { uint32_t user, sys, idle, nice; } er_ticks;
int er_cpu_ticks(er_ticks *out, int capacity);

typedef struct er_core {
    int32_t index;           // logical cpu number
    int32_t cluster;         // cluster number
    int32_t slot;            // position inside the cluster
    char    type;            // 'P', 'M' or 'E' as the device tree names it
} er_core;
int er_topology(er_core *out, int capacity);
int er_cluster_clocks(int cluster, char type, uint32_t *mhz, int capacity);
int er_gpu_clocks(uint32_t *mhz, int capacity);
int er_sysctl_string(const char *name, char *buf, int capacity);
int64_t er_sysctl_int(const char *name, int64_t fallback);
void er_load(double out[3]);

// MARK: Memory

typedef struct er_memory {
    uint64_t total, app, wired, compressed, cached, free;
    uint64_t compressor_holds;     // original size of what the compressor is holding
    uint64_t swap_used, swap_total;
    uint64_t swapins, swapouts;    // cumulative bytes
    uint64_t pageins, pageouts;    // cumulative bytes
    int32_t  pressure;             // 1 normal, 2 warning, 4 critical
    int32_t  available_percent;    // the kernel's own estimate
} er_memory;
void er_read_memory(er_memory *out);

// MARK: Hardware counters (clocks, power, memory bandwidth)

#define ER_MAX_CORES 64
typedef struct er_hw {
    int32_t core_count;
    float   core_mhz[ER_MAX_CORES];      // average clock while awake, indexed by logical cpu
    float   core_active[ER_MAX_CORES];   // share of time awake, 0...1
    float   gpu_mhz;
    float   gpu_active;                  // 0...1
    float   gpu_watts;                   // -1 when unavailable
    float   cpu_watts;                   // -1 when unavailable
    float   ane_watts;                   // -1 when unavailable
    float   dram_watts;                  // -1 when unavailable
    float   mem_read_gbs, mem_write_gbs; // -1 when unavailable
} er_hw;
// Reading these is the most expensive thing the engine does, so each group can run at its own pace.
enum { ER_HW_GPU = 1, ER_HW_CLOCKS = 2, ER_HW_POWER = 4, ER_HW_ALL = 7 };
int er_hw_sample(int groups, er_hw *inout);   // refreshes those groups, leaves the rest alone, returns what was refreshed
                                              // figures cover the time since that group was last read

// MARK: Sensors (SMC)

typedef struct er_sensor { char key[5]; float value; } er_sensor;
int  er_smc_open(void);                                   // finds and remembers the useful keys; slow once
int  er_temperatures(er_sensor *out, int capacity);
typedef struct er_fan { float rpm, min, max, target; } er_fan;
int  er_fans(er_fan *out, int capacity);
float er_smc_float(const char key[4]);                    // NaN when missing
int  er_thermal_pressure(void);                           // 0 nominal ... 4 sleeping

// MARK: Graphics

typedef struct er_gpu {
    float    utilization, renderer, tiler;    // percent
    uint64_t in_use, allocated;               // bytes
    int32_t  cores;
    char     model[64];
} er_gpu;
bool er_gpu_status(er_gpu *out);
typedef struct er_gpu_client { int32_t pid; uint64_t gpu_ns; } er_gpu_client;
int er_gpu_clients(er_gpu_client *out, int capacity);     // cumulative GPU time per process

// MARK: Storage

typedef struct er_disk {
    char     bsd[32];
    char     name[96];
    bool     internal, ssd;
    bool     image;           // a disk image: its traffic is also the traffic of the disk that holds it
    uint64_t size;
    uint64_t read_bytes, write_bytes, read_ops, write_ops, read_ns, write_ns;
} er_disk;
int er_disks(er_disk *out, int capacity);

typedef struct er_volume {
    char     mount[1024];
    char     device[1024];
    char     fs[16];
    uint64_t total, free;
    bool     local, readonly_, hidden;
} er_volume;
int er_volumes(er_volume *out, int capacity);

typedef struct er_ssd_health {
    bool     valid;
    int32_t  percent_used, spare, spare_threshold, critical;
    int32_t  celsius;
    uint64_t bytes_read, bytes_written;
    uint64_t power_cycles, power_hours, unsafe_shutdowns, media_errors;
} er_ssd_health;
bool er_ssd(er_ssd_health *out);

// MARK: Network

typedef struct er_interface {
    char     name[16];
    uint32_t type;
    bool     up, loopback;
    uint64_t rx, tx, rx_packets, tx_packets, rx_errors, tx_errors, baud;
} er_interface;
int er_interfaces(er_interface *out, int capacity);

enum { ER_TCP = 6, ER_UDP = 17 };
typedef struct er_connection {
    uint64_t id;
    int32_t  pid;
    int32_t  proto;
    int32_t  family;          // 4 or 6
    uint32_t ifindex;
    bool     local_only;      // loopback
    bool     listening;
    uint16_t lport, rport;
    char     laddr[46], raddr[46];
    char     state[20];
    char     process[36];
    uint64_t rx, tx;          // cumulative bytes
    uint64_t retransmitted;
    float    rtt_ms;          // smoothed round trip, 0 when unknown
    uint64_t start_mach;
} er_connection;
typedef struct er_net_proc { int32_t pid; uint64_t rx, tx, local_rx, local_tx; int32_t sockets; } er_net_proc;

bool er_net_start(void);
void er_net_refresh(void);                                       // asks for fresh counters, waits up to 250 ms
int  er_net_processes(er_net_proc *out, int capacity);           // cumulative per process
int  er_net_connections(er_connection *out, int capacity);

// MARK: Power

typedef struct er_battery {
    bool    present, charging, plugged, full;
    int32_t percent;
    int32_t minutes_left;          // -1 when unknown
    int32_t cycles;
    int32_t design_mah, max_mah, now_mah;
    float   volts, amps, watts;    // negative while discharging
    float   celsius;
    int32_t adapter_watts;
    char    adapter[64];
    float   system_watts_in;       // from the power telemetry, 0 when missing
} er_battery;
bool er_read_battery(er_battery *out);

/// Which of these apps have stopped looking after their events. Answers how many could be asked about, or -1 if macOS will not say.
int er_silent(const int32_t *pids, bool *silent, int count);
/// Calls back on the main thread whenever an app falls silent or answers again.
bool er_on_silent(void (*heard)(void));

/// Lays light or shadow over rows of a picture with four bytes a point: of each row `keep` parts in 256 stay, and `add` 256ths of a level of white come on top.
void er_shade_rows(uint8_t *px, size_t row, size_t width, size_t height, const uint16_t *keep, const uint16_t *add);
/// The same for the shadow along a side, with a share for each column.
void er_shade_side(uint8_t *px, size_t row, size_t width, size_t height, const uint16_t *keep);
/// One row out of up to eight others, each by its share in 256ths. The shares must not come to more than 256.
void er_mix_row(uint8_t *out, const uint8_t *const *rows, const uint16_t *share, int count, size_t bytes);
/// Lays one row over another, both with their colours already multiplied by how solid they are.
void er_lay_row(uint8_t *out, const uint8_t *over, size_t bytes);

#ifdef __cplusplus
}
#endif
#endif
