//  alive.c
//  Which apps have stopped looking after their events. The window server knows, as it is the one waiting for them,
//  and Activity Monitor goes by the same answers.

#include "EngineC.h"
#include <dlfcn.h>
#include <pthread.h>

typedef struct { uint32_t high, low; } serial;
typedef void (*change)(int kind, void *data, uint32_t length, void *info);
static int     (*connection)(void);
static bool    (*unresponsive)(int, serial *);
static int32_t (*serial_of)(pid_t, serial *);
static int32_t (*on_change)(change, int, void *);
static void    (*heard)(void);

static void find(void)
{
    connection   = (int (*)(void))dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
    unresponsive = (bool (*)(int, serial *))dlsym(RTLD_DEFAULT, "CGSEventIsAppUnresponsive");
    serial_of    = (int32_t (*)(pid_t, serial *))dlsym(RTLD_DEFAULT, "GetProcessForPID");
    on_change    = (int32_t (*)(change, int, void *))dlsym(RTLD_DEFAULT, "CGSRegisterNotifyProc");
}
static void prepare(void) { static pthread_once_t once = PTHREAD_ONCE_INIT; pthread_once(&once, find); }

int er_silent(const int32_t *pids, bool *silent, int count)
{
    prepare(); if (!connection || !unresponsive || !serial_of) return -1;
    const int c = connection(); int asked = 0;
    for (int i = 0; i < count; i++) { serial s = { 0, 0 }; silent[i] = false; if (serial_of(pids[i], &s) == 0) { silent[i] = unresponsive(c, &s); asked++; } }
    return asked;
}

static void changed(int kind, void *data, uint32_t length, void *info) { (void)kind; (void)data; (void)length; (void)info; if (heard) heard(); }

bool er_on_silent(void (*f)(void))
{
    prepare(); if (!on_change) return false; heard = f;
    return on_change(changed, 750, NULL) == 0 && on_change(changed, 751, NULL) == 0;        // an app has fallen silent; one answers again
}
