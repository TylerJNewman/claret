#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static NSPasteboard *check_board(void);
#define generalPasteboard pasteboardForCheck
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
#define isOperatingSystemAtLeastVersion isNewEnoughForCheck
static Class g_shots = Nil;
static NSString *g_said = nil;
static BOOL check_allowed(void) { return g_allowed; }
static BOOL check_ask(void) { g_asked++; return NO; }
static Class check_class(NSString *name) { return [name isEqualToString:@"SCScreenshotManager"] ? g_shots : NSClassFromString(name); }
#define CGPreflightScreenCaptureAccess check_allowed
#define CGRequestScreenCaptureAccess check_ask
#define NSClassFromString check_class
#include "../../blood/cartridges/mark/mark.m"
#undef NSClassFromString
#undef isOperatingSystemAtLeastVersion

static void (^g_shot)(CGImageRef, NSError *) = nil;
@interface CheckShots : NSObject
@end
@implementation CheckShots
+ (void)captureImageInRect:(CGRect)rect completionHandler:(void (^)(CGImageRef, NSError *))done { (void)rect; g_shot = done; }
@end

static NSPasteboard *check_board(void) {
    static NSPasteboard *board = nil;
    return board ?: (board = [NSPasteboard pasteboardWithUniqueName]);
}
@implementation NSPasteboard (Check)
+ (NSPasteboard *)pasteboardForCheck { return check_board(); }
@end

@implementation MarkPanel (Check)
- (void)makeKeyAndOrderFront:(id)sender {
    (void)sender;
    self.alphaValue = 0.0;
    self.ignoresMouseEvents = YES;
    [self orderFrontRegardless];
}
@end

uint64_t bc_begin(void) { static uint64_t turn = 0; return ++turn; }
BOOL g_cartridge_answer = NO;
void bc_fail(uint64_t gen, NSString *message) { (void)gen; g_said = message; }
void bc_announce(NSWindow *from, NSString *words) { (void)from; (void)words; }
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
static NSString *g_news = nil;
NSString *bc_screen_refusal(BOOL allowed) { return allowed ? nil : @"no"; }
void bc_cartridge_news(const char *name, NSString *news) { (void)name; g_news = news; }
bc_card_t bc_card(CGFloat width, CGFloat height) {
    NSPanel *window = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, height) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.alphaValue = 0.0;
    return (bc_card_t){ .window = window, .label = [NSTextField labelWithString:@""] };
}

static int g_failed = 0;
static void check(BOOL ok, const char *what) {
    printf("%s: %s\n", ok ? "ok" : "FAILED", what);
    g_failed += !ok;
}
static void run(double secs) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]]; }
static void mouse(NSEventType type, CGFloat x, CGFloat y) {
    NSEvent *e = [NSEvent mouseEventWithType:type location:NSMakePoint(x, y) modifierFlags:0 timestamp:0 windowNumber:g_mark_panel.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    if (type == NSEventTypeLeftMouseDown) [g_mark_panel mouseDown:e];
    else if (type == NSEventTypeLeftMouseUp) [g_mark_panel mouseUp:e];
    else [g_mark_panel mouseDragged:e];
}
static void circle(CGFloat cx, CGFloat cy, CGFloat r) {
    mouse(NSEventTypeLeftMouseDown, cx + r, cy);
    for (int i = 1; i <= 40; i++) mouse(NSEventTypeLeftMouseDragged, cx + r * cos(i * M_PI / 20), cy + r * sin(i * M_PI / 20));
    mouse(NSEventTypeLeftMouseUp, cx + r, cy);
}
static void drag(CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    mouse(NSEventTypeLeftMouseDown, x0, y0);
    for (int i = 1; i <= 20; i++) mouse(NSEventTypeLeftMouseDragged, x0 + (x1 - x0) * i / 20, y0 + (y1 - y0) * i / 20);
    mouse(NSEventTypeLeftMouseUp, x1, y1);
}
static void key(unsigned short code) {
    [g_mark_panel keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:g_mark_panel.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:code]];
}
static NSBitmapImageRep *copied(void) {
    NSData *png = [check_board() dataForType:NSPasteboardTypePNG];
    return png ? [NSBitmapImageRep imageRepWithData:png] : nil;
}
static BOOL red_at(NSBitmapImageRep *rep, NSInteger x, NSInteger y) {
    for (NSInteger dx = -4; dx <= 4; dx++) for (NSInteger dy = -4; dy <= 4; dy++) {
        NSColor *c = [[rep colorAtX:x + dx y:y + dy] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (c.redComponent > 0.7 && c.greenComponent < 0.45 && c.blueComponent < 0.45) return YES;
    }
    return NO;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        NSScreen *screen = NSScreen.mainScreen;
        if (screen == nil) { fprintf(stderr, "no screen\n"); return 2; }
        CGSize size = screen.frame.size;
        size_t w = (size_t)(size.width * 2), h = (size_t)(size.height * 2);
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
        CGContextSetRGBFillColor(ctx, 0.2, 0.4, 0.8, 1);
        CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
        CGContextSetRGBFillColor(ctx, 0.1, 0.8, 0.2, 1);
        CGContextFillRect(ctx, CGRectMake(w / 2.0 - 40, h / 2.0 - 40, 80, 80));
        CGImageRef image = CGBitmapContextCreateImage(ctx);
        CGFloat cx = floor(size.width / 2), cy = floor(size.height / 2);

        mark_open(image, screen);
        check(g_mark_panel != nil && g_mark_panel.isVisible, "the overlay opens");
        check(!NSApp.isActive, "opening it does not make Claret the active app");
        circle(cx, cy, 60);
        check(copied() == nil, "nothing is copied before the pause");
        run(1.4);
        NSBitmapImageRep *rep = copied();
        check(g_mark_panel == nil && rep != nil, "a circle is copied by itself after a pause");
        check(rep.pixelsWide == 1280 && rep.pixelsHigh == 840, "the picture is the part around the circle, at full sharpness");
        NSColor *mid = [[rep colorAtX:640 y:420] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        check(mid.greenComponent > 0.7 && mid.redComponent < 0.3, "what was circled is in the middle");
        check(red_at(rep, 640 + 120, 420) && red_at(rep, 640, 420 - 120), "the circle is drawn on it");
        if (argc > 1) [[check_board() dataForType:NSPasteboardTypePNG] writeToFile:@(argv[1]) atomically:YES];

        [check_board() clearContents];
        mark_open(image, screen);
        drag(cx - 160, cy, cx - 30, cy);
        CGRect box = CGPathGetPathBoundingBox(g_mark_done);
        check(box.size.height > 15, "a straight drag gets an arrow head");
        drag(cx - 50, cy + 14, cx - 30, cy);
        drag(cx - 30, cy, cx - 50, cy - 14);
        check(CGRectEqualToRect(box, CGPathGetPathBoundingBox(g_mark_done)), "a head drawn by hand on that arrow does not double it");
        key(kVK_Return);
        check(g_mark_panel == nil && copied() != nil, "Return copies at once");
        if (argc > 2) [[check_board() dataForType:NSPasteboardTypePNG] writeToFile:@(argv[2]) atomically:YES];

        [check_board() clearContents];
        mark_open(image, screen);
        mouse(NSEventTypeLeftMouseDown, cx + 60, cy);
        for (int i = 1; i <= 36; i++) mouse(NSEventTypeLeftMouseDragged, cx + (60 + 5 * sin(i)) * cos(i * M_PI / 20), cy + (54 + 5 * cos(i * 1.7)) * sin(i * M_PI / 20));
        mouse(NSEventTypeLeftMouseUp, cx, cy);
        box = CGPathGetPathBoundingBox(g_mark_done);
        check(fabs(box.size.width - box.size.height) < 0.01 && fabs(CGRectGetMidX(box) - cx) < 5 && box.size.width > 100, "a wobbly, unfinished circle becomes a true circle in the same place");
        key(kVK_Escape);
        run(1.3);
        check(g_mark_panel == nil && copied() == nil, "Esc cancels and leaves the clipboard alone");

        mark_open(image, screen);
        drag(cx - 160, cy, cx - 30, cy);
        box = CGPathGetPathBoundingBox(g_mark_done);
        CGPoint head[] = {{cx - 54, cy + 12}, {cx - 54, cy - 12}, {cx - 30, cy}};
        mouse(NSEventTypeLeftMouseDown, cx - 30, cy);
        for (int side = 0; side < 3; side++) {
            CGPoint a = head[(side + 2) % 3], b = head[side];
            for (int i = 1; i <= 10; i++) mouse(NSEventTypeLeftMouseDragged, a.x + (b.x - a.x) * i / 10, a.y + (b.y - a.y) * i / 10);
        }
        mouse(NSEventTypeLeftMouseUp, cx - 30, cy);
        check(CGRectEqualToRect(box, CGPathGetPathBoundingBox(g_mark_done)) && g_mark_last.kind == MARK_ARROW, "a closed head drawn by hand does not become a circle");
        circle(cx - 30, cy, 18);
        check(!CGRectEqualToRect(box, CGPathGetPathBoundingBox(g_mark_done)), "a circle round the tip of an arrow is kept");
        key(kVK_Escape);

        mark_open(image, screen);
        mouse(NSEventTypeLeftMouseDown, cx, cy);
        mouse(NSEventTypeLeftMouseUp, cx, cy);
        run(1.3);
        check(g_mark_panel != nil && copied() == nil, "a plain click copies nothing");
        circle(20, 20, 15);
        run(1.4);
        rep = copied();
        check(rep.pixelsWide == 1280 && rep.pixelsHigh == 840, "a mark in the corner stays inside the screen");

        [check_board() clearContents];
        mark_open(image, screen);
        circle(cx, cy, 60);
        [g_mark_panel resignKeyWindow];
        run(1.3);
        check(g_mark_panel == nil && copied() == nil, "clicking another display or app lets go of the screen and copies nothing");

        g_allowed = NO;
        mark_start(@"launch");
        mark_start(@"");
        mark_begin();
        check(g_asked == 0 && g_mark_panel == nil && [g_said containsString:@"can't see your screen"], "without permission it says so, asks for nothing and freezes nothing");
        mark_start(@"on");
        check(g_asked == 1 && [g_news isEqualToString:@"no"], "it asks for permission only when it is turned on");
        g_allowed = YES;

        g_old = YES;
        g_allowed = NO;
        g_said = nil;
        mark_start(@"on");
        mark_begin();
        check(g_asked == 1 && g_mark_panel == nil && !g_mark_waiting && [g_news isEqualToString:@"old"] && [g_said containsString:@"15.2"], "on macOS 15.0 and 15.1 it says what it needs, and does not ask for permission");
        g_old = NO;
        g_allowed = YES;

        g_shots = CheckShots.class;
        g_said = nil;
        mark_begin();
        g_shot(NULL, nil);
        run(0.1);
        check(g_mark_panel == nil && !g_mark_waiting && [g_said containsString:@"could not take a picture"], "a picture that fails leaves the screen alone");
        mark_begin();
        mark_begin();
        g_shot(image, nil);
        run(0.1);
        check(g_mark_panel != nil, "pressing the shortcut twice quickly opens it once");
        key(kVK_Escape);
        check(g_mark_panel == nil && g_mark_escape == NULL, "and one Esc closes it, and gives Esc back to other apps");
        mark_begin();
        g_shot(image, nil);
        run(0.1);
        EventRef press = NULL;
        CreateEvent(NULL, kEventClassKeyboard, kEventHotKeyPressed, 0, kEventAttributeNone, &press);
        SetEventParameter(press, kEventParamDirectObject, typeEventHotKeyID, sizeof(EventHotKeyID), &(EventHotKeyID){'MARK', 2});
        BOOL held = g_mark_panel != nil && g_mark_escape != NULL;
        mark_pressed(NULL, press, NULL);
        ReleaseEvent(press);
        check(held && g_mark_panel == nil, "Esc closes it even when another app has the keyboard");
        mark_begin();
        g_shot(image, nil);
        run(0.1);
        mark_begin();
        check(g_mark_panel == nil, "the shortcut also closes it");
        mark_begin();
        mark_start(@"off");
        g_shot(image, nil);
        run(0.1);
        check(g_mark_panel == nil, "turning it off while it takes the picture leaves the screen alone");
    }
    return g_failed != 0;
}
