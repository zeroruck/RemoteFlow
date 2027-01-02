// RemoteFlow's optional input. Audio clients start the stream, never the login session.
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <notify.h>
#include <os/log.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <util.h>
#include "../driver/SiriRemoteMicIPC.h"

#define SUPPORT "/Library/Application Support/SiriRemoteMic"
#include "TraceSession.h"
#define ROUTER SUPPORT "/srm_router"
#define LOGGER SUPPORT "/PacketLogger.app/Contents/Resources/packetlogger"
#define NOTIFICATION "au.holodata.SiriRemoteMic.consumers"
#define LOG_DIR "/Library/Logs/SiriRemoteMic"
#define LOG_PATH LOG_DIR "/captured.log"
// Optional. Present only when hold-to-talk capture is enabled. Off by default so
// Dictation, corespeechd, and measure-mic can open the device without a Siri hold.
#define HOLD "io.github.josssphzhou.RemoteFlow.Mic.hold"
#define HOLD_MARKER SUPPORT "/hold-to-talk"
#define HOLD_LIMIT 60

static pid_t logger = -1, router = -1;
static int token, holdToken;
static time_t holdStarted;
static int log_fd = -1;
static dispatch_source_t watchdog;
static dispatch_source_t poller;
static bool stopping;
static unsigned retries;
static int last_demand = -1;

static void capture_log(const char *fmt, ...)
{
    char message[512];
    va_list args;
    va_start(args, fmt);
    vsnprintf(message, sizeof message, fmt, args);
    va_end(args);
    os_log(OS_LOG_DEFAULT, "SiriRemoteMic captured: %{public}s", message);
    if (log_fd < 0) return;
    time_t now = time(NULL);
    struct tm local;
    localtime_r(&now, &local);
    char stamp[32];
    strftime(stamp, sizeof stamp, "%Y-%m-%d %H:%M:%S", &local);
    dprintf(log_fd, "%s %s\n", stamp, message);
}

static void open_capture_log(void)
{
    mkdir(LOG_DIR, 0755);
    chmod(LOG_DIR, 0755);
    int driver_log = open(LOG_DIR "/driver.log", O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (driver_log >= 0) { fchmod(driver_log, 0666); close(driver_log); }
    log_fd = open(LOG_PATH, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (log_fd >= 0) fchmod(log_fd, 0644);
}

static AudioDeviceID microphone(void)
{
    CFStringRef uid = CFSTR("SiriRemoteMic_UID");
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof device;
    AudioObjectPropertyAddress address = { kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof uid, &uid,
                                   &size, &device) != noErr) return kAudioObjectUnknown;
    return device;
}

static bool read_running(AudioDeviceID device, AudioObjectPropertySelector selector, UInt32 *active)
{
    UInt32 size = sizeof *active;
    AudioObjectPropertyAddress address = { selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    *active = 0;
    return device && AudioObjectGetPropertyData(device, &address, 0, NULL, &size, active) == noErr;
}

static bool in_use(void)
{
    uint64_t count = 0;
    uint32_t notify_status = notify_get_state(token, &count);
    AudioDeviceID device = microphone();
    UInt32 somewhere = 0, running = 0;
    bool somewhere_ok = read_running(device, kAudioDevicePropertyDeviceIsRunningSomewhere, &somewhere);
    bool running_ok = read_running(device, kAudioDevicePropertyDeviceIsRunning, &running);
    // Prefer the device's own IO state. corespeechd is a system client, and a missed
    // Darwin notification must not hide a session that is actually recording.
    bool active = false;
    const char *reason = "idle";
    if (somewhere_ok && somewhere) { active = true; reason = "DeviceIsRunningSomewhere"; }
    else if (running_ok && running) { active = true; reason = "DeviceIsRunning"; }
    else if (!somewhere_ok && !running_ok && notify_status == NOTIFY_STATUS_OK && count) {
        active = true;
        reason = "notify count; running-property query failed";
    } else if (notify_status == NOTIFY_STATUS_OK && count && ((somewhere_ok && !somewhere) || (running_ok && !running))) {
        reason = "notify count set but Core Audio reports no running client";
    } else if (!device) {
        reason = "SiriRemoteMic_UID is not registered";
    }
    int demand = active ? 1 : 0;
    if (demand != last_demand) {
        capture_log("client check: notify_status=%u count=%llu device=%u somewhere_ok=%d somewhere=%u running_ok=%d running=%u active=%d reason=%s",
                    notify_status, (unsigned long long)count, device, somewhere_ok, somewhere, running_ok, running, demand, reason);
        last_demand = demand;
    }
    return active;
}

static bool hold_to_talk_enabled(void)
{
    return access(HOLD_MARKER, F_OK) == 0;
}

// When the marker exists, listen only during a physical Siri hold, and never for long.
static bool held(void)
{
    uint64_t down = 0;
    return notify_get_state(holdToken, &down) == NOTIFY_STATUS_OK && down == 1 &&
        holdStarted && time(NULL) - holdStarted < HOLD_LIMIT;
}

static bool wanted(void)
{
    if (!in_use()) return false;
    if (!hold_to_talk_enabled()) return true;
    return held();
}

// Turning tracing off while PacketLogger is attached has crashed Bluetooth. Wait for it to leave.
static void wait_for_exit(pid_t *child)
{
    for (int i = 0; *child > 0 && i < 100; ++i) {
        const pid_t done = waitpid(*child, NULL, WNOHANG);
        if (done == *child || (done < 0 && errno == ECHILD)) { *child = -1; return; }
        if (i == 40) kill(*child, SIGKILL);
        usleep(10000);
    }
}

static pid_t spawn_stream(const char *path, char *const argv[], int in, int out)
{
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t flags;
    if (posix_spawn_file_actions_init(&actions)) return -1;
    if (posix_spawnattr_init(&flags)) {
        posix_spawn_file_actions_destroy(&actions);
        return -1;
    }
    char *const env[] = { "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=/var/root", "LANG=C", NULL };
    pid_t pid = -1;
    if (posix_spawnattr_setflags(&flags, POSIX_SPAWN_CLOEXEC_DEFAULT) ||
        (in >= 0 ? posix_spawn_file_actions_adddup2(&actions, in, STDIN_FILENO)
                 : posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)) ||
        (out >= 0 ? posix_spawn_file_actions_adddup2(&actions, out, STDOUT_FILENO)
                  : posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)) ||
        (log_fd >= 0 ? posix_spawn_file_actions_adddup2(&actions, log_fd, STDERR_FILENO)
                     : posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)) ||
        posix_spawn(&pid, path, &actions, &flags, argv, env)) pid = -1;
    posix_spawnattr_destroy(&flags);
    posix_spawn_file_actions_destroy(&actions);
    return pid;
}

static void stop_stream(void)
{
    if (logger <= 0 && router <= 0) { end_diagnostics(); return; }
    stopping = true;
    capture_log("stopping stream logger=%d router=%d", logger, router);
    if (logger > 0) kill(logger, SIGTERM);
    if (router > 0) kill(router, SIGTERM);
    wait_for_exit(&router);
    wait_for_exit(&logger);
    if (logger > 0) {
        capture_log("PacketLogger is still attached; leaving Bluetooth tracing on");
        return;
    }
    if (!end_diagnostics()) capture_log("could not restore Bluetooth diagnostics");
}

static void start_stream(void)
{
    int fds[2];
    struct termios raw;
    cfmakeraw(memset(&raw, 0, sizeof raw));
    // PacketLogger only flushes each line to a terminal. A pipe delays speech.
    if (router > 0 || logger > 0 || openpty(&fds[0], &fds[1], NULL, &raw, NULL)) return;
    if (access(ROUTER, X_OK) || access(LOGGER, X_OK)) {
        capture_log("refusing to start: router or PacketLogger is not executable");
        close(fds[0]); close(fds[1]);
        return;
    }
    if (!begin_diagnostics()) {
        capture_log("refusing to start: could not enable Bluetooth live diagnostics");
        close(fds[0]); close(fds[1]);
        return;
    }
    stopping = false;
    char *const reader[] = { ROUTER, "--live-remote", "--quiet", NULL };
    char *const writer[] = { LOGGER, "convert", "-s", "-f", "anhdtr", NULL };
    router = spawn_stream(ROUTER, reader, fds[0], -1);
    capture_log("router start pid=%d", router);
    if (router > 0) logger = spawn_stream(LOGGER, writer, fds[1], fds[1]);
    capture_log("PacketLogger start pid=%d path=%s", logger, LOGGER);
    close(fds[0]);
    close(fds[1]);
    if (router <= 0 || logger <= 0) {
        capture_log("could not start audio services router=%d logger=%d", router, logger);
        stop_stream();
    }
}

static void reconcile(void)
{
    if (wanted()) {
        if (logger < 0 && router < 0 && retries < 4) { ++retries; start_stream(); }
        else if (logger < 0 && router < 0) capture_log("client is active but stream retries are exhausted");
        return;
    }
    stop_stream();
    if (!wanted() && access(TRACE_MARKER, F_OK)) {
        dispatch_source_set_timer(watchdog, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        retries = 0;
    }
}

static void demand_changed(void)
{
    retries = 0;
    dispatch_source_set_timer(watchdog, dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC),
                              NSEC_PER_SEC, 20 * NSEC_PER_MSEC);
    reconcile();
}

int main(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "--device")) return microphone() ? 0 : 1;
    open_capture_log();
    if (geteuid() != 0 || srm_prepare_ring() != 0) {
        capture_log("cannot prepare Siri Remote Mic euid=%d", geteuid());
        perror("Cannot prepare Siri Remote Mic");
        return 1;
    }
    if (argc == 2 && !strcmp(argv[1], "--prepare")) return 0;
    if (!end_diagnostics()) {
        capture_log("startup could not restore Bluetooth diagnostics");
        return 1;
    }
    if (argc == 2 && !strcmp(argv[1], "--restore")) return 0;
    if (argc != 1 || access(LOGGER, X_OK) || access(ROUTER, X_OK)) {
        capture_log("startup refused: argc=%d logger_ok=%d router_ok=%d",
                    argc, access(LOGGER, X_OK) == 0, access(ROUTER, X_OK) == 0);
        return 1;
    }
    capture_log("captured started hold_to_talk=%d", hold_to_talk_enabled());
    dispatch_queue_t queue = dispatch_get_main_queue();
    watchdog = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_event_handler(watchdog, ^{ reconcile(); });
    dispatch_resume(watchdog);
    dispatch_source_t exited = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGCHLD, 0, queue);
    dispatch_source_set_event_handler(exited, ^{
        pid_t pid;
        int status = 0;
        while ((pid = waitpid(-1, &status, WNOHANG)) > 0) {
            int code = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
            int signal_number = WIFSIGNALED(status) ? WTERMSIG(status) : 0;
            if (pid == router) {
                capture_log("router exit pid=%d status=%d signal=%d", pid, code, signal_number);
                router = -1;
            }
            if (pid == logger) {
                capture_log("PacketLogger exit pid=%d status=%d signal=%d", pid, code, signal_number);
                logger = -1;
            }
            if (!stopping) {
                capture_log("stream ended unexpectedly; stopping capture");
                stop_stream();
            }
        }
    });
    dispatch_resume(exited);
    signal(SIGTERM, SIG_IGN);
    dispatch_source_t term = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, queue);
    dispatch_source_set_event_handler(term, ^{ stop_stream(); _exit(0); });
    dispatch_resume(term);
    if (notify_register_dispatch(NOTIFICATION, &token, queue, ^(int t) {
        (void)t;
        capture_log("consumer notification received");
        demand_changed();
    }) != NOTIFY_STATUS_OK) {
        capture_log("notify_register_dispatch failed");
        return 1;
    }
    if (notify_register_dispatch(HOLD, &holdToken, queue, ^(int t) {
        uint64_t down = 0;
        holdStarted = notify_get_state(t, &down) == NOTIFY_STATUS_OK && down == 1 ? time(NULL) : 0;
        demand_changed();
    }) != NOTIFY_STATUS_OK) {
        capture_log("hold notification registration failed");
        return 1;
    }
    // Poll Core Audio as well as the notification. A system client such as
    // corespeechd can open and close the device without the daemon seeing the edge.
    poller = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_event_handler(poller, ^{ reconcile(); });
    dispatch_source_set_timer(poller, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                              250 * NSEC_PER_MSEC, 20 * NSEC_PER_MSEC);
    dispatch_resume(poller);
    demand_changed();
    dispatch_main();
}
