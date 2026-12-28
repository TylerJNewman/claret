#import "mac/bc_cartridge.h"
#import <crt_externs.h>
#import <libproc.h>
#import <poll.h>
#import <pwd.h>
#import <spawn.h>
#import <sys/wait.h>

static const NSUInteger TERMINAL_KEEP = 64 * 1024;
static const double TERMINAL_LIMIT_SECS = 300.0;
static const double TERMINAL_PATH_SECS = 5.0;
static const double TERMINAL_RETRY_SECS = 30.0;
static const int TERMINAL_TRIES = 3;
static NSString *const TERMINAL_PLAIN_PATH = @"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";

typedef struct {
    char name[10];
    char bundle[24];
} terminal_app_t;

static const terminal_app_t TERMINAL_APPS[] = {
    { "Rex", "com.superlogical.rex" },
    { "Ghostty", "com.mitchellh.ghostty" },
    { "Terminal", "com.apple.Terminal" },
};

typedef enum { TERMINAL_ENDED, TERMINAL_BEHIND, TERMINAL_LEFT, TERMINAL_LATE } terminal_end_t;

static _Atomic uint64_t g_terminal_run = 0;
static _Atomic BOOL g_terminal_busy = NO;
static NSString *g_terminal_path = nil;
static int g_terminal_tries = 0;
static double g_terminal_tried = 0.0;
static NSString *g_terminal_hosts = @"";
static NSString *g_terminal_rest = @"";
static NSString *g_terminal_names = nil;
static dispatch_queue_t g_terminal_queue, g_terminal_hosts_queue;

static NSString *terminal_shell(void) {
    struct passwd *me = getpwuid(getuid());
    return me != NULL && me->pw_shell != NULL && access(me->pw_shell, X_OK) == 0 ? @(me->pw_shell) : @"/bin/zsh";
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static pid_t terminal_spawn(const char *shell, const char *flag, const char *script, const char *rest, NSString *path, BOOL feed, int *end) {
    char *argv[] = { (char *)shell, (char *)flag, (char *)script, (char *)(rest != NULL ? shell : NULL), (char *)rest, NULL };
    char **from = *_NSGetEnviron();
    size_t count = 0;
    while (from[count] != NULL) {
        count++;
    }
    char **envp = calloc(count + 4, sizeof(char *));
    int fds[2];
    if (envp == NULL || pipe(fds) != 0) {
        free(envp);
        return -1;
    }
    size_t at = 0;
    for (size_t i = 0; i < count; i++) {
        if (strncmp(from[i], "TERM=", 5) != 0 && (path == nil || strncmp(from[i], "PATH=", 5) != 0)) {
            envp[at++] = from[i];
        }
    }
    envp[at++] = "TERM=dumb";
    if (getenv("LANG") == NULL && getenv("LC_ALL") == NULL && getenv("LC_CTYPE") == NULL) {
        envp[at++] = "LC_CTYPE=UTF-8";
    }
    NSString *paths = [@"PATH=" stringByAppendingString:path ?: @""];
    if (path != nil) {
        envp[at] = (char *)paths.UTF8String;
    }
    posix_spawnattr_t attr;
    posix_spawn_file_actions_t files;
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_init(&attr);
    posix_spawnattr_setsigmask(&attr, &none);
    posix_spawnattr_setsigdefault(&attr, &all);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    posix_spawn_file_actions_init(&files);
    for (int i = 0; i < 2; i++) {
        fcntl(fds[i], F_SETFD, FD_CLOEXEC);
    }
    if (feed) {
        posix_spawn_file_actions_adddup2(&files, fds[0], 0);
    } else {
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0);
        posix_spawn_file_actions_adddup2(&files, fds[1], 1);
        posix_spawn_file_actions_adddup2(&files, fds[1], 2);
    }
    posix_spawn_file_actions_addchdir_np(&files, NSHomeDirectory().fileSystemRepresentation);
    pid_t pid = -1;
    if (posix_spawn(&pid, argv[0], &files, &attr, argv, envp) != 0) {
        pid = -1;
    }
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&attr);
    free(envp);
    close(fds[feed ? 0 : 1]);
    *end = fds[feed ? 1 : 0];
    if (pid < 0) {
        close(*end);
    }
    return pid;
}
#pragma clang diagnostic pop

static pid_t terminal_guard(pid_t session, int *end) {
    char leader[16];
    snprintf(leader, sizeof leader, "%d", session);
    pid_t pid = terminal_spawn("/bin/sh", "-c", "read -r _ && exit; k() { for c in $(/usr/bin/pgrep -P $1); do k $c; done; kill -9 $1; }; k $1; kill -9 -- -$1", leader, nil, YES, end);
    if (pid > 0) {
        fcntl(*end, F_SETNOSIGPIPE, 1);
    }
    return pid;
}

static int terminal_signal(pid_t session, pid_t but, int sig) {
    pid_t all[8192];
    int count = proc_listallpids(all, sizeof all), hit = 0;
    for (int i = 0; i < count && i < 8192; i++) {
        if (all[i] > 1 && all[i] != but && getsid(all[i]) == session && kill(all[i], sig) == 0) {
            hit++;
        }
    }
    return hit;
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

static void terminal_put(uint64_t run, NSString *text, BOOL last) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (run == g_terminal_run && text.length > 0) {
            g_page_busy = g_terminal_busy = !last;
            bc_page_put(text);
        }
    });
}

static terminal_end_t terminal_watch(pid_t pid, int fd, double secs, NSMutableData *held, uint64_t run, int *status) {
    terminal_end_t end = TERMINAL_ENDED;
    int alarm = -1;
    pid_t guard = terminal_guard(pid, &alarm);
    double limit = CACurrentMediaTime() + secs, shown = 0.0;
    BOOL open = YES, fresh = NO;
    static const size_t ROOM = 16384;
    char *buf = malloc(ROOM);
    for (;;) {
        double now = CACurrentMediaTime();
        if (run != 0 && run != g_terminal_run) {
            end = TERMINAL_LEFT;
            break;
        }
        if (now > limit || buf == NULL) {
            end = TERMINAL_LATE;
            break;
        }
        if (run != 0 && fresh && now - shown > 0.1) {
            @autoreleasepool {
                terminal_put(run, terminal_text(held), NO);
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
    int left = terminal_signal(pid, end == TERMINAL_ENDED ? pid : 0, SIGTERM);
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

static void terminal_stop(void) {
    g_terminal_run++;
    g_terminal_busy = NO;
}

static int32_t terminal_run(NSString *command) {
    uint64_t run = ++g_terminal_run;
    g_page_busy = g_terminal_busy = YES;
    dispatch_async(g_terminal_queue, ^{
        NSString *path = g_terminal_path;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            if (run != g_terminal_run) {
                return;
            }
            int fd = -1, status = 0;
            pid_t pid = terminal_spawn(terminal_shell().UTF8String, "-c", command.UTF8String, NULL, path, NO, &fd);
            if (pid < 0) {
                terminal_put(run, @"That command could not be started.", YES);
                return;
            }
            NSMutableData *held = [NSMutableData data];
            terminal_end_t end = terminal_watch(pid, fd, TERMINAL_LIMIT_SECS, held, run, &status);
            terminal_put(run, terminal_ending(terminal_text(held), end, status), YES);
        });
    });
    return 0;
}

static NSString *terminal_ask_path(void) {
    int fd = -1, status = 0;
    pid_t pid = terminal_spawn(terminal_shell().UTF8String, "-lic", "echo claret-path; /usr/bin/printenv PATH && echo claret-path", NULL, nil, NO, &fd);
    NSMutableData *held = [NSMutableData data];
    if (pid < 0 || terminal_watch(pid, fd, TERMINAL_PATH_SECS, held, 0, &status) == TERMINAL_LATE || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        return nil;
    }
    NSArray<NSString *> *parts = [[[NSString alloc] initWithData:held encoding:NSUTF8StringEncoding] ?: @"" componentsSeparatedByString:@"claret-path\n"];
    NSString *found = parts.count == 3 ? [parts[1] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] : @"";
    return [found hasPrefix:@"/"] && ![found containsString:@"\n"] ? found : nil;
}

static void terminal_find_path(void) {
    if (g_terminal_path != nil && (g_terminal_tries == 0 || g_terminal_tries >= TERMINAL_TRIES || CACurrentMediaTime() < g_terminal_tried + TERMINAL_RETRY_SECS)) {
        return;
    }
    NSString *found = terminal_ask_path();
    g_terminal_tries = found == nil ? g_terminal_tries + 1 : 0;
    g_terminal_tried = CACurrentMediaTime();
    g_terminal_path = found ?: TERMINAL_PLAIN_PATH;
}

static void terminal_add_commands(NSMutableOrderedSet<NSString *> *names) {
    for (NSString *folder in [g_terminal_path componentsSeparatedByString:@":"]) {
        DIR *dir = [folder hasPrefix:@"/"] ? opendir(folder.fileSystemRepresentation) : NULL;
        for (struct dirent *e; dir != NULL && (e = readdir(dir)) != NULL;) {
            struct stat st;
            if (fstatat(dirfd(dir), e->d_name, &st, 0) == 0 && S_ISREG(st.st_mode) && (st.st_mode & 0111) != 0) {
                NSString *name = @(e->d_name);
                if (name != nil) {
                    [names addObject:name];
                }
            }
        }
        if (dir != NULL) {
            closedir(dir);
        }
    }
}

static NSString *terminal_marked(NSArray<NSString *> *names, NSString *dictionary) {
    NSMutableSet<NSString *> *ours = [NSMutableSet set], *ordinary = [NSMutableSet set];
    for (NSString *name in names) {
        [ours addObject:name.lowercaseString];
    }
    [dictionary enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        (void)stop;
        NSString *word = line.lowercaseString;
        if ([ours containsObject:word]) {
            [ordinary addObject:word];
        }
    }];
    NSMutableString *out = [NSMutableString string];
    for (NSString *name in names) {
        [out appendFormat:@"%@%s\n", name, dictionary.length == 0 || [ordinary containsObject:name.lowercaseString] ? "" : "\t"];
    }
    return out;
}

static OSStatus terminal_send(size_t app, AEEventClass kind, AEEventID id, AESendMode mode, long secs, AEDesc *reply, const char *shape, ...) {
    AppleEvent event = { typeNull, NULL };
    const char *to = TERMINAL_APPS[app].bundle;
    va_list data;
    va_start(data, shape);
    OSStatus bad = vAEBuildAppleEvent(kind, id, typeApplicationBundleID, to, (Size)strlen(to), kAutoGenerateReturnID, kAnyTransactionID, &event, NULL, shape, data);
    va_end(data);
    if (bad == noErr) {
        bad = AESendMessage(&event, reply, mode, secs * 60);
    }
    AEDisposeDesc(&event);
    return bad;
}

static NSAppleEventDescriptor *terminal_every_host(OSType property) {
    AEDesc reply = { typeNull, NULL }, list = { typeNull, NULL };
    if (terminal_send(0, kAECoreSuite, kAEGetData, kAEWaitReply | kAENeverInteract, 2, &reply, "'----':obj{want:type(prop),form:enum(prop),seld:type(@),from:obj{want:type(RxHs),form:enum(indx),seld:abso('all '),from:null()}}", property) == noErr) {
        AEGetParamDesc(&reply, keyDirectObject, typeWildCard, &list);
    }
    AEDisposeDesc(&reply);
    return [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&list];
}

static BOOL terminal_is_open(const terminal_app_t *app) {
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:@(app->bundle)].count > 0;
}

static NSString *terminal_find_hosts(BOOL ask) {
    const terminal_app_t *rex = &TERMINAL_APPS[0];
    NSMutableString *found = [NSMutableString string];
    AEDesc to = { typeNull, NULL };
    AECreateDesc(typeApplicationBundleID, rex->bundle, (Size)strlen(rex->bundle), &to);
    BOOL may = terminal_is_open(rex) && AEDeterminePermissionToAutomateTarget(&to, typeWildCard, typeWildCard, ask) == noErr;
    AEDisposeDesc(&to);
    if (!may) {
        return found;
    }
    NSAppleEventDescriptor *ids = terminal_every_host('ID  '), *names = terminal_every_host('pnam');
    for (NSInteger i = 1; i <= ids.numberOfItems && ids.numberOfItems == names.numberOfItems; i++) {
        NSString *name = [names descriptorAtIndex:i].stringValue;
        if (![name containsString:@"/"] && ![@[ @"Local", @"This Mac" ] containsObject:name]) {
            [found appendFormat:@"%s\t%@\t%@\n", "host", [ids descriptorAtIndex:i].stringValue, name];
        }
    }
    return found;
}

static void terminal_tell(void) {
    NSMutableString *apps = [NSMutableString string];
    for (size_t i = 0; i < sizeof(TERMINAL_APPS) / sizeof(TERMINAL_APPS[0]); i++) {
        NSString *path = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@(TERMINAL_APPS[i].bundle)].path;
        if (path != nil && (i < 2 || apps.length == 0)) {
            [apps appendFormat:@"%s\t%@\t%@\n", "app", @(TERMINAL_APPS[i].name), path];
        }
    }
    bc_cartridge_news("terminal", [NSString stringWithFormat:@"%@%@%@\n", apps, g_terminal_hosts, g_terminal_rest]);
}

static void terminal_look(BOOL ask) {
    dispatch_async(g_terminal_queue, ^{
        terminal_find_path();
        NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
        terminal_add_commands(names);
        NSString *all = [names.array componentsJoinedByString:@"\n"];
        if (![all isEqualToString:g_terminal_names]) {
            g_terminal_names = all;
            g_terminal_rest = terminal_marked(names.array, [NSString stringWithContentsOfFile:@"/usr/share/dict/words" encoding:NSUTF8StringEncoding error:NULL]);
        }
        terminal_tell();
    });
    dispatch_async(g_terminal_hosts_queue, ^{
        NSString *found = terminal_find_hosts(ask);
        dispatch_async(g_terminal_queue, ^{
            g_terminal_hosts = found;
            terminal_tell();
        });
    });
}

static int32_t terminal_off(void) {
    uint64_t run = ++g_terminal_run;
    if (g_terminal_busy) {
        terminal_put(run, @"Stopped, because Terminal was turned off.", YES);
    }
    dispatch_async(g_terminal_queue, ^{
        g_terminal_path = nil;
        g_terminal_tries = 0;
    });
    return 0;
}

static NSString *terminal_line(size_t app, NSString *command) {
    return app == 0 ? [command stringByAppendingString:@"\nexec \"$SHELL\" -l"] : app == 1 ? [command stringByAppendingString:@"\n"] : command;
}

static OSStatus terminal_order(size_t app, NSString *host, NSString *command, AEDesc *reply) {
    NSData *what = [terminal_line(app, command) dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    NSData *where = [host.length > 0 ? host : NSHomeDirectory() dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    Size a = (Size)what.length, b = (Size)where.length;
    if (app == 0) {
        return terminal_send(app, 'RexS', 'NewS', kAEWaitReply, 30, reply, host.length > 0 ? "RxRn:utxt(@),RxOn:obj{want:type(RxHs),form:enum('ID  '),seld:utxt(@),from:null()}" : "RxRn:utxt(@),RxAt:utxt(@)", a, what.bytes, b, where.bytes);
    }
    if (app == 1) {
        return terminal_send(app, 'Ghst', 'NWin', kAEWaitReply, 30, reply, "GNwS:{GScD:utxt(@),GScI:utxt(@)}", b, where.bytes, a, what.bytes);
    }
    return terminal_send(app, kAECoreSuite, kAEDoScript, kAEWaitReply, 30, reply, "'----':utxt(@)", a, what.bytes);
}

static int32_t terminal_open(size_t app, NSString *host, NSString *command) {
    uint64_t gen = bc_begin();
    if (host.length > 0 && app != 0) {
        bc_fail(gen, @"A saved host only opens in Rex. Nothing was run.");
        return 0;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            const terminal_app_t *to = &TERMINAL_APPS[app];
            NSURL *url = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@(to->bundle)];
            if (!terminal_is_open(to) && url != nil) {
                dispatch_semaphore_t up = dispatch_semaphore_create(0);
                [[NSWorkspace sharedWorkspace] openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:^(NSRunningApplication *opened, NSError *error) {
                    (void)opened;
                    (void)error;
                    dispatch_semaphore_signal(up);
                }];
                dispatch_semaphore_wait(up, dispatch_time(DISPATCH_TIME_NOW, 20 * (int64_t)NSEC_PER_SEC));
            }
            AEDesc reply = { typeNull, NULL };
            SInt32 refused = 0;
            OSStatus bad = terminal_order(app, host, command, &reply);
            AEGetParamPtr(&reply, keyErrorNumber, typeSInt32, NULL, &refused, sizeof refused, NULL);
            AEDisposeDesc(&reply);
            if (bad != noErr || refused != 0) {
                bc_fail(gen, bad == errAEEventNotPermitted ? @"To do that, allow Claret under Privacy & Security, Automation." : [NSString stringWithFormat:@"%s did not open that command.", to->name]);
                return;
            }
            terminal_send(app, kAEMiscStandards, kAEActivate, kAENoReply, 5, &reply, "");
        }
    });
    return 0;
}

static int32_t terminal_start(NSString *request) {
    BOOL on = [request isEqualToString:@"on"];
    if (on || request.length == 0) {
        terminal_look(on);
        return 0;
    }
    if ([request isEqualToString:@"off"]) {
        return terminal_off();
    }
    NSArray<NSString *> *parts = [request componentsSeparatedByString:@"\t"];
    if (parts.count < 3) {
        return 0;
    }
    NSString *command = [request substringFromIndex:parts[0].length + parts[1].length + 2];
    for (size_t i = 0; i < sizeof(TERMINAL_APPS) / sizeof(TERMINAL_APPS[0]); i++) {
        if ([parts[0] isEqualToString:@(TERMINAL_APPS[i].name)]) {
            return terminal_open(i, parts[1], command);
        }
    }
    return parts[0].length == 0 && parts[1].length == 0 ? terminal_run(command) : -1;
}

__attribute__((constructor)) static void terminal_register(void) {
    g_terminal_queue = dispatch_queue_create("claret.terminal", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
    g_terminal_hosts_queue = dispatch_queue_create("claret.terminal.hosts", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
    bc_cartridge_add((bc_cartridge_t){ .name = "terminal", .start = terminal_start, .stop = terminal_stop });
}
