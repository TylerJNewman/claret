#import "mac/bc_cartridge.h"
#import "cartridges/record/plan.h"
#import <AVFoundation/AVFoundation.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <dlfcn.h>

#ifndef RECORD_MOST_SECS
#define RECORD_MOST_SECS 300.0
#endif
#ifndef RECORD_WAIT_SECS
#define RECORD_WAIT_SECS 10.0
#endif

enum { RECORD_FPS = 12, RECORD_GRID = 64 };
static const NSWindowCollectionBehavior RECORD_EVERYWHERE = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary;
static const CGFloat RECORD_RING = 24.0;
static const CGFloat RECORD_PILL_W = 100.0;
static const CGFloat RECORD_PILL_H = 32.0;

typedef enum { RECORD_IDLE, RECORD_PICKING, RECORD_STARTING, RECORD_ON, RECORD_SAVING } record_state_t;

typedef struct {
    double x;
    double y;
    double at;
} record_dot_t;

@interface RecordPanel : NSPanel
@end
@interface RecordPill : NSView
@end
@interface RecordWatcher : NSObject {
  @public
    dispatch_semaphore_t closed;
    CGDirectDisplayID display;
    CGRect bounds;
    double first;
    _Atomic BOOL asked;
    BOOL running;
    BOOL early;
    BOOL finished;
    BOOL empty;
    NSString *draft;
}
@end

static record_state_t g_record_state = RECORD_IDLE;
static RecordPanel *g_record_panel = nil;
static CAShapeLayer *g_record_dim = nil;
static CAShapeLayer *g_record_edge = nil;
static CGPoint g_record_from;
static bc_card_t g_record_card;
static bc_card_t g_record_time;
static NSPanel *g_record_over = nil;
static CALayer *g_record_ring = nil;
static CALayer *g_record_trail = nil;
static CADisplayLink *g_record_link = nil;
static record_dot_t g_record_dots[RECORD_TRAIL];
static size_t g_record_dot_count = 0;
static record_glow_t g_record_glow;
static NSMutableData *g_record_marks = nil;
static double g_record_began = 0.0;
static RecordWatcher *g_record_watcher = nil;
static SCStream *g_record_stream = nil;
static SCRecordingOutput *g_record_output = nil;
static NSString *g_record_folder = nil;
static NSString *g_record_note = nil;
static BOOL g_record_hurry = NO;
static BOOL g_record_done = NO;
static EventHotKeyRef g_record_key = NULL;
static EventHotKeyRef g_record_escape = NULL;
static uint64_t g_record_step = 0;
static uint64_t g_record_words = 0;

static void record_go(record_box_t area);
static void record_stop(NSString *note);

static NSString *record_home(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Movies/Claret"];
}

static NSString *record_video(NSString *folder) {
    return [folder stringByAppendingPathComponent:@"recording.mp4"];
}

static NSString *record_draft(NSString *folder) {
    return [folder stringByAppendingPathComponent:@"unfinished.mp4"];
}

static BOOL record_keep(NSString *folder) {
    return rename(record_draft(folder).fileSystemRepresentation, record_video(folder).fileSystemRepresentation) == 0;
}

static BOOL record_too_old(void) {
    return ![NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){15, 0, 0}];
}

static void record_tell(void) {
    NSString *state = g_record_state >= RECORD_STARTING ? @"on" : record_too_old() ? @"old" : bc_screen_refusal(CGPreflightScreenCaptureAccess()) ?: (g_record_key == NULL ? @"busy" : @"ok");
    NSString *home = record_home();
    NSArray<NSString *> *folders = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:home error:nil] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *each in folders.reverseObjectEnumerator) {
        NSString *video = record_video([home stringByAppendingPathComponent:each]);
        if (![g_record_folder.lastPathComponent isEqualToString:each] && access(video.fileSystemRepresentation, R_OK) == 0) {
            state = [state stringByAppendingFormat:@"\t%@", video];
            break;
        }
    }
    bc_cartridge_news("record", state);
}

static void record_hush(void) {
    g_record_words++;
    [g_record_card.window orderOut:nil];
    g_record_card = (bc_card_t){0};
}

static void record_say(NSString *words, NSScreen *screen, double secs) {
    record_hush();
    screen = screen ?: NSScreen.mainScreen;
    g_record_card = bc_card(480.0, 40.0);
    g_record_card.label.stringValue = words;
    g_record_card.label.alignment = NSTextAlignmentCenter;
    g_record_card.label.frame = NSMakeRect(12.0, 11.0, 456.0, 18.0);
    NSPanel *window = g_record_card.window;
    window.level = NSScreenSaverWindowLevel + 1;
    [window setFrameOrigin:NSMakePoint(NSMidX(screen.frame) - 240.0, NSMinY(screen.frame) + 96.0)];
    [window orderFrontRegardless];
    bc_announce(window, words);
    uint64_t mine = g_record_words;
    if (secs > 0.0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(secs * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (mine == g_record_words) {
                record_hush();
            }
        });
    }
}

static BOOL record_hotkey(UInt32 key, UInt32 with, UInt32 number, EventHotKeyRef *ref) {
    return RegisterEventHotKey(key, with, (EventHotKeyID){'RECD', number}, GetApplicationEventTarget(), 0, ref) == noErr;
}

static void record_unhook(EventHotKeyRef *ref) {
    if (*ref != NULL) {
        UnregisterEventHotKey(*ref);
        *ref = NULL;
    }
}

static BOOL record_waits(RecordWatcher *watcher) {
    return watcher == g_record_watcher && g_record_state == RECORD_STARTING;
}

static void record_unpick(void) {
    record_unhook(&g_record_escape);
    RecordPanel *panel = g_record_panel;
    g_record_panel = nil;
    g_record_dim = nil;
    g_record_edge = nil;
    if (panel != nil) {
        record_hush();
        [NSCursor.arrowCursor set];
        [panel orderOut:nil];
        [CATransaction flush];
    }
    if (g_record_state == RECORD_PICKING) {
        g_record_state = RECORD_IDLE;
    }
}

static void record_calm(void) {
    [g_record_link invalidate];
    g_record_link = nil;
    [g_record_over orderOut:nil];
    g_record_over = nil;
    g_record_ring = nil;
    g_record_trail = nil;
    g_record_dot_count = 0;
    if (g_record_glow.on) {
        ((record_span_t *)(g_record_marks.mutableBytes + g_record_marks.length))[-1].to = CACurrentMediaTime();
    }
    g_record_glow = (record_glow_t){0};
}

static void record_watch(RecordWatcher *watcher) {
    NSNotificationCenter *mac = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSNotificationName name in @[ NSWorkspaceWillSleepNotification, NSWorkspaceScreensDidSleepNotification, NSWorkspaceSessionDidResignActiveNotification ]) {
        [mac addObserver:watcher selector:@selector(left:) name:name object:nil];
    }
    [NSDistributedNotificationCenter.defaultCenter addObserver:watcher selector:@selector(left:) name:@"com.apple.screenIsLocked" object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    [NSNotificationCenter.defaultCenter addObserver:watcher selector:@selector(moved:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
}

static void record_unwatch(RecordWatcher *watcher) {
    if (watcher != nil) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:watcher];
        [NSDistributedNotificationCenter.defaultCenter removeObserver:watcher];
        [NSNotificationCenter.defaultCenter removeObserver:watcher];
    }
}

static void record_end(NSString *words, double secs) {
    g_record_step++;
    record_unwatch(g_record_watcher);
    NSScreen *screen = g_record_time.window.screen;
    record_calm();
    [g_record_time.window orderOut:nil];
    g_record_time = (bc_card_t){0};
    [g_record_stream stopCaptureWithCompletionHandler:nil];
    rmdir(g_record_folder.fileSystemRepresentation);
    g_record_stream = nil;
    g_record_output = nil;
    g_record_watcher = nil;
    g_record_folder = nil;
    g_record_marks = nil;
    g_record_state = RECORD_IDLE;
    record_say(words, screen, secs);
    record_tell();
}

static NSString *record_quote(NSString *path) {
    path = [path stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    return [NSString stringWithFormat:@"\"%@\"", [path stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
}

static NSString *record_prompt(NSString *video, NSArray<NSString *> *stills, double length, BOOL pointed) {
    int secs = MAX(1, (int)lround(length));
    NSString *took = secs < 60 ? [NSString stringWithFormat:@"%d second%s", secs, secs == 1 ? "" : "s"] : [NSString stringWithFormat:@"%d min %d s", secs / 60, secs % 60];
    NSMutableString *out = [NSMutableString stringWithFormat:@"Here is a recording of my screen. It is %@ long and has no sound.\n", took];
    if (stills.count > 0) {
        [out appendString:@"\nLook at these pictures from it, in order. The time in each name is when it happened:\n"];
        for (NSString *still in stills) {
            [out appendFormat:@"%@\n", record_quote(still)];
        }
    }
    if (pointed) {
        [out appendString:@"\nThe red glow shows what I am pointing at.\n"];
    }
    [out appendFormat:@"\nThe full video, if you can play it:\n%@\n", record_quote(video)];
    return out;
}

static NSData *record_look(CGImageRef image) {
    NSMutableData *out = [NSMutableData dataWithLength:RECORD_GRID * RECORD_GRID];
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(out.mutableBytes, RECORD_GRID, RECORD_GRID, 8, RECORD_GRID, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, RECORD_GRID, RECORD_GRID), image);
    CGContextRelease(ctx);
    return out;
}

static void record_broken(void) {
    if (g_record_watcher->early) {
        unlink(record_draft(g_record_folder).fileSystemRepresentation);
        record_end(@"Nothing was recorded. The clipboard is unchanged", 3.0);
        return;
    }
    record_end(@"The video was cut off and may not play. The clipboard is unchanged", 4.0);
}

static void record_hand_over(NSString *folder, NSArray<NSString *> *stills, double length, BOOL pointed) {
    if (!record_keep(folder)) {
        record_broken();
        return;
    }
    NSString *video = record_video(folder);
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    BOOL copied = [board setString:record_prompt(video, stills, length, pointed) forType:NSPasteboardTypeString];
    NSString *words = !copied ? @"Saved in Movies › Claret, but Claret could not copy it" : stills.count == 0 ? @"Copied the video. Claret could not make pictures from it" : @"Copied. Paste it to your agent";
    if (g_record_note != nil) {
        words = [NSString stringWithFormat:@"%@. %@", g_record_note, words];
    }
    record_end(words, 2.4);
}

static AVAsset *record_asset(NSString *video) {
    [[NSBundle bundleWithPath:@"/System/Library/Frameworks/AVFoundation.framework"] load];
    return [NSClassFromString(@"AVURLAsset") URLAssetWithURL:[NSURL fileURLWithPath:video] options:nil];
}

static double record_length(AVAsset *asset) {
    CMTime took = asset.duration;
    return took.timescale > 0 ? (double)took.value / took.timescale : 0.0;
}

static void record_make_stills(void) {
    NSString *folder = g_record_folder, *video = record_draft(folder);
    struct stat file;
    if (video == nil || stat(video.fileSystemRepresentation, &file) != 0 || file.st_size == 0) {
        unlink(video.fileSystemRepresentation);
        record_end(@"Nothing was recorded. The clipboard is unchanged", 3.0);
        return;
    }
    AVAsset *asset = record_asset(video);
    double length = record_length(asset);
    if (length <= 0.0) {
        record_broken();
        return;
    }
    record_still_t plan[RECORD_STILLS];
    BOOL pointed = g_record_marks.length > 0;
    double zero = g_record_watcher->first > 0.0 ? g_record_watcher->first : g_record_began;
    record_span_t *marks = g_record_marks.mutableBytes;
    size_t mark_count = g_record_marks.length / sizeof(record_span_t);
    for (size_t i = 0; i < mark_count; i++) {
        marks[i].from -= zero;
        marks[i].to -= zero;
    }
    size_t count = record_stills(marks, mark_count, length, plan);
    NSData *planned = [NSData dataWithBytes:plan length:count * sizeof(record_still_t)];
    NSMutableArray<NSValue *> *times = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        CMTime at = { .value = llround(plan[i].at * 600.0), .timescale = 600, .flags = kCMTimeFlags_Valid };
        [times addObject:[NSValue valueWithBytes:&at objCType:@encode(CMTime)]];
    }
    AVAssetImageGenerator *maker = [[NSClassFromString(@"AVAssetImageGenerator") alloc] initWithAsset:asset];
    CMTime exact = { .timescale = 600, .flags = kCMTimeFlags_Valid };
    maker.requestedTimeToleranceBefore = exact;
    maker.requestedTimeToleranceAfter = exact;
    NSMutableArray<NSString *> *stills = [NSMutableArray array];
    __block size_t done = 0;
    __block BOOL plays = NO;
    __block NSData *before = nil;
    [maker generateCGImagesAsynchronouslyForTimes:times completionHandler:^(CMTime asked, CGImageRef image, CMTime actual, AVAssetImageGeneratorResult result, NSError *error) {
        (void)asked, (void)actual, (void)result, (void)error;
        @autoreleasepool {
            record_still_t still = ((const record_still_t *)planned.bytes)[done++];
            NSData *look = image == NULL ? nil : record_look(image);
            plays = plays || image != NULL;
            if (look != nil && (still.mark || before == nil || !record_alike(before.bytes, look.bytes, look.length))) {
                NSString *name = [NSString stringWithFormat:@"frame-%02d-%dm%04.1fs.jpg", (int)stills.count + 1, (int)still.at / 60, fmod(still.at, 60.0)];
                NSString *path = [folder stringByAppendingPathComponent:name];
                NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
                if ([[rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{ NSImageCompressionFactor : @0.75 }] writeToFile:path atomically:YES]) {
                    [stills addObject:path];
                    before = look;
                }
            }
            if (done == count) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    (void)maker;
                    if (!plays) {
                        record_broken();
                        return;
                    }
                    record_hand_over(folder, stills, length, pointed);
                });
            }
        }
    }];
}

static void record_closed(RecordWatcher *watcher) {
    dispatch_semaphore_signal(watcher->closed);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (watcher != g_record_watcher || g_record_done) {
            return;
        }
        g_record_done = YES;
        if (g_record_state != RECORD_SAVING) {
            record_stop(@"The recording stopped early");
        }
        record_make_stills();
    });
}

static void record_close_late(RecordWatcher *watcher, double secs) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(secs * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        record_closed(watcher);
    });
}

static void record_stop(NSString *note) {
    BOOL early = g_record_state == RECORD_STARTING;
    if (early) {
        if (!g_record_hurry) {
            g_record_hurry = YES;
            g_record_note = note;
            g_record_watcher->early = !g_record_done;
        }
        g_record_watcher->asked = YES;
        g_record_time.label.stringValue = @"Stopping";
    }
    if (g_record_state != RECORD_ON && !(early && g_record_watcher->running)) {
        return;
    }
    g_record_state = RECORD_SAVING;
    g_record_note = early ? g_record_note : note;
    record_calm();
    g_record_time.label.stringValue = @"Saving";
    RecordWatcher *watcher = g_record_watcher;
    watcher->asked = YES;
    [g_record_stream stopCaptureWithCompletionHandler:nil];
    record_close_late(watcher, watcher->early ? RECORD_WAIT_SECS * 0.3 : RECORD_WAIT_SECS);
}

static CGPathRef record_comet(double now, CGPoint head, double secs) {
    CGMutablePathRef path = CGPathCreateMutable();
    record_dot_t dots[RECORD_TRAIL + 1];
    size_t n = g_record_dot_count, first = 0;
    memcpy(dots, g_record_dots, n * sizeof(record_dot_t));
    while (first < n && now - dots[first].at > secs) {
        first++;
    }
    double far = 0.0;
    while (n > first && (far = hypot(dots[n - 1].x - head.x, dots[n - 1].y - head.y)) < RECORD_RING) {
        n--;
    }
    if (n > first && n < g_record_dot_count) {
        double in = RECORD_RING / far;
        dots[n] = (record_dot_t){head.x + (dots[n - 1].x - head.x) * in, head.y + (dots[n - 1].y - head.y) * in, dots[n].at};
        n++;
    }
    if (n - first < 3) {
        return path;
    }
    for (int side = 1; side >= -1; side -= 2) {
        CGPoint last = CGPointZero;
        for (size_t k = 0; k < n - first; k++) {
            size_t i = side > 0 ? first + k : n - 1 - k;
            record_dot_t a = dots[i > first ? i - 1 : i], b = dots[i + 1 < n ? i + 1 : i], at = dots[i];
            double span = fmax(0.001, hypot(b.x - a.x, b.y - a.y));
            double half = side * 0.5 * record_width((now - at.at) * RECORD_TRAIL_SECS / secs) / span;
            CGPoint p = CGPointMake(at.x - (b.y - a.y) * half, at.y + (b.x - a.x) * half);
            if (CGPathIsEmpty(path)) {
                CGPathMoveToPoint(path, NULL, p.x, p.y);
            } else if (k == 0) {
                CGPathAddLineToPoint(path, NULL, p.x, p.y);
            } else {
                CGPathAddQuadCurveToPoint(path, NULL, last.x, last.y, (last.x + p.x) * 0.5, (last.y + p.y) * 0.5);
            }
            last = p;
        }
        CGPathAddLineToPoint(path, NULL, last.x, last.y);
    }
    CGPathCloseSubpath(path);
    return path;
}

static void record_draw(double now, CGPoint at) {
    NSUInteger flags = NSEvent.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand);
    BOOL was = g_record_glow.on;
    double since_key = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGEventKeyDown);
    BOOL on = record_glow(&g_record_glow, flags == NSEventModifierFlagShift, since_key, now);
    record_span_t span = {now, now};
    if (on && !was) {
        [g_record_marks appendBytes:&span length:sizeof span];
    } else if (on || was) {
        ((record_span_t *)(g_record_marks.mutableBytes + g_record_marks.length))[-1].to = span.to;
    }
    size_t old = 0;
    while (old < g_record_dot_count && (now - g_record_dots[old].at > RECORD_TRAIL_SECS || g_record_dot_count - old >= RECORD_TRAIL)) {
        old++;
    }
    g_record_dot_count -= old;
    memmove(g_record_dots, g_record_dots + old, g_record_dot_count * sizeof(record_dot_t));
    if (on && g_record_trail != nil) {
        record_dot_t last = g_record_dot_count > 0 ? g_record_dots[g_record_dot_count - 1] : (record_dot_t){-9.0, -9.0, 0.0};
        if (hypot(at.x - last.x, at.y - last.y) >= 1.5) {
            g_record_dots[g_record_dot_count++] = (record_dot_t){at.x, at.y, now};
        }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    g_record_ring.position = at;
    g_record_ring.opacity = (float)g_record_glow.shown;
    double secs = RECORD_TRAIL_SECS;
    for (CAShapeLayer *layer in g_record_trail.sublayers) {
        CGPathRef path = record_comet(now, at, secs);
        layer.path = path;
        CGPathRelease(path);
        secs *= 0.65;
    }
    [CATransaction commit];
}

static CAShapeLayer *record_layer(CALayer *into, NSColor *color, CGFloat line) {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.fillColor = line > 0.0 ? nil : color.CGColor;
    layer.strokeColor = line > 0.0 ? color.CGColor : nil;
    layer.lineWidth = line;
    layer.shadowColor = color.CGColor;
    layer.shadowOffset = CGSizeZero;
    layer.shadowRadius = 7.0;
    [into addSublayer:layer];
    return layer;
}

static NSPanel *record_window(Class kind, NSRect frame, NSInteger level) {
    NSPanel *panel = [[kind alloc] initWithContentRect:frame
                                            styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.opaque = NO;
    panel.hasShadow = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    panel.level = level;
    panel.collectionBehavior = RECORD_EVERYWHERE;
    panel.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, frame.size.width, frame.size.height)];
    panel.contentView.wantsLayer = YES;
    [panel setFrame:frame display:YES];
    return panel;
}

static void record_make_glow(NSScreen *screen) {
    g_record_over = record_window(NSPanel.class, screen.frame, NSScreenSaverWindowLevel + 1);
    g_record_over.ignoresMouseEvents = YES;
    CALayer *root = g_record_over.contentView.layer;
    NSColor *red = [NSColor colorWithSRGBRed:1.0 green:0.16 blue:0.24 alpha:1.0];
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        g_record_trail = [CALayer layer];
        [root addSublayer:g_record_trail];
        for (int i = 0; i < 3; i++) {
            CAShapeLayer *layer = record_layer(g_record_trail, red, 0.0);
            layer.opacity = 0.42f;
            layer.shadowOpacity = 0.6f;
        }
    }
    g_record_ring = [CALayer layer];
    g_record_ring.opacity = 0.0f;
    [root addSublayer:g_record_ring];
    CGPathRef circle = CGPathCreateWithEllipseInRect(CGRectMake(-RECORD_RING, -RECORD_RING, RECORD_RING * 2.0, RECORD_RING * 2.0), NULL);
    record_layer(g_record_ring, [NSColor colorWithWhite:1.0 alpha:0.6], 6.0).path = circle;
    CAShapeLayer *line = record_layer(g_record_ring, red, 3.5);
    line.path = circle;
    line.shadowOpacity = 1.0f;
    CGPathRelease(circle);
    [g_record_over orderFrontRegardless];
}

@implementation RecordPanel
- (BOOL)canBecomeKeyWindow {
    return YES;
}
- (void)resignKeyWindow {
    [super resignKeyWindow];
    if (g_record_panel == self) {
        record_unpick();
    }
}
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Escape) {
        record_unpick();
    } else if (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter) {
        record_go((record_box_t){0});
    }
}
- (void)mouseDown:(NSEvent *)event {
    g_record_from = event.locationInWindow;
    [g_record_card.window orderOut:nil];
}
- (record_box_t)areaTo:(NSEvent *)event {
    CGPoint to = event.locationInWindow;
    return record_area(g_record_from.x, g_record_from.y, to.x, to.y, self.frame.size.width, self.frame.size.height);
}
- (void)mouseDragged:(NSEvent *)event {
    record_box_t area = [self areaTo:event];
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRect(path, NULL, CGRectInset(self.contentView.bounds, -2.0, -2.0));
    CGPathAddRect(path, NULL, CGRectMake(area.x, area.y, area.w, area.h));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    g_record_dim.path = path;
    g_record_edge.path = path;
    [CATransaction commit];
    CGPathRelease(path);
}
- (void)mouseUp:(NSEvent *)event {
    if (g_record_panel == self) {
        record_go([self areaTo:event]);
    }
}
@end

@implementation RecordPill
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    record_stop(nil);
}
- (BOOL)isAccessibilityElement {
    return YES;
}
- (NSString *)accessibilityLabel {
    return @"Stop recording";
}
- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityButtonRole;
}
- (BOOL)accessibilityPerformPress {
    record_stop(nil);
    return YES;
}
@end

@implementation RecordWatcher
- (void)tick:(CADisplayLink *)link {
    (void)link;
    double now = CACurrentMediaTime();
    int secs = (int)(now - g_record_began);
    NSString *time = [NSString stringWithFormat:@"%d:%02d", secs / 60, secs % 60];
    if (![g_record_time.label.stringValue isEqualToString:time]) {
        g_record_time.label.stringValue = time;
    }
    CGPoint at = NSEvent.mouseLocation, origin = g_record_over.frame.origin;
    record_draw(now, CGPointMake(at.x - origin.x, at.y - origin.y));
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    CVImageBufferRef (*image)(CMSampleBufferRef) = dlsym(RTLD_DEFAULT, "CMSampleBufferGetImageBuffer");
    CMTime (*shown)(CMSampleBufferRef) = dlsym(RTLD_DEFAULT, "CMSampleBufferGetPresentationTimeStamp");
    if (first > 0.0 || image == NULL || shown == NULL || image(sample) == NULL) {
        return;
    }
    CMTime at = shown(sample);
    first = at.timescale > 0 ? (double)at.value / at.timescale : 0.0;
    [stream removeStreamOutput:(id)self type:type error:nil];
}
- (void)recordingOutputDidStartRecording:(SCRecordingOutput *)output {
    (void)output;
    double began = CACurrentMediaTime();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!record_waits(self)) {
            return;
        }
        g_record_state = RECORD_ON;
        g_record_began = began;
        g_record_glow.last = began;
        if (g_record_hurry) {
            record_stop(g_record_note);
            return;
        }
        g_record_link = [g_record_over.screen ?: NSScreen.mainScreen displayLinkWithTarget:self selector:@selector(tick:)];
        g_record_link.preferredFrameRateRange = CAFrameRateRangeMake(30.0, 60.0, 60.0);
        [g_record_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        uint64_t step = g_record_step;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(RECORD_MOST_SECS * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (step == g_record_step) {
                record_stop(@"Stopped at 5 minutes");
            }
        });
    });
}
- (void)recordingOutputDidFinishRecording:(SCRecordingOutput *)output {
    (void)output;
    finished = YES;
    empty = draft == nil || record_length(record_asset(draft)) <= 0.0;
    record_closed(self);
}
- (void)recordingOutput:(SCRecordingOutput *)output didFailWithError:(NSError *)error {
    (void)output, (void)error;
    record_closed(self);
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    (void)stream, (void)error;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (record_waits(self)) {
            record_closed(self);
        } else if (self == g_record_watcher) {
            record_stop(@"The recording stopped early");
        }
    });
    record_close_late(self, RECORD_WAIT_SECS);
}
- (void)leave:(NSString *)note {
    if (self == g_record_watcher) {
        record_stop(note);
    }
}
- (void)left:(NSNotification *)event {
    (void)event;
    [self leave:@"Stopped because the screen was locked or asleep"];
}
- (void)moved:(NSNotification *)event {
    (void)event;
    if (!CGRectEqualToRect(CGDisplayBounds(display), bounds)) {
        [self leave:@"Stopped because the display changed"];
    }
}
@end

static void record_find(CGDirectDisplayID display, record_box_t area, CGFloat scale, int tries);

static void record_run(SCShareableContent *content, CGDirectDisplayID display, record_box_t area, CGFloat scale, int tries) {
    if (g_record_hurry) {
        record_end(@"Nothing was recorded. The clipboard is unchanged", 3.0);
        return;
    }
    SCDisplay *from = nil;
    for (SCDisplay *each in content.displays) {
        from = each.displayID == display ? each : from;
    }
    NSMutableArray<SCWindow *> *hidden = [NSMutableArray array];
    for (SCWindow *each in content.windows) {
        if (each.windowID == (CGWindowID)g_record_time.window.windowNumber) {
            [hidden addObject:each];
        }
    }
    if ((from == nil || hidden.count == 0) && tries > 0) {
        RecordWatcher *watcher = g_record_watcher;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (record_waits(watcher)) {
                record_find(display, area, scale, tries - 1);
            }
        });
        return;
    }
    if (from == nil || hidden.count == 0) {
        record_end(@"Claret could not start recording. The clipboard is unchanged", 3.0);
        return;
    }
    NSDateFormatter *names = [[NSDateFormatter alloc] init];
    names.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    names.dateFormat = @"yyyy-MM-dd HH.mm.ss";
    g_record_folder = [record_home() stringByAppendingPathComponent:[names stringFromDate:NSDate.date]];
    if (![NSFileManager.defaultManager createDirectoryAtPath:g_record_folder withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil]) {
        record_end(@"Claret could not make a folder in Movies. The clipboard is unchanged", 3.0);
        return;
    }
    SCStreamConfiguration *how = [[NSClassFromString(@"SCStreamConfiguration") alloc] init];
    how.sourceRect = CGRectMake(area.x, from.frame.size.height - area.y - area.h, area.w, area.h);
    how.width = record_side(area.w * scale, area.h * scale);
    how.height = record_side(area.h * scale, area.w * scale);
    how.minimumFrameInterval = (CMTime){ .value = 1, .timescale = RECORD_FPS, .flags = kCMTimeFlags_Valid };
    SCRecordingOutputConfiguration *file = [[NSClassFromString(@"SCRecordingOutputConfiguration") alloc] init];
    file.outputURL = [NSURL fileURLWithPath:record_draft(g_record_folder)];
    SCContentFilter *what = [[NSClassFromString(@"SCContentFilter") alloc] initWithDisplay:from excludingWindows:hidden];
    g_record_output = [[NSClassFromString(@"SCRecordingOutput") alloc] initWithConfiguration:file delegate:(id)g_record_watcher];
    g_record_stream = [[NSClassFromString(@"SCStream") alloc] initWithFilter:what configuration:how delegate:(id)g_record_watcher];
    RecordWatcher *watcher = g_record_watcher;
    watcher->draft = record_draft(g_record_folder);
    SCStream *stream = g_record_stream;
    BOOL added = [stream addRecordingOutput:g_record_output error:nil];
    [stream addStreamOutput:(id)watcher type:SCStreamOutputTypeScreen sampleHandlerQueue:dispatch_get_main_queue() error:nil];
    g_record_time.label.stringValue = @"0:00";
    [g_record_time.window displayIfNeeded];
    [CATransaction flush];
    [stream startCaptureWithCompletionHandler:^(NSError *error) {
        if (error != nil || !added) {
            record_closed(watcher);
        }
        if (watcher->asked) {
            [stream stopCaptureWithCompletionHandler:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (watcher != g_record_watcher || g_record_state == RECORD_SAVING) {
                [stream stopCaptureWithCompletionHandler:nil];
                return;
            }
            watcher->running = error == nil;
            if (g_record_hurry && watcher->running && record_waits(watcher)) {
                record_stop(g_record_note);
            }
        });
    }];
}

static void record_find(CGDirectDisplayID display, record_box_t area, CGFloat scale, int tries) {
    RecordWatcher *watcher = g_record_watcher;
    [NSClassFromString(@"SCShareableContent") getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES completionHandler:^(SCShareableContent *content, NSError *error) {
        (void)error;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (record_waits(watcher)) {
                record_run(content, display, area, scale, tries);
            }
        });
    }];
}

static void record_go(record_box_t area) {
    NSScreen *screen = g_record_panel.screen ?: NSScreen.mainScreen;
    CGSize size = screen.frame.size;
    if (area.w == 0.0) {
        area = (record_box_t){0.0, 0.0, size.width, size.height};
    }
    g_record_state = RECORD_STARTING;
    record_unpick();
    CGDirectDisplayID display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    CGPoint origin = screen.frame.origin;
    NSRect room = screen.visibleFrame;
    record_box_t spot = record_pill((record_box_t){area.x + origin.x, area.y + origin.y, area.w, area.h}, (record_box_t){room.origin.x, room.origin.y, room.size.width, room.size.height}, RECORD_PILL_W, RECORD_PILL_H);
    g_record_time = bc_card(RECORD_PILL_W, RECORD_PILL_H);
    NSPanel *pill = g_record_time.window;
    pill.ignoresMouseEvents = NO;
    pill.level = NSScreenSaverWindowLevel + 2;
    pill.sharingType = NSWindowSharingNone;
    pill.collectionBehavior = RECORD_EVERYWHERE;
    [pill setFrameOrigin:NSMakePoint(spot.x, spot.y)];
    g_record_time.label.stringValue = @"Starting";
    g_record_time.label.font = [NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightMedium];
    g_record_time.label.frame = NSMakeRect(32.0, 7.0, 64.0, 18.0);
    RecordPill *press = [[RecordPill alloc] initWithFrame:pill.contentView.bounds];
    press.wantsLayer = YES;
    CALayer *dot = [CALayer layer];
    dot.frame = CGRectMake(14.0, 11.0, 10.0, 10.0);
    dot.cornerRadius = 5.0;
    dot.backgroundColor = NSColor.systemRedColor.CGColor;
    [press.layer addSublayer:dot];
    [pill.contentView addSubview:press];
    [pill orderFrontRegardless];
    record_make_glow(screen);
    g_record_marks = [NSMutableData data];
    g_record_watcher = [[RecordWatcher alloc] init];
    g_record_watcher->closed = dispatch_semaphore_create(0);
    g_record_watcher->display = display;
    g_record_watcher->bounds = CGDisplayBounds(display);
    record_watch(g_record_watcher);
    g_record_done = NO;
    g_record_hurry = NO;
    g_record_note = nil;
    record_tell();
    record_find(display, area, screen.backingScaleFactor, 20);
    RecordWatcher *watcher = g_record_watcher;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(RECORD_WAIT_SECS * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (record_waits(watcher)) {
            record_closed(watcher);
        }
    });
}

static void record_begin(void) {
    if (g_record_state == RECORD_PICKING) {
        record_go((record_box_t){0});
        return;
    }
    if (g_record_state != RECORD_IDLE) {
        record_stop(nil);
        return;
    }
    if (record_too_old()) {
        record_say(@"Recording the screen needs macOS 15 or later", nil, 3.0);
        return;
    }
    if (!CGPreflightScreenCaptureAccess()) {
        record_tell();
        record_say(@"Claret can't see your screen. Type record for the steps", nil, 3.0);
        return;
    }
    [[NSBundle bundleWithPath:@"/System/Library/Frameworks/ScreenCaptureKit.framework"] load];
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *each in NSScreen.screens) {
        if (NSMouseInRect(NSEvent.mouseLocation, each.frame, NO)) {
            screen = each;
        }
    }
    g_record_state = RECORD_PICKING;
    g_record_panel = (RecordPanel *)record_window(RecordPanel.class, screen.frame, NSScreenSaverWindowLevel);
    g_record_edge = record_layer(g_record_panel.contentView.layer, [NSColor colorWithWhite:0.0 alpha:0.7], 3.0);
    g_record_dim = record_layer(g_record_panel.contentView.layer, [NSColor colorWithWhite:1.0 alpha:0.9], 1.0);
    g_record_dim.fillRule = kCAFillRuleEvenOdd;
    g_record_dim.fillColor = [NSColor colorWithWhite:0.0 alpha:0.3].CGColor;
    CGPathRef all = CGPathCreateWithRect(CGRectInset(g_record_panel.contentView.bounds, -2.0, -2.0), NULL);
    g_record_dim.path = all;
    CGPathRelease(all);
    [g_record_panel makeKeyAndOrderFront:nil];
    record_hotkey(kVK_Escape, 0, 2, &g_record_escape);
    [g_record_panel disableCursorRects];
    [NSCursor.crosshairCursor set];
    record_say(@"Drag an area, or press Return for the whole screen  ·  Esc to cancel", screen, 0.0);
}

static OSStatus record_pressed(EventHandlerCallRef next, EventRef event, void *data) {
    (void)next, (void)data;
    EventHotKeyID key = {0};
    GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof key, NULL, &key);
    if (key.signature != 'RECD') {
        return eventNotHandledErr;
    }
    if (key.id == 2) {
        record_unpick();
    } else {
        record_begin();
    }
    return noErr;
}

static void record_listen(BOOL on) {
    static EventHandlerRef handler = NULL;
    if (!on) {
        record_unhook(&g_record_key);
        return;
    }
    if (handler == NULL) {
        EventTypeSpec pressed = {kEventClassKeyboard, kEventHotKeyPressed};
        InstallEventHandler(GetApplicationEventTarget(), record_pressed, 1, &pressed, NULL, &handler);
    }
    if (g_record_key == NULL && !record_hotkey(kVK_ANSI_R, controlKey | optionKey, 1, &g_record_key)) {
        g_record_key = NULL;
    }
}

static void record_off(void) {
    g_record_step++;
    record_listen(NO);
    record_unpick();
    record_hush();
    record_stop(nil);
    if (g_record_state == RECORD_STARTING && g_record_stream == nil) {
        record_end(@"Nothing was recorded. The clipboard is unchanged", 3.0);
    }
    record_calm();
}

static int32_t record_start(NSString *request) {
    if ([request isEqualToString:@"off"]) {
        record_off();
        return 0;
    }
    record_listen(YES);
    if ([request isEqualToString:@"stop"]) {
        record_stop(nil);
        return 0;
    }
    if ([request isEqualToString:@"start"]) {
        uint64_t step = g_record_step;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (step == g_record_step && g_record_state == RECORD_IDLE) {
                record_begin();
            }
        });
        return 0;
    }
    if ([request isEqualToString:@"on"] && !record_too_old() && !CGPreflightScreenCaptureAccess()) {
        CGRequestScreenCaptureAccess();
    }
    record_tell();
    return 0;
}

__attribute__((destructor)) static void record_quit(void) {
    if (g_record_state == RECORD_STARTING || g_record_state == RECORD_ON) {
        g_record_watcher->asked = YES;
        [g_record_stream stopCaptureWithCompletionHandler:nil];
    }
    if (g_record_state == RECORD_ON || (g_record_state == RECORD_SAVING && !g_record_done)) {
        dispatch_semaphore_wait(g_record_watcher->closed, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    }
    BOOL early = g_record_state == RECORD_STARTING && g_record_stream != nil;
    if (early) {
        dispatch_semaphore_wait(g_record_watcher->closed, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
    }
    BOOL brief = early || (g_record_state == RECORD_SAVING && g_record_watcher->early);
    if ((early || g_record_state >= RECORD_ON) && g_record_watcher->finished && !g_record_watcher->empty) {
        record_keep(g_record_folder);
    } else if (brief || (g_record_state >= RECORD_ON && g_record_watcher->finished && CACurrentMediaTime() - g_record_began < 2.0)) {
        unlink(record_draft(g_record_folder).fileSystemRepresentation);
        rmdir(g_record_folder.fileSystemRepresentation);
    }
}

__attribute__((constructor)) static void record_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "record", .start = record_start, .at_launch = YES });
}
