#ifndef RF_TRACE_SESSION_H
#define RF_TRACE_SESSION_H

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <signal.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <unistd.h>

#ifdef RF_TRACE_TEST
#define TRACE_USER kCFPreferencesCurrentUser
#define TRACE_DOMAIN CFSTR("io.github.josssphzhou.RemoteFlow.Mic.IsolatedTest")
#define TRACE_MARKER "./test-lease"
static int reload_count;
static bool bluetooth_ready(void) { return true; }
static bool reload_bluetooth(void) { ++reload_count; return true; }
#else
#define TRACE_USER kCFPreferencesAnyUser
#define TRACE_DOMAIN CFSTR("com.apple.MobileBluetooth.debug")
#define TRACE_MARKER SUPPORT "/.live-session"
// These checks follow Glide (MIT, see NOTICE). A reload signal sent while Bluetooth is starting,
// or that it does not handle, would end the service and drop every Bluetooth device.
static bool bluetooth_token(audit_token_t *token)
{
    static pid_t children[4096];
    const int count = proc_listchildpids(1, children, sizeof children);
    if (count <= 0 || count >= 4096) return false;
    pid_t pid = 0;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    for (int i = 0; i < count; ++i) {
        if (children[i] <= 1 || proc_pidpath(children[i], path, sizeof path) <= 0 ||
            strcmp(path, "/usr/sbin/bluetoothd")) continue;
        if (pid) return false;
        pid = children[i];
    }
    if (!pid) return false;
    mach_port_name_t name = MACH_PORT_NULL;
    if (task_name_for_pid(mach_task_self(), pid, &name) != KERN_SUCCESS) return false;
    mach_msg_type_number_t size = TASK_AUDIT_TOKEN_COUNT;
    const kern_return_t result = task_info(name, TASK_AUDIT_TOKEN, (task_info_t)token, &size);
    mach_port_deallocate(mach_task_self(), name);
    if (result != KERN_SUCCESS) return false;

    int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    struct kinfo_proc info;
    size_t length = sizeof info;
    struct timeval now;
    if (sysctl(mib, 4, &info, &length, NULL, 0) || length != sizeof info || gettimeofday(&now, NULL)) return false;
    const struct extern_proc *proc = &info.kp_proc;
    return proc->p_pid == pid && info.kp_eproc.e_ppid == 1 && info.kp_eproc.e_ucred.cr_uid == 0 &&
        ((proc->p_sigcatch | proc->p_sigignore) & sigmask(SIGUSR1)) &&
        proc->p_starttime.tv_sec > 0 && proc->p_starttime.tv_sec < now.tv_sec - 30;
}
static bool bluetooth_ready(void)
{
    audit_token_t token;
    return bluetooth_token(&token);
}
static bool reload_bluetooth(void)
{
    // The kernel checks the token's generation, so a replaced service is never signalled.
    int (*send)(audit_token_t *, int) = dlsym(RTLD_DEFAULT, "proc_signal_with_audittoken");
    audit_token_t token;
    return send && bluetooth_token(&token) && send(&token, SIGUSR1) == 0;
}
#endif

#define TRACE_KEY CFSTR("HCITraces")
#define TRACE_HOST kCFPreferencesAnyHost

static CFDictionaryRef live_options(void)
{
    const void *keys[] = { CFSTR("StackDebugEnabled"), CFSTR("HCILiveTraces"),
                           CFSTR("HCIFileTraces"), CFSTR("RawAudioTrace") };
    const void *values[] = { kCFBooleanTrue, kCFBooleanTrue, kCFBooleanFalse, kCFBooleanTrue };
    return CFDictionaryCreate(NULL, keys, values, 4, &kCFTypeDictionaryKeyCallBacks,
                              &kCFTypeDictionaryValueCallBacks);
}

// A crash may leave the lease behind. Only undo our exact value, never a changed profile.
static bool end_diagnostics(void)
{
    if (access(TRACE_MARKER, F_OK)) return errno == ENOENT;
    if (!CFPreferencesSynchronize(TRACE_DOMAIN, TRACE_USER, TRACE_HOST)) return false;
    CFPropertyListRef current = CFPreferencesCopyValue(TRACE_KEY, TRACE_DOMAIN, TRACE_USER, TRACE_HOST);
    CFDictionaryRef options = live_options();
    const bool ours = current && CFEqual(options, current);
    CFRelease(options);
    if (current) CFRelease(current);
    if (ours) {
        CFPreferencesSetValue(TRACE_KEY, NULL, TRACE_DOMAIN, TRACE_USER, TRACE_HOST);
        if (!CFPreferencesSynchronize(TRACE_DOMAIN, TRACE_USER, TRACE_HOST)) return false;
    }
    if (!reload_bluetooth()) return false;
    return unlink(TRACE_MARKER) == 0;
}

static bool begin_diagnostics(void)
{
    if (!end_diagnostics() || !CFPreferencesSynchronize(TRACE_DOMAIN, TRACE_USER, TRACE_HOST)) return false;
    CFPropertyListRef current = CFPreferencesCopyValue(TRACE_KEY, TRACE_DOMAIN, TRACE_USER, TRACE_HOST);
    if (current) {
        CFRelease(current);
        return true;  // Use the system's existing policy as-is.
    }
    if (!bluetooth_ready()) return false;
    int marker = open(TRACE_MARKER, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
    if (marker < 0) return false;
    close(marker);
    CFDictionaryRef options = live_options();
    CFPreferencesSetValue(TRACE_KEY, options, TRACE_DOMAIN, TRACE_USER, TRACE_HOST);
    CFRelease(options);
    if (CFPreferencesSynchronize(TRACE_DOMAIN, TRACE_USER, TRACE_HOST) && reload_bluetooth()) return true;
    end_diagnostics();
    return false;
}
#endif
