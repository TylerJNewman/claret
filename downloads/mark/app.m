#import "mark.m"

_Atomic BOOL g_page_busy = NO;
static bc_cartridge_t g_mark;
static NSString *g_state = @"";
static NSString *g_query = @"";

void bc_cartridge_add(bc_cartridge_t cartridge) { g_mark = cartridge; }
NSString *bc_screen_refusal(BOOL allowed) { return allowed ? nil : @"no"; }
uint64_t bc_begin(void) { return 1; }

void bc_fail(uint64_t gen, NSString *message) {
    (void)gen;
    mark_say(message, NSScreen.mainScreen);
    mark_after(4.0, ^{
        mark_hush();
    });
}

void bc_announce(NSWindow *from, NSString *words) {
    if (NSWorkspace.sharedWorkspace.isVoiceOverEnabled) {
        NSAccessibilityPostNotificationWithUserInfo(from, NSAccessibilityAnnouncementRequestedNotification, @{ NSAccessibilityAnnouncementKey: words, NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh) });
    }
}

bc_card_t bc_card(CGFloat width, CGFloat height) {
    NSRect box = NSMakeRect(0.0, 0.0, width, height);
    NSPanel *window = [[NSPanel alloc] initWithContentRect:box styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel) backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.ignoresMouseEvents = YES;
    window.hidesOnDeactivate = NO;
    window.opaque = NO;
    window.backgroundColor = NSColor.clearColor;
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    NSVisualEffectView *back = [[NSVisualEffectView alloc] initWithFrame:box];
    back.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    back.state = NSVisualEffectStateActive;
    back.material = NSVisualEffectMaterialHUDWindow;
    back.wantsLayer = YES;
    back.layer.cornerRadius = 10.0;
    back.layer.masksToBounds = YES;
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [back addSubview:label];
    window.contentView = back;
    return (bc_card_t){ .window = window, .label = label, .accent = NSColor.systemRedColor, .quiet = NSColor.secondaryLabelColor };
}

static void app_answer(void) {
    NSString *q = [g_query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
    NSString *place = nil;
    for (NSString *word in @[ @"mark", @"mark up", @"markup", @"circle", @"annotate", @"screenshot" ]) {
        place = [q isEqualToString:word] ? @"first" : place ?: q.length >= 3 && [word hasPrefix:q] ? @"last" : nil;
    }
    BOOL refused = [g_state isEqualToString:@"no"];
    NSDictionary *row = @{
        @"name": refused ? @"Let Mark See the Screen" : @"Mark Up the Screen",
        @"detail": refused ? @"Turn on Mark in System Settings, then come back" : [g_state isEqualToString:@"old"] ? @"Needs macOS 15.2 or later" : [g_state isEqualToString:@"busy"] ? @"Circle or point at something, then paste it" : @"Circle or point at something, then paste it  ·  ⌃⌥M",
        @"icon": @"pencil.tip.crop.circle",
        @"place": place ?: @"last",
        @"run": refused ? @"allow" : @"draw",
    };
    NSData *line = [NSJSONSerialization dataWithJSONObject:@{ @"query": g_query, @"rows": place != nil ? @[ row ] : @[] } options:0 error:NULL];
    fwrite(line.bytes, 1, line.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

void bc_cartridge_news(const char *name, NSString *news) {
    (void)name;
    g_state = news;
    app_answer();
}

static void app_told(NSDictionary *event) {
    NSString *what = event[@"event"];
    if ([what isEqual:@"open"]) {
        mark_listen(YES);
    } else if ([what isEqual:@"typed"]) {
        g_query = event[@"query"];
        mark_tell();
    } else if ([what isEqual:@"run"] && [event[@"request"] isEqual:@"draw"]) {
        g_mark.start(@"draw");
    } else if ([what isEqual:@"run"]) {
        CGRequestScreenCaptureAccess();
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
    } else if ([what isEqual:@"off"]) {
        _exit(0);
    }
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        g_mark.start(@"launch");
        [NSThread detachNewThreadWithBlock:^{
            char *line = NULL;
            size_t room = 0;
            while (getline(&line, &room, stdin) > 0) {
                @autoreleasepool {
                    NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line length:strlen(line)] options:0 error:NULL];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        app_told(event);
                    });
                }
            }
            _exit(0);
        }];
        [NSApp run];
    }
    return 0;
}
