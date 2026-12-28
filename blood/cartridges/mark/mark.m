#import "mac/bc_cartridge.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>

static const double MARK_PAUSE_SECS = 1.0;
static const double MARK_DONE_SECS = 1.4;
static const CGFloat MARK_LINE = 4.0;
static const CGFloat MARK_EDGE = 8.0;

@interface MarkPanel : NSPanel
@end

@interface MarkView : NSView
@end

static MarkPanel *g_mark_panel = nil;
static MarkView *g_mark_view = nil;
static CGImageRef g_mark_image = NULL;
static CGMutablePathRef g_mark_done = NULL;
static CGMutablePathRef g_mark_stroke = NULL;
static NSMutableArray<NSValue *> *g_mark_points = nil;
static CAShapeLayer *g_mark_edge = nil;
static CAShapeLayer *g_mark_line = nil;
static bc_card_t g_mark_card;
static EventHotKeyRef g_mark_key = NULL;
static BOOL g_mark_waiting = NO;
static uint64_t g_mark_step = 0;

static void mark_after(double secs, dispatch_block_t then) {
    uint64_t step = ++g_mark_step;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(secs * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (step == g_mark_step) {
            then();
        }
    });
}

static void mark_hush(void) {
    [g_mark_card.window orderOut:nil];
    g_mark_card = (bc_card_t){0};
}

static void mark_say(NSString *words, NSScreen *screen) {
    mark_hush();
    g_mark_card = bc_card(460.0, 40.0);
    g_mark_card.label.stringValue = words;
    g_mark_card.label.alignment = NSTextAlignmentCenter;
    g_mark_card.label.frame = NSMakeRect(12.0, 11.0, 436.0, 18.0);
    NSPanel *window = g_mark_card.window;
    window.level = NSScreenSaverWindowLevel + 1;
    [window setFrameOrigin:NSMakePoint(NSMidX(screen.frame) - 230.0, NSMinY(screen.frame) + 96.0)];
    [window orderFrontRegardless];
    bc_announce(window, words);
}

static void mark_close(void) {
    g_mark_step++;
    MarkPanel *panel = g_mark_panel;
    g_mark_panel = nil;
    mark_hush();
    [panel orderOut:nil];
    g_mark_view = nil;
    g_mark_edge = nil;
    g_mark_line = nil;
    g_mark_points = nil;
    CGPathRelease(g_mark_done);
    CGPathRelease(g_mark_stroke);
    CGImageRelease(g_mark_image);
    g_mark_done = NULL;
    g_mark_stroke = NULL;
    g_mark_image = NULL;
}

static CGFloat mark_span(CGPoint a, CGPoint b) {
    return hypot(b.x - a.x, b.y - a.y);
}

static CGFloat mark_length(NSArray<NSValue *> *points) {
    CGFloat total = 0.0;
    for (NSUInteger i = 1; i < points.count; i++) {
        total += mark_span(points[i - 1].pointValue, points[i].pointValue);
    }
    return total;
}

static void mark_add_head(CGMutablePathRef path, NSArray<NSValue *> *points) {
    CGPoint tip = points.lastObject.pointValue, back = points.firstObject.pointValue;
    CGFloat length = mark_length(points);
    if (mark_span(back, tip) < length * 0.8) {
        return;
    }
    for (NSValue *point in points.reverseObjectEnumerator) {
        if (mark_span(point.pointValue, tip) >= 24.0) {
            back = point.pointValue;
            break;
        }
    }
    CGFloat angle = atan2(tip.y - back.y, tip.x - back.x), size = MIN(26.0, MAX(12.0, length * 0.3));
    CGPathMoveToPoint(path, NULL, tip.x - size * cos(angle - 0.5), tip.y - size * sin(angle - 0.5));
    CGPathAddLineToPoint(path, NULL, tip.x, tip.y);
    CGPathAddLineToPoint(path, NULL, tip.x - size * cos(angle + 0.5), tip.y - size * sin(angle + 0.5));
}

static CGRect mark_crop(CGRect box, CGSize screen) {
    CGFloat room = MAX(80.0, MAX(box.size.width, box.size.height) * 0.4);
    CGFloat width = MIN(screen.width, MAX(640.0, box.size.width + room * 2.0));
    CGFloat height = MIN(screen.height, MAX(420.0, box.size.height + room * 2.0));
    CGFloat x = MIN(MAX(0.0, CGRectGetMidX(box) - width * 0.5), screen.width - width);
    CGFloat y = MIN(MAX(0.0, CGRectGetMidY(box) - height * 0.5), screen.height - height);
    return CGRectMake(floor(x), floor(y), floor(width), floor(height));
}

static NSData *mark_png(CGImageRef image, CGPathRef path, CGSize screen) {
    CGRect crop = mark_crop(CGPathGetPathBoundingBox(path), screen);
    CGFloat scale = (CGFloat)CGImageGetWidth(image) / screen.width;
    size_t width = (size_t)llround(crop.size.width * scale), height = (size_t)llround(crop.size.height * scale);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (ctx == NULL) {
        return nil;
    }
    CGContextScaleCTM(ctx, scale, scale);
    CGContextTranslateCTM(ctx, -crop.origin.x, -crop.origin.y);
    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, screen.width, screen.height), image);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    for (int pass = 0; pass < 2; pass++) {
        CGContextAddPath(ctx, path);
        CGContextSetLineWidth(ctx, pass == 0 ? MARK_EDGE : MARK_LINE);
        CGContextSetStrokeColorWithColor(ctx, (pass == 0 ? NSColor.whiteColor : NSColor.systemRedColor).CGColor);
        CGContextStrokePath(ctx);
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (out == NULL) {
        return nil;
    }
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:out];
    CGImageRelease(out);
    rep.size = crop.size;
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static void mark_finish(void) {
    if (g_mark_panel == nil || CGPathIsEmpty(g_mark_done)) {
        return;
    }
    NSScreen *screen = g_mark_panel.screen ?: NSScreen.mainScreen;
    NSData *png = mark_png(g_mark_image, g_mark_done, g_mark_view.bounds.size);
    mark_close();
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    BOOL copied = NO;
    if (png != nil) {
        [board clearContents];
        copied = [board setData:png forType:NSPasteboardTypePNG];
    }
    mark_say(copied ? @"Copied. Paste it anywhere" : @"Claret could not copy the picture", screen);
    mark_after(MARK_DONE_SECS, ^{
        mark_hush();
    });
}

static void mark_show_path(void) {
    CGMutablePathRef path = CGPathCreateMutableCopy(g_mark_done);
    if (g_mark_stroke != NULL) {
        CGPathAddPath(path, NULL, g_mark_stroke);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    g_mark_edge.path = path;
    g_mark_line.path = path;
    [CATransaction commit];
    CGPathRelease(path);
}

@implementation MarkPanel
- (BOOL)canBecomeKeyWindow {
    return YES;
}
- (void)resignKeyWindow {
    [super resignKeyWindow];
    if (g_mark_panel == self) {
        mark_close();
    }
}
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Escape) {
        mark_close();
    } else if (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter) {
        mark_finish();
    }
}
- (void)cancelOperation:(id)sender {
    (void)sender;
    mark_close();
}
@end

@implementation MarkView
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.crosshairCursor];
}
- (void)mouseDown:(NSEvent *)event {
    if (g_mark_view != self) {
        return;
    }
    g_mark_step++;
    mark_hush();
    CGPoint at = [self convertPoint:event.locationInWindow fromView:nil];
    CGPathRelease(g_mark_stroke);
    g_mark_stroke = CGPathCreateMutable();
    CGPathMoveToPoint(g_mark_stroke, NULL, at.x, at.y);
    g_mark_points = [NSMutableArray arrayWithObject:[NSValue valueWithPoint:at]];
}
- (void)mouseDragged:(NSEvent *)event {
    if (g_mark_view != self || g_mark_stroke == NULL) {
        return;
    }
    CGPoint at = [self convertPoint:event.locationInWindow fromView:nil];
    CGPathAddLineToPoint(g_mark_stroke, NULL, at.x, at.y);
    [g_mark_points addObject:[NSValue valueWithPoint:at]];
    mark_show_path();
}
- (void)mouseUp:(NSEvent *)event {
    (void)event;
    if (g_mark_view != self || g_mark_stroke == NULL) {
        return;
    }
    if (mark_length(g_mark_points) >= 12.0) {
        mark_add_head(g_mark_stroke, g_mark_points);
        CGPathAddPath(g_mark_done, NULL, g_mark_stroke);
    }
    CGPathRelease(g_mark_stroke);
    g_mark_stroke = NULL;
    mark_show_path();
    if (!CGPathIsEmpty(g_mark_done)) {
        mark_after(MARK_PAUSE_SECS, ^{
            mark_finish();
        });
    }
}
@end

static CAShapeLayer *mark_layer(CGFloat width, NSColor *color, CGRect frame) {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.frame = frame;
    layer.fillColor = nil;
    layer.strokeColor = color.CGColor;
    layer.lineWidth = width;
    layer.lineCap = kCALineCapRound;
    layer.lineJoin = kCALineJoinRound;
    return layer;
}

static void mark_open(CGImageRef image, NSScreen *screen) {
    mark_close();
    NSRect box = NSMakeRect(0.0, 0.0, screen.frame.size.width, screen.frame.size.height);
    MarkPanel *panel = [[MarkPanel alloc] initWithContentRect:screen.frame
                                                    styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    panel.level = NSScreenSaverWindowLevel;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    MarkView *view = [[MarkView alloc] initWithFrame:box];
    view.wantsLayer = YES;
    CALayer *shot = [CALayer layer];
    shot.frame = box;
    shot.contents = (__bridge id)image;
    g_mark_edge = mark_layer(MARK_EDGE, NSColor.whiteColor, box);
    g_mark_line = mark_layer(MARK_LINE, NSColor.systemRedColor, box);
    for (CALayer *layer in @[ shot, g_mark_edge, g_mark_line ]) {
        [view.layer addSublayer:layer];
    }
    panel.contentView = view;
    g_mark_image = CGImageRetain(image);
    g_mark_done = CGPathCreateMutable();
    g_mark_view = view;
    g_mark_panel = panel;
    [panel setFrame:screen.frame display:YES];
    [panel makeKeyAndOrderFront:nil];
    mark_say(@"Circle something, or drag an arrow to it  ·  Esc to cancel", screen);
}

static void mark_tell(void) {
    bc_cartridge_news("mark", !CGPreflightScreenCaptureAccess() ? @"no" : g_mark_key == NULL ? @"busy" : @"ok");
}

static void mark_begin(void) {
    if (g_mark_panel != nil) {
        mark_close();
        return;
    }
    if (g_mark_waiting) {
        return;
    }
    mark_hush();
    uint64_t gen = ++g_launch_gen;
    if (!CGPreflightScreenCaptureAccess()) {
        mark_tell();
        bc_fail(gen, @"Claret can't see your screen yet. Type mark to fix it.");
        return;
    }
    [[NSBundle bundleWithPath:@"/System/Library/Frameworks/ScreenCaptureKit.framework"] load];
    Class shots = NSClassFromString(@"SCScreenshotManager");
    if (![shots respondsToSelector:@selector(captureImageInRect:completionHandler:)]) {
        bc_fail(gen, @"Marking up the screen needs macOS 15.2 or later.");
        return;
    }
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *each in NSScreen.screens) {
        if (NSMouseInRect(NSEvent.mouseLocation, each.frame, NO)) {
            screen = each;
        }
    }
    CGDirectDisplayID display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    g_mark_waiting = YES;
    [shots captureImageInRect:CGDisplayBounds(display)
            completionHandler:^(CGImageRef image, NSError *error) {
                (void)error;
                CGImageRetain(image);
                dispatch_async(dispatch_get_main_queue(), ^{
                    g_mark_waiting = NO;
                    if (image == NULL) {
                        bc_fail(gen, @"Claret could not take a picture of the screen.");
                    } else {
                        mark_open(image, screen);
                    }
                    CGImageRelease(image);
                });
            }];
}

static OSStatus mark_pressed(EventHandlerCallRef next, EventRef event, void *data) {
    (void)next, (void)data;
    EventHotKeyID key = {0};
    GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof key, NULL, &key);
    if (key.signature != 'MARK') {
        return eventNotHandledErr;
    }
    mark_begin();
    return noErr;
}

static void mark_listen(BOOL on) {
    static EventHandlerRef handler = NULL;
    if (!on) {
        if (g_mark_key != NULL) {
            UnregisterEventHotKey(g_mark_key);
            g_mark_key = NULL;
        }
        return;
    }
    if (handler == NULL) {
        EventTypeSpec pressed = {kEventClassKeyboard, kEventHotKeyPressed};
        InstallEventHandler(GetApplicationEventTarget(), mark_pressed, 1, &pressed, NULL, &handler);
    }
    if (g_mark_key == NULL && RegisterEventHotKey(kVK_ANSI_M, controlKey | optionKey, (EventHotKeyID){'MARK', 1}, GetApplicationEventTarget(), 0, &g_mark_key) != noErr) {
        g_mark_key = NULL;
    }
}

static int32_t mark_start(NSString *request) {
    if ([request isEqualToString:@"off"]) {
        mark_close();
        mark_listen(NO);
        return 0;
    }
    mark_listen(YES);
    if ([request isEqualToString:@"draw"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            mark_begin();
        });
        return 0;
    }
    if ([request isEqualToString:@"on"] && !CGPreflightScreenCaptureAccess()) {
        CGRequestScreenCaptureAccess();
    }
    mark_tell();
    return 0;
}

__attribute__((constructor)) static void mark_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "mark", .start = mark_start, .at_launch = YES });
}
