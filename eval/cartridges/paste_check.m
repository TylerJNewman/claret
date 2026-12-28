#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static NSPasteboard *check_board(void);
static pid_t g_front = 7;
static id g_windows[2];
static int g_keys = 0;
@interface CheckApp : NSObject
@property (nonatomic, readonly) pid_t processIdentifier;
@end
@implementation CheckApp
- (pid_t)processIdentifier { return g_front; }
@end
@interface NSPasteboard (Check)
+ (NSPasteboard *)pasteboardForCheck;
@end
@implementation NSPasteboard (Check)
+ (NSPasteboard *)pasteboardForCheck { return check_board(); }
@end
@interface NSWorkspace (Check)
- (CheckApp *)frontForCheck;
@end
@implementation NSWorkspace (Check)
- (CheckApp *)frontForCheck { return [CheckApp new]; }
@end
static AXError check_window(AXUIElementRef app, CFStringRef name, CFTypeRef *out) {
    (void)app;
    id window = g_windows[CFEqual(name, kAXMainWindowAttribute)];
    *out = window != nil ? CFBridgingRetain(window) : NULL;
    return window != nil ? kAXErrorSuccess : kAXErrorNoValue;
}
static void check_post(CGEventTapLocation where, CGEventRef key) { (void)where, (void)key; g_keys++; }
static Boolean check_trusted(void) { return true; }
#define generalPasteboard pasteboardForCheck
#define frontmostApplication frontForCheck
#define AXUIElementCopyAttributeValue check_window
#define AXIsProcessTrusted check_trusted
#define CGEventPost check_post
#include "../../blood/mac/bc_paste.m"
#undef generalPasteboard

static NSPasteboard *check_board(void) {
    static NSPasteboard *board = nil;
    return board ?: (board = [NSPasteboard pasteboardWithUniqueName]);
}
pid_t g_prev_pid = 7;
static NSString *g_said = nil;
void bc_announce(NSWindow *from, NSString *words) { (void)from; g_said = words; }
bc_card_t bc_card(CGFloat width, CGFloat height) {
    NSPanel *window = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, height) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.alphaValue = 0.0;
    return (bc_card_t){ .window = window, .label = [NSTextField labelWithString:@""] };
}

static int g_failed = 0;
static void check(id focused, id main, dispatch_block_t change, BOOL pastes, BOOL says, const char *what) {
    g_front = 7;
    g_keys = 0;
    g_said = nil;
    g_windows[0] = focused;
    g_windows[1] = main;
    bc_paste_text(@"soup");
    if (change != nil) change();
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
    BOOL ok = g_keys == (pastes ? 2 : 0) && (g_said != nil) == says;
    printf("%s: %s\n", ok ? "ok" : "FAILED", what);
    g_failed += !ok;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        check(@"a", @"a", nil, YES, NO, "it pastes when nothing changed");
        check(nil, @"a", ^{ g_windows[0] = @"a"; }, YES, NO, "it pastes when the app names its focused window a little late");
        check(@"a", @"a", ^{ g_windows[0] = g_windows[1] = @"b"; }, NO, YES, "another window of the same app gets nothing, and it says so");
        check(@"panel", @"a", ^{ g_windows[0] = @"a"; }, NO, YES, "nor does the window behind a panel");
        check(nil, nil, nil, NO, YES, "an app that names no window gets nothing, and it says so");
        check(@"a", @"a", ^{ g_front = 8; }, NO, YES, "another app gets nothing, and it says so");
        check(@"a", @"a", ^{ [check_board() clearContents]; }, NO, NO, "a newer copy is left alone without a message");
    }
    return g_failed != 0;
}
