#import "mac/bc_internal.h"

#import <crt_externs.h>
#import <spawn.h>
#import <sys/sysctl.h>
#import <sys/wait.h>

static const int BC_GUARD_MISSES = 3;
static const int BC_GUARD_COPY_TENTHS = 50;
static dispatch_source_t g_guard_timer = nil;
static atomic_ullong g_guard_answered;

static void bc_guard_save_report(void) {
    char pid[16];
    snprintf(pid, sizeof(pid), "%d", getpid());
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/claret-stall.txt"];
    char *args[] = { "/usr/bin/sample", pid, "1", "-mayDie", "-file", (char *)path.fileSystemRepresentation, NULL };
    pid_t child = 0;
    posix_spawn_file_actions_t quiet;
    posix_spawn_file_actions_init(&quiet);
    posix_spawn_file_actions_addopen(&quiet, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&quiet, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    int rc = posix_spawn(&child, args[0], &quiet, NULL, args, *_NSGetEnviron());
    posix_spawn_file_actions_destroy(&quiet);
    if (rc != 0) {
        return;
    }
    for (int i = 0; i < 20 && waitpid(child, NULL, WNOHANG) == 0; i++) {
        usleep(100000);
    }
}

static void bc_guard_restart(void) {
    char **argv = *_NSGetArgv();
    int argc = *_NSGetArgc();
    char **args = calloc((size_t)argc + 7, sizeof(char *));
    if (args == NULL) {
        return;
    }
    int n = 0;
    args[n++] = "/bin/sh";
    args[n++] = "-c";
    args[n++] = "sleep 0.5; case \"$XPC_SERVICE_NAME\" in com.*) launchctl kickstart \"gui/$(id -u)/$XPC_SERVICE_NAME\" && exit;; esac; exec \"$0\" \"$@\"";
    args[n++] = (char *)NSBundle.mainBundle.executablePath.fileSystemRepresentation;
    BOOL ui = NO;
    BOOL background = NO;
    for (int i = 1; i < argc; i++) {
        if (strncmp(argv[i], "-psn_", 5) == 0) {
            continue;
        }
        ui = ui || strcmp(argv[i], "--ui") == 0;
        background = background || strcmp(argv[i], "--background") == 0;
        args[n++] = argv[i];
    }
    if (!ui) {
        args[n++] = "--ui";
    }
    if (!background) {
        args[n++] = "--background";
    }
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID);
    pid_t child = 0;
    posix_spawn(&child, args[0], NULL, &attr, args, *_NSGetEnviron());
    posix_spawnattr_destroy(&attr);
    free(args);
}

static uint64_t bc_guard_started(pid_t pid) {
    struct kinfo_proc info = {0};
    size_t size = sizeof(info);
    int what[] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    if (sysctl(what, 4, &info, &size, NULL, 0) != 0 || size == 0 || info.kp_proc.p_stat == SZOMB) {
        return UINT64_MAX;
    }
    struct timeval at = info.kp_proc.p_starttime;
    return (uint64_t)at.tv_sec * USEC_PER_SEC + (uint64_t)at.tv_usec;
}

void bc_guard_only_copy(BOOL tell) {
    @autoreleasepool {
        NSString *me = NSBundle.mainBundle.bundleIdentifier;
        if (me == nil) {
            return;
        }
        uint64_t mine = bc_guard_started(getpid());
        int waits = BC_GUARD_COPY_TENTHS;
        for (NSRunningApplication *other in [NSRunningApplication runningApplicationsWithBundleIdentifier:me]) {
            pid_t pid = other.processIdentifier;
            if (pid <= 0 || pid == getpid() || other.isTerminated) {
                continue;
            }
            uint64_t theirs = bc_guard_started(pid);
            if (theirs > mine || (theirs == mine && pid > getpid())) {
                continue;
            }
            while (waits > 0 && bc_guard_started(pid) == theirs) {
                usleep(100000);
                waits--;
            }
            if (bc_guard_started(pid) != theirs) {
                continue;
            }
            NSString *where = other.bundleURL.path.stringByAbbreviatingWithTildeInPath ?: @"another folder";
            fprintf(stderr, "claret: already running from %s, so this copy quit\n", where.UTF8String);
            if (tell) {
                NSString *words = [NSString stringWithFormat:@"It is running from %@. To use this copy instead, quit that one first.", where];
                CFUserNotificationDisplayNotice(0, kCFUserNotificationNoteAlertLevel, NULL, NULL, NULL, CFSTR("Claret is already running"), (__bridge CFStringRef)words, NULL);
            }
            exit(0);
        }
    }
}

void bc_guard_start(void) {
    bc_guard_stop();
    dispatch_queue_t queue = dispatch_queue_create("claret.guard", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, 100 * NSEC_PER_MSEC);
    unsigned long long base = atomic_load(&g_guard_answered);
    __block unsigned long long asked = base;
    __block int misses = 0;
    dispatch_source_set_event_handler(timer, ^{
        if (atomic_load(&g_guard_answered) >= asked) {
            misses = 0;
            asked++;
            unsigned long long ask = asked;
            dispatch_async(dispatch_get_main_queue(), ^{
                atomic_store(&g_guard_answered, ask);
            });
            return;
        }
        misses++;
        if (misses >= BC_GUARD_MISSES) {
            @autoreleasepool {
                bc_guard_save_report();
                bc_guard_restart();
            }
            _exit(1);
        }
    });
    g_guard_timer = timer;
    dispatch_resume(timer);
}

void bc_guard_stop(void) {
    if (g_guard_timer != nil) {
        dispatch_source_cancel(g_guard_timer);
        g_guard_timer = nil;
    }
}
