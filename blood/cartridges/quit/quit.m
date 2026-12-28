#import "cartridges/quit/heartbeat.h"
#include <sys/sysctl.h>

static const double QUIT_WAIT_SECS = 3.0;
static const double QUIT_OFFER_SECS = 120.0;

static NSMutableDictionary<NSNumber *, NSDate *> *g_quit_asked = nil;

static BOOL quit_stayed(NSRunningApplication *app) {
    NSDate *asked = g_quit_asked[@(app.processIdentifier)];
    double ago = asked == nil ? 0.0 : -asked.timeIntervalSinceNow;
    return ago >= QUIT_WAIT_SECS && ago < QUIT_OFFER_SECS;
}

static BOOL quit_in_background(NSRunningApplication *app) {
    return app.activationPolicy != NSApplicationActivationPolicyRegular;
}

static BOOL quit_can_list(NSRunningApplication *app) {
    NSString *path = app.bundleURL.path, *id = app.bundleIdentifier;
    if (path == nil || app.localizedName == nil || app.processIdentifier == getpid() || [id isEqualToString:@"com.apple.finder"]) {
        return NO;
    }
    if (!quit_in_background(app)) {
        return YES;
    }
    return [path hasSuffix:@".app"] && ![path containsString:@".app/"] && ![path hasPrefix:@"/System/"] && id != nil && ![id hasPrefix:@"com.apple."];
}

static NSString *quit_name(NSRunningApplication *app) {
    NSMutableCharacterSet *odd = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
    [odd formUnionWithCharacterSet:NSCharacterSet.controlCharacterSet];
    return [[app.localizedName stringByTrimmingCharactersInSet:odd] stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
}

static NSString *quit_opened(NSRunningApplication *app) {
    struct kinfo_proc info = {0};
    size_t size = sizeof info;
    int ask[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, app.processIdentifier};
    if (sysctl(ask, 4, &info, &size, NULL, 0) != 0 || size == 0) {
        return @"";
    }
    NSDate *at = [NSDate dateWithTimeIntervalSince1970:info.kp_proc.p_starttime.tv_sec];
    BOOL today = [[NSCalendar currentCalendar] isDateInToday:at];
    return [NSDateFormatter localizedStringFromDate:at dateStyle:today ? NSDateFormatterNoStyle : NSDateFormatterMediumStyle timeStyle:NSDateFormatterMediumStyle];
}

static int32_t quit_look(void) {
    NSMutableArray<NSRunningApplication *> *apps = [NSMutableArray array];
    NSCountedSet<NSString *> *names = [NSCountedSet set];
    for (NSRunningApplication *app in [NSWorkspace sharedWorkspace].runningApplications) {
        if (quit_can_list(app)) {
            [apps addObject:app];
            [names addObject:quit_name(app)];
        }
    }
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSRunningApplication *app in apps) {
        NSString *name = quit_name(app);
        [lines addObject:[NSString stringWithFormat:@"%d\t%d\t%d\t%@\t%@\t%@", app.processIdentifier, quit_stayed(app), quit_in_background(app), [names countForObject:name] > 1 ? quit_opened(app) : @"", app.bundleURL.path, name]];
    }
    bc_cartridge_news("quit", [lines componentsJoinedByString:@"\n"]);
    return 0;
}

@interface QuitWatch : NSObject
@end

@implementation QuitWatch
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)path, (void)object, (void)change, (void)context;
    dispatch_async(dispatch_get_main_queue(), ^{
        quit_look();
    });
}
@end

static void quit_watch(BOOL on) {
    static QuitWatch *watching = nil;
    if (on == (watching != nil)) {
        return;
    }
    if (on) {
        watching = [QuitWatch new];
        [[NSWorkspace sharedWorkspace] addObserver:watching forKeyPath:@"runningApplications" options:0 context:NULL];
    } else {
        [[NSWorkspace sharedWorkspace] removeObserver:watching forKeyPath:@"runningApplications"];
        watching = nil;
    }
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
    if ([request isEqualToString:@"off"]) {
        quit_watch(NO);
        heartbeat_stop();
        return 0;
    }
    if (request.length == 0 || [request isEqualToString:@"on"]) {
        heartbeat_stop();
        quit_watch(YES);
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
    NSString *still = [NSString stringWithFormat:@"%@ is still open.", quit_name(app)];
    if (!force) {
        quit_ask(app);
    }
    heartbeat_start(app.processIdentifier, quit_name(app), QUIT_WAIT_SECS, !force);
    if (!(force ? [app forceTerminate] : [app terminate])) {
        heartbeat_stop();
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
