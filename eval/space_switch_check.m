#import "cartridges/installed.h"

static double g_space_at;

static void turn(double secs) {
    double until = now() + secs;
    do {
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:MAX(0.0, until - now())] inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event != nil) {
            [NSApp sendEvent:event];
        }
    } while (now() < until);
}

static BOOL in_front(void) {
    return [NSWorkspace.sharedWorkspace.frontmostApplication isEqual:NSRunningApplication.currentApplication];
}

static void press(CGKeyCode code, CGEventFlags flags) {
    for (int down = 1; down >= 0; down--) {
        CGEventRef event = CGEventCreateKeyboardEvent(NULL, code, down);
        CGEventSetFlags(event, flags);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
        turn(0.01);
    }
}

static void shortcut(void) {
    press(kVK_ANSI_K, kCGEventFlagMaskControl | kCGEventFlagMaskAlternate);
}

static BOOL showing(void) {
    return [claret_windows()[@"panel"] boolValue];
}

static BOOL wait_for(BOOL shown, double secs) {
    double from = now();
    while (showing() != shown) {
        if (now() - from > secs) {
            return NO;
        }
        turn(0.005);
    }
    return YES;
}

static void put_away(void) {
    for (int i = 0; i < 4 && showing(); i++) {
        press(kVK_Escape, 0);
        turn(0.4);
    }
}

static BOOL open_settled(void) {
    put_away();
    turn(0.5);
    shortcut();
    return wait_for(YES, 3.0);
}

static BOOL switch_space(BOOL right) {
    double before = g_space_at, from = now();
    press(right ? kVK_RightArrow : kVK_LeftArrow, kCGEventFlagMaskControl | kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad);
    while (in_front() != right && now() - from < 3.0) {
        turn(0.01);
    }
    turn(0.5);
    printf("  %s: Space changed: %s, in front: %s\n", right ? "Control-Right" : "Control-Left", g_space_at != before ? "yes" : "no", NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.UTF8String ?: "none");
    return in_front() == right;
}

static int flashes(int trials) {
    int flashed = 0, missed = 0, deaf = 0;
    for (int i = 0; i < trials; i++) {
        BOOL right = i % 2;
        double delay = 0.05 + 0.05 * (i % 12);
        put_away();
        turn(1.5);
        double before = g_space_at, from = now();
        press(right ? kVK_RightArrow : kVK_LeftArrow, kCGEventFlagMaskControl | kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad);
        turn(MAX(0.0, delay - (now() - from)));
        shortcut();
        double opened = wait_for(YES, 2.0) ? now() : 0.0;
        double closed = opened > 0.0 && wait_for(NO, 1.5) ? now() : 0.0;
        missed += opened == 0.0 || in_front() != right;
        flashed += closed > 0.0;
        BOOL hears = NO;
        if (opened > 0.0 && closed == 0.0) {
            press(kVK_ANSI_Z, 0);
            press(kVK_ANSI_Q, 0);
            turn(0.3);
            hears = [claret_says() containsString:@"zq"];
            deaf += !hears;
        }
        printf("  switch %s, pressed after %.2f s: opened at %.3f, %s, Space changed at %.3f, typing reaches it: %s, in front: %s\n", right ? "right" : "left", delay,
               opened > 0.0 ? opened - from : -1.0, closed > 0.0 ? [NSString stringWithFormat:@"SHUT after %.3f s", closed - opened].UTF8String : "stayed",
               g_space_at != before ? g_space_at - from : -1.0, hears ? "yes" : "no", NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.UTF8String ?: "none");
    }
    g_report[@"missed"] = @(missed);
    g_report[@"deaf"] = @(deaf);
    return flashed;
}

static void test(spot_t middle) {
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        (void)note;
        g_space_at = now();
    }];
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    [NSApp finishLaunching];
    NSWindow *full = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 600, 400) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    full.releasedWhenClosed = NO;
    full.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    [NSApp activateIgnoringOtherApps:YES];
    [full makeKeyAndOrderFront:nil];
    turn(1.0);
    [full toggleFullScreen:nil];
    turn(3.0);
    printf("  full screen: %s, active: %s, Space changed: %s, in front: %s\n", (full.styleMask & NSWindowStyleMaskFullScreen) ? "yes" : "no", NSApp.active ? "yes" : "no", g_space_at > 0.0 ? "yes" : "no", NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.UTF8String ?: "none");
    if (!check(switch_space(NO) && (turn(1.0), switch_space(YES)), @"this Mac switches Spaces from the keyboard", @"Control-Left and Control-Right")) {
        [[NSTask launchedTaskWithLaunchPath:@"/usr/sbin/screencapture" arguments:@[ @"-x", [g_out stringByAppendingPathComponent:@"screen.png"] ]] waitUntilExit];
        return;
    }
    int trials = 12;
    int flashed = flashes(trials);
    g_report[@"flashed"] = @(flashed);
    check([g_report[@"missed"] intValue] == 0, @"Claret opened in every try", [NSString stringWithFormat:@"%@ of %d missed", g_report[@"missed"], trials]);
    check(flashed == 0, @"Claret stays open when opened during a Space switch", [NSString stringWithFormat:@"shut by itself %d of %d times", flashed, trials]);
    check([g_report[@"deaf"] intValue] == 0, @"typing reaches Claret whenever it stays open", [NSString stringWithFormat:@"%@ times it did not", g_report[@"deaf"]]);

    put_away();
    turn(1.0);
    shortcut();
    turn(0.12);
    shortcut();
    turn(0.6);
    check(showing(), @"a second press right after the first leaves Claret open", showing() ? @"open" : @"shut");
    turn(0.5);
    shortcut();
    check(wait_for(NO, 1.0), @"a later press still closes it", showing() ? @"open" : @"shut");

    BOOL opened = open_settled();
    turn(0.05);
    mouse(kCGEventLeftMouseDown, (spot_t){30.0, g_screen.height - 120.0});
    mouse(kCGEventLeftMouseUp, (spot_t){30.0, g_screen.height - 120.0});
    check(opened && wait_for(NO, 1.0), @"a click elsewhere closes it, even right after opening", showing() ? @"open" : @"shut");
    (void)middle;

    opened = open_settled();
    turn(1.5);
    [NSTask launchedTaskWithLaunchPath:@"/usr/bin/open" arguments:@[ @"-a", @"TextEdit" ]];
    check(opened && wait_for(NO, 5.0), @"another app coming forward still closes it", showing() ? @"open" : @"shut");
    put_away();
    [full orderOut:nil];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        return with_claret(argc, argv, NSColor.grayColor, test);
    }
}
