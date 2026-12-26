#import "mac/bc_cartridge.h"

static const double QUIT_WAIT_SECS = 3.0;
static const double QUIT_OFFER_SECS = 120.0;

static NSMutableDictionary<NSNumber *, NSDate *> *g_quit_asked = nil;

static BOOL quit_stayed(NSRunningApplication *app) {
    NSDate *asked = g_quit_asked[@(app.processIdentifier)];
    double ago = asked == nil ? 0.0 : -asked.timeIntervalSinceNow;
    return ago >= QUIT_WAIT_SECS && ago < QUIT_OFFER_SECS;
}

static int32_t quit_look(void) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSRunningApplication *app in [NSWorkspace sharedWorkspace].runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular && app.bundleURL != nil && app.localizedName != nil && app.processIdentifier != getpid() && ![app.bundleIdentifier isEqualToString:@"com.apple.finder"]) {
            [lines addObject:[NSString stringWithFormat:@"%d\t%d\t%@\t%@", app.processIdentifier, quit_stayed(app), app.bundleURL.path, app.localizedName]];
        }
    }
    bc_cartridge_news("quit", [lines componentsJoinedByString:@"\n"]);
    return 0;
}

static void quit_ask(NSRunningApplication *app) {
    if (g_quit_asked == nil) {
        g_quit_asked = [NSMutableDictionary dictionary];
    }
    NSNumber *pid = @(app.processIdentifier);
    NSDate *asked = [NSDate date];
    g_quit_asked[pid] = asked;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((QUIT_WAIT_SECS + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        quit_look();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(QUIT_OFFER_SECS * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (g_quit_asked[pid] == asked) {
            [g_quit_asked removeObjectForKey:pid];
            quit_look();
        }
    });
}

static int32_t quit_start(NSString *request) {
    if (request.length == 0 || [request isEqualToString:@"on"]) {
        return quit_look();
    }
    NSArray<NSString *> *parts = [request componentsSeparatedByString:@" "];
    if (parts.count < 3) {
        return 0;
    }
    NSString *path = [[parts subarrayWithRange:NSMakeRange(2, parts.count - 2)] componentsJoinedByString:@" "];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:parts[1].intValue];
    if (app == nil || ![app.bundleURL.path isEqualToString:path]) {
        return 0;
    }
    BOOL force = [parts[0] isEqualToString:@"force"];
    uint64_t gen = ++g_launch_gen;
    NSString *still = [NSString stringWithFormat:@"%@ is still open.", app.localizedName];
    if (!force) {
        quit_ask(app);
    }
    if (!(force ? [app forceTerminate] : [app terminate])) {
        bc_fail(gen, still);
    } else if (force) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (!app.terminated) {
                bc_fail(gen, still);
            }
        });
    }
    return 0;
}

__attribute__((constructor)) static void quit_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "quit", .start = quit_start });
}
