//  inspect.c
//  Looking closely at a single process: files, sockets, threads, arguments.

#include "internal.h"
#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <sys/resource.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp_fsm.h>
#include <stdlib.h>
#include <stdio.h>
#include <unistd.h>
#include <sys/stat.h>

int er_proc_path(pid_t pid, char *buf, int capacity) {
    int n = proc_pidpath(pid, buf, (uint32_t)capacity);
    if (n <= 0) { if (capacity) buf[0] = 0; return 0; }
    return n;
}

int er_proc_args(pid_t pid, char *buf, int capacity, int *argc) {
    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t len = (size_t)capacity;
    if (sysctl(mib, 3, buf, &len, NULL, 0) != 0 || len < sizeof(int)) return 0;
    int n; memcpy(&n, buf, sizeof n);
    if (argc) *argc = n;
    memmove(buf, buf + sizeof n, len - sizeof n);
    return (int)(len - sizeof n);
}

int er_proc_cwd(pid_t pid, char *buf, int capacity) {
    struct proc_vnodepathinfo v;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, sizeof v) < (int)sizeof v) { if (capacity) buf[0] = 0; return 0; }
    er_copy(buf, v.pvi_cdir.vip_path, (size_t)capacity);
    return (int)strlen(buf);
}

static void socket_name(const struct socket_info *s, er_fd *o) {
    o->family = s->soi_family; o->proto = s->soi_protocol;
    if (s->soi_kind == SOCKINFO_TCP || s->soi_kind == SOCKINFO_IN) {
        const struct in_sockinfo *in = s->soi_kind == SOCKINFO_TCP ? &s->soi_proto.pri_tcp.tcpsi_ini : &s->soi_proto.pri_in;
        o->state = s->soi_kind == SOCKINFO_TCP ? s->soi_proto.pri_tcp.tcpsi_state : -1;
        o->lport = ntohs((uint16_t)in->insi_lport); o->rport = ntohs((uint16_t)in->insi_fport);
        char l[64] = "*", r[64] = "*";
        if (in->insi_vflag & INI_IPV4) {
            if (in->insi_laddr.ina_46.i46a_addr4.s_addr) inet_ntop(AF_INET, &in->insi_laddr.ina_46.i46a_addr4, l, sizeof l);
            if (in->insi_faddr.ina_46.i46a_addr4.s_addr) inet_ntop(AF_INET, &in->insi_faddr.ina_46.i46a_addr4, r, sizeof r);
        } else {
            static const struct in6_addr zero = IN6ADDR_ANY_INIT;
            if (memcmp(&in->insi_laddr.ina_6, &zero, 16)) inet_ntop(AF_INET6, &in->insi_laddr.ina_6, l, sizeof l);
            if (memcmp(&in->insi_faddr.ina_6, &zero, 16)) inet_ntop(AF_INET6, &in->insi_faddr.ina_6, r, sizeof r);
        }
        if (o->rport) snprintf(o->name, sizeof o->name, "%s:%d to %s:%d", l, o->lport, r, o->rport);
        else snprintf(o->name, sizeof o->name, "%s:%d", l, o->lport);
    } else if (s->soi_kind == SOCKINFO_UN) {
        const char *p = s->soi_proto.pri_un.unsi_addr.ua_sun.sun_path;
        const char *q = s->soi_proto.pri_un.unsi_caddr.ua_sun.sun_path;
        er_copy(o->name, p[0] ? p : (q[0] ? q : "Unix socket"), sizeof o->name);
    } else if (s->soi_kind == SOCKINFO_KERN_CTL) {
        snprintf(o->name, sizeof o->name, "Kernel control: %s", s->soi_proto.pri_kern_ctl.kcsi_name);
    } else if (s->soi_kind == SOCKINFO_KERN_EVENT) {
        er_copy(o->name, "Kernel events", sizeof o->name);
    } else {
        er_copy(o->name, "Socket", sizeof o->name);
    }
}

int er_proc_fds(pid_t pid, er_fd *out, int capacity) {
    int bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (bytes <= 0) return 0;
    struct proc_fdinfo *fds = malloc((size_t)bytes + 32 * sizeof *fds);
    bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, bytes + 32 * (int)sizeof *fds);
    int n = bytes / (int)sizeof *fds, k = 0;
    for (int i = 0; i < n && k < capacity; i++) {
        er_fd *o = &out[k++];
        memset(o, 0, sizeof *o);
        o->fd = fds[i].proc_fd; o->type = (int32_t)fds[i].proc_fdtype; o->state = -1; o->size = -1;
        switch (fds[i].proc_fdtype) {
        case PROX_FDTYPE_VNODE: {
            struct vnode_fdinfowithpath v;
            if (proc_pidfdinfo(pid, o->fd, PROC_PIDFDVNODEPATHINFO, &v, sizeof v) == sizeof v) {
                o->openflags = v.pfi.fi_openflags; o->offset = v.pfi.fi_offset;
                o->size = v.pvip.vip_vi.vi_stat.vst_size;
                er_copy(o->name, v.pvip.vip_path, sizeof o->name);
            }
            break; }
        case PROX_FDTYPE_SOCKET: {
            struct socket_fdinfo s;
            if (proc_pidfdinfo(pid, o->fd, PROC_PIDFDSOCKETINFO, &s, sizeof s) == sizeof s) socket_name(&s.psi, o);
            break; }
        case PROX_FDTYPE_PIPE:     er_copy(o->name, "Pipe", sizeof o->name); break;
        case PROX_FDTYPE_KQUEUE:   er_copy(o->name, "Kernel queue", sizeof o->name); break;
        case PROX_FDTYPE_PSHM: {
            struct pshm_fdinfo s;
            if (proc_pidfdinfo(pid, o->fd, PROC_PIDFDPSHMINFO, &s, sizeof s) == sizeof s) snprintf(o->name, sizeof o->name, "Shared memory: %s", s.pshminfo.pshm_name);
            else er_copy(o->name, "Shared memory", sizeof o->name);
            break; }
        case PROX_FDTYPE_PSEM:     er_copy(o->name, "Semaphore", sizeof o->name); break;
        case PROX_FDTYPE_FSEVENTS: er_copy(o->name, "File system events", sizeof o->name); break;
        case PROX_FDTYPE_NETPOLICY:er_copy(o->name, "Network policy", sizeof o->name); break;
        default:                   er_copy(o->name, "Channel", sizeof o->name); break;
        }
    }
    free(fds);
    return k;
}

int er_users(const char *place, er_user *out, int capacity) {
    size_t len = strlen(place); while (len > 1 && place[len - 1] == '/') len--;
    #define WITHIN(p) (strncmp((p), place, len) == 0 && ((p)[len] == 0 || (p)[len] == '/' || len == 1))
    int cap = proc_listallpids(NULL, 0) + 256, k = 0; pid_t *all = malloc((size_t)cap * sizeof *all); int n = proc_listallpids(all, cap * (int)sizeof *all);
    size_t room = 1024; struct proc_fdinfo *fds = malloc(room * sizeof *fds);
    for (int i = 0; i < n && k < capacity; i++) {
        if (all[i] <= 0) continue;
        er_user u = { .pid = all[i] }; char exe[PROC_PIDPATHINFO_MAXSIZE]; struct proc_vnodepathinfo d;
        if (proc_pidpath(u.pid, exe, sizeof exe) > 0 && WITHIN(exe)) { u.how |= 8; er_copy(u.path, exe, sizeof u.path); }
        if (proc_pidinfo(u.pid, PROC_PIDVNODEPATHINFO, 0, &d, sizeof d) == (int)sizeof d && WITHIN(d.pvi_cdir.vip_path)) { u.how |= 4; er_copy(u.path, d.pvi_cdir.vip_path, sizeof u.path); }
        int bytes = proc_pidinfo(u.pid, PROC_PIDLISTFDS, 0, NULL, 0);
        if (bytes > 0) {
            size_t want = (size_t)bytes / sizeof *fds + 32; if (want > room) { room = want; fds = realloc(fds, room * sizeof *fds); }
            bytes = proc_pidinfo(u.pid, PROC_PIDLISTFDS, 0, fds, (int)(room * sizeof *fds));
            for (int j = 0; j < bytes / (int)sizeof *fds; j++) {
                if (fds[j].proc_fdtype != PROX_FDTYPE_VNODE) continue;
                struct vnode_fdinfowithpath v; if (proc_pidfdinfo(u.pid, fds[j].proc_fd, PROC_PIDFDVNODEPATHINFO, &v, sizeof v) != (int)sizeof v || !WITHIN(v.pvip.vip_path)) continue;
                bool writes = v.pfi.fi_openflags & 2;       // FWRITE, which only the kernel's own headers name
                if (!(u.how & 1) || (writes && !(u.how & 2))) er_copy(u.path, v.pvip.vip_path, sizeof u.path);
                u.how |= writes ? 3 : 1; u.files++;
            }
        }
        if (u.how) out[k++] = u;
    }
    free(all); free(fds); return k;
    #undef WITHIN
}

int er_proc_threads(pid_t pid, er_thread *out, int capacity) {
    struct proc_taskinfo ti;
    if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, sizeof ti) != sizeof ti) return 0;
    int want = ti.pti_threadnum + 32;
    uint64_t *ids = malloc((size_t)want * sizeof *ids);
    int bytes = proc_pidinfo(pid, PROC_PIDLISTTHREADS, 0, ids, want * (int)sizeof *ids);
    int n = bytes / (int)sizeof *ids, k = 0;
    for (int i = 0; i < n && k < capacity; i++) {
        struct proc_threadinfo t;
        if (proc_pidinfo(pid, PROC_PIDTHREADINFO, ids[i], &t, sizeof t) != sizeof t) continue;
        er_thread *o = &out[k++];
        o->id = ids[i]; o->user_ns = t.pth_user_time; o->sys_ns = t.pth_system_time;   // already nanoseconds
        o->cpu_usage = t.pth_cpu_usage; o->state = t.pth_run_state; o->priority = t.pth_curpri; o->policy = t.pth_policy;
        er_copy(o->name, t.pth_name, sizeof o->name);
    }
    free(ids);
    return k;
}

int er_set_background(pid_t pid, bool on) {
    return setpriority(PRIO_DARWIN_PROCESS, (id_t)pid, on ? PRIO_DARWIN_BG : 0);
}
int er_is_background(pid_t pid) {
    // getpriority only knows about its caller, so the answer comes from the process's own record.
    struct proc_bsdinfo b; if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, sizeof b) != sizeof b) return 0;
    return b.pbi_flags & PROC_FLAG_EXT_DARWINBG ? 1 : b.pbi_flags & PROC_FLAG_DARWINBG ? 2 : 0;
}
