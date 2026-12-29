#import "run.h"

#import <libproc.h>
#import <mach-o/dyld.h>
#import <poll.h>
#import <pwd.h>
#import <spawn.h>
#import <sys/wait.h>

static const NSUInteger TERMINAL_KEEP = 64 * 1024;
static const double TERMINAL_LIMIT_SECS = 300.0;
static const double TERMINAL_LEARN_SECS = 5.0;
static const double TERMINAL_RETRY_SECS = 30.0;
static const int TERMINAL_TRIES = 3;
static NSString *const TERMINAL_PLAIN_PATH = @"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";

typedef enum { TERMINAL_ENDED, TERMINAL_BEHIND, TERMINAL_LEFT, TERMINAL_LATE, TERMINAL_ALONE } terminal_end_t;

static _Atomic uint64_t g_run = 0, g_stops = 0;
static NSString *g_path = nil;
static NSString *g_agent = nil;
static int g_tries = 0;
static double g_tried = 0.0;
static dispatch_queue_t g_learning = nil;
static dispatch_group_t g_running = nil;
static NSRecursiveLock *g_turn = nil;

__attribute__((constructor)) static void terminal_ready(void) {
    g_learning = dispatch_queue_create("claret.terminal", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
    g_running = dispatch_group_create();
    g_turn = [NSRecursiveLock new];
}

static double terminal_now(void) {
    return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

NSString *terminal_home(void) {
    const char *home = getenv("HOME");
    return home != NULL ? @(home) : NSHomeDirectory();
}

static NSString *terminal_shell(void) {
    struct passwd *me = getpwuid(getuid());
    return me != NULL && me->pw_shell != NULL && access(me->pw_shell, X_OK) == 0 ? @(me->pw_shell) : @"/bin/zsh";
}

static NSArray<NSString *> *terminal_environment(NSString *path, NSString *agent) {
    const char *tmp = getenv("TMPDIR"), *lang = getenv("LANG");
    NSString *who = NSUserName();
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    [out addObject:[@"HOME=" stringByAppendingString:terminal_home()]];
    [out addObject:[@"PATH=" stringByAppendingString:path]];
    [out addObject:[@"SHELL=" stringByAppendingString:terminal_shell()]];
    [out addObject:[@"USER=" stringByAppendingString:who]];
    [out addObject:[@"LOGNAME=" stringByAppendingString:who]];
    [out addObject:@"TERM=dumb"];
    [out addObject:lang != NULL ? [@"LANG=" stringByAppendingString:@(lang)] : @"LC_CTYPE=UTF-8"];
    if (tmp != NULL) {
        [out addObject:[@"TMPDIR=" stringByAppendingString:@(tmp)]];
    }
    if (agent != nil) {
        [out addObject:[@"SSH_AUTH_SOCK=" stringByAppendingString:agent]];
    }
    return out;
}

static pid_t terminal_spawn(NSArray<NSString *> *words, NSString *path, NSString *agent, BOOL feed, int *end) {
    NSArray<NSString *> *vars = terminal_environment(path, agent);
    char *argv[8] = { NULL }, *envp[16] = { NULL };
    for (NSUInteger i = 0; i < words.count && i < 7; i++) {
        argv[i] = (char *)words[i].UTF8String;
    }
    for (NSUInteger i = 0; i < vars.count && i < 15; i++) {
        envp[i] = (char *)vars[i].UTF8String;
    }
    int fds[2];
    if (pipe(fds) != 0) {
        return -1;
    }
    posix_spawnattr_t attr;
    posix_spawn_file_actions_t files;
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_init(&attr);
    posix_spawnattr_setsigmask(&attr, &none);
    posix_spawnattr_setsigdefault(&attr, &all);
    posix_spawnattr_setflags(&attr, (feed ? 0 : POSIX_SPAWN_START_SUSPENDED) | POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    posix_spawn_file_actions_init(&files);
    for (int i = 0; i < 2; i++) {
        fcntl(fds[i], F_SETFD, FD_CLOEXEC);
    }
    if (feed) {
        posix_spawn_file_actions_adddup2(&files, fds[0], 0);
        posix_spawn_file_actions_addopen(&files, 1, "/dev/null", O_WRONLY, 0);
        posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0);
    } else {
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0);
        posix_spawn_file_actions_adddup2(&files, fds[1], 1);
        posix_spawn_file_actions_adddup2(&files, fds[1], 2);
    }
    _Pragma("clang diagnostic push") _Pragma("clang diagnostic ignored \"-Wdeprecated-declarations\"")
    posix_spawn_file_actions_addchdir_np(&files, terminal_home().fileSystemRepresentation);
    _Pragma("clang diagnostic pop")
    pid_t pid = -1;
    if (posix_spawn(&pid, argv[0], &files, &attr, argv, envp) != 0) {
        pid = -1;
    }
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&attr);
    close(fds[feed ? 0 : 1]);
    *end = fds[feed ? 1 : 0];
    if (pid < 0) {
        close(*end);
    }
    return pid;
}

static int terminal_signal(pid_t session, pid_t but, int sig) {
    static const int MOST = 16384;
    pid_t *all = calloc((size_t)MOST, sizeof(pid_t));
    int count = all == NULL ? 0 : proc_listallpids(all, MOST * (int)sizeof(pid_t)), hit = 0;
    for (int i = 0; i < count && i < MOST; i++) {
        if (all[i] > 1 && all[i] != but && getsid(all[i]) == session && kill(all[i], sig) == 0) {
            hit++;
        }
    }
    free(all);
    return hit;
}

int terminal_guard_main(const char *session) {
    char told = 0;
    ssize_t n;
    while ((n = read(0, &told, 1)) < 0 && errno == EINTR) {
    }
    pid_t leader = atoi(session);
    for (int i = 0; n <= 0 && leader > 1 && i < 40 && terminal_signal(leader, 0, SIGKILL) > 0; i++) {
        usleep(20000);
    }
    return 0;
}

static pid_t terminal_guard(pid_t session, int *end) {
    char said[PATH_MAX], self[PATH_MAX];
    uint32_t size = sizeof(said);
    if (_NSGetExecutablePath(said, &size) != 0 || realpath(said, self) == NULL) {
        return -1;
    }
    pid_t pid = terminal_spawn(@[ @(self), @"--guard", [NSString stringWithFormat:@"%d", session] ], TERMINAL_PLAIN_PATH, nil, YES, end);
    if (pid > 0) {
        fcntl(*end, F_SETNOSIGPIPE, 1);
    }
    return pid;
}

static NSString *terminal_text(NSData *held) {
    const char *bytes = held.bytes;
    NSUInteger from = 0, to = held.length;
    if (to > TERMINAL_KEEP) {
        from = to - TERMINAL_KEEP;
        const char *line = memchr(bytes + from, '\n', TERMINAL_KEEP);
        from = line != NULL && line + 1 < bytes + to ? (NSUInteger)(line + 1 - bytes) : from;
        while (from < to && (bytes[from] & 0xC0) == 0x80) {
            from++;
        }
    }
    NSString *text = nil;
    for (NSUInteger cut = 0; text == nil; cut++) {
        BOOL whole = cut > 3 || cut > to - from;
        text = [[NSString alloc] initWithBytes:bytes + from length:to - from - (whole ? 0 : cut) encoding:whole ? NSISOLatin1StringEncoding : NSUTF8StringEncoding];
    }
    text = [text stringByReplacingOccurrencesOfString:@"\x1b\\[[0-9;?]*[A-Za-z]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    return from > 0 ? [@"Only the end is shown.\n\n" stringByAppendingString:text] : text;
}

static void terminal_put(uint64_t run, NSString *text, BOOL last, terminal_show_t show) {
    [g_turn lock];
    if (run == g_run && text.length > 0) {
        show(text, last);
    }
    [g_turn unlock];
}

static terminal_end_t terminal_watch(pid_t pid, int fd, double secs, NSMutableData *held, uint64_t run, terminal_show_t show, int *status) {
    terminal_end_t end = TERMINAL_ENDED;
    int alarm = -1;
    pid_t guard = terminal_guard(pid, &alarm);
    if (guard < 0) {
        end = TERMINAL_ALONE;
    } else {
        kill(pid, SIGCONT);
    }
    double limit = terminal_now() + secs, shown = 0.0;
    BOOL open = YES, fresh = NO;
    static const size_t ROOM = 16384;
    char *buf = malloc(ROOM);
    while (end != TERMINAL_ALONE) {
        double now = terminal_now();
        if (run != 0 && run != g_run) {
            end = TERMINAL_LEFT;
            break;
        }
        if (now > limit || buf == NULL) {
            end = TERMINAL_LATE;
            break;
        }
        if (run != 0 && fresh && now - shown > 0.1) {
            @autoreleasepool {
                terminal_put(run, terminal_text(held), NO, show);
            }
            shown = now;
            fresh = NO;
        }
        siginfo_t gone = { 0 };
        if (!open && waitid(P_PID, (id_t)pid, &gone, WEXITED | WNOHANG | WNOWAIT) == 0 && gone.si_pid == pid) {
            break;
        }
        struct pollfd ready = { .fd = open ? fd : -1, .events = POLLIN };
        if (poll(&ready, 1, 50) > 0) {
            ssize_t n = read(fd, buf, ROOM);
            if (n > 0) {
                [held appendBytes:buf length:(NSUInteger)n];
                if (held.length > 4 * TERMINAL_KEEP) {
                    [held replaceBytesInRange:NSMakeRange(0, held.length - 2 * TERMINAL_KEEP) withBytes:NULL length:0];
                }
                fresh = YES;
            } else if (n == 0 || errno != EINTR) {
                open = NO;
            }
        }
    }
    free(buf);
    close(fd);
    int left = terminal_signal(pid, end == TERMINAL_ENDED ? pid : 0, end == TERMINAL_ALONE ? SIGKILL : SIGTERM);
    if (end == TERMINAL_ENDED && left > 0) {
        end = TERMINAL_BEHIND;
    }
    for (int i = 0; i < 20 && left > 0; i++) {
        usleep(50000);
        left = terminal_signal(pid, 0, 0);
    }
    for (int i = 0; i < 20 && left > 0; i++) {
        left = terminal_signal(pid, 0, SIGKILL);
    }
    if (guard > 0) {
        write(alarm, "\n", 1);
        close(alarm);
        while (waitpid(guard, NULL, 0) < 0 && errno == EINTR) {
        }
    }
    while (waitpid(pid, status, 0) < 0 && errno == EINTR) {
    }
    return end;
}

static NSString *terminal_ending(NSString *text, terminal_end_t end, int status) {
    NSString *said = @"";
    if (end == TERMINAL_ALONE) {
        return @"That command could not be started.";
    }
    if (end == TERMINAL_LATE) {
        said = @"Stopped after 5 minutes. Open it in a terminal to let it run longer.";
    } else if (status != 0) {
        said = [NSString stringWithFormat:@"%s %d.", WIFSIGNALED(status) ? "Ended by signal" : "Failed with exit status", WIFSIGNALED(status) ? WTERMSIG(status) : WEXITSTATUS(status)];
    } else if (text.length == 0) {
        said = @"Done. It printed nothing.";
    }
    if (end == TERMINAL_BEHIND) {
        said = [NSString stringWithFormat:@"%@%sWhat it left running in the background was stopped.", said, said.length > 0 ? " " : ""];
    }
    return said.length == 0 ? text : text.length == 0 ? said : [NSString stringWithFormat:@"%@\n\n%@", [text stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet], said];
}

uint64_t terminal_stops(void) {
    return g_stops;
}

void terminal_stop(void) {
    [g_turn lock];
    g_stops++;
    g_run++;
    [g_turn unlock];
}

void terminal_stop_and_wait(double secs) {
    BOOL mine = [g_turn lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    g_stops++;
    g_run++;
    if (mine) {
        [g_turn unlock];
    }
    dispatch_group_wait(g_running, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(secs * NSEC_PER_SEC)));
}

void terminal_run(NSString *command, uint64_t stops, terminal_show_t show) {
    [g_turn lock];
    if (stops != g_stops) {
        [g_turn unlock];
        return;
    }
    uint64_t run = ++g_run;
    dispatch_group_enter(g_running);
    show(@"Running…", NO);
    [g_turn unlock];
    dispatch_async(g_learning, ^{
        NSString *path = g_path ?: TERMINAL_PLAIN_PATH, *agent = g_agent;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                int fd = -1, status = 0;
                pid_t pid = run == g_run ? terminal_spawn(@[ terminal_shell(), @"-c", command ], path, agent, NO, &fd) : 0;
                if (pid < 0) {
                    terminal_put(run, @"That command could not be started.", YES, show);
                } else if (pid > 0) {
                    NSMutableData *held = [NSMutableData data];
                    terminal_end_t end = terminal_watch(pid, fd, TERMINAL_LIMIT_SECS, held, run, show, &status);
                    terminal_put(run, terminal_ending(terminal_text(held), end, status), YES, show);
                }
            }
            dispatch_group_leave(g_running);
        });
    });
}

static NSString *terminal_said(NSArray<NSString *> *words, NSString *agent) {
    int fd = -1, status = 0;
    pid_t pid = terminal_spawn(words, TERMINAL_PLAIN_PATH, agent, NO, &fd);
    NSMutableData *held = [NSMutableData data];
    if (pid < 0 || terminal_watch(pid, fd, TERMINAL_LEARN_SECS, held, 0, nil, &status) >= TERMINAL_LATE || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        return nil;
    }
    return [[NSString alloc] initWithData:held encoding:NSUTF8StringEncoding];
}

static NSString *terminal_line_of(NSString *text) {
    NSString *line = [text stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    return [line hasPrefix:@"/"] && ![line containsString:@"\n"] ? line : nil;
}

static NSString *terminal_ask_shell(void) {
    g_agent = terminal_line_of(terminal_said(@[ @"/bin/launchctl", @"getenv", @"SSH_AUTH_SOCK" ], nil));
    NSString *said = terminal_said(@[ terminal_shell(), @"-lic", @"echo claret-path; /usr/bin/printenv PATH && echo claret-path; /usr/bin/printenv SSH_AUTH_SOCK; echo claret-path" ], g_agent);
    NSArray<NSString *> *parts = [said ?: @"" componentsSeparatedByString:@"claret-path\n"];
    if (parts.count != 4) {
        return nil;
    }
    g_agent = terminal_line_of(parts[2]) ?: g_agent;
    return terminal_line_of(parts[1]);
}

void terminal_learn(void) {
    dispatch_sync(g_learning, ^{
        if (g_path != nil && (g_tries == 0 || g_tries >= TERMINAL_TRIES || terminal_now() < g_tried + TERMINAL_RETRY_SECS)) {
            return;
        }
        NSString *found = terminal_ask_shell();
        g_tries = found == nil ? g_tries + 1 : 0;
        g_tried = terminal_now();
        g_path = found ?: TERMINAL_PLAIN_PATH;
    });
}

NSArray<NSString *> *terminal_folders(void) {
    __block NSArray<NSString *> *out = nil;
    dispatch_sync(g_learning, ^{
        out = [g_path ?: TERMINAL_PLAIN_PATH componentsSeparatedByString:@":"];
    });
    return out;
}
