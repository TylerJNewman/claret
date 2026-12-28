#import "mac/bc_cartridge.h"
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
static NSString *g_terminal_path = nil;
static int g_terminal_tries = 0;
static double g_terminal_tried = 0.0;
static NSString *g_terminal_hosts = @"";
static NSString *g_terminal_rest = @"";

static dispatch_queue_t terminal_queue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("claret.terminal", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSString *terminal_shell(void) {
    struct passwd *me = getpwuid(getuid());
    return me != NULL && me->pw_shell != NULL && access(me->pw_shell, X_OK) == 0 ? @(me->pw_shell) : @"/bin/zsh";
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static pid_t terminal_spawn(NSArray<NSString *> *arguments, NSString *path, BOOL feed, int *end) {
    NSMutableDictionary<NSString *, NSString *> *env = [[NSProcessInfo processInfo].environment mutableCopy];
    env[@"TERM"] = @"dumb";
    if (path != nil) {
        env[@"PATH"] = path;
    }
    if (env[@"LANG"] == nil && env[@"LC_ALL"] == nil) {
        env[@"LC_CTYPE"] = @"UTF-8";
    }
    char *argv[8] = { NULL };
    for (NSUInteger i = 0; i < arguments.count && i < 7; i++) {
        argv[i] = (char *)arguments[i].UTF8String;
    }
    char **envp = calloc(env.count + 1, sizeof(char *));
    int fds[2];
    if (envp == NULL || pipe(fds) != 0) {
        free(envp);
        return -1;
    }
    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
    for (NSString *key in env) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", key, env[key]]];
        envp[pairs.count - 1] = (char *)pairs.lastObject.UTF8String;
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
    fcntl(fds[0], F_SETFD, FD_CLOEXEC);
    fcntl(fds[1], F_SETFD, FD_CLOEXEC);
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
    NSString *script = @"read -r _ && exit; k() { for c in $(/usr/bin/pgrep -P $1); do k $c; done; kill -9 $1; }; k $1; kill -9 -- -$1";
    pid_t pid = terminal_spawn(@[ @"/bin/sh", @"-c", script, @"sh", [NSString stringWithFormat:@"%d", session] ], nil, YES, end);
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

static terminal_end_t terminal_watch(pid_t pid, int fd, double secs, NSMutableData *held, BOOL (^stopped)(void), void (^more)(void), int *status) {
    terminal_end_t end = TERMINAL_ENDED;
    int alarm = -1;
    pid_t guard = terminal_guard(pid, &alarm);
    double limit = CACurrentMediaTime() + secs, shown = 0.0;
    BOOL open = YES, fresh = NO;
    static const size_t ROOM = 16384;
    char *buf = malloc(ROOM);
    for (;;) {
        double now = CACurrentMediaTime();
        if (stopped()) {
            end = TERMINAL_LEFT;
            break;
        }
        if (now > limit || buf == NULL) {
            end = TERMINAL_LATE;
            break;
        }
        if (fresh && now - shown > 0.1) {
            more();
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
    for (NSUInteger cut = 0; text == nil && cut < 4 && cut <= to - from; cut++) {
        text = [[NSString alloc] initWithBytes:bytes + from length:to - from - cut encoding:NSUTF8StringEncoding];
    }
    text = text ?: [[NSString alloc] initWithBytes:bytes + from length:to - from encoding:NSISOLatin1StringEncoding] ?: @"";
    text = [text stringByReplacingOccurrencesOfString:@"\x1b\\[[0-9;?]*[A-Za-z]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    return from > 0 ? [@"Only the end is shown.\n\n" stringByAppendingString:text] : text;
}

static NSString *terminal_ending(NSString *text, terminal_end_t end, int status) {
    NSString *said = nil;
    if (end == TERMINAL_LATE) {
        said = @"Stopped after 5 minutes. Open it in a terminal to let it run longer.";
    } else if (WIFSIGNALED(status)) {
        said = [NSString stringWithFormat:@"Ended by signal %d.", WTERMSIG(status)];
    } else if (WEXITSTATUS(status) != 0) {
        said = [NSString stringWithFormat:@"Failed with exit status %d.", WEXITSTATUS(status)];
    } else if (text.length == 0) {
        said = @"Done. It printed nothing.";
    }
    if (end == TERMINAL_BEHIND) {
        said = [NSString stringWithFormat:@"%@%@", said == nil ? @"" : [said stringByAppendingString:@" "], @"What it left running in the background was stopped."];
    }
    return said == nil ? text : text.length == 0 ? said : [NSString stringWithFormat:@"%@\n\n%@", [text stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet], said];
}

static void terminal_put(uint64_t run, NSString *text, BOOL last) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (run == g_terminal_run && text.length > 0) {
            g_page_busy = !last;
            bc_page_put(text);
        }
    });
}

static void terminal_stop(void) {
    g_terminal_run++;
}

static int32_t terminal_run(NSString *command) {
    uint64_t run = ++g_terminal_run;
    g_page_busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __block NSString *path = nil;
        dispatch_sync(terminal_queue(), ^{
            path = g_terminal_path;
        });
        if (run != g_terminal_run) {
            return;
        }
        int fd = -1, status = 0;
        pid_t pid = terminal_spawn(@[ terminal_shell(), @"-c", command ], path, NO, &fd);
        if (pid < 0) {
            terminal_put(run, @"That command could not be started.", YES);
            return;
        }
        NSMutableData *held = [NSMutableData data];
        terminal_end_t end = terminal_watch(pid, fd, TERMINAL_LIMIT_SECS, held, ^BOOL {
            return run != g_terminal_run;
        }, ^{
            @autoreleasepool {
                terminal_put(run, terminal_text(held), NO);
            }
        }, &status);
        terminal_put(run, terminal_ending(terminal_text(held), end, status), YES);
    });
    return 0;
}

static NSString *terminal_ask_path(void) {
    NSString *mark = NSUUID.UUID.UUIDString;
    NSString *ask = [NSString stringWithFormat:@"echo %@; /usr/bin/printenv PATH && echo %@", mark, mark];
    int fd = -1, status = 0;
    pid_t pid = terminal_spawn(@[ terminal_shell(), @"-lic", ask ], nil, NO, &fd);
    NSMutableData *held = [NSMutableData data];
    if (pid < 0 || terminal_watch(pid, fd, TERMINAL_PATH_SECS, held, ^BOOL { return NO; }, ^{ }, &status) == TERMINAL_LATE || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        return nil;
    }
    NSString *line = [NSString stringWithFormat:@"%@\n", mark];
    NSArray<NSString *> *parts = [[[NSString alloc] initWithData:held encoding:NSUTF8StringEncoding] ?: @"" componentsSeparatedByString:line];
    NSString *found = parts.count == 3 ? [parts[1] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] : @"";
    return [found hasPrefix:@"/"] && ![found containsString:@"\n"] ? found : nil;
}

static void terminal_find_path(void) {
    BOOL known = g_terminal_path != nil && g_terminal_tries == 0;
    if (known || g_terminal_tries >= TERMINAL_TRIES || (g_terminal_tries > 0 && CACurrentMediaTime() < g_terminal_tried + TERMINAL_RETRY_SECS)) {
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

static NSAppleEventDescriptor *terminal_app(const terminal_app_t *app) {
    return [NSAppleEventDescriptor descriptorWithBundleIdentifier:@(app->bundle)];
}

static NSAppleEventDescriptor *terminal_event(const terminal_app_t *app, AEEventClass kind, AEEventID id) {
    return [NSAppleEventDescriptor appleEventWithEventClass:kind eventID:id targetDescriptor:terminal_app(app) returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
}

static NSAppleEventDescriptor *terminal_specifier(OSType want, OSType form, NSAppleEventDescriptor *which, NSAppleEventDescriptor *from) {
    NSAppleEventDescriptor *spec = [NSAppleEventDescriptor recordDescriptor];
    [spec setDescriptor:[NSAppleEventDescriptor descriptorWithTypeCode:want] forKeyword:keyAEDesiredClass];
    [spec setDescriptor:[NSAppleEventDescriptor descriptorWithEnumCode:form] forKeyword:keyAEKeyForm];
    [spec setDescriptor:which forKeyword:keyAEKeyData];
    [spec setDescriptor:from forKeyword:keyAEContainer];
    return [spec coerceToDescriptorType:typeObjectSpecifier];
}

static NSAppleEventDescriptor *terminal_every_host(OSType property) {
    OSType all = kAEAll;
    NSAppleEventDescriptor *every = [NSAppleEventDescriptor descriptorWithDescriptorType:typeAbsoluteOrdinal bytes:&all length:sizeof all];
    NSAppleEventDescriptor *hosts = terminal_specifier('RxHs', formAbsolutePosition, every, [NSAppleEventDescriptor nullDescriptor]);
    NSAppleEventDescriptor *get = terminal_event(&TERMINAL_APPS[0], kAECoreSuite, kAEGetData);
    [get setParamDescriptor:terminal_specifier(formPropertyID, formPropertyID, [NSAppleEventDescriptor descriptorWithTypeCode:property], hosts) forKeyword:keyDirectObject];
    return [[get sendEventWithOptions:NSAppleEventSendWaitForReply | NSAppleEventSendNeverInteract timeout:2.0 error:nil] paramDescriptorForKeyword:keyDirectObject];
}

static BOOL terminal_is_open(const terminal_app_t *app) {
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:@(app->bundle)].count > 0;
}

static NSString *terminal_find_hosts(BOOL ask) {
    const terminal_app_t *rex = &TERMINAL_APPS[0];
    NSMutableString *found = [NSMutableString string];
    if (!terminal_is_open(rex) || AEDeterminePermissionToAutomateTarget(terminal_app(rex).aeDesc, typeWildCard, typeWildCard, ask) != noErr) {
        return found;
    }
    NSAppleEventDescriptor *ids = terminal_every_host('ID  '), *names = terminal_every_host('pnam');
    for (NSInteger i = 1; i <= ids.numberOfItems && ids.numberOfItems == names.numberOfItems; i++) {
        NSString *name = [names descriptorAtIndex:i].stringValue;
        if (![name containsString:@"/"] && ![@[ @"Local", @"This Mac" ] containsObject:name]) {
            [found appendFormat:@"host\t%@\t%@\n", [ids descriptorAtIndex:i].stringValue, name];
        }
    }
    return found;
}

static void terminal_tell(void) {
    NSMutableString *apps = [NSMutableString string];
    for (size_t i = 0; i < sizeof(TERMINAL_APPS) / sizeof(TERMINAL_APPS[0]); i++) {
        NSString *path = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@(TERMINAL_APPS[i].bundle)].path;
        if (path != nil && (i < 2 || apps.length == 0)) {
            [apps appendFormat:@"app\t%@\t%@\n", @(TERMINAL_APPS[i].name), path];
        }
    }
    bc_cartridge_news("terminal", [NSString stringWithFormat:@"%@%@%@\n", apps, g_terminal_hosts, g_terminal_rest]);
}

static void terminal_look(BOOL ask) {
    dispatch_async(terminal_queue(), ^{
        @autoreleasepool {
            terminal_find_path();
            NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
            terminal_add_commands(names);
            g_terminal_rest = [names.array componentsJoinedByString:@"\n"];
            terminal_tell();
        }
    });
    static dispatch_queue_t hosts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hosts = dispatch_queue_create("claret.terminal.hosts", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(hosts, ^{
        @autoreleasepool {
            NSString *found = terminal_find_hosts(ask);
            dispatch_async(terminal_queue(), ^{
                @autoreleasepool {
                    g_terminal_hosts = found;
                    terminal_tell();
                }
            });
        }
    });
}

static int32_t terminal_off(void) {
    uint64_t run = ++g_terminal_run;
    if (g_page_busy) {
        terminal_put(run, @"Stopped, because Terminal was turned off.", YES);
    }
    dispatch_async(terminal_queue(), ^{
        g_terminal_path = nil;
        g_terminal_tries = 0;
    });
    return 0;
}

static NSAppleEventDescriptor *terminal_order(size_t app, NSString *host, NSString *command) {
    if (host.length > 0 && app != 0) {
        return nil;
    }
    NSAppleEventDescriptor *what = [NSAppleEventDescriptor descriptorWithString:command];
    NSAppleEventDescriptor *home = [NSAppleEventDescriptor descriptorWithString:NSHomeDirectory()];
    if (app == 0) {
        NSAppleEventDescriptor *order = terminal_event(&TERMINAL_APPS[app], 'RexS', 'NewS');
        [order setParamDescriptor:what forKeyword:'RxRn'];
        if (host.length > 0) {
            [order setParamDescriptor:terminal_specifier('RxHs', formUniqueID, [NSAppleEventDescriptor descriptorWithString:host], [NSAppleEventDescriptor nullDescriptor]) forKeyword:'RxOn'];
        } else {
            [order setParamDescriptor:home forKeyword:'RxAt'];
        }
        return order;
    }
    if (app == 1) {
        NSAppleEventDescriptor *order = terminal_event(&TERMINAL_APPS[app], 'Ghst', 'NWin');
        NSAppleEventDescriptor *shape = [NSAppleEventDescriptor recordDescriptor];
        [shape setDescriptor:home forKeyword:'GScD'];
        [shape setDescriptor:[NSAppleEventDescriptor descriptorWithString:[command stringByAppendingString:@"\n"]] forKeyword:'GScI'];
        [order setParamDescriptor:shape forKeyword:'GNwS'];
        return order;
    }
    NSAppleEventDescriptor *order = terminal_event(&TERMINAL_APPS[app], kAECoreSuite, kAEDoScript);
    [order setParamDescriptor:what forKeyword:keyDirectObject];
    return order;
}

static int32_t terminal_open(size_t app, NSString *host, NSString *command) {
    uint64_t gen = ++g_launch_gen;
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
            NSError *error = nil;
            NSAppleEventDescriptor *reply = [terminal_order(app, host, command) sendEventWithOptions:NSAppleEventSendWaitForReply timeout:30.0 error:&error];
            if (error != nil || [reply paramDescriptorForKeyword:keyErrorNumber].int32Value != 0) {
                bc_fail(gen, error.code == errAEEventNotPermitted ? [NSString stringWithFormat:@"To open that in %@, allow Claret under Privacy & Security, Automation.", @(to->name)] : [NSString stringWithFormat:@"%@ did not open that command.", @(to->name)]);
                return;
            }
            [terminal_event(to, kAEMiscStandards, kAEActivate) sendEventWithOptions:NSAppleEventSendNoReply timeout:5.0 error:nil];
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
    NSString *command = [[parts subarrayWithRange:NSMakeRange(2, parts.count - 2)] componentsJoinedByString:@"\t"];
    for (size_t i = 0; i < sizeof(TERMINAL_APPS) / sizeof(TERMINAL_APPS[0]); i++) {
        if ([parts[0] isEqualToString:@(TERMINAL_APPS[i].name)]) {
            return terminal_open(i, parts[1], command);
        }
    }
    return parts[0].length == 0 && parts[1].length == 0 ? terminal_run(command) : -1;
}

__attribute__((constructor)) static void terminal_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "terminal", .start = terminal_start, .stop = terminal_stop });
}
