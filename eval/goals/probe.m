#include <Carbon/Carbon.h>
#define bc_ui_api bc_ui_api_real
#define RegisterEventHotKey probe_register_hotkey
static OSStatus probe_register_hotkey(UInt32 c, UInt32 m, EventHotKeyID i, EventTargetRef t, OptionBits o, EventHotKeyRef *r) {
    (void)c; (void)m; (void)i; (void)t; (void)o;
    *r = NULL;
    return noErr;
}
#import <AppKit/AppKit.h>
void probe_drop_event(CGEventTapLocation tap, CGEventRef event) { (void)tap; (void)event; }
#define NSHomeDirectory() (@(getenv("HOME")))
#define bc_card bc_card_real
#include "../../blood/mac/bc_panel.m"
#undef bc_card
#include "../../blood/mac/bc_cartridge.h"
#undef bc_ui_api
#include <objc/runtime.h>
#include <sys/socket.h>
#include <sys/un.h>

static NSMutableArray<NSString *> *p_log;
static uint64_t p_t0;
static double p_open_ms = -1;
static double p_type_ms = -1;

static void p_note(NSString *op, const uint8_t *p, size_t n) {
    NSString *s = p ? [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] : @"";
    [p_log addObject:[NSString stringWithFormat:@"%@:%@", op, s ?: @"?"]];
}
#define STUB(n) static int32_t p_##n(const uint8_t *p, size_t l) { p_note(@#n, p, l); return 0; }
STUB(open_app) STUB(open_path) STUB(open_url) STUB(run_shell_cmd) STUB(open_text_file)
STUB(reveal_path) STUB(quicklook_path) STUB(copy_text) STUB(copy_file) STUB(search_finder) STUB(run_window_cmd) STUB(quit_app)
static int32_t p_cartridge_start(const uint8_t *i, size_t il, const uint8_t *r, size_t rl) {
    if (rl > 0 && !(il == 1 && i[0] == '+')) p_note(@"cartridge", r, rl);
    return bc_ui_cartridge_start(i, il, r, rl);
}
static int32_t p_open_with(const uint8_t *p, size_t l, const uint8_t *a, size_t al) { p_note(@"open_with", p, l); p_note(@"with_app", a, al); return 0; }

static double p_ms(void) { return (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - p_t0) / 1e6; }
static void p_render(uint32_t f) { bc_ui_render_results(f); [g_panel displayIfNeeded]; [CATransaction flush]; p_type_ms = p_ms(); }
static void p_present(void) {
    bc_ui_present_panel();
    p_open_ms = p_ms();
    dispatch_async(dispatch_get_main_queue(), ^{ bc_stop_outside_click_watch(); });
}

static BOOL p_still = NO;
static NSEventModifierFlags p_held = 0;
@implementation NSEvent (Probe)
+ (NSEventModifierFlags)modifierFlags { return p_held; }
@end
static NSPanel *p_card = nil;
bc_card_t bc_card(CGFloat w, CGFloat h);
bc_card_t bc_card(CGFloat w, CGFloat h) {
    bc_card_t c = bc_card_real(w, h);
    c.window.alphaValue = 0;
    p_card = c.window;
    return c;
}
@implementation NSWorkspace (Probe)
- (BOOL)accessibilityDisplayShouldReduceMotion { return p_still; }
@end
static CAShapeLayer *p_line(CALayer *l) {
    if ([l isKindOfClass:CAShapeLayer.class]) return (CAShapeLayer *)l;
    for (CALayer *s in l.sublayers) { CAShapeLayer *f = p_line(s); if (f) return f; }
    return nil;
}
static BOOL p_is_key = NO;
static ClaretRowView *p_dragged = nil;
@implementation ClaretRowView (Probe)
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event source:(id<NSDraggingSource>)source {
    (void)event;
    NSURL *url = items[0].item;
    NSDragOperation out = [source draggingSession:(id)self sourceOperationMaskForDraggingContext:NSDraggingContextOutsideApplication];
    NSString *said = [NSString stringWithFormat:@"%lu %@", (unsigned long)out, url.path];
    p_note(@"drag", (const uint8_t *)said.UTF8String, strlen(said.UTF8String));
    p_dragged = self;
    return nil;
}
@end
@implementation ClaretPanel (Probe)
- (BOOL)isKeyWindow { return p_is_key; }
- (BOOL)canBecomeKeyWindow { return NO; }
- (void)makeKeyWindow {}
- (void)makeKeyAndOrderFront:(id)s { (void)s; self.alphaValue = 0; self.ignoresMouseEvents = YES; [self orderFrontRegardless]; }
@end

static void p_text(NSView *v, NSMutableArray *out) {
    if (v.hidden) return;
    if ([v isKindOfClass:NSTextField.class]) {
        NSTextField *t = (NSTextField *)v;
        NSString *s = t.stringValue.length ? t.stringValue : (t.placeholderAttributedString.string ?: t.placeholderString);
        if (s.length) [out addObject:s];
    } else if ([v isKindOfClass:NSTextView.class] && ((NSTextView *)v).string.length) {
        [out addObject:((NSTextView *)v).string];
    } else if ([v isKindOfClass:NSButton.class]) {
        [out addObject:((NSButton *)v).title ?: @""];
    }
    for (NSView *c in v.subviews) p_text(c, out);
}
static NSString *p_hint(void) {
    NSText *e = g_search_field.currentEditor;
    return [[(id)(e ?: (id)g_search_field) valueForKey:@"placeholderAttributedString"] string] ?: @"";
}
static NSDictionary *p_state(void) {
    NSMutableArray *text = [NSMutableArray array], *rows = [NSMutableArray array], *ax = [NSMutableArray array];
    for (NSWindow *w in NSApp.windows) if (w != p_card && w.isVisible && w.contentView && w.frame.size.width > 200) p_text(w.contentView, text);
    for (uint32_t i = 0; i < g_result_count; i++) {
        [rows addObject:@{@"kind": @(g_result_kinds[i]), @"name": g_result_names[i], @"target": g_result_targets[i]}];
        ClaretRowView *r = g_row_views[i];
        [ax addObject:@{@"element": @(r.isAccessibilityElement), @"label": r.accessibilityLabel ?: @"", @"role": r.accessibilityRole ?: @""}];
    }
    NSMutableArray *said = [NSMutableArray array];
    CAShapeLayer *line = p_card.isVisible ? p_line(p_card.contentView.layer) : nil;
    if (line) p_text(p_card.contentView, said);
    NSDictionary *card = line ? @{@"text": said, @"height": @(CGPathGetBoundingBox(line.path).size.height), @"moves": @((BOOL)(line.animationKeys.count > 0)), @"clicks_pass": @(p_card.ignoresMouseEvents)} : @{};
    NSArray *log = [p_log copy];
    [p_log removeAllObjects];
    return @{@"card": card, @"hint": p_hint(), @"visible": @(g_panel.isVisible), @"owns_keyboard": @(NSApp.keyWindow == g_panel), @"query": g_search_field.stringValue ?: @"", @"selected": @(g_selected), @"rows": rows,
             @"text": text, @"pasteboard": [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @"", @"ax": ax, @"did": log, @"hotkey": g_hotkey_label ?: @"", @"stopping": @((BOOL)(atomic_load(&g_should_stop) != 0)),
             @"whole": g_whole.hidden ? @"" : g_whole.stringValue, @"whole_fits": @((BOOL)([g_whole.cell cellSizeForBounds:NSMakeRect(0, 0, g_whole.frame.size.width, CGFLOAT_MAX)].height <= g_whole.frame.size.height && NSContainsRect(g_whole.superview.bounds, g_whole.frame) && NSMinY(g_whole.frame) >= NSMaxY(g_row_views[0].frame))),
             @"page_font": g_page.hidden || g_page == nil ? @"" : ((NSTextView *)g_page.documentView).font.fontName, @"on_screen": @((BOOL)(g_panel.screen != nil && NSContainsRect(g_panel.screen.visibleFrame, g_panel.frame))), @"open_ms": @(p_open_ms), @"type_ms": @(p_type_ms)};
}
static BOOL p_repeat = NO;
static void p_key(unsigned short code, NSEventModifierFlags f, NSString *ch) {
    NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:g_panel.windowNumber context:nil characters:ch charactersIgnoringModifiers:ch isARepeat:p_repeat keyCode:code];
    if ((f & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) && [g_panel performKeyEquivalent:e]) return;
    [g_panel sendEvent:e];
}
static void p_mouse(ClaretRowView *r, NSEventType type, CGFloat x, CGFloat y, NSEventModifierFlags mods) {
    [g_panel sendEvent:[NSEvent mouseEventWithType:type location:[r convertPoint:NSMakePoint(x, y) toView:nil] modifierFlags:mods
        timestamp:0 windowNumber:g_panel.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
}
static void p_shot(NSString *path, NSView *v) {
    NSBitmapImageRep *b = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(v.bounds.size.width * 2) pixelsHigh:(NSInteger)(v.bounds.size.height * 2)
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    b.size = v.bounds.size;
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:b];
    [[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}
static void p_do(NSDictionary *c) {
    NSString *op = c[@"op"];
    p_t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if ([op isEqual:@"open"]) bc_request_show_panel();
    else if ([op isEqual:@"click_away"]) bc_dismiss_panel_visual(BC_DISMISS_BLUR, 1);
    else if ([op isEqual:@"toggle"]) bc_toggle_panel();
    else if ([op isEqual:@"open_missing"]) { bc_ui_hide(); const char *m = "/nowhere/Gone.app"; bc_ui_open_app((const uint8_t *)m, strlen(m)); }
    else if ([op isEqual:@"shell"]) { bc_ui_hide(); const char *m = [c[@"cmd"] UTF8String]; bc_ui_run_shell_cmd((const uint8_t *)m, strlen(m)); }
    else if ([op isEqual:@"system_uses"]) p_note(bc_system_uses_hotkey((UInt32)[c[@"code"] intValue], (UInt32)[c[@"mods"] intValue]) ? @"taken" : @"free", NULL, 0);
    else if ([op isEqual:@"type"]) {
        NSText *ed = bc_focus_search_editor(nil, NO, YES, NO);
        [(NSTextView *)ed insertText:c[@"text"] replacementRange:NSMakeRange(0, ed.string.length)];
    } else if ([op isEqual:@"mark"]) {
        NSTextView *ed = (NSTextView *)g_search_field.currentEditor;
        [ed setMarkedText:c[@"text"] selectedRange:NSMakeRange([c[@"text"] length], 0) replacementRange:NSMakeRange(0, ed.string.length)];
    } else if ([op isEqual:@"repeat"]) p_repeat = [c[@"on"] boolValue];
    else if ([op isEqual:@"key"]) p_key([c[@"code"] unsignedShortValue], [c[@"mods"] unsignedIntegerValue], c[@"ch"] ?: @"");
    else if ([op isEqual:@"click"]) {
        ClaretRowView *r = g_row_views[[c[@"row"] unsignedIntegerValue]];
        NSEvent *e = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:[r convertPoint:NSMakePoint(60, 20) toView:nil] modifierFlags:0
            timestamp:0 windowNumber:g_panel.windowNumber context:nil eventNumber:0 clickCount:[c[@"count"] ?: @1 integerValue] pressure:1];
        [r mouseDown:e];
        [r mouseUp:e];
    } else if ([op isEqual:@"burst"]) {
        for (NSInteger i = 0; i < [c[@"n"] integerValue]; i++) p_key(36, 0, @"\r");
    } else if ([op isEqual:@"send_click"]) {
        ClaretRowView *r = g_row_views[[c[@"row"] unsignedIntegerValue]];
        BOOL right = [c[@"right"] boolValue];
        p_mouse(r, right ? NSEventTypeRightMouseDown : NSEventTypeLeftMouseDown, [c[@"x"] doubleValue], 20, [c[@"mods"] unsignedIntegerValue]);
        p_mouse(r, right ? NSEventTypeRightMouseUp : NSEventTypeLeftMouseUp, [c[@"x"] doubleValue], 20, [c[@"mods"] unsignedIntegerValue]);
    } else if ([op isEqual:@"mouse"]) {
        NSEventType type = [c[@"do"] isEqual:@"down"] ? NSEventTypeLeftMouseDown : [c[@"do"] isEqual:@"up"] ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged;
        p_mouse(g_row_views[[c[@"row"] unsignedIntegerValue]], type, [c[@"x"] doubleValue], [c[@"y"] doubleValue], 0);
    } else if ([op isEqual:@"drop"]) {
        [p_dragged draggingSession:(id)p_dragged endedAtPoint:NSZeroPoint operation:[c[@"as"] unsignedIntegerValue]];
    } else if ([op isEqual:@"key_window"]) {
        p_is_key = [c[@"on"] boolValue];
        if (!p_is_key) [g_delegate windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:g_panel]];
    } else if ([op isEqual:@"flags"]) {
        [g_panel sendEvent:[NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:[c[@"mods"] unsignedIntegerValue] timestamp:0
            windowNumber:g_panel.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:55]];
    } else if ([op isEqual:@"held"]) p_held = [c[@"mods"] unsignedIntegerValue];
    else if ([op isEqual:@"news"]) bc_cartridge_news([c[@"name"] UTF8String], c[@"text"]);
    else if ([op isEqual:@"walk"]) bc_ui_files_start((const uint8_t *)getenv("HOME"), strlen(getenv("HOME")));
    else if ([op isEqual:@"answer"]) bc_cartridge_answer([c[@"name"] UTF8String], c[@"text"]);
    else if ([op isEqual:@"news_then_return"] || [op isEqual:@"answer_then_return"]) {
        ([op hasPrefix:@"answer"] ? bc_cartridge_answer : bc_cartridge_news)([c[@"name"] UTF8String], c[@"text"]);
        dispatch_async(dispatch_get_main_queue(), ^{ p_key(36, 0, @"\r"); });
    } else if ([op isEqual:@"ax_menu"]) [g_row_views[[c[@"row"] unsignedIntegerValue]] accessibilityPerformShowMenu];
    else if ([op isEqual:@"ax_press"]) [g_row_views[[c[@"row"] unsignedIntegerValue]] accessibilityPerformPress];
    else if ([op isEqual:@"shot"]) p_shot(c[@"path"], g_panel.contentView);
    else if ([op isEqual:@"start"]) for (NSString *r in c[@"requests"]) bc_ui_cartridge_start((const uint8_t *)[c[@"name"] UTF8String], strlen([c[@"name"] UTF8String]), (const uint8_t *)r.UTF8String, strlen(r.UTF8String));
    else if ([op isEqual:@"card_shot"]) p_shot(c[@"path"], p_card.contentView);
    else if ([op isEqual:@"reduce_motion"]) p_still = [c[@"on"] boolValue];
}
static dispatch_source_t p_src;
static void p_listen(void) {
    static struct sockaddr_un a = { .sun_family = AF_UNIX };
    strlcpy(a.sun_path, getenv("CLARET_PROBE"), sizeof a.sun_path);
    unlink(a.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    bind(fd, (struct sockaddr *)&a, sizeof a);
    listen(fd, 8);
    p_src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(p_src, ^{
        int c = accept(fd, NULL, NULL);
        static char buf[65536];
        ssize_t n = recv(c, buf, sizeof buf, 0);
        if (n > 0) {
            NSDictionary *cmd = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:buf length:(NSUInteger)n] options:0 error:nil];
            p_do(cmd);
            bc_stop_outside_click_watch();
            NSData *d = [NSJSONSerialization dataWithJSONObject:p_state() options:0 error:nil];
            size_t off = 0;
            while (off < d.length) { ssize_t w = send(c, (const char *)d.bytes + off, d.length - off, 0); if (w <= 0) break; off += (size_t)w; }
        }
        close(c);
        bc_wake_app();
    });
    dispatch_resume(p_src);
}
static NSPasteboard *p_board(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return [NSPasteboard pasteboardWithName:@"claret-probe"];
}
static int32_t p_init(uint32_t open) {
    method_setImplementation(class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard)), (IMP)p_board);
    [NSPasteboard.generalPasteboard clearContents];
    p_log = [NSMutableArray array];
    p_t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    int32_t rc = bc_ui_init(open);
    if (g_status_item) g_status_item.visible = NO;
    p_listen();
    return rc;
}
const bc_ui_api_t *bc_ui_api(uint32_t v);
const bc_ui_api_t *bc_ui_api(uint32_t v) {
    static bc_ui_api_t t;
    const bc_ui_api_t *r = bc_ui_api_real(v);
    if (r == NULL) return NULL;
    t = *r;
#define SET(n) t.n = p_##n;
    SET(open_app) SET(open_path) SET(open_url) SET(run_shell_cmd) SET(open_text_file) SET(reveal_path) SET(quicklook_path) SET(copy_text) SET(copy_file) SET(search_finder) SET(run_window_cmd) SET(quit_app) SET(open_with) SET(cartridge_start)
    t.init = p_init;
    t.render_results = p_render;
    t.present_panel = p_present;
    return &t;
}
