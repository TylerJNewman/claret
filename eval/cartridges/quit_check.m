#import <AppKit/AppKit.h>
#include "../../blood/cartridges/quit/quit.m"

static NSString *g_told = nil;
static int g_moved_top = 0, g_failed = 0;
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
void bc_cartridge_news(const char *name, NSString *news) { (void)name; g_told = news; }
void bc_cartridge_answer(const char *name, NSString *news) { (void)name; g_told = news; g_moved_top++; }
uint64_t bc_begin(void) { return 0; }
void bc_fail(uint64_t gen, NSString *message) { (void)gen; (void)message; }
void heartbeat_start(pid_t pid, NSString *name, double wait_secs, BOOL say_still_open) { (void)pid; (void)name; (void)wait_secs; (void)say_still_open; }
void heartbeat_stop(void) {}

static void check(BOOL ok, NSString *what, NSString *seen) {
    printf("%s: %s (%s)\n", ok ? "ok" : "FAILED", what.UTF8String, seen.UTF8String);
    g_failed += !ok;
}
static void run(double secs) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]]; }
static double now(void) { return NSProcessInfo.processInfo.systemUptime; }

static int victim(NSString *how) {
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect([how isEqual:@"click"] ? 700 : 100, 200, 300, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    [window orderFrontRegardless];
    static char *held = NULL;
    if ([how isEqual:@"big"]) {
        held = malloc(600u << 20);
        arc4random_buf(held, 600u << 20);
    }
    if ([how isEqual:@"spin"]) {
        for (int i = 0; i < (int)NSProcessInfo.processInfo.activeProcessorCount - 1; i++) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ for (volatile uint64_t n = 0;; n++) {} });
        }
    }
    if ([how isEqual:@"hang"] || [how isEqual:@"click"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ sleep(100); });
    }
    if ([how isEqual:@"slow"]) {
        [NSTimer scheduledTimerWithTimeInterval:1.2 repeats:YES block:^(NSTimer *t) { (void)t; usleep(1000000); }];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ exit(0); });
    [NSApp run];
    return 0;
}

static NSRunningApplication *start(NSString *folder, NSString *how) {
    NSString *app = [NSString stringWithFormat:@"%@/%@.app", folder, how];
    NSWorkspaceOpenConfiguration *set = [NSWorkspaceOpenConfiguration configuration];
    set.arguments = @[ @"--victim", how ];
    set.activates = NO;
    __block NSRunningApplication *got = nil;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:app] configuration:set completionHandler:^(NSRunningApplication *opened, NSError *error) {
        if (error != nil) fprintf(stderr, "%s\n", error.description.UTF8String);
        dispatch_async(dispatch_get_main_queue(), ^{ got = opened; });
    }];
    for (int i = 0; i < 100 && got == nil; i++) run(0.1);
    return got;
}

static NSArray<NSString *> *line_of(NSRunningApplication *app) {
    for (NSString *line in [g_told componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
        if (parts.count == 11 && parts[0].intValue == app.processIdentifier) return parts;
    }
    return nil;
}

static double look(NSString *stamp) {
    double from = now();
    quit_start([@"look " stringByAppendingString:stamp]);
    NSString *want = [NSString stringWithFormat:@"%@\t", stamp];
    while (now() - from < 5.0 && ![g_told hasPrefix:want]) run(0.005);
    return (now() - from) * 1000.0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        if (argc > 2 && strcmp(argv[1], "--victim") == 0) return victim(@(argv[2]));
        setvbuf(stdout, NULL, _IOLBF, 0);
        NSString *folder = @(argv[1]);
        NSMutableDictionary<NSString *, NSRunningApplication *> *apps = [NSMutableDictionary dictionary];
        for (NSString *how in @[ @"fine", @"big", @"slow", @"hang", @"click" ]) apps[how] = start(folder, how);
        double from = now();
        NSMutableDictionary<NSString *, NSMutableString *> *seen = [NSMutableDictionary dictionary];
        for (NSString *how in apps) seen[how] = [NSMutableString string];
        for (int i = 0; i < 90; i++) {
            if (i == 12) {
                for (int down = 1; down >= 0; down--) {
                    CGPoint at = CGPointMake(850, NSScreen.mainScreen.frame.size.height - 300);
                    CGEventRef event = CGEventCreateMouseEvent(NULL, down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp, at, kCGMouseButtonLeft);
                    CGEventPost(kCGHIDEventTap, event);
                    CFRelease(event);
                }
            }
            for (NSString *how in apps) [seen[how] appendString:quit_frozen(apps[how].processIdentifier) ? @"#" : @"."];
            run(0.25);
        }
        printf("each mark is a quarter second, clicked at mark 12, %.0f s in all\n", now() - from);
        for (NSString *how in seen) printf("%6s %s\n", how.UTF8String, seen[how].UTF8String);
        check(![seen[@"fine"] containsString:@"#"], @"a working app is never called frozen", seen[@"fine"]);
        check(![seen[@"slow"] containsString:@"#"], @"an app that is slow for a second is never called frozen", seen[@"slow"]);
        check([seen[@"click"] hasSuffix:@"####"], @"a frozen app is spotted after a click", seen[@"click"]);
        printf("a frozen app nobody clicked: %s\n", [seen[@"hang"] containsString:@"#"] ? "spotted" : "not spotted, and macOS doesn't call it frozen either");

        double ms = look(@"100");
        check(ms < 700.0, @"a look takes well under a second", [NSString stringWithFormat:@"%.0f ms", ms]);
        check(g_moved_top == 1, @"the first list starts at the top", @(g_moved_top).stringValue);
        printf("%s\n", g_told.UTF8String);
        int mb = line_of(apps[@"big"])[10].intValue;
        check(mb >= 600 && mb < 800, @"memory is right for an app that holds 600 MB", @(mb).stringValue);
        double opened = now();
        check([g_told componentsSeparatedByString:@"\n"].count > 1 && [[g_told componentsSeparatedByString:@"\n"][1] containsString:@"big.app"], @"the app that holds the most memory is listed first", [g_told componentsSeparatedByString:@"\n"][1]);
        NSRunningApplication *spin = start(folder, @"spin");
        printf("spin: pid %d after %.1f s\n", spin.processIdentifier, now() - opened);
        run(2.0);
        ms = look(@"200");
        NSArray<NSString *> *mac = [[g_told componentsSeparatedByString:@"\n"][0] componentsSeparatedByString:@"\t"];
        int share = line_of(spin)[7].intValue / MAX(mac[1].intValue, 1);
        check(share >= 50, @"an app that uses every core but one is blamed", [NSString stringWithFormat:@"%d%% of this Mac, which is %@%% busy, after %.0f ms", share, mac[2], ms]);
        g_moved_top = 0;
        quit_start(@"look 300");
        quit_start(@"away");
        for (int i = 0; i < 50 && ![g_told hasPrefix:@"300\t"]; i++) run(0.1);
        check(g_moved_top == 0 && [g_told hasPrefix:@"300\t"], @"a look that arrives after you type on does not move the selection", @(g_moved_top).stringValue);
        g_quit_looking = YES;
        ms = look(@"400");
        check(ms > 1400.0 && ms < 2500.0 && g_moved_top == 1 && line_of(apps[@"fine"]) != nil, @"when a look is late, the plain list is shown", [NSString stringWithFormat:@"%.0f ms", ms]);
        for (NSString *how in apps) [apps[how] forceTerminate];
        [spin forceTerminate];
        run(0.5);
    }
    return g_failed > 0;
}
