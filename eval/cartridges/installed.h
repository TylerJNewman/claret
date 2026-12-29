#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

typedef struct { double x, y; } spot_t;

static NSMutableDictionary *g_report;
static NSMutableArray *g_checks;
static NSString *g_out;
static pid_t g_pid;
static pid_t g_drawer;
static CGSize g_screen;
static BOOL g_failed;

static void run(double secs) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]];
}

static double now(void) {
    return NSProcessInfo.processInfo.systemUptime;
}

static BOOL check(BOOL ok, NSString *what, NSString *seen) {
    g_failed = g_failed || !ok;
    [g_checks addObject:@{ @"check": what, @"passed": @(ok), @"measured": seen }];
    printf("%s: %s (%s)\n", ok ? "ok" : "FAILED", what.UTF8String, seen.UTF8String);
    return ok;
}

static void key(CGKeyCode code, CGEventFlags flags) {
    for (int down = 1; down >= 0; down--) {
        CGEventRef event = CGEventCreateKeyboardEvent(NULL, code, down);
        CGEventSetFlags(event, flags);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
        run(0.03);
    }
}

static void mouse(CGEventType type, spot_t at) {
    CGEventRef event = CGEventCreateMouseEvent(NULL, type, CGPointMake(at.x, at.y), kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
}

static NSDictionary *claret_windows(void) {
    BOOL overlay = NO, panel = NO;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *each in windows) {
        CGRect box;
        pid_t owner = [each[(id)kCGWindowOwnerPID] intValue];
        if ((owner != g_pid && owner != g_drawer) || !CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)each[(id)kCGWindowBounds], &box)) {
            continue;
        }
        overlay = overlay || (box.size.width == g_screen.width && box.size.height == g_screen.height);
        panel = panel || (owner == g_pid && box.size.width >= 480.0 && box.size.width <= 960.0 && box.size.height > 60.0);
    }
    return @{ @"overlay": @(overlay), @"panel": @(panel) };
}

static void words_in(AXUIElementRef item, int depth, NSMutableArray *into) {
    if (depth > 8) {
        return;
    }
    CFTypeRef value = NULL;
    for (NSString *name in @[ @"AXValue", @"AXTitle" ]) {
        if (AXUIElementCopyAttributeValue(item, (__bridge CFStringRef)name, &value) == kAXErrorSuccess && value != NULL) {
            id text = CFBridgingRelease(value);
            if ([text isKindOfClass:NSString.class] && [text length] > 0) {
                [into addObject:text];
            }
        }
        value = NULL;
    }
    if (AXUIElementCopyAttributeValue(item, kAXChildrenAttribute, &value) == kAXErrorSuccess && value != NULL) {
        for (id child in (NSArray *)CFBridgingRelease(value)) {
            words_in((__bridge AXUIElementRef)child, depth + 1, into);
        }
    }
}

static NSString *claret_says(void) {
    NSMutableArray *words = [NSMutableArray array];
    for (NSNumber *pid in [NSOrderedSet orderedSetWithArray:@[ @(g_pid), @(g_drawer) ]]) {
        AXUIElementRef app = AXUIElementCreateApplication(pid.intValue);
        CFTypeRef windows = NULL;
        if (AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &windows) == kAXErrorSuccess && windows != NULL) {
            for (id window in (NSArray *)CFBridgingRelease(windows)) {
                words_in((__bridge AXUIElementRef)window, 0, words);
            }
        }
        CFRelease(app);
    }
    return [words componentsJoinedByString:@" | "];
}

static NSWindow *backdrop(CGRect box, NSColor *color) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(box.origin.x, g_screen.height - CGRectGetMaxY(box), box.size.width, box.size.height) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.level = NSFloatingWindowLevel;
    window.backgroundColor = color;
    window.ignoresMouseEvents = YES;
    [window orderFrontRegardless];
    return window;
}

static BOOL opens(NSString *name, CGKeyCode code, NSString *what) {
    double from = now();
    key(code, kCGEventFlagMaskControl | kCGEventFlagMaskAlternate);
    NSDictionary *seen = @{};
    NSString *says = @"";
    while (now() - from < 4.0) {
        seen = claret_windows();
        if ([seen[@"overlay"] boolValue]) {
            double ms = (now() - from) * 1000.0;
            g_report[[name stringByAppendingString:@"_open_ms"]] = @(round(ms));
            return check(ms < 1500.0, [name stringByAppendingString:what], [NSString stringWithFormat:@"%.0f ms", ms]);
        }
        says = now() - from > 0.7 ? claret_says() : says;
        if ([says containsString:@"can't see your screen"] || ([seen[@"panel"] boolValue] && now() - from > 1.0)) {
            break;
        }
        run(0.01);
    }
    g_report[@"refusal"] = says;
    check(NO, [name stringByAppendingString:what], [NSString stringWithFormat:@"it did not open; Claret panel shown: %@; it says: %@", [seen[@"panel"] boolValue] ? @"yes" : @"no", says.length > 0 ? says : @"nothing readable"]);
    if ([seen[@"panel"] boolValue]) {
        key(kVK_Escape, 0);
        run(0.2);
        if ([claret_windows()[@"panel"] boolValue]) {
            key(kVK_Escape, 0);
        }
    }
    return NO;
}

static NSRunningApplication *the_claret(NSString *path) {
    if (!CGPreflightPostEventAccess() || !AXIsProcessTrusted()) {
        fprintf(stderr, "This program may not press keys here. It did nothing.\n");
        exit(2);
    }
    NSArray<NSRunningApplication *> *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:[NSBundle bundleWithPath:path].bundleIdentifier ?: @""];
    if (running.count != 1 || ![running[0].bundleURL.path isEqualToString:path]) {
        fprintf(stderr, "Expected one Claret, running from %s. Found %lu.\n", path.UTF8String, running.count);
        exit(2);
    }
    return running[0];
}

static void wait_until_idle(void) {
    double waited = now();
    while (CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGAnyInputEventType) < 4.0) {
        if (now() - waited > 45.0) {
            fprintf(stderr, "Someone is using this Mac. It did nothing.\n");
            exit(3);
        }
        run(0.25);
    }
}

static NSArray<NSPasteboardItem *> *clipboard(void) {
    NSMutableArray *kept = [NSMutableArray array];
    for (NSPasteboardItem *item in NSPasteboard.generalPasteboard.pasteboardItems) {
        NSPasteboardItem *copy = [NSPasteboardItem new];
        for (NSPasteboardType type in item.types) {
            NSData *data = [item dataForType:type];
            if (data != nil) {
                [copy setData:data forType:type];
            }
        }
        [kept addObject:copy];
    }
    return kept;
}

static int with_claret(int argc, const char **argv, NSColor *color, void (*test)(spot_t middle)) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s CLARET_APP OUTPUT_FOLDER\n", argv[0]);
        return 2;
    }
    NSString *path = @(argv[1]);
    g_out = @(argv[2]);
    g_report = [NSMutableDictionary dictionary];
    g_checks = [NSMutableArray array];
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    NSRunningApplication *claret = the_claret(path);
    g_pid = claret.processIdentifier;
    g_drawer = getenv("MARK_PID") != NULL ? atoi(getenv("MARK_PID")) : g_pid;
    wait_until_idle();
    g_screen = CGDisplayBounds(CGMainDisplayID()).size;
    g_report[@"started"] = NSDate.date.description;
    g_report[@"version"] = [NSBundle bundleWithPath:path].infoDictionary[@"CFBundleShortVersionString"];
    g_report[@"pid"] = @(g_pid);
    g_report[@"path"] = claret.executableURL.path;
    CGPoint pointer = NSEvent.mouseLocation;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSArray *kept = clipboard();
    NSInteger count = board.changeCount;
    spot_t middle = {round(g_screen.width * 0.5), round(g_screen.height * 0.5)};
    NSWindow *window = backdrop(CGRectMake(middle.x - 400.0, middle.y - 280.0, 800.0, 560.0), color);
    mouse(kCGEventMouseMoved, middle);
    run(0.3);
    test(middle);
    [window orderOut:nil];
    if (board.changeCount != count) {
        [board clearContents];
        [board writeObjects:kept];
    }
    mouse(kCGEventMouseMoved, (spot_t){pointer.x, g_screen.height - pointer.y});
    g_report[@"checks"] = g_checks;
    g_report[@"passed"] = @(!g_failed);
    NSData *json = [NSJSONSerialization dataWithJSONObject:g_report options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
    [json writeToFile:[g_out stringByAppendingPathComponent:@"report.json"] atomically:YES];
    run(0.2);
    return g_failed;
}
