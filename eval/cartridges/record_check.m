#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static NSPasteboard *check_board(void);
static double check_since_key(void);
static NSString *check_home(void);
#define generalPasteboard pasteboardForCheck
#define NSHomeDirectory check_home
#define CGEventSourceSecondsSinceLastEventType(state, type) check_since_key()
#define RECORD_WAIT_SECS g_wait_secs
static double g_wait_secs = 10.0;
static double g_most_secs = 300.0;
#ifndef CHECK_FULL
#define RECORD_MOST_SECS g_most_secs
#endif
@interface NSPasteboard (Check)
+ (NSPasteboard *)pasteboardForCheck;
@end
static BOOL g_allowed = YES;
static int g_asked = 0;
static BOOL g_old = NO;
@interface NSProcessInfo (Check)
- (BOOL)isNewEnoughForCheck:(NSOperatingSystemVersion)version;
@end
@implementation NSProcessInfo (Check)
- (BOOL)isNewEnoughForCheck:(NSOperatingSystemVersion)version { return !g_old && [self isOperatingSystemAtLeastVersion:version]; }
@end
static BOOL check_allowed(void) { return g_allowed && CGPreflightScreenCaptureAccess(); }
static BOOL check_ask(void) { g_asked++; return NO; }
#define isOperatingSystemAtLeastVersion isNewEnoughForCheck
#define CGPreflightScreenCaptureAccess check_allowed
#define CGRequestScreenCaptureAccess check_ask
#include "../../blood/cartridges/record/record.m"
#undef isOperatingSystemAtLeastVersion
#include <mach/mach.h>
#include <objc/runtime.h>

static NSString *g_home = nil;
static NSString *g_news = nil;
static NSString *g_said = @"";
static NSPoint g_mouse;
static NSEventModifierFlags g_flags = 0;
static BOOL g_calm = NO;
static double g_since_key = 1000.0;
static NSString *check_home(void) { return g_home; }
static double check_since_key(void) { return g_since_key; }
static NSPasteboard *check_board(void) {
    static NSPasteboard *board = nil;
    return board ?: (board = [NSPasteboard pasteboardWithUniqueName]);
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"
@implementation NSPasteboard (Check)
+ (NSPasteboard *)pasteboardForCheck { return check_board(); }
@end
@implementation NSEvent (Check)
+ (NSPoint)mouseLocation { return g_mouse; }
+ (NSEventModifierFlags)modifierFlags { return g_flags; }
@end
@implementation NSWorkspace (Check)
- (BOOL)accessibilityDisplayShouldReduceMotion { return g_calm; }
@end
@implementation RecordPanel (Check)
- (void)makeKeyAndOrderFront:(id)sender {
    (void)sender;
    self.alphaValue = 0.0;
    self.ignoresMouseEvents = YES;
    [self orderFrontRegardless];
}
@end
#pragma clang diagnostic pop

BOOL g_cartridge_answer = NO;
void bc_announce(NSWindow *from, NSString *words) { (void)from; g_said = words; }
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
NSString *bc_screen_refusal(BOOL allowed) { return allowed ? nil : @"no"; }
void bc_cartridge_news(const char *name, NSString *news) { (void)name; g_news = news; }
bc_card_t bc_card(CGFloat width, CGFloat height) {
    NSPanel *window = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, height) styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel) backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.ignoresMouseEvents = YES;
    window.backgroundColor = [NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1];
    window.contentView.wantsLayer = YES;
    NSTextField *label = [NSTextField labelWithString:@""];
    [window.contentView addSubview:label];
    return (bc_card_t){ .window = window, .label = label };
}

static int g_failed = 0;
static void check(BOOL ok, const char *what) {
    printf("%s: %s\n", ok ? "ok" : "FAILED", what);
    g_failed += !ok;
}
static void run(double secs) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]]; }
static BOOL until(BOOL (^done)(void), double most) {
    for (double t = 0; t < most && !done(); t += 0.02) run(0.02);
    return done();
}
static BOOL idle(void) { return until(^{ return (BOOL)(g_record_state == RECORD_IDLE); }, 15); }
static BOOL going(void) { return until(^{ return (BOOL)(g_record_state == RECORD_ON); }, 8); }
static NSEvent *mouse(NSEventType type, CGFloat x, CGFloat y) {
    return [NSEvent mouseEventWithType:type location:NSMakePoint(x, y) modifierFlags:0 timestamp:0 windowNumber:g_record_panel.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}
static void drag(CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    [g_record_panel mouseDown:mouse(NSEventTypeLeftMouseDown, x0, y0)];
    [g_record_panel mouseDragged:mouse(NSEventTypeLeftMouseDragged, x1, y1)];
    [g_record_panel mouseUp:mouse(NSEventTypeLeftMouseUp, x1, y1)];
}
static void key(unsigned short code) {
    [g_record_panel keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:g_record_panel.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:code]];
}
static void circle(NSPoint mid, CGFloat rx, CGFloat ry, double secs, double turns) {
    double began = CACurrentMediaTime(), t = 0;
    while ((t = CACurrentMediaTime() - began) < secs) {
        double a = t / secs * 2 * M_PI * turns;
        g_mouse = NSMakePoint(mid.x + rx * cos(a), mid.y + ry * sin(a));
        run(0.008);
    }
}

static NSString *copied(void) { return [check_board() stringForType:NSPasteboardTypeString]; }
static NSArray<NSString *> *folders(void) {
    return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:record_home() error:nil] sortedArrayUsingSelector:@selector(compare:)] ?: @[];
}
static NSString *newest(void) { return [record_home() stringByAppendingPathComponent:folders().lastObject ?: @""]; }
static NSArray<NSString *> *pictures(NSString *folder) {
    NSArray *all = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] sortedArrayUsingSelector:@selector(compare:)];
    return [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self ENDSWITH '.jpg'"]];
}
static int count(NSString *path, BOOL (^is)(double r, double g, double b)) {
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:path]];
    int n = 0;
    for (NSInteger y = 0; y < rep.pixelsHigh; y += 2) for (NSInteger x = 0; x < rep.pixelsWide; x += 2) {
        NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        n += is(c.redComponent, c.greenComponent, c.blueComponent);
    }
    return n;
}
static int reds(NSString *path) { return count(path, ^BOOL(double r, double g, double b) { return r > 0.8 && g < 0.55 && b < 0.6; }); }
static int greens(NSString *path) { return count(path, ^BOOL(double r, double g, double b) { return g > 0.85 && r < 0.3 && b < 0.3; }); }

static NSWindow *test_window(NSScreen *screen, NSSize size) {
    NSRect room = screen.visibleFrame;
    NSPanel *w = [[NSPanel alloc] initWithContentRect:NSMakeRect(floor(NSMidX(room) - size.width / 2), floor(NSMidY(room) - size.height / 2), size.width, size.height)
        styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel) backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    w.level = NSScreenSaverWindowLevel - 1;
    w.hidesOnDeactivate = NO;
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary;
    w.ignoresMouseEvents = YES;
    w.backgroundColor = NSColor.whiteColor;
    NSString *lines = @"Weekly plan\n\nMonday      Paint the fence\nTuesday     Buy oat milk\nWednesday   Call the plumber\nThursday    Water the tomatoes\nFriday      Bake bread";
    for (int side = 0; side < 2; side++) {
        NSView *half = [[NSView alloc] initWithFrame:NSMakeRect(side * size.width / 2, 0, size.width / 2, size.height)];
        half.wantsLayer = YES;
        half.layer.backgroundColor = (side ? [NSColor colorWithWhite:0.11 alpha:1] : NSColor.whiteColor).CGColor;
        NSTextField *t = [NSTextField labelWithString:lines];
        t.font = [NSFont monospacedSystemFontOfSize:14 weight:NSFontWeightRegular];
        t.textColor = side ? NSColor.whiteColor : NSColor.blackColor;
        t.frame = NSMakeRect(28, size.height - 190, size.width / 2 - 40, 160);
        [half addSubview:t];
        [w.contentView addSubview:half];
    }
    [w orderFrontRegardless];
    return w;
}

static BOOL is_ours(NSWindow *w) {
    NSArray *shown = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    CGRect mine = CGRectNull;
    for (NSDictionary *each in shown) {
        CGRect box;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)each[(id)kCGWindowBounds], &box);
        if ([each[(id)kCGWindowNumber] integerValue] == w.windowNumber) mine = box;
    }
    BOOL clear = !CGRectIsNull(mine) && w.isOnActiveSpace;
    for (NSDictionary *each in shown) {
        CGRect box;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)each[(id)kCGWindowBounds], &box);
        if ([each[(id)kCGWindowNumber] integerValue] == w.windowNumber) break;
        BOOL dot = box.size.width <= 64 && box.size.height <= 64;
        BOOL fine = dot || [each[(id)kCGWindowOwnerPID] intValue] == getpid() || !CGRectIntersectsRect(box, mine) || [each[(id)kCGWindowAlpha] doubleValue] == 0;
        if (!fine) printf("in front: %s, %.0f by %.0f\n", [each[(id)kCGWindowOwnerName] UTF8String], box.size.width, box.size.height);
        clear = clear && fine;
    }
    return clear;
}

static void only_ours(NSWindow *w) {
    run(0.3);
    BOOL clear = is_ours(w);
    if (!clear && getenv("RECORD_CHECK_NOTHING_PRIVATE") != NULL) {
        printf("carrying on, because this Mac shows nothing private\n");
    } else if (!clear) {
        printf("FAILED: the test window is not in front, so nothing was recorded\n");
        exit(1);
    }
}

static BOOL tidy(void) {
    BOOL glow = NO;
    for (NSWindow *each in NSApp.windows) glow = glow || (each.isVisible && NSEqualRects(each.frame, NSScreen.mainScreen.frame) && each.level >= NSScreenSaverWindowLevel);
    return g_record_state == RECORD_IDLE && g_record_time.window == nil && g_record_over == nil && g_record_link == nil && !glow;
}

static IMP silence(SEL name) {
    return method_setImplementation(class_getInstanceMethod(RecordWatcher.class, name), imp_implementationWithBlock(^(id self, id output) { (void)self, (void)output; }));
}
static void unsilence(SEL name, IMP before) { method_setImplementation(class_getInstanceMethod(RecordWatcher.class, name), before); }

static BOOL was_running(SCStream *stream) {
    __block int answer = -1;
    [stream stopCaptureWithCompletionHandler:^(NSError *error) { answer = error == nil; }];
    until(^{ return (BOOL)(answer >= 0); }, 5);
    printf("stopping it again: %s\n", answer < 0 ? "no answer" : answer ? "it was still running" : "it had already stopped");
    return answer != 0;
}

static void cut_off(NSWindow *w, NSPoint o, NSSize size) {
    SEL finish = @selector(recordingOutputDidFinishRecording:), begin = @selector(recordingOutputDidStartRecording:);
    enum { TOLD, NEVER_TOLD, BROKEN, GONE, WAYS };
    const char *ways[] = {"the recording is told it ended", "the recording is never told", "the file is broken", "the file is gone"};
    for (int code = -3817; code >= -3821; code -= 4) for (int way = 0; way < WAYS; way++) {
        only_ours(w);
        run(1.1);
        [check_board() clearContents];
        [check_board() setString:@"before" forType:NSPasteboardTypeString];
        NSUInteger had = folders().count;
        g_wait_secs = 1.5;
        IMP real = way == TOLD ? NULL : silence(finish);
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        g_flags = NSEventModifierFlagShift;
        run(1.0);
        NSString *folder = g_record_folder, *video = record_video(folder);
        SCStream *stream = g_record_stream;
        RecordWatcher *watcher = g_record_watcher;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            [watcher stream:stream didStopWithError:[NSError errorWithDomain:@"com.apple.ScreenCaptureKit.SCStreamErrorDomain" code:code userInfo:nil]];
        });
        run(0.2);
        BOOL calm = g_record_over == nil && g_record_link == nil;
        g_flags = 0;
        if (way >= BROKEN) run(0.7);
        if (way == BROKEN) truncate(record_draft(folder).fileSystemRepresentation, 40);
        if (way == GONE) unlink(record_draft(folder).fileSystemRepresentation);
        BOOL ended = idle();
        if (real != NULL) unsilence(finish, real);
        BOOL right = NO, kept = [copied() isEqualToString:@"before"], there = [NSFileManager.defaultManager fileExistsAtPath:folder];
        if (way <= NEVER_TOLD) right = [g_said hasPrefix:@"The recording stopped early. Copied"] && [copied() containsString:record_quote(video)] && pictures(folder).count > 0 && [g_news containsString:video];
        if (way == BROKEN) right = [g_said containsString:@"cut off"] && kept && there && ![g_news containsString:folder] && access([folder stringByAppendingPathComponent:@"unfinished.mp4"].fileSystemRepresentation, R_OK) == 0;
        if (way == GONE) right = [g_said hasPrefix:@"Nothing was recorded"] && kept && !there && folders().count == had;
        char what[160];
        snprintf(what, sizeof what, "macOS stops it (%d) and %s: the glow stops at once, and it ends honestly", code, ways[way]);
        check(calm && ended && right && tidy(), what);
        if (!right) printf("  said: %s\n", g_said.UTF8String);
    }

    only_ours(w);
    IMP real = silence(begin);
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    SCStream *stream = nil;
    for (int i = 0; i < 100 && stream == nil; i++) { run(0.01); stream = g_record_stream; }
    BOOL ended = idle();
    unsilence(begin, real);
    run(1.0);
    check(stream != nil && ended && tidy() && !was_running(stream), "a recording that never reports starting is given up, and capture stops");

    g_record_state = RECORD_STARTING;
    g_record_watcher = [[RecordWatcher alloc] init];
    g_record_watcher->closed = dispatch_semaphore_create(0);
    g_record_hurry = NO;
    NSUInteger had = folders().count;
    record_run(nil, 0, (record_box_t){0, 0, 100, 100}, 2.0, 0);
    check([g_said containsString:@"could not start"] && tidy() && folders().count == had, "when macOS shows it nothing, it says it could not start and leaves no folder");

    g_wait_secs = 10.0;
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    BOOL again = going();
    run(0.6);
    record_begin();
    check(again && idle() && [g_said hasPrefix:@"Copied"] && tidy(), "the next recording works after all of that");
}

static void safety(NSWindow *w, NSPoint o, NSSize size) {
    NSNotificationCenter *mac = NSWorkspace.sharedWorkspace.notificationCenter;
    NSArray *names = @[ NSWorkspaceWillSleepNotification, NSWorkspaceScreensDidSleepNotification, NSWorkspaceSessionDidResignActiveNotification, @"com.apple.screenIsLocked", NSApplicationDidChangeScreenParametersNotification ];
    for (NSString *name in names) {
        BOOL locked = [name isEqualToString:@"com.apple.screenIsLocked"], moved = name == names.lastObject;
        if (locked && getenv("RECORD_CHECK_NOTHING_PRIVATE") == NULL) continue;
        only_ours(w);
        run(1.1);
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        run(0.5);
        NSNotificationCenter *from = locked ? NSDistributedNotificationCenter.defaultCenter : moved ? NSNotificationCenter.defaultCenter : mac;
        BOOL steady = YES;
        if (moved) {
            [from postNotificationName:name object:nil];
            steady = g_record_state == RECORD_ON;
            g_record_watcher->bounds.size.width += 10;
        }
        [from postNotificationName:name object:nil];
        BOOL stopped = until(^{ return (BOOL)(g_record_state == RECORD_SAVING); }, 2);
        BOOL ended = idle();
        char what[200];
        snprintf(what, sizeof what, "it stops and saves on %s", name.UTF8String);
        check(steady && stopped && ended && tidy() && [g_said hasPrefix:moved ? @"Stopped because the display changed. Copied" : @"Stopped because the screen was locked or asleep. Copied"], what);
    }

    only_ours(w);
    run(1.1);
    NSUInteger had = folders().count;
    Method start = class_getInstanceMethod(NSClassFromString(@"SCStream"), @selector(startCaptureWithCompletionHandler:));
    __block BOOL late = NO;
    __block SCStream *stream = nil;
    __block IMP real = NULL;
    real = method_setImplementation(start, imp_implementationWithBlock(^(SCStream *self, void (^done)(NSError *)) {
        stream = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            ((void (*)(id, SEL, id))real)(self, @selector(startCaptureWithCompletionHandler:), ^(NSError *error) {
                late = error == nil;
                done(error);
            });
        });
    }));
    g_wait_secs = 1.5;
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    BOOL gave_up = idle() && tidy();
    until(^{ return late; }, 6);
    run(1.5);
    method_setImplementation(start, real);
    check(gave_up && late && !was_running(stream) && folders().count == had, "a capture that starts after Claret gave up is stopped at once");
    g_wait_secs = 10.0;

    run(1.1);
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    going();
    run(0.5);
    SCStream *running = g_record_stream;
    BOOL first = was_running(running), second = was_running(running);
    check(first && !second && idle(), "this check can tell a running capture from a stopped one");

    run(1.1);
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    BOOL waiting = g_record_time.window.isVisible && [g_record_time.label.stringValue isEqualToString:@"Starting"];
    double asked = CACurrentMediaTime();
    [g_record_watcher stream:(id)g_record_watcher didStopWithError:[NSError errorWithDomain:@"x" code:1 userInfo:nil]];
    check(waiting && idle() && CACurrentMediaTime() - asked < 5 && tidy() && [g_said hasPrefix:@"Nothing was recorded"], "it says Starting until it records, and a failed start ends at once");

    run(1.1);
    only_ours(w);
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    going();
    BOOL everywhere = (g_record_time.window.collectionBehavior & NSWindowCollectionBehaviorStationary) != 0 && g_record_over.level > NSScreenSaverWindowLevel && g_record_time.window.level > g_record_over.level;
    run(1.0);
    NSString *folder = g_record_folder;
    BOOL draft = access(record_draft(folder).fileSystemRepresentation, R_OK) == 0 && access(record_video(folder).fileSystemRepresentation, F_OK) != 0;
    double before = CACurrentMediaTime();
    record_quit();
    double took = CACurrentMediaTime() - before;
    BOOL kept = access(record_video(folder).fileSystemRepresentation, R_OK) == 0 && access(record_draft(folder).fileSystemRepresentation, F_OK) != 0;
    AVURLAsset *asset = [NSClassFromString(@"AVURLAsset") URLAssetWithURL:[NSURL fileURLWithPath:record_video(folder)] options:nil];
    double length = asset.duration.timescale > 0 ? (double)asset.duration.value / asset.duration.timescale : 0;
    printf("quitting took %.2f s and kept %.2f s of video\n", took, length);
    check(everywhere, "the timer shows on every space, above the glow, and the glow is above mark");
    check(draft, "until it is finished the video is called unfinished");
    check(kept && took < 2.9 && length > 0.5, "quitting while recording saves a video that plays, without a long wait");
    idle();

    NSString *crashed = [record_home() stringByAppendingPathComponent:@"9999-01-01 00.00.00"];
    [NSFileManager.defaultManager createDirectoryAtPath:crashed withIntermediateDirectories:YES attributes:nil error:nil];
    [NSData.data writeToFile:record_draft(crashed) atomically:NO];
    record_tell();
    check(![g_news containsString:@"9999"] && [g_news containsString:folder.lastPathComponent], "a video left by a crash is never offered as the latest");
    [NSFileManager.defaultManager removeItemAtPath:crashed error:nil];
}

enum { CLOCK_BITS = 20, CLOCK_CELL = 24 };
static double g_clock_zero = 0.0;
static double ms(double at) { return (at - g_clock_zero) * 1000.0; }

static NSTimer *clock_in(NSWindow *w) {
    NSView *strip = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, w.frame.size.width, CLOCK_CELL)];
    strip.wantsLayer = YES;
    strip.layer.backgroundColor = NSColor.blackColor.CGColor;
    [w.contentView addSubview:strip];
    NSMutableArray<CALayer *> *cells = [NSMutableArray array];
    for (int i = 0; i < CLOCK_BITS; i++) {
        CALayer *cell = [CALayer layer];
        cell.frame = CGRectMake(i * CLOCK_CELL, 0, CLOCK_CELL, CLOCK_CELL);
        [strip.layer addSublayer:cell];
        [cells addObject:cell];
    }
    g_clock_zero = CACurrentMediaTime();
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.004 repeats:YES block:^(NSTimer *t) {
        (void)t;
        int now = (int)ms(CACurrentMediaTime());
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        for (int i = 0; i < CLOCK_BITS; i++) cells[(NSUInteger)i].backgroundColor = (now >> i & 1 ? NSColor.whiteColor : NSColor.blackColor).CGColor;
        [CATransaction commit];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    return timer;
}

static int clock_read(CMSampleBufferRef sample, CGFloat width) {
    CVPixelBufferRef px = CMSampleBufferGetImageBuffer(sample);
    CVPixelBufferLockBaseAddress(px, kCVPixelBufferLock_ReadOnly);
    double cell = CLOCK_CELL * (double)CVPixelBufferGetWidth(px) / width;
    const uint8_t *row = (const uint8_t *)CVPixelBufferGetBaseAddress(px) + (CVPixelBufferGetHeight(px) - (size_t)(cell / 2)) * CVPixelBufferGetBytesPerRow(px);
    int out = 0;
    for (int i = 0; i < CLOCK_BITS; i++) out |= (row[(size_t)((i + 0.5) * cell) * 4 + 1] > 128) << i;
    CVPixelBufferUnlockBaseAddress(px, kCVPixelBufferLock_ReadOnly);
    return out;
}

static double film(NSString *video, CGFloat width, double *length, double *worst) {
    AVURLAsset *asset = [NSClassFromString(@"AVURLAsset") URLAssetWithURL:[NSURL fileURLWithPath:video] options:nil];
    AVAssetReader *reader = [[NSClassFromString(@"AVAssetReader") alloc] initWithAsset:asset error:nil];
    AVAssetReaderTrackOutput *track = [NSClassFromString(@"AVAssetReaderTrackOutput") assetReaderTrackOutputWithTrack:[asset tracksWithMediaType:@"vide"].firstObject outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA) }];
    [reader addOutput:track];
    [reader startReading];
    double zero = 0;
    *length = (double)asset.duration.value / asset.duration.timescale;
    *worst = 0;
    printf("  frames as time in the file -> time on the screen, from the first one:");
    for (CMSampleBufferRef each; (each = [track copyNextSampleBuffer]) != NULL; CFRelease(each)) {
        CMTime at = CMSampleBufferGetPresentationTimeStamp(each);
        double time = (double)at.value / at.timescale, seen = g_clock_zero + clock_read(each, width) / 1000.0;
        zero = zero > 0 ? zero : seen;
        *worst = fmax(*worst, fabs(seen - zero - time));
        printf(" %.0f->%.0f", time * 1000, (seen - zero) * 1000);
    }
    printf("\n");
    return zero;
}

static void start_times(NSWindow *w, NSPoint o, NSSize size) {
    NSTimer *timer = clock_in(w);
    SEL start = @selector(startCaptureWithCompletionHandler:), stop = @selector(stopCaptureWithCompletionHandler:), begin = @selector(recordingOutputDidStartRecording:);
    [[NSBundle bundleWithPath:@"/System/Library/Frameworks/ScreenCaptureKit.framework"] load];
    Method starts = class_getInstanceMethod(NSClassFromString(@"SCStream"), start), stops = class_getInstanceMethod(NSClassFromString(@"SCStream"), stop);
    __block double asked = 0, ended = 0;
    __block BOOL shown = NO;
    __block IMP real_start = NULL, real_stop = NULL;
    real_start = method_setImplementation(starts, imp_implementationWithBlock(^(SCStream *self, void (^done)(NSError *)) {
        shown = g_record_time.window.isVisible && [g_record_time.label.stringValue isEqualToString:@"0:00"];
        [timer fire];
        [CATransaction flush];
        asked = CACurrentMediaTime();
        ((void (*)(id, SEL, id))real_start)(self, start, done);
    }));
    real_stop = method_setImplementation(stops, imp_implementationWithBlock(^(SCStream *self, void (^done)(NSError *)) {
        ((void (*)(id, SEL, id))real_stop)(self, stop, ^(NSError *error) {
            if (error == nil) ended = CACurrentMediaTime();
            if (done != nil) done(error);
        });
    }));
    double length = 0, worst = 0;
    for (int turn = 1; turn <= 2; turn++) {
        only_ours(w);
        ended = 0;
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        double began = g_record_began;
        run(1.5);
        NSString *video = record_video(g_record_folder);
        double stopped = CACurrentMediaTime();
        RecordWatcher *watcher = g_record_watcher;
        record_stop(nil);
        idle();
        until(^{ return (BOOL)(ended > 0); }, 5);
        printf("start %d\n", turn);
        double zero = film(video, size.width, &length, &worst), over = zero + length;
        printf("  from the first frame: capture asked for %.0f, told it began %.0f, stop asked for %.0f, stop done %.0f, file ends %.0f\n", (asked - zero) * 1000, (began - zero) * 1000, (stopped - zero) * 1000, (ended - zero) * 1000, length * 1000);
        check(zero > 0 && shown && zero >= asked - 0.1, turn == 1 ? "nothing in the first video is from before the timer showed it was recording" : "nor in the second");
        printf("  Claret took the first frame to be from %.0f\n", (watcher->first - zero) * 1000);
        check(watcher->first > 0 && fabs(watcher->first - zero) < 0.1, "Claret knows when the first frame of the file was on the screen");
        check(worst < 0.2 && ended > 0 && over >= stopped - 0.25 && over <= ended + 0.1, turn == 1 ? "the first video runs at the right speed, up to the stop and no later than capture ended" : "and so does the second");
        run(1.1);
    }
    method_setImplementation(starts, real_start);
    method_setImplementation(stops, real_stop);

    only_ours(w);
    __block IMP real_begin = NULL;
    Method begins = class_getInstanceMethod(RecordWatcher.class, begin);
    real_begin = method_setImplementation(begins, imp_implementationWithBlock(^(id self, id output) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 900 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            ((void (*)(id, SEL, id))real_begin)(self, begin, output);
        });
    }));
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    going();
    run(0.2);
    double from[2], to[2];
    NSPoint mid = NSMakePoint(w.frame.origin.x + 150, w.frame.origin.y + size.height - 97);
    for (int i = 0; i < 2; i++) {
        from[i] = CACurrentMediaTime();
        g_flags = NSEventModifierFlagShift;
        circle(mid, 100, 20, 0.8, 1);
        g_flags = 0;
        to[i] = CACurrentMediaTime();
        run(i == 0 ? 0.4 : 2.3);
    }
    NSString *video = record_video(g_record_folder), *folder = g_record_folder;
    record_stop(nil);
    idle();
    method_setImplementation(begins, real_begin);
    printf("told 0.9 s late\n");
    double zero = film(video, size.width, &length, &worst);
    int right = 0;
    for (int i = 0; i < 2; i++) {
        double want = (from[i] + to[i]) / 2 - zero;
        BOOL found = NO;
        printf("  a glow in the middle at %.2f s:", want);
        for (NSString *p in pictures(folder)) {
            int minutes = 0;
            double secs = 0;
            sscanf(p.UTF8String, "frame-%*d-%dm%lfs", &minutes, &secs);
            int red = reds([folder stringByAppendingPathComponent:p]);
            printf(" %.1f s red %d,", minutes * 60 + secs, red);
            found = found || (fabs(minutes * 60 + secs - want) <= 0.25 && red > 60);
        }
        printf("\n");
        right += found;
    }
    check(zero > 0 && right == 2, "when macOS says it began 0.9 s late, there is still a picture of each glow");
    run(1.1);
    [timer invalidate];
    [w.contentView.subviews.lastObject removeFromSuperview];
    [NSFileManager.defaultManager removeItemAtPath:record_home() error:nil];
}

static void access_checks(void) {
    g_allowed = NO;
    record_start(@"launch");
    record_start(@"");
    check(g_asked == 0 && [g_news hasPrefix:@"no"], "without permission it says so, and asks for nothing by itself");
    record_start(@"on");
    check(g_asked == 1, "it asks for permission only when it is turned on");
    g_old = YES;
    record_start(@"on");
    record_begin();
    check(g_asked == 1 && g_record_state == RECORD_IDLE && g_record_panel == nil && [g_news hasPrefix:@"old"] && [g_said containsString:@"macOS 15 or later"], "before macOS 15 it says what it needs, and does not ask for permission");
    g_old = NO;
    g_allowed = YES;
    record_start(@"off");
    check(g_record_key == NULL && g_record_card.window == nil, "turning it off gives the shortcut back and takes its words away");
}

@interface QuitStream : NSObject
@end
@implementation QuitStream
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))done {
    RecordWatcher *watcher = g_record_watcher;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [watcher recordingOutputDidFinishRecording:(id)self];
        if (done != nil) done(nil);
    });
}
@end

static void write_frameless(NSString *path) {
    uint8_t bytes[136] = {0, 0, 0, 20, 'f', 't', 'y', 'p', 'm', 'p', '4', '2', 0, 0, 0, 0, 'i', 's', 'o', 'm', 0, 0, 0, 116, 'm', 'o', 'o', 'v', 0, 0, 0, 108, 'm', 'v', 'h', 'd'};
    bytes[50] = 2, bytes[51] = 88;
    bytes[57] = 1, bytes[60] = 1;
    bytes[73] = 1, bytes[89] = 1, bytes[104] = 64, bytes[135] = 2;
    [[NSData dataWithBytes:bytes length:sizeof bytes] writeToFile:path atomically:NO];
}

static BOOL write_short(NSString *path) {
    [[NSBundle bundleWithPath:@"/System/Library/Frameworks/AVFoundation.framework"] load];
    AVAssetWriter *writer = [[NSClassFromString(@"AVAssetWriter") alloc] initWithURL:[NSURL fileURLWithPath:path] fileType:@"public.mpeg-4" error:nil];
    AVAssetWriterInput *input = [[NSClassFromString(@"AVAssetWriterInput") alloc] initWithMediaType:@"vide" outputSettings:@{ @"AVVideoCodecKey" : @"avc1", @"AVVideoWidthKey" : @320, @"AVVideoHeightKey" : @240 }];
    AVAssetWriterInputPixelBufferAdaptor *into = [[NSClassFromString(@"AVAssetWriterInputPixelBufferAdaptor") alloc] initWithAssetWriterInput:input sourcePixelBufferAttributes:nil];
    [writer addInput:input];
    [writer startWriting];
    [writer startSessionAtSourceTime:(CMTime){ .value = 0, .timescale = 12, .flags = kCMTimeFlags_Valid }];
    CVPixelBufferRef px = NULL;
    CVPixelBufferCreate(NULL, 320, 240, kCVPixelFormatType_32BGRA, NULL, &px);
    BOOL fine = px != NULL && until(^{ return input.readyForMoreMediaData; }, 5) && [into appendPixelBuffer:px withPresentationTime:(CMTime){ .value = 0, .timescale = 12, .flags = kCMTimeFlags_Valid }];
    CVPixelBufferRelease(px);
    [input markAsFinished];
    [writer endSessionAtSourceTime:(CMTime){ .value = 1, .timescale = 12, .flags = kCMTimeFlags_Valid }];
    __block BOOL done = NO;
    [writer finishWritingWithCompletionHandler:^{ done = YES; }];
    return until(^{ return done; }, 10) && fine && writer.status == AVAssetWriterStatusCompleted;
}

static void quit_checks(void) {
    struct { record_state_t state; BOOL good; double ran; const char *what; } cases[] = {
        {RECORD_STARTING, NO, 0, "quitting while it starts throws away a finished video without a frame"},
        {RECORD_ON, NO, 0, "and so does quitting just after it started"},
        {RECORD_STARTING, YES, 0, "quitting while it starts keeps a video of a single frame"},
        {RECORD_ON, YES, 0, "and so does quitting just after it started"},
        {RECORD_ON, NO, 60, "a long recording that cannot be read is left as unfinished, not thrown away"},
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        NSString *folder = [record_home() stringByAppendingPathComponent:[NSString stringWithFormat:@"quit %zu", i]];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        BOOL made = YES;
        if (cases[i].good) made = write_short(record_draft(folder));
        else write_frameless(record_draft(folder));
        g_record_folder = folder;
        g_record_watcher = [[RecordWatcher alloc] init];
        g_record_watcher->closed = dispatch_semaphore_create(0);
        g_record_watcher->draft = record_draft(folder);
        g_record_stream = (id)[[QuitStream alloc] init];
        g_record_done = NO;
        g_record_state = cases[i].state;
        g_record_began = CACurrentMediaTime() - cases[i].ran;
        double asked = CACurrentMediaTime();
        record_quit();
        double took = CACurrentMediaTime() - asked;
        BOOL there = [NSFileManager.defaultManager fileExistsAtPath:folder], kept = access(record_video(folder).fileSystemRepresentation, R_OK) == 0, draft = access(record_draft(folder).fileSystemRepresentation, R_OK) == 0;
        double length = kept ? record_length(record_asset(record_video(folder))) : 0;
        printf("quit %zu took %.2f s: folder %d, video %d of %.2f s, unfinished %d\n", i, took, there, kept, length, draft);
        BOOL right = cases[i].good ? kept && length > 0 && !draft : cases[i].ran > 0 ? !kept && draft : !there;
        check(made && g_record_watcher->finished && g_record_watcher->first == 0 && took < 0.9 && right, cases[i].what);
        record_end(@"", 0.1);
    }
    run(0.3);
    [NSFileManager.defaultManager removeItemAtPath:record_home() error:nil];
}

static void stop_at_once(NSWindow *w, NSPoint o, NSSize size) {
    SEL start = @selector(startCaptureWithCompletionHandler:), stop = @selector(stopCaptureWithCompletionHandler:), begin = @selector(recordingOutputDidStartRecording:);
    Method starts = class_getInstanceMethod(NSClassFromString(@"SCStream"), start), stops = class_getInstanceMethod(NSClassFromString(@"SCStream"), stop), begins = class_getInstanceMethod(RecordWatcher.class, begin);
    __block double running = 0, halted = 0;
    __block BOOL late = NO, refused = NO;
    __block IMP real_start = NULL, real_stop = NULL, real_begin = NULL;
    real_start = method_setImplementation(starts, imp_implementationWithBlock(^(SCStream *self, void (^done)(NSError *)) {
        ((void (*)(id, SEL, id))real_start)(self, start, ^(NSError *error) {
            running = CACurrentMediaTime();
            refused = error != nil;
            done(error);
        });
    }));
    real_stop = method_setImplementation(stops, imp_implementationWithBlock(^(SCStream *self, void (^done)(NSError *)) {
        BOOL ran = running > 0;
        ((void (*)(id, SEL, id))real_stop)(self, stop, ^(NSError *error) {
            BOOL already = ran && error.code == -3808;
            if ((error == nil || already) && halted == 0) {
                halted = CACurrentMediaTime();
                if (already) printf("macOS had already ended this capture by itself\n");
            }
            if (done != nil) done(error);
        });
    }));
    real_begin = method_setImplementation(begins, imp_implementationWithBlock(^(id self, id output) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, late ? 1500 * NSEC_PER_MSEC : 0), dispatch_get_main_queue(), ^{
            ((void (*)(id, SEL, id))real_begin)(self, begin, output);
        });
    }));
    enum { ASKED, ASKED_LATE, RUNNING_LATE, OFF_LATE, QUIT, QUIT_LATE, TIMES };
    const char *times[] = {"right after capture is asked for", "then, when macOS reports the start late", "once it captures, before macOS reports the start", "by turning it off", "by quitting", "by quitting, when macOS reports the start late"};
    for (int time = 0; time < TIMES; time++) {
        only_ours(w);
        run(1.1);
        [check_board() clearContents];
        [check_board() setString:@"before" forType:NSPasteboardTypeString];
        running = halted = 0;
        refused = NO;
        late = time != ASKED && time != QUIT;
        record_start(@"on");
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        for (int i = 0; i < 1000 && g_record_stream == nil; i++) run(0.002);
        BOOL starting = g_record_stream != nil && g_record_state == RECORD_STARTING;
        if (time == RUNNING_LATE) {
            until(^{ return (BOOL)(running > 0); }, 5);
            run(0.1);
            starting = starting && g_record_state == RECORD_STARTING;
        }
        NSString *folder = g_record_folder, *video = record_video(folder);
        SCStream *stream = g_record_stream;
        double asked = CACurrentMediaTime();
        if (time >= QUIT) {
            record_quit();
        } else if (time == OFF_LATE) {
            record_start(@"off");
        } else {
            record_stop(nil);
        }
        double took = CACurrentMediaTime() - asked;
        BOOL ended = took < 2.0, quits = time >= QUIT;
        BOOL draft = quits && access(record_draft(folder).fileSystemRepresentation, F_OK) == 0;
        if (!quits) {
            ended = idle();
            took = CACurrentMediaTime() - asked;
            ended = ended && took < 4.0;
        }
        BOOL there = [NSFileManager.defaultManager fileExistsAtPath:folder], saved = access(video.fileSystemRepresentation, R_OK) == 0;
        AVURLAsset *asset = [NSClassFromString(@"AVURLAsset") URLAssetWithURL:[NSURL fileURLWithPath:video] options:nil];
        BOOL right = saved ? asset.duration.value > 0 : !there;
        if (!quits) right = right && (saved ? [copied() containsString:record_quote(video)] : [copied() isEqualToString:@"before"] && [g_said hasPrefix:@"Nothing was recorded"]);
        until(^{ return (BOOL)(halted > 0 || refused); }, 1);
        BOOL prompt = refused || (halted > 0 && halted - fmax(asked, running) < 0.5);
        if (quits) {
            run(0.5);
            right = right && !draft && access(record_draft(folder).fileSystemRepresentation, F_OK) != 0 && (saved || ![NSFileManager.defaultManager fileExistsAtPath:folder]);
        }
        BOOL still = was_running(stream);
        if (quits) record_end(@"", 0.1);
        char what[200];
        snprintf(what, sizeof what, "stopping %s ends capture at once, and leaves a video that plays or nothing", times[time]);
        printf("%s: capture ran from %.2f s, really stopped at %.2f s, over at %.2f s, %s, %.2f s long, said: %s\n", times[time], running - asked, halted - asked, took, saved ? "saved" : "nothing saved", saved ? record_length(asset) : 0.0, g_said.UTF8String);
        check(starting && ended && prompt && right && !still && tidy(), what);
    }
    method_setImplementation(starts, real_start);
    method_setImplementation(stops, real_stop);
    method_setImplementation(begins, real_begin);
    run(1.6);
    record_start(@"on");
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    BOOL again = going();
    run(0.6);
    record_begin();
    check(again && idle() && [g_said hasPrefix:@"Copied"] && tidy(), "and the next recording works");
}

static BOOL turned_off(void) {
    NSWindow *panel = g_record_panel, *over = g_record_over, *pill = g_record_time.window;
    record_start(@"off");
    BOOL told = g_record_state == RECORD_IDLE ? !pill.isVisible : pill.isVisible && [g_record_time.label.stringValue hasPrefix:@"S"];
    return !panel.isVisible && !over.isVisible && told && g_record_panel == nil && g_record_link == nil && g_record_key == NULL && g_record_escape == NULL;
}

static void turn_off(NSWindow *w, NSPoint o, NSSize size) {
    only_ours(w);
    [check_board() clearContents];
    [check_board() setString:@"before" forType:NSPasteboardTypeString];
    NSUInteger had = folders().count;
    record_start(@"on");
    record_start(@"start");
    record_start(@"off");
    run(0.4);
    check(g_record_state == RECORD_IDLE && g_record_panel == nil, "turning it off just after choosing Record opens nothing");
    record_start(@"on");
    record_begin();
    BOOL held = g_record_escape != NULL && g_record_key != NULL;
    check(held && turned_off() && g_record_state == RECORD_IDLE, "turning it off while choosing an area clears the screen and gives the keys back");

    record_start(@"on");
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    BOOL gone = g_record_state == RECORD_STARTING && g_record_stream == nil && turned_off();
    run(1.5);
    check(gone && tidy() && folders().count == had && [copied() isEqualToString:@"before"], "turning it off before the capture begins records nothing");

    run(1.0);
    record_start(@"on");
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    for (int i = 0; i < 400 && g_record_stream == nil; i++) run(0.005);
    gone = g_record_state == RECORD_STARTING && g_record_stream != nil && turned_off();
    BOOL ended = idle();
    check(gone && ended && tidy(), "turning it off while the capture begins ends it, and the timer stays until it has");

    SEL finish = @selector(recordingOutputDidFinishRecording:);
    for (int saving = 0; saving < 2; saving++) {
        only_ours(w);
        run(1.1);
        [check_board() clearContents];
        IMP real = saving ? silence(finish) : NULL;
        g_wait_secs = saving ? 1.5 : 10.0;
        record_start(@"on");
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        held = g_record_escape == NULL;
        g_flags = NSEventModifierFlagShift;
        run(1.0);
        NSString *video = record_video(g_record_folder);
        if (saving) record_stop(nil);
        BOOL right = g_record_state == (saving ? RECORD_SAVING : RECORD_ON);
        gone = turned_off();
        g_flags = 0;
        ended = idle();
        if (saving) unsilence(finish, real);
        check(held && right && gone && ended && tidy() && [copied() containsString:record_quote(video)] && pictures(video.stringByDeletingLastPathComponent).count > 0,
            saving ? "turning it off while saving clears the screen, and still saves it" : "turning it off while recording clears the screen, and saves it");
    }
    g_wait_secs = 10.0;
}

#ifdef CHECK_FULL
static double memory_mb(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &n) == KERN_SUCCESS ? (double)info.phys_footprint / 1e6 : -1.0;
}

static int full_length(NSWindow *w, NSPoint o, NSSize size) {
    NSTextField *words = [NSTextField labelWithString:@""];
    words.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    words.textColor = NSColor.blackColor;
    words.frame = NSMakeRect(28, 20, size.width / 2 - 40, size.height - 220);
    [w.contentView addSubview:words];
    only_ours(w);
    [check_board() clearContents];
    record_begin();
    drag(o.x, o.y, o.x + size.width, o.y + size.height);
    check(going(), "it starts");
    double began = CACurrentMediaTime(), early = 0, most = 0, last = 0;
    int second = -1;
    NSString *folder = g_record_folder;
    while (g_record_state == RECORD_ON && CACurrentMediaTime() - began < 330) {
        double t = CACurrentMediaTime() - began, a = t * 4;
        g_flags = fmod(t, 25) > 20 ? NSEventModifierFlagShift : 0;
        g_mouse = NSMakePoint(w.frame.origin.x + size.width * 0.25 + 100 * cos(a), w.frame.origin.y + size.height - 97 + 24 * sin(a));
        run(0.016);
        if ((int)t == second) continue;
        second = (int)t;
        words.stringValue = [NSString stringWithFormat:@"Second %d\n%@", second, [@"" stringByPaddingToLength:(NSUInteger)(second % 40) * 3 withString:@"oat milk, bread, " startingAtIndex:0]];
        if (!is_ours(w)) {
            printf("FAILED: something came in front at second %d, so this stops and deletes the recording\n", second);
            [g_record_stream stopCaptureWithCompletionHandler:nil];
            run(2);
            [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
            exit(1);
        }
        last = memory_mb();
        if (second == 30) early = last;
        most = fmax(most, last);
        if (second % 30 == 0) { printf("  second %d: %.1f MB of memory\n", second, last); fflush(stdout); }
    }
    double stopped = CACurrentMediaTime();
    g_flags = 0;
    check(g_record_state == RECORD_SAVING && fabs(stopped - began - 300.0) < 1.0, "it stops by itself at 5 minutes");
    check(idle(), "it finishes saving");
    printf("stopped after %.2f s, ready %.2f s later, said: %s\n", stopped - began, CACurrentMediaTime() - stopped, g_said.UTF8String);
    NSString *video = record_video(folder);
    AVURLAsset *asset = [NSClassFromString(@"AVURLAsset") URLAssetWithURL:[NSURL fileURLWithPath:video] options:nil];
    double length = (double)asset.duration.value / asset.duration.timescale;
    struct stat info = {0};
    stat(video.fileSystemRepresentation, &info);
    AVAssetReader *reader = [[NSClassFromString(@"AVAssetReader") alloc] initWithAsset:asset error:nil];
    AVAssetReaderTrackOutput *track = [NSClassFromString(@"AVAssetReaderTrackOutput") assetReaderTrackOutputWithTrack:[asset tracksWithMediaType:@"vide"][0] outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA) }];
    [reader addOutput:track];
    [reader startReading];
    int frames = 0;
    for (CMSampleBufferRef each; (each = [track copyNextSampleBuffer]) != NULL; CFRelease(each)) frames++;
    printf("%.2f s, %d frames, %.2f MB, %.2f MB a minute, memory %.1f MB at 30 s, %.1f at the end, %.1f at most\n", length, frames, info.st_size / 1e6, info.st_size / 1e6 / length * 60, early, last, most);
    check(reader.status == AVAssetReaderStatusCompleted && frames > 1000 && fabs(length - 300.0) < 1.0, "the whole video plays, to the end");
    NSArray *pics = pictures(folder);
    printf("%lu pictures: %s\n", pics.count, [pics componentsJoinedByString:@" "].UTF8String);
    check(pics.count > 10 && pics.count <= RECORD_STILLS, "there are up to 20 pictures");
    BOOL listed = [copied() containsString:record_quote(video)] && [copied() containsString:@"5 min 0 s"] && [g_said hasPrefix:@"Stopped at 5 minutes. Copied"];
    for (NSString *p in pics) listed = listed && [copied() containsString:record_quote([folder stringByAppendingPathComponent:p])];
    check(listed, "the text for the agent names all of them");
    check(last - early < 10.0, "memory stays flat");
    check(tidy(), "nothing is left on the screen");
    return g_failed != 0;
}

#endif

static void pure_checks(void) {
    record_box_t all = record_area(100, 100, 104, 103, 1500, 900);
    check(all.w == 1500 && all.h == 900 && all.x == 0, "a plain click means the whole screen");
    record_box_t a = record_area(400, 300, 100, 500, 1500, 900);
    check(a.x == 100 && a.y == 300 && a.w == 300 && a.h == 200, "a drag in any direction gives the same area");
    a = record_area(1400, 880, 1700, 885, 1500, 900);
    check(a.x == 1400 && a.w == 100 && a.h == 48 && a.y + a.h <= 900, "an area stays on the screen and is never too thin");
    check(record_side(3024, 1964) == 1568 && record_side(1964, 3024) == 1018, "a big screen is made smaller");
    check(record_side(601, 401) == 600 && record_side(401, 601) == 400, "a small area is never made bigger, and sides are even");

    record_box_t room = {0, 0, 1500, 900};
    record_box_t p = record_pill((record_box_t){100, 200, 300, 200}, room, 100, 32);
    check(p.y + p.h < 200 && p.x == 200, "the timer goes under the area");
    p = record_pill((record_box_t){100, 0, 300, 200}, room, 100, 32);
    check(p.y > 200, "or above it when there is no room below");
    p = record_pill((record_box_t){0, 0, 300, 900}, room, 100, 32);
    check(p.x > 300, "or beside it");
    p = record_pill(room, room, 100, 32);
    check(p.x >= 0 && p.y >= 0 && p.x + 100 <= 1500, "and stays on the screen when everything is recorded");

    record_glow_t g = {.last = 10};
    record_glow(&g, true, 100, 10);
    BOOL early = record_glow(&g, true, 100, 10.1);
    record_glow(&g, false, 100, 10.12);
    check(!early && g.shown == 0, "a brief Shift does not flash the glow");
    record_glow(&g, true, 100, 11);
    check(record_glow(&g, true, 100, 11.2) && g.shown > 0, "holding Shift shows it");
    check(!record_glow(&g, true, 0.05, 11.3), "typing a capital letter hides it");
    check(!record_glow(&g, true, 0.2, 11.5), "and it stays hidden until Shift is let go");
    record_glow(&g, false, 1, 12.5);
    check(g.shown == 0, "it fades away after Shift is let go");

    record_still_t out[RECORD_STILLS];
    record_span_t marks[40];
    for (int i = 0; i < 40; i++) marks[i] = (record_span_t){i * 2, i * 2 + 1};
    size_t n = record_stills(NULL, 0, 10, out);
    check(n == 6 && out[0].at == 0 && fabs(out[5].at - 9.9) < 1e-9, "with no glow, pictures are spread from start to end");
    n = record_stills((record_span_t[]){{4, 6}}, 1, 10, out);
    BOOL order = YES, mid = NO;
    for (size_t i = 0; i < n; i++) { order = order && (i == 0 || out[i - 1].at <= out[i].at); mid = mid || (out[i].mark && out[i].at == 5); }
    check(order && mid, "the middle of a glow is always one of them, in time order");
    n = record_stills(marks, 40, 80, out);
    check(n == RECORD_STILLS && out[0].mark && out[19].at > 70, "many glows still give 20 pictures, spread over all of it");
    n = record_stills(NULL, 0, 300, out);
    check(n == RECORD_STILLS, "five minutes gives 20 pictures");
    n = record_stills((record_span_t[]){{9, 30}}, 1, 0.05, out);
    check(n > 0 && out[n - 1].at == 0, "no picture is asked for past the end");
    unsigned char x[64] = {0}, y[64] = {0};
    y[0] = 200, y[1] = 200;
    check(record_alike(x, y, 64), "a moved pointer does not count as a new picture");
    y[2] = 200;
    check(!record_alike(x, y, 64), "a new word does");

    NSString *said = record_prompt(@"/Users/a \"b\"/M\\x/recording.mp4", @[ @"/Users/a b/1.jpg", @"/Users/a b/2.jpg" ], 65.2, YES);
    check([said containsString:@"\"/Users/a b/1.jpg\"\n\"/Users/a b/2.jpg\"\n"] && [said containsString:@"\"/Users/a \\\"b\\\"/M\\\\x/recording.mp4\""], "the copied text quotes paths with spaces and quotes");
    check([said containsString:@"1 min 5 s"] && [said containsString:@"no sound"] && [said containsString:@"red glow"], "it says how long, that it is silent, and what the glow means");
    check(![record_prompt(@"/a", @[], 1, NO) containsString:@"glow"], "it leaves the glow out when it was not used");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        pure_checks();
        NSScreen *screen = NSScreen.mainScreen;
        if (screen == nil) { fprintf(stderr, "no screen\n"); return 2; }
        BOOL whole = argc > 1 && strcmp(argv[1], "--whole") == 0;
        NSString *keep = argc > 1 && !whole ? @(argv[1]) : nil, *keep_whole = whole && argc > 2 ? @(argv[2]) : nil;
        g_home = [@(getenv("TMPDIR") ?: "/tmp") stringByAppendingPathComponent:[NSString stringWithFormat:@"record \"check\" %d", getpid()]];
        [NSFileManager.defaultManager createDirectoryAtPath:g_home withIntermediateDirectories:YES attributes:nil error:nil];
        access_checks();
        quit_checks();
        if (!CGPreflightScreenCaptureAccess()) {
            record_begin();
            check(g_record_state == RECORD_IDLE && [g_said containsString:@"can't see your screen"] && [g_news hasPrefix:@"no"], "without permission it says so and records nothing");
            printf("SKIPPED: real recordings, because this program may not see the screen\n");
            return g_failed != 0;
        }
        NSSize size = NSMakeSize(720, 400);
        NSWindow *w = test_window(screen, size);
#ifdef CHECK_FULL
        [w setFrameOrigin:NSMakePoint(NSMaxX(screen.visibleFrame) - size.width - 8, NSMinY(screen.visibleFrame) + 60)];
#endif
        only_ours(w);
        NSPoint o = NSMakePoint(w.frame.origin.x - screen.frame.origin.x, w.frame.origin.y - screen.frame.origin.y);
        g_mouse = NSMakePoint(NSMidX(w.frame), NSMidY(w.frame));
#ifdef CHECK_FULL
        return full_length(w, o, size);
#endif
        start_times(w, o, size);
        [check_board() clearContents];
        [check_board() setString:@"before" forType:NSPasteboardTypeString];

        record_begin();
        check(g_record_state == RECORD_PICKING && g_record_panel.isVisible && !NSApp.isActive, "it opens without becoming the active app");
        key(kVK_Escape);
        check(g_record_state == RECORD_IDLE && g_record_panel == nil && folders().count == 0 && [copied() isEqualToString:@"before"], "Esc cancels, saves nothing and leaves the clipboard alone");

        record_begin();
        check(g_record_escape != NULL, "Esc is ready even when another app has the keyboard");
        EventRef press = NULL;
        CreateEvent(NULL, kEventClassKeyboard, kEventHotKeyPressed, 0, kEventAttributeNone, &press);
        SetEventParameter(press, kEventParamDirectObject, typeEventHotKeyID, sizeof(EventHotKeyID), &(EventHotKeyID){'RECD', 2});
        record_pressed(NULL, press, NULL);
        ReleaseEvent(press);
        check(g_record_state == RECORD_IDLE && g_record_panel == nil && folders().count == 0, "and it cancels");

        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        check(g_record_escape == NULL, "Esc goes back to other apps once recording starts");
        check(going(), "a drag starts recording that area");
        check(g_record_time.window.isVisible && NSMaxY(g_record_time.window.frame) < NSMinY(w.frame), "the timer sits outside the area");
        check(!NSApp.isActive && g_record_over.ignoresMouseEvents, "clicks still go to the app underneath");
        check([g_news hasPrefix:@"on"], "typing record now offers to stop");
        double began = g_record_began, lag = CACurrentMediaTime() - began;
        g_mouse = NSMakePoint(w.frame.origin.x + 60, w.frame.origin.y + 40);
        run(1.5);
        NSPoint mid = NSMakePoint(w.frame.origin.x + 150, w.frame.origin.y + size.height - 97);
        g_mouse = NSMakePoint(mid.x + 130, mid.y);
        g_flags = NSEventModifierFlagShift;
        circle(mid, 130, 20, 1.8, 1.6);
        g_flags = 0;
        run(1.2);
        mid.x += size.width / 2;
        g_mouse = NSMakePoint(mid.x + 130, mid.y);
        g_flags = NSEventModifierFlagShift;
        circle(mid, 130, 34, 1.8, 1.6);
        g_flags = 0;
        run(2.5);
        double took = CACurrentMediaTime() - began;
        [(RecordPill *)g_record_time.window.contentView.subviews.lastObject mouseDown:mouse(NSEventTypeLeftMouseDown, 5, 5)];
        check(idle(), "clicking the timer stops it");
        NSString *folder = newest(), *video = record_video(folder);
        NSArray<NSString *> *pics = pictures(folder);
        AVURLAsset *asset = [NSClassFromString(@"AVURLAsset") URLAssetWithURL:[NSURL fileURLWithPath:video] options:nil];
        double length = (double)asset.duration.value / asset.duration.timescale;
        printf("the checks above took %.2f s of it\n", lag);
        printf("recorded %.2f s, file says %.2f s, %lu pictures, folder %s\n", took, length, pics.count, folder.UTF8String);
        int glowing = 0, pill = 0;
        for (NSString *p in pics) {
            NSString *path = [folder stringByAppendingPathComponent:p];
            int r = reds(path);
            printf("  %s red %d\n", p.UTF8String, r);
            glowing += r > 60;
            pill += greens(path);
        }
        check(glowing >= 2, "the glow is in the pictures");
        check(pill == 0, "the timer is not");
        struct stat info;
        check(stat(folder.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0700, "only this person can open the folder");
        check([copied() containsString:record_quote([folder stringByAppendingPathComponent:pics[0]])] && [copied() containsString:@"red glow"], "the text for the agent is on the clipboard");
        check([g_news containsString:video] && [g_said containsString:@"Paste it to your agent"], "typing record now offers the video");
        if (keep != nil) [NSFileManager.defaultManager copyItemAtPath:folder toPath:keep error:nil];

        only_ours(w);
        g_calm = YES;
        g_most_secs = 2.0;
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        check(g_record_trail == nil && g_record_ring != nil, "Reduce Motion keeps the ring and drops the trail");
        run(1.0);
        g_flags = NSEventModifierFlagShift;
        run(0.1);
        g_flags = 0;
        run(0.3);
        check(g_record_marks.length == 0, "a brief Shift marks nothing");
        check(idle() && [g_said hasPrefix:@"Stopped at 5 minutes"], "it stops by itself at the limit");
        check(![copied() containsString:@"glow"], "and does not mention a glow that was not used");
        g_calm = NO;
        g_most_secs = 300.0;

        [check_board() clearContents];
        [check_board() setString:@"before" forType:NSPasteboardTypeString];
        NSUInteger had = folders().count;
        run(1.0);
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        run(1.0);
        [g_record_watcher stream:g_record_stream didStopWithError:[NSError errorWithDomain:@"x" code:1 userInfo:nil]];
        [g_record_stream stopCaptureWithCompletionHandler:nil];
        check(idle() && [g_said hasPrefix:@"The recording stopped early"] && folders().count == had + 1, "a screen that goes away still leaves a saved video, and says so");

        only_ours(w);
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        run(0.5);
        RecordWatcher *old = g_record_watcher;
        record_begin();
        idle();
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        going();
        record_closed(old);
        run(0.5);
        check(g_record_watcher != old && g_record_state == RECORD_ON && dispatch_semaphore_wait(g_record_watcher->closed, DISPATCH_TIME_NOW) != 0, "a late end of one recording does not touch the next");
        record_begin();
        idle();

        cut_off(w, o, size);
        turn_off(w, o, size);
        stop_at_once(w, o, size);
        record_start(@"on");
        safety(w, o, size);

        int started = 0;
        for (int i = 0; i < 8; i++) {
            record_begin();
            drag(o.x, o.y, o.x + size.width, o.y + size.height);
            started += going();
            run(0.3);
            record_begin();
            idle();
        }
        check(started == 8, "it starts every time, eight times in a row");

        [check_board() clearContents];
        [check_board() setString:@"before" forType:NSPasteboardTypeString];
        g_home = @"/dev/null";
        record_begin();
        drag(o.x, o.y, o.x + size.width, o.y + size.height);
        check(idle() && [g_said containsString:@"could not make a folder"] && [copied() isEqualToString:@"before"], "a folder that cannot be made is said plainly, and the clipboard is kept");
        g_home = [folder.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent stringByDeletingLastPathComponent];

        if (whole) {
            NSWindow *cover = test_window(screen, screen.frame.size);
            [cover setFrame:screen.frame display:YES];
            only_ours(cover);
            record_begin();
            record_begin();
            check(going(), "the shortcut a second time records the whole screen");
            run(0.8);
            mid = NSMakePoint(NSMinX(screen.frame) + 150, NSMaxY(screen.frame) - 97);
            g_mouse = NSMakePoint(mid.x + 130, mid.y);
            g_flags = NSEventModifierFlagShift;
            circle(mid, 130, 34, 1.5, 1.4);
            g_flags = 0;
            run(1.0);
            NSRect timer = g_record_time.window.frame;
            check(NSContainsRect(screen.frame, timer), "the timer has to sit on top of what is recorded");
            record_begin();
            check(idle(), "and a third time stops it");
            [cover orderOut:nil];
            NSString *f = newest();
            NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:[f stringByAppendingPathComponent:pictures(f)[0]]]];
            check(MAX(rep.pixelsWide, rep.pixelsHigh) == 1568, "its pictures are 1568 pixels on the long side");
            int shown = 0;
            for (NSString *p in pictures(f)) shown += greens([f stringByAppendingPathComponent:p]);
            check(shown == 0, "the timer is on the screen but not in the video");
            if (keep_whole != nil) [NSFileManager.defaultManager copyItemAtPath:f toPath:keep_whole error:nil];
        } else {
            [w orderOut:nil];
        }
    }
    fflush(stdout);
    return g_failed != 0;
}
