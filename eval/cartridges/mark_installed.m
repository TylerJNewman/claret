#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

typedef struct { double x, y; } spot_t;

static NSMutableDictionary *g_report;
static NSMutableArray *g_checks;
static NSString *g_out;
static pid_t g_pid;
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
        if ([each[(id)kCGWindowOwnerPID] intValue] != g_pid || !CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)each[(id)kCGWindowBounds], &box)) {
            continue;
        }
        overlay = overlay || (box.size.width == g_screen.width && box.size.height == g_screen.height);
        panel = panel || (box.size.width >= 480.0 && box.size.width <= 960.0 && box.size.height > 60.0);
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
    AXUIElementRef app = AXUIElementCreateApplication(g_pid);
    CFTypeRef windows = NULL;
    NSMutableArray *words = [NSMutableArray array];
    if (AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &windows) == kAXErrorSuccess && windows != NULL) {
        for (id window in (NSArray *)CFBridgingRelease(windows)) {
            words_in((__bridge AXUIElementRef)window, 0, words);
        }
    }
    CFRelease(app);
    return [words componentsJoinedByString:@" | "];
}

static BOOL open_mark(NSString *name) {
    double from = now();
    key(kVK_ANSI_M, kCGEventFlagMaskControl | kCGEventFlagMaskAlternate);
    NSDictionary *seen = @{};
    while (now() - from < 4.0) {
        seen = claret_windows();
        if ([seen[@"overlay"] boolValue]) {
            double ms = (now() - from) * 1000.0;
            g_report[[name stringByAppendingString:@"_open_ms"]] = @(round(ms));
            return check(ms < 1500.0, [name stringByAppendingString:@": Ctrl+Option+M opens the drawing screen"], [NSString stringWithFormat:@"%.0f ms", ms]);
        }
        if ([seen[@"panel"] boolValue] && now() - from > 1.0) {
            break;
        }
        run(0.01);
    }
    NSString *says = claret_says();
    g_report[@"refusal"] = says;
    check(NO, [name stringByAppendingString:@": Ctrl+Option+M opens the drawing screen"], [NSString stringWithFormat:@"it did not open; Claret panel shown: %@; it says: %@", [seen[@"panel"] boolValue] ? @"yes" : @"no", says.length > 0 ? says : @"nothing readable"]);
    if ([seen[@"panel"] boolValue]) {
        key(kVK_Escape, 0);
        run(0.2);
        if ([claret_windows()[@"panel"] boolValue]) {
            key(kVK_Escape, 0);
        }
    }
    return NO;
}

static NSBitmapImageRep *draw(NSString *name, const spot_t *points, int n) {
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSInteger before = board.changeCount;
    mouse(kCGEventMouseMoved, points[0]);
    run(0.05);
    mouse(kCGEventLeftMouseDown, points[0]);
    for (int i = 1; i < n; i++) {
        run(0.008);
        mouse(kCGEventLeftMouseDragged, points[i]);
    }
    run(0.02);
    mouse(kCGEventLeftMouseUp, points[n - 1]);
    double from = now();
    while (board.changeCount == before && now() - from < 4.0) {
        run(0.01);
    }
    double ms = (now() - from) * 1000.0;
    run(0.05);
    NSData *png = board.changeCount == before ? nil : [board dataForType:NSPasteboardTypePNG];
    check(png != nil, [name stringByAppendingString:@": letting go copies a picture"], png == nil ? @"no picture" : [NSString stringWithFormat:@"%.0f ms, %lu bytes", ms, png.length]);
    if (png == nil) {
        key(kVK_Escape, 0);
        return nil;
    }
    g_report[[name stringByAppendingString:@"_copy_ms"]] = @(round(ms));
    [png writeToFile:[g_out stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
    run(1.8);
    return [NSBitmapImageRep imageRepWithData:png];
}

static spot_t corner(CGRect box, NSSize size) {
    double x = fmin(fmax(0.0, CGRectGetMidX(box) - size.width * 0.5), g_screen.width - size.width);
    double y = fmin(fmax(0.0, CGRectGetMidY(box) - size.height * 0.5), g_screen.height - size.height);
    return (spot_t){floor(x), floor(y)};
}

static NSArray<NSValue *> *red_spots(NSBitmapImageRep *rep, spot_t origin, NSUInteger *backdrop) {
    double scale = rep.pixelsWide / rep.size.width;
    NSMutableArray *red = [NSMutableArray array];
    NSUInteger blue = 0;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++) {
        for (NSInteger x = 0; x < rep.pixelsWide; x++) {
            NSUInteger p[5] = {0};
            [rep getPixel:p atX:x y:y];
            if (p[0] > 150 && p[0] > p[1] + 75 && p[0] > p[2] + 70) {
                [red addObject:[NSValue valueWithPoint:NSMakePoint(origin.x + (x + 0.5) / scale, origin.y + (y + 0.5) / scale)]];
            } else if (p[2] > 150 && p[0] < 90 && p[1] < 130) {
                blue++;
            }
        }
    }
    *backdrop = blue;
    return red;
}

static NSWindow *backdrop(CGRect box) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(box.origin.x, g_screen.height - CGRectGetMaxY(box), box.size.width, box.size.height) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.level = NSFloatingWindowLevel;
    window.backgroundColor = [NSColor colorWithSRGBRed:0.1 green:0.3 blue:0.8 alpha:1.0];
    window.ignoresMouseEvents = YES;
    [window orderFrontRegardless];
    return window;
}

static void circle(spot_t middle) {
    const double radius = 90.0;
    spot_t points[90];
    double x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
    for (int i = 0; i < 90; i++) {
        double a = 0.4 + 6.2 * i / 89.0, r = radius + 5.0 * sin(3.0 * a) + 3.0 * sin(7.0 * a);
        points[i] = (spot_t){round(middle.x + r * cos(a)), round(middle.y + r * sin(a))};
        x0 = fmin(x0, points[i].x), x1 = fmax(x1, points[i].x), y0 = fmin(y0, points[i].y), y1 = fmax(y1, points[i].y);
    }
    if (!open_mark(@"circle")) {
        return;
    }
    NSBitmapImageRep *rep = draw(@"circle", points, 90);
    if (rep == nil) {
        return;
    }
    NSUInteger blue = 0;
    NSArray<NSValue *> *red = red_spots(rep, corner(CGRectMake(x0, y0, x1 - x0, y1 - y0), rep.size), &blue);
    check(blue > (NSUInteger)(rep.pixelsWide * rep.pixelsHigh) / 4, @"circle: the picture shows the test window behind the mark", [NSString stringWithFormat:@"%lu of %ld pixels", blue, rep.pixelsWide * rep.pixelsHigh]);
    if (!check(red.count > 500, @"circle: the picture has a red mark", [NSString stringWithFormat:@"%lu red pixels", red.count])) {
        return;
    }
    double left = 1e9, right = -1e9, top = 1e9, bottom = -1e9;
    for (NSValue *each in red) {
        left = fmin(left, each.pointValue.x), right = fmax(right, each.pointValue.x);
        top = fmin(top, each.pointValue.y), bottom = fmax(bottom, each.pointValue.y);
    }
    spot_t at = {(left + right) * 0.5, (top + bottom) * 0.5};
    double mean = 0.0, off = 0.0;
    for (NSValue *each in red) {
        mean += hypot(each.pointValue.x - at.x, each.pointValue.y - at.y) / red.count;
    }
    for (NSValue *each in red) {
        off = fmax(off, fabs(hypot(each.pointValue.x - at.x, each.pointValue.y - at.y) - mean));
    }
    double moved = hypot(at.x - middle.x, at.y - middle.y);
    g_report[@"circle"] = @{ @"drawn_radius": @(radius), @"clean_radius": @(mean), @"middle_moved": @(moved), @"furthest_from_round": @(off), @"rough_input_wobble": @8 };
    check(off < 4.0, @"circle: the rough loop became a clean circle", [NSString stringWithFormat:@"no red further than %.1f points from the ring", off]);
    check(moved < 10.0 && fabs(mean - radius) < 10.0, @"circle: it is where it was drawn", [NSString stringWithFormat:@"middle moved %.1f points, radius %.1f drawn as %.0f", moved, mean, radius]);
}

static void arrow(spot_t middle) {
    const double angle = -0.35, length = 260.0;
    spot_t ahead = {cos(angle), sin(angle)}, side = {-sin(angle), cos(angle)}, points[60];
    spot_t tail = {middle.x - ahead.x * length * 0.5, middle.y - ahead.y * length * 0.5};
    double x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
    for (int i = 0; i < 60; i++) {
        double t = i / 59.0, wobble = 6.0 * sin(t * 2.0 * M_PI) * sin(t * M_PI);
        points[i] = (spot_t){round(tail.x + ahead.x * length * t + side.x * wobble), round(tail.y + ahead.y * length * t + side.y * wobble)};
        x0 = fmin(x0, points[i].x), x1 = fmax(x1, points[i].x), y0 = fmin(y0, points[i].y), y1 = fmax(y1, points[i].y);
    }
    if (!open_mark(@"arrow")) {
        return;
    }
    NSBitmapImageRep *rep = draw(@"arrow", points, 60);
    if (rep == nil) {
        return;
    }
    NSUInteger blue = 0;
    NSArray<NSValue *> *red = red_spots(rep, corner(CGRectMake(x0, y0, x1 - x0, y1 - y0), rep.size), &blue);
    check(blue > (NSUInteger)(rep.pixelsWide * rep.pixelsHigh) / 4, @"arrow: the picture shows the test window behind the mark", [NSString stringWithFormat:@"%lu of %ld pixels", blue, rep.pixelsWide * rep.pixelsHigh]);
    if (!check(red.count > 500, @"arrow: the picture has a red mark", [NSString stringWithFormat:@"%lu red pixels", red.count])) {
        return;
    }
    double back = 1e9, front = -1e9, off = 0.0, head = 0.0;
    for (NSValue *each in red) {
        double x = each.pointValue.x - tail.x, y = each.pointValue.y - tail.y, along = x * ahead.x + y * ahead.y, away = fabs(x * side.x + y * side.y);
        back = fmin(back, along), front = fmax(front, along);
        if (along < length * 0.8) {
            off = fmax(off, away);
        } else {
            head = fmax(head, away);
        }
    }
    g_report[@"arrow"] = @{ @"drawn_length": @(length), @"tail_off": @(fabs(back)), @"tip_off": @(fabs(front - length)), @"furthest_from_straight": @(off), @"head_half_width": @(head), @"rough_input_wobble": @6 };
    check(off < 5.0, @"arrow: the rough line became straight", [NSString stringWithFormat:@"no red further than %.1f points from the line", off]);
    check(fabs(back) < 8.0 && fabs(front - length) < 8.0, @"arrow: it starts and ends where it was drawn", [NSString stringWithFormat:@"tail off by %.1f points, tip by %.1f", fabs(back), fabs(front - length)]);
    check(head > 8.0 && head < 24.0, @"arrow: it has a head at the end", [NSString stringWithFormat:@"%.1f points each side", head]);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) {
            fprintf(stderr, "usage: mark_installed CLARET_APP OUTPUT_FOLDER\n");
            return 2;
        }
        NSBundle *app = [NSBundle bundleWithPath:@(argv[1])];
        g_out = @(argv[2]);
        g_report = [NSMutableDictionary dictionary];
        g_checks = [NSMutableArray array];
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        if (!CGPreflightPostEventAccess() || !AXIsProcessTrusted()) {
            fprintf(stderr, "This program may not press keys here. It did nothing.\n");
            return 2;
        }
        NSArray<NSRunningApplication *> *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:app.bundleIdentifier ?: @""];
        if (running.count != 1 || ![running[0].bundleURL.path isEqualToString:app.bundlePath]) {
            fprintf(stderr, "Expected one Claret, running from %s. Found %lu.\n", argv[1], running.count);
            return 2;
        }
        g_pid = running[0].processIdentifier;
        double waited = now();
        while (CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGAnyInputEventType) < 4.0) {
            if (now() - waited > 45.0) {
                fprintf(stderr, "Someone is using this Mac. It did nothing.\n");
                return 3;
            }
            run(0.25);
        }
        g_screen = CGDisplayBounds(CGMainDisplayID()).size;
        g_report[@"started"] = NSDate.date.description;
        g_report[@"version"] = app.infoDictionary[@"CFBundleShortVersionString"];
        g_report[@"pid"] = @(g_pid);
        g_report[@"path"] = running[0].executableURL.path;
        CGPoint pointer = NSEvent.mouseLocation;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        NSMutableArray *kept = [NSMutableArray array];
        for (NSPasteboardItem *item in board.pasteboardItems) {
            NSPasteboardItem *copy = [NSPasteboardItem new];
            for (NSPasteboardType type in item.types) {
                NSData *data = [item dataForType:type];
                if (data != nil) {
                    [copy setData:data forType:type];
                }
            }
            [kept addObject:copy];
        }
        NSInteger count = board.changeCount;
        spot_t middle = {round(g_screen.width * 0.5), round(g_screen.height * 0.5)};
        NSWindow *window = backdrop(CGRectMake(middle.x - 400.0, middle.y - 280.0, 800.0, 560.0));
        mouse(kCGEventMouseMoved, middle);
        run(0.3);
        circle(middle);
        if (!g_failed) {
            arrow(middle);
        } else {
            check(NO, @"arrow: drawn and checked", @"not run, because the circle did not pass");
        }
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
}
