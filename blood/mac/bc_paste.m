#import "mac/bc_cartridge.h"

BOOL bc_can_paste(void) {
    if (!AXIsProcessTrusted()) {
        return NO;
    }
    TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
    CFDataRef data = source != NULL ? TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) : NULL;
    UniChar typed[4] = {0};
    UniCharCount length = 0;
    UInt32 dead = 0;
    if (data != NULL) {
        UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), kVK_ANSI_V, kUCKeyActionDown, (cmdKey >> 8) & 0xFF, LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 4, &length, typed);
    }
    if (source != NULL) CFRelease(source);
    return length == 1 && typed[0] == 'v';
}

static NSArray *bc_front_windows(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.25f);
    CFTypeRef focused = NULL, main = NULL;
    AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &focused);
    AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute, &main);
    CFRelease(app);
    return @[ CFBridgingRelease(focused) ?: NSNull.null, CFBridgingRelease(main) ?: NSNull.null ];
}

static BOOL bc_same_window(NSArray *before, NSArray *after) {
    BOOL known = NO;
    for (NSUInteger i = 0; i < before.count; i++) {
        if (before[i] == NSNull.null || after[i] == NSNull.null) {
            continue;
        }
        if (![before[i] isEqual:after[i]]) {
            return NO;
        }
        known = YES;
    }
    return known;
}

static void bc_say_copied(void) {
    bc_card_t card = bc_card(400.0, 40.0);
    card.label.stringValue = @"Copied, but not pasted. Press ⌘V to paste it";
    card.label.alignment = NSTextAlignmentCenter;
    card.label.frame = NSMakeRect(12.0, 11.0, 376.0, 18.0);
    NSPanel *window = card.window;
    [window orderFrontRegardless];
    bc_announce(window, card.label.stringValue);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [window orderOut:nil];
    });
}

int32_t bc_paste_text(NSString *text) {
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    if (![pb setString:text forType:NSPasteboardTypeString]) {
        return -1;
    }
    pid_t target = g_prev_pid;
    if (!bc_can_paste() || target <= 0 || target == getpid()) {
        return 0;
    }
    NSInteger count = pb.changeCount;
    NSArray *windows = bc_front_windows(target);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (pb.changeCount != count) {
            return;
        }
        if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != target || !bc_same_window(windows, bc_front_windows(target))) {
            bc_say_copied();
            return;
        }
        for (int down = 1; down >= 0; down--) {
            CGEventRef key = CGEventCreateKeyboardEvent(NULL, kVK_ANSI_V, down == 1);
            CGEventSetFlags(key, kCGEventFlagMaskCommand);
            CGEventPost(kCGSessionEventTap, key);
            CFRelease(key);
        }
    });
    return 0;
}
