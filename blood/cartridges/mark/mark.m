#import "mac/bc_cartridge.h"
#import "cartridges/mark/shape.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>

static const double MARK_PAUSE_SECS = 1.0;
static const double MARK_DONE_SECS = 1.4;
static const CGFloat MARK_LINE = 3.0;
static const CGFloat MARK_INK = 0.75;
static const CGFloat MARK_HALO = 1.5;
static const CGFloat MARK_HALO_INK = 0.5;

@interface MarkPanel : NSPanel
@end

static MarkPanel *g_mark_panel = nil;
static CGImageRef g_mark_image = NULL;
static CGMutablePathRef g_mark_done = NULL;
static CGMutablePathRef g_mark_stroke = NULL;
static NSMutableData *g_mark_points = nil;
static mark_shape_t g_mark_last;
static CAShapeLayer *g_mark_line = nil;
static bc_card_t g_mark_card;
static EventHotKeyRef g_mark_key = NULL;
static EventHotKeyRef g_mark_escape = NULL;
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

static BOOL mark_hotkey(UInt32 key, UInt32 with, UInt32 number, EventHotKeyRef *ref) {
    return RegisterEventHotKey(key, with, (EventHotKeyID){'MARK', number}, GetApplicationEventTarget(), 0, ref) == noErr;
}

static void mark_unhook(EventHotKeyRef *ref) {
    if (*ref != NULL) {
        UnregisterEventHotKey(*ref);
        *ref = NULL;
    }
}

static void mark_close(void) {
    g_mark_step++;
    mark_unhook(&g_mark_escape);
    MarkPanel *panel = g_mark_panel;
    g_mark_panel = nil;
    mark_hush();
    if (panel != nil) {
        [NSCursor.arrowCursor set];
    }
    [panel orderOut:nil];
    g_mark_line = nil;
    g_mark_points = nil;
    g_mark_last = (mark_shape_t){0};
    CGPathRelease(g_mark_done);
    CGPathRelease(g_mark_stroke);
    CGImageRelease(g_mark_image);
    g_mark_done = NULL;
    g_mark_stroke = NULL;
    g_mark_image = NULL;
}

static void mark_add_shape(CGMutablePathRef path, mark_shape_t shape) {
    mark_point_t from = shape.from, bend = shape.bend, to = shape.to;
    if (shape.kind == MARK_ROUND) {
        CGPathAddEllipseInRect(path, NULL, CGRectMake(from.x - to.x, from.y - to.y, to.x * 2.0, to.y * 2.0));
        return;
    }
    double angle = atan2(to.y - bend.y, to.x - bend.x), size = fmin(24.0, mark_span(from, to) * 0.4);
    CGPathMoveToPoint(path, NULL, from.x, from.y);
    CGPathAddQuadCurveToPoint(path, NULL, bend.x, bend.y, to.x, to.y);
    CGPathMoveToPoint(path, NULL, to.x - size * cos(angle - M_PI / 6.0), to.y - size * sin(angle - M_PI / 6.0));
    CGPathAddLineToPoint(path, NULL, to.x, to.y);
    CGPathAddLineToPoint(path, NULL, to.x - size * cos(angle + M_PI / 6.0), to.y - size * sin(angle + M_PI / 6.0));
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
    CGContextSetLineWidth(ctx, MARK_LINE);
    CGContextSetShadowWithColor(ctx, CGSizeZero, MARK_HALO * 2.0 * scale, [NSColor colorWithWhite:1.0 alpha:MARK_HALO_INK / MARK_INK].CGColor);
    CGContextSetStrokeColorWithColor(ctx, [NSColor.systemRedColor colorWithAlphaComponent:MARK_INK].CGColor);
    CGContextAddPath(ctx, path);
    CGContextStrokePath(ctx);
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
    NSData *png = mark_png(g_mark_image, g_mark_done, g_mark_panel.frame.size);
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
    CGPathRef halo = CGPathCreateCopyByStrokingPath(path, NULL, MARK_LINE, kCGLineCapRound, kCGLineJoinRound, 10.0);
    g_mark_line.path = path;
    g_mark_line.shadowPath = halo;
    [CATransaction commit];
    CGPathRelease(halo);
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
- (void)mouseDown:(NSEvent *)event {
    if (g_mark_panel != self) {
        return;
    }
    g_mark_step++;
    mark_hush();
    CGPoint at = event.locationInWindow;
    CGPathRelease(g_mark_stroke);
    g_mark_stroke = CGPathCreateMutable();
    CGPathMoveToPoint(g_mark_stroke, NULL, at.x, at.y);
    g_mark_points = [NSMutableData dataWithBytes:&(mark_point_t){at.x, at.y} length:sizeof(mark_point_t)];
}
- (void)mouseDragged:(NSEvent *)event {
    if (g_mark_panel != self || g_mark_stroke == NULL) {
        return;
    }
    CGPoint at = event.locationInWindow;
    mark_point_t last = ((const mark_point_t *)(g_mark_points.bytes + g_mark_points.length))[-1];
    CGPathAddQuadCurveToPoint(g_mark_stroke, NULL, last.x, last.y, (last.x + at.x) * 0.5, (last.y + at.y) * 0.5);
    [g_mark_points appendBytes:&(mark_point_t){at.x, at.y} length:sizeof(mark_point_t)];
    mark_show_path();
}
- (void)mouseUp:(NSEvent *)event {
    (void)event;
    if (g_mark_panel != self || g_mark_stroke == NULL) {
        return;
    }
    const mark_point_t *points = g_mark_points.bytes;
    size_t n = g_mark_points.length / sizeof(mark_point_t);
    mark_shape_t shape = mark_shape(points, n);
    if (mark_length(points, n) >= 12.0 && (!mark_is_head(points, n, g_mark_last) || (shape.kind == MARK_ROUND && mark_span(shape.from, g_mark_last.to) < 0.5 * fmin(shape.to.x, shape.to.y)))) {
        g_mark_last = shape;
        if (g_mark_last.kind == MARK_ROUGH) {
            CGPathAddPath(g_mark_done, NULL, g_mark_stroke);
        } else {
            mark_add_shape(g_mark_done, g_mark_last);
        }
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
    NSView *view = [[NSView alloc] initWithFrame:box];
    view.wantsLayer = YES;
    CALayer *shot = [CALayer layer];
    shot.frame = box;
    shot.contents = (__bridge id)image;
    g_mark_line = [CAShapeLayer layer];
    g_mark_line.frame = box;
    g_mark_line.fillColor = nil;
    g_mark_line.strokeColor = [NSColor.systemRedColor colorWithAlphaComponent:MARK_INK].CGColor;
    g_mark_line.lineWidth = MARK_LINE;
    g_mark_line.lineCap = kCALineCapRound;
    g_mark_line.lineJoin = kCALineJoinRound;
    g_mark_line.shadowColor = NSColor.whiteColor.CGColor;
    g_mark_line.shadowOpacity = (float)MARK_HALO_INK;
    g_mark_line.shadowRadius = MARK_HALO;
    g_mark_line.shadowOffset = CGSizeZero;
    for (CALayer *layer in @[ shot, g_mark_line ]) {
        [view.layer addSublayer:layer];
    }
    panel.contentView = view;
    g_mark_image = CGImageRetain(image);
    g_mark_done = CGPathCreateMutable();
    g_mark_panel = panel;
    [panel setFrame:screen.frame display:YES];
    [panel makeKeyAndOrderFront:nil];
    mark_hotkey(kVK_Escape, 0, 2, &g_mark_escape);
    [panel disableCursorRects];
    [NSCursor.crosshairCursor set];
    mark_say(@"Circle something, or drag an arrow to it  ·  Esc to cancel", screen);
}

static BOOL mark_too_old(void) {
    return ![NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){15, 2, 0}];
}

static void mark_tell(void) {
    bc_cartridge_news("mark", mark_too_old() ? @"old" : bc_screen_refusal(CGPreflightScreenCaptureAccess()) ?: (g_mark_key == NULL ? @"busy" : @"ok"));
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
    uint64_t gen = ++g_launch_gen, step = ++g_mark_step;
    if (mark_too_old()) {
        bc_fail(gen, @"Marking up the screen needs macOS 15.2 or later.");
        return;
    }
    if (!CGPreflightScreenCaptureAccess()) {
        mark_tell();
        bc_fail(gen, @"Claret can't see your screen. Type mark for the steps.");
        return;
    }
    [[NSBundle bundleWithPath:@"/System/Library/Frameworks/ScreenCaptureKit.framework"] load];
    Class shots = NSClassFromString(@"SCScreenshotManager");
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
                    if (step != g_mark_step) {
                        CGImageRelease(image);
                        return;
                    }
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
    if (key.id == 2) {
        mark_close();
    } else {
        mark_begin();
    }
    return noErr;
}

static void mark_listen(BOOL on) {
    static EventHandlerRef handler = NULL;
    if (!on) {
        mark_unhook(&g_mark_key);
        return;
    }
    if (handler == NULL) {
        EventTypeSpec pressed = {kEventClassKeyboard, kEventHotKeyPressed};
        InstallEventHandler(GetApplicationEventTarget(), mark_pressed, 1, &pressed, NULL, &handler);
    }
    if (g_mark_key == NULL && !mark_hotkey(kVK_ANSI_M, controlKey | optionKey, 1, &g_mark_key)) {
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
    if ([request isEqualToString:@"on"] && !mark_too_old() && !CGPreflightScreenCaptureAccess()) {
        CGRequestScreenCaptureAccess();
    }
    mark_tell();
    return 0;
}

__attribute__((constructor)) static void mark_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "mark", .start = mark_start, .at_launch = YES });
}
