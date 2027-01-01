#import "mac/bc_internal.h"

enum {
    BC_MAX_RESULTS = 8,
    BC_HEADER_H = 60,
    BC_HEADING_MID = 16,
    BC_FOOTER_H = 44,
    BC_ROW_H = 44,
    BC_FILE_ROW_H = 54,
    BC_LIST_PAD = 8,
    BC_EDGE = 26,
    BC_TEXT_X = 62,
    BC_DATE_WIDTH = 96,
    BC_LABEL_INSET = 2,
    BC_DRAG_SLOP = 4,
    BC_KEYS_DELAY_MS = 300,
    BC_EV_Q_CAP = 64,
    BC_WAKE_SUBTYPE = 0x4243,
    BC_WAKE_DATA1 = 0x4243574B,
};

typedef struct {
    uint32_t kind;
    uint32_t row_index;
} bc_queued_ev_t;

typedef struct {
    BOOL is_light;
    NSColor *top, *bottom, *accent, *primary, *secondary, *muted, *path, *selection, *symbol;
} bc_theme_t;

static CGFloat g_panel_w = 640.0;
static CGFloat g_row_h = BC_ROW_H;
static bc_theme_t g_theme;
static uint32_t g_theme_gen;
static char g_cfg_hotkey[64] = "";
static char g_active_hotkey[64];
static NSString *g_cfg_placeholder = @"Claret";
static uint32_t g_mode_flags = 0u;
static int g_capture = 0;
static char g_picked_hotkey[64] = "";
static char g_failure[256] = "";
static uint32_t g_look = 0;
static NSString *g_title;
static NSString *g_search_context;
static BOOL g_title_changed;
static BOOL g_prompt_pending;
static BOOL g_sync_query;
static BOOL g_pending_select_all;
static CGFloat g_laid_out_w = 0.0;
static CGFloat g_laid_out_h = 0.0;
static uint32_t g_header_mode;
static NSRect g_open_screen;
static BOOL g_editing_path, g_select_path;
static BOOL g_edit_pending;
static BOOL g_confirming_text;
static id g_outside_click_monitor = nil;

static dispatch_source_t g_cfg_watch_src = nil;
static dispatch_source_t g_cfg_file_watch_src = nil;
static ino_t g_cfg_file_ino = 0;
static dev_t g_cfg_file_dev = 0;
static char g_cfg_watch_dir[4096] = "";
static volatile int g_config_changed_flag = 0;
static uint64_t g_cfg_debounce_gen = 0;

static uint8_t g_result_kinds[BC_MAX_RESULTS];
static uint32_t g_result_caps[BC_MAX_RESULTS];
static NSString *g_result_dates[BC_MAX_RESULTS];
static uint32_t g_first = 0;
static uint32_t g_total = 0;
static CGFloat g_wheel = 0.0;
static BOOL g_announce = NO;
static NSView *g_scroll_thumb = nil;
static NSString *g_result_names[BC_MAX_RESULTS];
static NSString *g_result_targets[BC_MAX_RESULTS];
static NSString *g_result_details[BC_MAX_RESULTS];
static uint32_t g_result_count = 0;
static int32_t g_selected = 0;

static bc_queued_ev_t g_ev_q[BC_EV_Q_CAP];
static uint32_t g_ev_head = 0;
static uint32_t g_ev_tail = 0;
static uint32_t g_ev_count = 0;
volatile int g_files_ready_flag = 0;
volatile int g_recent_ready_flag = 0;
volatile int g_apps_refresh_flag = 0;
static int g_apps_delivered = 0;
atomic_int g_should_stop = 0;
static int g_initialized = 0;
pid_t g_prev_pid = 0;
uint64_t g_launch_gen = 0;

static EventHandlerRef g_event_handler = NULL;
static EventHotKeyRef g_hotkey_ref = NULL;
static dispatch_source_t g_sigterm_src = nil;
static dispatch_source_t g_sigint_src = nil;

static NSString *g_current_query = @"";
static NSString *g_folder = nil;
static NSString *g_hotkey_label;
static NSMutableDictionary<NSString *, NSImage *> *g_icon_cache = nil;
static NSStatusItem *g_status_item = nil;
static NSMenuItem *g_open_menu_item = nil;

@interface ClaretPanel : NSPanel
@end

@class ClaretDelegate;
@class ClaretRowView;

static ClaretPanel *g_panel = nil;
static ClaretDelegate *g_delegate = nil;
static NSView *g_content = nil;
static NSImageView *g_droplet_view = nil;
static NSImage *g_search_icon;
static NSButton *g_back_button = nil;
static NSButton *g_primary_button = nil;
static NSButton *g_help_button = nil;
static NSButton *g_preview_button;
static NSTextField *g_search_field = nil;
static NSTextField *g_empty_label = nil;
static NSTextField *g_hint_label = nil;
static NSTextField *g_keys_label = nil;
static NSButton *g_action_button = nil;
static NSButton *g_context_button = nil;
static NSButton *g_up_button = nil;
static NSPathControl *g_path = nil;
static BOOL g_details_open = NO;
static NSButton *g_browse_button = nil;
static NSButton *g_tool_button = nil;
static NSButton *g_scope_button = nil;
static NSButton *g_clear_button;
static NSTextField *g_heading = nil;
static NSString *g_path_folder;
static CGFloat g_heading_h = 0.0;
static NSTextField *g_whole = nil;
static CGFloat g_whole_h = 0.0;
static double g_careful_until = 0.0;
static NSString *g_note;
static BOOL g_note_is_new = NO;
static NSView *g_divider_bottom = nil;
static NSView *g_search_well = nil;
static NSString *g_result_keys[BC_MAX_RESULTS];
static NSScrollView *g_page = nil;
static NSString *g_page_keys = nil;
static NSArray *g_kept_row = nil;
static NSArray *g_search_row;
static NSArray *g_menu_row;
static BOOL g_top_is_new = NO;
static BOOL g_cartridge_flag = NO;
static NSArray *g_pressed_row = nil;
static NSPoint g_pressed_at;
static BOOL g_dragging = NO;
static BOOL g_cmd_down = NO;
static BOOL g_keys_shown = NO;
static uint64_t g_keys_gen = 0;
BOOL g_cartridge_answer = NO;
static ClaretRowView *g_row_views[BC_MAX_RESULTS];
static CAGradientLayer *g_bg_gradient = nil;

static size_t bc_utf8_truncate_len(const char *s, size_t len, size_t cap) {
    if (len <= cap) {
        return len;
    }
    size_t n = cap;
    while (n > 0 && (((unsigned char)s[n]) & 0xC0) == 0x80) {
        n--;
    }
    return n;
}

static void bc_wake_app(void) {
    @autoreleasepool {
        NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                           location:NSZeroPoint
                                      modifierFlags:0
                                          timestamp:0
                                       windowNumber:0
                                            context:nil
                                            subtype:BC_WAKE_SUBTYPE
                                              data1:BC_WAKE_DATA1
                                              data2:0];
        if (wake != nil) {
            [NSApp postEvent:wake atStart:YES];
        }
    }
}

static int bc_can_deliver_bg_ready(void) {
    if (g_panel == nil || !g_panel.isVisible) {
        return 1;
    }
    return (g_mode_flags & (BC_MODE_FILE_SEARCH | BC_MODE_INLINE_FILES)) != 0u ? 1 : 0;
}

static int bc_can_deliver_apps_refresh(void) {
    return (g_panel == nil || !g_panel.isVisible || !g_apps_delivered) ? 1 : 0;
}

void bc_wake_if_deferred_ready(void) {
    if ((bc_can_deliver_bg_ready() && (g_files_ready_flag || g_recent_ready_flag)) ||
        (bc_can_deliver_apps_refresh() && g_apps_refresh_flag)) {
        bc_wake_app();
    }
}

static void bc_emit_event(uint32_t ev, uint32_t row_idx) {
    if (ev == BC_EV_QUERY && g_ev_count > 0) {
        uint32_t last = (g_ev_tail + BC_EV_Q_CAP - 1u) % BC_EV_Q_CAP;
        if (g_ev_q[last].kind == BC_EV_QUERY) {
            g_ev_q[last].row_index = row_idx;
            bc_wake_app();
            return;
        }
    }
    if (g_ev_count >= BC_EV_Q_CAP) {
        if (ev == BC_EV_QUERY) {
            bc_wake_app();
            return;
        }
        g_ev_head = (g_ev_head + 1u) % BC_EV_Q_CAP;
        g_ev_count--;
    }
    g_ev_q[g_ev_tail].kind = ev;
    g_ev_q[g_ev_tail].row_index = row_idx;
    g_ev_tail = (g_ev_tail + 1u) % BC_EV_Q_CAP;
    g_ev_count++;
    bc_wake_app();
}

static void bc_stop_outside_click_watch(void) {
    if (g_outside_click_monitor != nil) {
        [NSEvent removeMonitor:g_outside_click_monitor];
        g_outside_click_monitor = nil;
    }
}

static void bc_register_configured_hotkey(void);

static void bc_set_capture(int on) {
    if (g_capture == on) {
        return;
    }
    g_capture = on;
    if (!on) {
        bc_register_configured_hotkey();
    } else if (g_hotkey_ref != NULL) {
        UnregisterEventHotKey(g_hotkey_ref);
        g_hotkey_ref = NULL;
    }
}

static void bc_show_keys(BOOL shown);

static const NSEventModifierFlags BC_MODS = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption;

static void bc_cmd_changed(NSEventModifierFlags flags) {
    NSEventModifierFlags held = flags & BC_MODS;
    BOOL pressed = !g_cmd_down && held == NSEventModifierFlagCommand;
    g_cmd_down = (held & NSEventModifierFlagCommand) != 0u;
    uint64_t gen = ++g_keys_gen;
    if (!pressed) {
        bc_show_keys(NO);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, BC_KEYS_DELAY_MS * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (gen == g_keys_gen && g_panel.isVisible) {
            bc_show_keys(YES);
        }
    });
}

static void bc_cmd_reset(void) {
    g_cmd_down = YES;
    g_keys_gen++;
    bc_show_keys(NO);
}

static const CFTimeInterval BC_JUST_OPENED_SECS = 1.0;
static const CFTimeInterval BC_SPACE_CHANGE_SECS = 0.5;
static const CFTimeInterval BC_DOUBLE_PRESS_SECS = 0.3;
static const int64_t BC_SPACE_NEWS_MS = 50;
static CFTimeInterval g_opened_at = -1000.0;
static CFTimeInterval g_space_changed_at = -1000.0;

static BOOL bc_within(CFTimeInterval secs, CFTimeInterval since) {
    return CACurrentMediaTime() - since < secs;
}

static void bc_take_keyboard(void) {
    [g_panel makeKeyAndOrderFront:nil];
    g_cmd_down = ([NSEvent modifierFlags] & NSEventModifierFlagCommand) != 0u;
}

static void bc_dismiss_panel_visual(uint32_t reason, int emit_hidden) {
    bc_stop_outside_click_watch();
    bc_cmd_reset();
    bc_set_capture(0);
    if (g_panel != nil && g_panel.isVisible) {
        [g_panel orderOut:nil];
        bc_guard_stop();
        if (emit_hidden) {
            bc_emit_event(BC_EV_HIDDEN, reason);
        }
    }
    bc_wake_if_deferred_ready();
}

static void bc_start_outside_click_watch(void) {
    bc_stop_outside_click_watch();
    g_outside_click_monitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown)
                                                                     handler:^(NSEvent *ev) {
        (void)ev;
        if (!g_dragging) {
            bc_dismiss_panel_visual(BC_DISMISS_BLUR, 1);
        }
    }];
}

void bc_hide_app_if_panel_hidden(void) {
    if (g_panel != nil && !g_panel.isVisible && [NSApp isActive]) {
        [NSApp hide:nil];
    }
}

void bc_fail(uint64_t gen, NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != g_launch_gen || g_panel == nil || g_panel.isVisible) {
            bc_hide_app_if_panel_hidden();
            return;
        }
        const char *text = message.UTF8String;
        size_t n = bc_utf8_truncate_len(text, strlen(text), sizeof(g_failure) - 1);
        memcpy(g_failure, text, n);
        g_failure[n] = '\0';
        bc_emit_event(BC_EV_FAILED, 0);
    });
}

static NSArray *bc_row_identity(uint32_t i) {
    return @[ @(g_result_kinds[i]), g_result_names[i], g_result_targets[i] ];
}

static NSArray *bc_selected_row(void) {
    return g_selected > 0 && (uint32_t)g_selected < g_result_count ? bc_row_identity((uint32_t)g_selected) : nil;
}

static void bc_reselect_kept_row(void) {
    NSArray *kept = g_kept_row;
    BOOL answered = g_top_is_new;
    g_kept_row = nil;
    g_top_is_new = NO;
    if (answered) {
        g_selected = 0;
    }
    if (kept == nil || ((uint32_t)g_selected < g_result_count && [bc_row_identity((uint32_t)g_selected) isEqual:kept])) {
        return;
    }
    if (answered) {
        g_careful_until = CACurrentMediaTime() + 0.4;
        return;
    }
    g_selected = -1;
    for (uint32_t i = 0; i < g_result_count && g_selected < 0; i++) {
        if ([bc_row_identity(i) isEqual:kept]) {
            g_selected = (int32_t)i;
        }
    }
}

void bc_cartridge_event(void) {
    g_cartridge_flag = YES;
    bc_wake_app();
}

static BOOL bc_too_soon(void) {
    return g_page_busy || CACurrentMediaTime() < g_careful_until;
}

static void bc_hold_for_reading(void) {
    g_careful_until = CACurrentMediaTime() + 0.4;
    uint32_t kept = 0;
    for (uint32_t i = 0; i < g_ev_count; i++) {
        __typeof__(g_ev_q[0]) ev = g_ev_q[(g_ev_head + i) % BC_EV_Q_CAP];
        if (ev.kind != BC_EV_ACTIVATE && ev.kind != BC_EV_REVEAL) {
            g_ev_q[(g_ev_head + kept++) % BC_EV_Q_CAP] = ev;
        }
    }
    g_ev_count = kept;
    g_ev_tail = (g_ev_head + kept) % BC_EV_Q_CAP;
}

static void bc_trigger_activate(uint32_t idx) {
    if (idx >= g_result_count || bc_too_soon()) {
        return;
    }
    if ((g_result_caps[idx] & BC_CAP_DISMISS_ON_ACTIVATE) != 0u) {
        bc_dismiss_panel_visual(BC_DISMISS_ACTIVATED, 0);
    }
    bc_emit_event(BC_EV_ACTIVATE, idx);
}

static void bc_pick(uint32_t idx) {
    if ((g_mode_flags & BC_MODE_CAREFUL) == 0u) {
        bc_trigger_activate(idx);
    }
}

static void bc_trigger_path_action(uint32_t ev, uint32_t idx) {
    if (idx >= g_result_count || bc_too_soon()) {
        return;
    }
    uint32_t cap = g_result_caps[idx];
    uint32_t need = 0u;
    if (ev == BC_EV_REVEAL) need = BC_CAP_REVEALABLE;
    else if (ev == BC_EV_COPY_PATH) need = BC_CAP_COPYABLE;
    else if (ev == BC_EV_QUICKLOOK) need = BC_CAP_QUICKLOOKABLE;
    else if (ev == BC_EV_COPY_FILE) need = BC_CAP_FILE;
    else if (ev == BC_EV_TERMINAL) need = BC_CAP_FOLDER;
    if (need == 0u || (cap & need) == 0u) {
        return;
    }
    if (ev != BC_EV_REVEAL || (cap & BC_CAP_OTHER_STAYS) == 0u) {
        bc_dismiss_panel_visual(BC_DISMISS_ACTIVATED, 0);
    }
    bc_emit_event(ev, idx);
}

static NSColor *bc_rgba(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [NSColor colorWithSRGBRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static NSColor *bc_muted(CGFloat alpha) {
    return [g_theme.muted colorWithAlphaComponent:alpha];
}

typedef struct {
    char symbol[13];
    uint8_t r, g, b;
} bc_look_t;

static const bc_look_t BC_LOOKS[10] = {
    { "drop", 224, 72, 86 },
    { "drop", 72, 156, 248 },
    { "rain", 54, 198, 208 },
    { "sun.max.fill", 250, 204, 72 },
    { "hexagon.fill", 240, 154, 48 },
    { "leaf.fill", 88, 196, 124 },
    { "flame.fill", 255, 116, 66 },
    { "moon.fill", 154, 150, 255 },
    { "blossom", 255, 138, 180 },
    { "pearl", 214, 218, 232 },
};

static void bc_compute_theme(uint32_t theme_id, uint32_t accent_rgb, uint32_t has_accent, uint32_t bg_rgb, uint32_t has_bg) {
    static const struct {
        uint8_t top[3], bottom[3], accent[3];
    } colors[] = {
        { {31,31,36}, {19,19,23}, {247,76,104} },
        { {34,36,40}, {20,22,26}, {148,163,184} },
        { {18,26,44}, {11,15,26}, {96,165,250} },
        { {42,28,16}, {22,15,10}, {245,158,11} },
        { {16,36,28}, {10,20,16}, {52,211,153} },
        { {250,248,248}, {236,234,238}, {212,54,68} }
    };
    const typeof(colors[0]) *preset = &colors[theme_id < 6 ? theme_id : 0];
    const bc_look_t *look = &BC_LOOKS[g_look];
    BOOL light = theme_id == 5;
    CGFloat ar = preset->accent[0], ag = preset->accent[1], ab = preset->accent[2];
    g_theme.top = bc_rgba(preset->top[0], preset->top[1], preset->top[2], 1);
    g_theme.bottom = bc_rgba(preset->bottom[0], preset->bottom[1], preset->bottom[2], 1);

    if (g_look != 0) {
        CGFloat mul = light ? 0.8 : 1.0;
        ar = look->r * mul;
        ag = look->g * mul;
        ab = look->b * mul;
        if (theme_id == 0) {
            g_theme.top = bc_rgba(12 + ar * 0.125, 12 + ag * 0.125, 12 + ab * 0.125, 1);
            g_theme.bottom = bc_rgba(8 + ar * 0.045, 8 + ag * 0.045, 8 + ab * 0.045, 1);
        }
    }
    if (has_bg) {
        CGFloat br = (CGFloat)((bg_rgb >> 16) & 0xFFu);
        CGFloat bg = (CGFloat)((bg_rgb >> 8) & 0xFFu);
        CGFloat bb = (CGFloat)(bg_rgb & 0xFFu);
        CGFloat lum = 0.299 * br + 0.587 * bg + 0.114 * bb;
        light = lum > 160;
        g_theme.top = bc_rgba(br, bg, bb, 1);
        CGFloat mul = light ? 0.92 : 0.55;
        g_theme.bottom = bc_rgba(br * mul, bg * mul, bb * mul, 1);
    }
    if (has_accent) {
        ar = (CGFloat)((accent_rgb >> 16) & 0xFFu);
        ag = (CGFloat)((accent_rgb >> 8) & 0xFFu);
        ab = (CGFloat)(accent_rgb & 0xFFu);
    }
    g_theme.is_light = light;
    g_theme.accent = bc_rgba(ar, ag, ab, 1);
    g_theme.selection = [g_theme.accent colorWithAlphaComponent:light ? 0.13 : 0.27];
    g_theme.primary = light ? bc_rgba(22, 22, 26, 1) : bc_rgba(252, 251, 254, 1);
    g_theme.secondary = light ? bc_rgba(46, 46, 54, 0.92) : bc_rgba(230, 232, 236, 0.92);
    g_theme.muted = light ? bc_rgba(104, 104, 114, 1) : bc_rgba(202, 202, 213, 0.95);
    g_theme.path = light ? bc_rgba(68, 68, 78, 0.88) : bc_rgba(223, 224, 235, 0.90);
    g_theme.symbol = light ? bc_rgba(ar * 0.72, ag * 0.72, ab * 0.72, 1)
        : bc_rgba(MIN(255, ar * 0.7 + 82), MIN(255, ag * 0.7 + 82), MIN(255, ab * 0.7 + 82), 1);
    g_theme_gen++;
}

static void bc_ensure_theme(void) {
    if (!g_theme.primary) {
        bc_compute_theme(0, 0, 0, 0, 0);
    }
}

static void bc_draw_drop_at(CGFloat x, CGFloat y, CGFloat size, NSColor *fillColor) {
    NSBezierPath *drop = [NSBezierPath bezierPath];
    CGFloat cx = x + size * 0.5;
    CGFloat topY = y + size * 0.90;
    CGFloat botY = y + size * 0.14;
    CGFloat rx = size * 0.30;
    CGFloat midY = y + size * 0.40;
    [drop moveToPoint:NSMakePoint(cx, topY)];
    [drop curveToPoint:NSMakePoint(cx + rx, midY)
         controlPoint1:NSMakePoint(cx + rx * 0.45, y + size * 0.68)
         controlPoint2:NSMakePoint(cx + rx, y + size * 0.54)];
    [drop curveToPoint:NSMakePoint(cx, botY)
         controlPoint1:NSMakePoint(cx + rx, botY + size * 0.05)
         controlPoint2:NSMakePoint(cx + rx * 0.52, botY)];
    [drop curveToPoint:NSMakePoint(cx - rx, midY)
         controlPoint1:NSMakePoint(cx - rx * 0.52, botY)
         controlPoint2:NSMakePoint(cx - rx, botY + size * 0.05)];
    [drop curveToPoint:NSMakePoint(cx, topY)
         controlPoint1:NSMakePoint(cx - rx, y + size * 0.54)
         controlPoint2:NSMakePoint(cx - rx * 0.45, y + size * 0.68)];
    [drop closePath];
    [fillColor setFill];
    [drop fill];

    if (fillColor != [NSColor blackColor]) {
        NSBezierPath *glint = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - rx * 0.48, midY + size * 0.02, size * 0.11, size * 0.20)];
        [bc_rgba(255, 225, 228, 0.35) setFill];
        [glint fill];
    }
}

static NSImage *bc_look_image(uint32_t look, CGFloat size, NSColor *color) {
    NSString *symbol = [NSString stringWithUTF8String:BC_LOOKS[look < 10u ? look : 0u].symbol];
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(size, size)];
    [img lockFocus];
    [color setFill];
    if ([symbol isEqualToString:@"drop"]) {
        bc_draw_drop_at(0, 0, size, color);
    } else if ([symbol isEqualToString:@"rain"]) {
        bc_draw_drop_at(size * -0.06, size * 0.30, size * 0.62, color);
        bc_draw_drop_at(size * 0.42, size * 0.36, size * 0.62, color);
        bc_draw_drop_at(size * 0.16, size * -0.05, size * 0.70, color);
    } else if ([symbol isEqualToString:@"blossom"]) {
        CGFloat petal = size * 0.38;
        for (int i = 0; i < 5; i++) {
            CGFloat a = M_PI_2 + (CGFloat)i * 2.0 * M_PI / 5.0;
            CGFloat x = size * (0.5 + 0.235 * cos(a)), y = size * (0.48 + 0.235 * sin(a));
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - petal * 0.5, y - petal * 0.5, petal, petal)] fill];
        }
        [bc_rgba(255, 236, 190, 1.0) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(size * 0.40, size * 0.38, size * 0.20, size * 0.20)] fill];
    } else if ([symbol isEqualToString:@"pearl"]) {
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(size * 0.16, size * 0.16, size * 0.68, size * 0.68)] fill];
        [bc_rgba(255, 255, 255, 0.85) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(size * 0.30, size * 0.54, size * 0.18, size * 0.16)] fill];
    } else {
        NSImageSymbolConfiguration *cfg = [[NSImageSymbolConfiguration configurationWithPointSize:size * 0.78 weight:NSFontWeightSemibold]
            configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ color ]]];
        NSImage *glyph = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:cfg];
        CGFloat scale = MIN(1.0, size * 0.94 / MAX(glyph.size.width, glyph.size.height));
        NSSize fit = NSMakeSize(glyph.size.width * scale, glyph.size.height * scale);
        [glyph drawInRect:NSMakeRect((size - fit.width) * 0.5, (size - fit.height) * 0.5, fit.width, fit.height)];
    }
    [img unlockFocus];
    return img;
}

static NSString *bc_symbol_for_icon_id(uint32_t icon_id) {
    static const char *const SYMS[] = {
        "macwindow",
        "slider.horizontal.3",
        "arrow.clockwise",
        "globe",
        "folder",
        "terminal",
        "textformat",
        "rectangle.lefthalf.filled",
        "rectangle.righthalf.filled",
        "rectangle.tophalf.filled",
        "rectangle.bottomhalf.filled",
        "arrow.up.left.and.arrow.down.right",
        "rectangle.center.inset.filled",
        "display.2",
        "xmark.rectangle",
        "bolt.slash.circle",
        "arrow.up.forward.app",
        "arrow.forward.folder",
        "eye",
        "doc.on.doc",
        "chevron.right",
        "keyboard",
        "questionmark.circle",
        "magnifyingglass",
        "arrow.left.arrow.right",
        "ellipsis.circle",
        "doc.text.magnifyingglass",
        "link",
        "moon.zzz",
        "display",
        "circle.lefthalf.filled",
        "paintpalette",
    };
    return @(SYMS[icon_id]);
}

static NSString *bc_display_parent_path(NSString *target) {
    NSString *parent = [target stringByDeletingLastPathComponent];
    if (!parent.length) return @"";
    NSString *home = NSHomeDirectory();
    if ([parent isEqualToString:home]) return @"Home";
    if (![parent hasPrefix:[home stringByAppendingString:@"/"]]) return parent;
    NSString *path = [parent substringFromIndex:home.length + 1];
    NSString *cloud = @"Library/Mobile Documents/com~apple~CloudDocs";
    if ([path isEqualToString:cloud]) return @"iCloud Drive";
    if ([path hasPrefix:[cloud stringByAppendingString:@"/"]]) path = [@"iCloud Drive" stringByAppendingString:[path substringFromIndex:cloud.length]];
    return [path stringByReplacingOccurrencesOfString:@"/" withString:@" › "];
}

static NSString *bc_date_words(int64_t secs) {
    static NSDateFormatter *date;
    if (!date) {
        date = [NSDateFormatter new];
        date.dateStyle = NSDateFormatterMediumStyle;
        date.doesRelativeDateFormatting = YES;
    }
    return [date stringFromDate:[NSDate dateWithTimeIntervalSince1970:secs]];
}

static CGFloat bc_parent_width(void) {
    return g_panel_w < 560 ? 56 : 136;
}

static BOOL bc_is_opening(void) {
    return (g_mode_flags & BC_MODE_OPENING) != 0u && g_result_count > 0;
}

static NSString *bc_row_detail(uint32_t i, BOOL runningList) {
    if (g_result_kinds[i] != 2 && g_result_kinds[i] != 3) {
        if (!runningList && (g_result_caps[i] & BC_CAP_RUNNING) && !g_result_details[i].length) return @"Running";
        return g_result_details[i];
    }
    if ((g_mode_flags & BC_MODE_BROWSING) != 0u) {
        return @"";
    }
    if (g_result_details[i].length > 0) {
        return g_result_details[i];
    }
    return bc_display_parent_path(g_result_targets[i]);
}

static void bc_refresh_row_icons(void);

static void bc_load_file_icon(NSString *key, NSString *target) {
    static NSOperationQueue *queue = nil;
    if (queue == nil) {
        queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 4;
        queue.qualityOfService = NSQualityOfServiceUserInitiated;
    }
    [queue addOperationWithBlock:^{
        NSImage *image = [[NSWorkspace sharedWorkspace] iconForFile:target];
        dispatch_async(dispatch_get_main_queue(), ^{
            g_icon_cache[key] = image;
            if (image != nil) {
                bc_refresh_row_icons();
            }
        });
    }];
}

static NSImage *bc_document_icon(NSString *extension) {
    const char *ext = extension.UTF8String;
    NSColor *color;
    if (!strcmp(ext, "pdf")) color = bc_rgba(216, 52, 62, 1);
    else if (!strcmp(ext, "docx") || !strcmp(ext, "doc")) color = bc_rgba(36, 104, 207, 1);
    else if (!strcmp(ext, "xlsx") || !strcmp(ext, "xls") || !strcmp(ext, "csv")) color = bc_rgba(18, 134, 85, 1);
    else if (!strcmp(ext, "pptx") || !strcmp(ext, "ppt")) color = bc_rgba(194, 80, 34, 1);
    else return nil;
    NSString *label = extension.uppercaseString;
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(26, 26)];
    [img lockFocus];
    NSImage *sheet = [NSImage imageWithSystemSymbolName:@"doc.fill" accessibilityDescription:nil];
    [[sheet imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.whiteColor]]]
        drawInRect:NSMakeRect(3, 0, 20, 26) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1, 3, 24, 12) xRadius:3 yRadius:3] fill];
    NSDictionary *style = @{NSFontAttributeName: [NSFont systemFontOfSize:label.length > 3 ? 7 : 8 weight:NSFontWeightBold], NSForegroundColorAttributeName: NSColor.whiteColor};
    [label drawAtPoint:NSMakePoint(13 - [label sizeWithAttributes:style].width * 0.5, 4) withAttributes:style];
    [img unlockFocus];
    return img;
}

static NSImage *bc_icon_for_result(uint8_t kind, uint32_t caps, NSString *target) {
    if (g_icon_cache == nil) {
        g_icon_cache = [NSMutableDictionary dictionary];
    }
    uint32_t icon_id = (caps >> 8) & 0x1Fu;
    uint32_t look = (caps >> 16) & 0xFu;
    BOOL drawn = kind == 4 && ![target hasPrefix:@"/"];
    if (kind == 4 && !drawn) {
        kind = target.pathExtension.length == 0 ? 3 : 0;
    }
    NSString *key = nil;
    if (kind == 1) {
        key = [NSString stringWithFormat:@"cmd:%u:%u", icon_id, look];
    } else if (kind == 2 && target.length > 0) {
        NSString *ext = target.pathExtension.lowercaseString;
        if ([ext isEqualToString:@"app"] || [ext isEqualToString:@"icns"]) {
            key = [NSString stringWithFormat:@"2:%@", target];
        } else if (ext.length > 0) {
            key = [NSString stringWithFormat:@"ext:%@", ext];
        } else {
            key = @"ext:__plain__";
        }
    } else if (kind == 3 && target.length > 0) {
        NSString *home = NSHomeDirectory();
        NSString *parent = [target stringByDeletingLastPathComponent];
        if ([parent isEqualToString:home] || [target isEqualToString:@"/Applications"]) {
            key = [NSString stringWithFormat:@"3:%@", target];
        } else {
            key = @"3:__folder__";
        }
    } else {
        key = [NSString stringWithFormat:@"%u:%@", kind, target];
    }
    NSImage *cached = g_icon_cache[key];
    if (cached != nil) {
        return cached;
    }
    NSImage *img = kind == 2 ? bc_document_icon(target.pathExtension.lowercaseString) : nil;
    if (!img && kind != 1 && !drawn && target.length > 0) {
        bc_load_file_icon(key, target);
        img = [NSImage imageWithSystemSymbolName:(kind == 3 ? @"folder" : (kind == 2 ? @"doc" : @"app")) accessibilityDescription:nil];
    } else if (look > 0u && look <= 10u) {
        const bc_look_t *l = &BC_LOOKS[look - 1u];
        img = bc_look_image(look - 1u, 18.0, bc_rgba(l->r, l->g, l->b, 1.0));
    }
    if (img == nil) {
        NSString *sym = drawn ? target : bc_symbol_for_icon_id(icon_id);
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:14.0 weight:NSFontWeightMedium];
        img = [[NSImage imageWithSystemSymbolName:sym accessibilityDescription:nil] imageWithSymbolConfiguration:cfg];
        if (img == nil && drawn && ![target canBeConvertedToEncoding:NSASCIIStringEncoding]) {
            img = [NSImage imageWithSize:NSMakeSize(26.0, 26.0) flipped:NO drawingHandler:^BOOL(NSRect box) {
                NSDictionary *look_of = @{ NSFontAttributeName: [NSFont systemFontOfSize:20.0] };
                NSSize size = [target sizeWithAttributes:look_of];
                [target drawAtPoint:NSMakePoint((box.size.width - size.width) * 0.5, (box.size.height - size.height) * 0.5) withAttributes:look_of];
                return YES;
            }];
        }
        if (img == nil) {
            img = bc_look_image(0, 20.0, bc_rgba(226, 92, 104, 1.0));
        }
    }
    if (img != nil) {
        g_icon_cache[key] = img;
    }
    return img;
}

static NSRect bc_label_frame(NSTextField *label, CGFloat x, CGFloat midY, CGFloat w) {
    CGFloat h = ceil(label.intrinsicContentSize.height);
    return NSMakeRect(x - BC_LABEL_INSET, floor((midY - h * 0.5) * 2.0) * 0.5, w, h);
}

static CGFloat bc_label_width(NSTextField *label) {
    return ceil(label.intrinsicContentSize.width) + 2.0 * BC_LABEL_INSET;
}

static void bc_refresh_selection_visuals(void);

static BOOL bc_show_back(void) {
    return (g_mode_flags & (BC_MODE_BROWSING | BC_MODE_ACTIONS | BC_MODE_HELP)) != 0u;
}

@interface ClaretRowView : NSButton <NSDraggingSource>
@end

static CGFloat bc_text_width(NSString *text, NSFont *font) {
    return ceil([text sizeWithAttributes:@{NSFontAttributeName:font}].width);
}

static void bc_draw_label(NSString *text, NSFont *font, NSColor *color, CGFloat x, CGFloat mid, CGFloat width, NSLineBreakMode wrap, NSTextAlignment align) {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.lineBreakMode = wrap;
    p.alignment = align;
    CGFloat h = ceil(font.ascender - font.descender + font.leading);
    NSRect box = NSMakeRect(x, round(mid - h / 2), width, h + 2);
    NSDictionary *style = @{NSFontAttributeName:font, NSForegroundColorAttributeName:color, NSParagraphStyleAttributeName:p};
    [text drawInRect:box withAttributes:style];
}

static void bc_keycap(NSString *keys, NSColor *ink, CGFloat x, CGFloat mid, CGFloat w) {
    bc_draw_label(keys, [NSFont systemFontOfSize:11], ink, x, mid, w, NSLineBreakByClipping, NSTextAlignmentCenter);
}

@implementation ClaretRowView {
    uint32_t rowIndex;
    uint32_t lastThemeGen;
    uint32_t lastCaps;
    uint8_t lastKind;
    BOOL selected;
    BOOL keyed;
}

- (instancetype)initWithFrame:(NSRect)frame rowIndex:(uint32_t)idx {
    self = [super initWithFrame:frame];
    if (self != nil) {
        rowIndex = idx;
        self.bordered = NO;
        self.focusRingType = NSFocusRingTypeNone;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 8;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
    }
    return self;
}

- (void)applySelected:(BOOL)on kind:(uint8_t)kind {
    uint32_t caps = g_result_caps[rowIndex];
    if (g_current_query.length) caps &= ~BC_CAP_SECTION;
    if (selected == on && lastKind == kind && keyed == g_keys_shown &&
        lastThemeGen == g_theme_gen && lastCaps == caps) return;
    selected = on;
    keyed = g_keys_shown;
    lastKind = kind;
    lastThemeGen = g_theme_gen;
    lastCaps = caps;
    self.layer.backgroundColor = selected ? g_theme.selection.CGColor : nil;
    self.needsDisplay = YES;
}

- (NSRect)iconFrame {
    return NSMakeRect(16, NSMidY(self.bounds) - 13, 26, 26);
}

- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    if (rowIndex >= g_result_count) return;
    NSString *detail = g_result_details[rowIndex];
    NSRect box = self.bounds;
    if (rowIndex && (lastCaps & BC_CAP_SECTION)) {
        [bc_muted(0.15) setFill];
        NSRectFillUsingOperation(NSMakeRect(16, 0, box.size.width - 32, 1), NSCompositingOperationSourceOver);
    }
    CGFloat mid = NSMidY(box);
    NSColor *primary = selected ? g_search_field.textColor : g_theme.secondary;
    NSColor *secondary = selected ? g_theme.path : g_theme.muted;
    if (lastCaps & BC_CAP_ALERT) secondary = selected ? primary : g_theme.accent;
    NSRect frame = self.iconFrame;
    NSImage *icon = self.image;
    BOOL symbol = lastKind == 1 || (lastKind == 4 && icon.symbolConfiguration);
    if (symbol) {
        NSColor *tint = selected ? g_theme.symbol : g_theme.path;
        icon = [icon imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[tint]]] ?: icon;
    }
    CGFloat side = MAX(icon.size.width, icon.size.height);
    if (side > 0) {
        CGFloat scale = symbol ? MIN(1, 26 / side) : 26 / side;
        frame = NSInsetRect(frame, (26 - icon.size.width * scale) / 2, (26 - icon.size.height * scale) / 2);
        [icon drawInRect:frame fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
    if (lastCaps & BC_CAP_RUNNING) {
        [g_theme.accent setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(26.5, mid + 14, 5, 5)] fill];
    }
    CGFloat x = BC_TEXT_X - BC_LIST_PAD, right = box.size.width - (BC_EDGE - BC_LIST_PAD);
    CGFloat hint = 0;
    NSString *date = detail.length ? g_result_dates[rowIndex] : nil;
    if (keyed) {
        NSString *s = [NSString stringWithFormat:@"⌘%u", rowIndex + 1];
        hint = 36;
        bc_draw_label(s, [NSFont systemFontOfSize:12], primary, right - hint, mid, hint, NSLineBreakByClipping, NSTextAlignmentRight);
    }
    CGFloat room = right - x - hint - 10;
    NSFont *name = [NSFont systemFontOfSize:15 weight:selected ? NSFontWeightMedium : NSFontWeightRegular];
    NSFont *small = [NSFont systemFontOfSize:11.5];
    BOOL file = lastKind == 2 || lastKind == 3;
    if (!keyed && g_folder && lastKind == 3) {
        bc_draw_label(@"›", [NSFont systemFontOfSize:18], secondary, right - 14, mid - 1, 14, NSLineBreakByClipping, NSTextAlignmentRight);
        room -= 18;
    }
    if (!keyed && detail.length) {
        if (file || (g_mode_flags & BC_MODE_WEB_OR_SCRIPTS)) {
            if (date) {
                right -= BC_DATE_WIDTH;
                bc_draw_label(date, small, selected ? secondary : g_keys_label.textColor, right, mid + 9, BC_DATE_WIDTH, NSLineBreakByTruncatingTail, NSTextAlignmentRight);
                right -= 12;
            }
            if (selected && file && !g_up_button.hidden && !g_folder) right -= bc_parent_width() + 6;
            bc_draw_label(detail, small, secondary, x, mid + 9, right - x, NSLineBreakByTruncatingMiddle, NSTextAlignmentLeft);
            mid -= 8;
        } else if ((g_mode_flags & BC_MODE_CHOICES) && lastKind == 1) {
            CGFloat w = bc_text_width(detail, small) + 10;
            bc_keycap(detail, secondary, right - w, mid, w);
            room -= w + 6;
        } else {
            CGFloat w = MIN(bc_text_width(detail, small) + 2, room * 0.56);
            bc_draw_label(detail, small, secondary, x + room - w, mid, w, NSLineBreakByTruncatingTail, NSTextAlignmentRight);
            room -= w + 8;
        }
    }
    bc_draw_label(g_result_names[rowIndex], name, primary, x, mid, room, file ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail, NSTextAlignmentLeft);
}

- (void)showActions {
    if (rowIndex < g_result_count && (g_mode_flags & BC_MODE_ACTIONS) == 0u) {
        g_selected = (int32_t)rowIndex;
        bc_refresh_selection_visuals();
        bc_emit_event(BC_EV_ACTIONS, rowIndex);
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    (void)event;
    [self showActions];
}

- (void)activate {
    if (rowIndex < g_result_count) {
        g_selected = (int32_t)rowIndex;
        bc_pick(rowIndex);
    }
}

- (void)mouseDown:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagControl) != 0u) {
        [self showActions];
    } else if (rowIndex < g_result_count) {
        g_selected = (int32_t)rowIndex;
        g_pressed_row = bc_row_identity(rowIndex);
        g_pressed_at = event.locationInWindow;
        bc_refresh_selection_visuals();
    }
}

- (BOOL)isPressedRow {
    return g_pressed_row != nil && rowIndex < g_result_count && [bc_row_identity(rowIndex) isEqual:g_pressed_row];
}

- (void)mouseUp:(NSEvent *)event {
    BOOL same = [self isPressedRow];
    g_pressed_row = nil;
    if (same && NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) {
        [self activate];
    }
}

- (void)mouseDragged:(NSEvent *)event {
    NSPoint from = g_pressed_at, to = event.locationInWindow;
    if (![self isPressedRow] || (g_result_caps[rowIndex] & BC_CAP_DRAGGABLE) == 0u || hypot(to.x - from.x, to.y - from.y) < BC_DRAG_SLOP) {
        return;
    }
    NSString *path = g_result_targets[rowIndex];
    g_pressed_row = nil;
    if (access(path.fileSystemRepresentation, F_OK) != 0) {
        return;
    }
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:[NSURL fileURLWithPath:path]];
    [item setDraggingFrame:self.iconFrame contents:self.image];
    g_dragging = YES;
    [self beginDraggingSessionWithItems:@[ item ] event:event source:self];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session;
    return context == NSDraggingContextOutsideApplication ? NSDragOperationCopy | NSDragOperationLink : NSDragOperationNone;
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation {
    (void)session;
    (void)point;
    g_dragging = NO;
    if (([NSEvent modifierFlags] & NSEventModifierFlagCommand) == 0u) {
        bc_cmd_changed(0);
    }
    if (operation != NSDragOperationNone) {
        bc_dismiss_panel_visual(BC_DISMISS_ACTIVATED, 1);
    } else if (!g_panel.isKeyWindow) {
        bc_dismiss_panel_visual(BC_DISMISS_BLUR, 1);
    }
}

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityButtonRole;
}

- (NSArray *)accessibilityChildren {
    return @[];
}

- (NSString *)accessibilityLabel {
    static NSString *const KINDS[4] = { @"app", @"command", @"file", @"folder" };
    NSString *label = self.title;
    if (lastKind < 4) {
        label = [NSString stringWithFormat:@"%@, %@", label, KINDS[lastKind]];
    }
    if (rowIndex < g_result_count && (g_result_caps[rowIndex] & BC_CAP_RUNNING) != 0u) {
        label = [label stringByAppendingString:@", running"];
    }
    return label;
}

- (BOOL)accessibilityPerformPress {
    if (rowIndex >= g_result_count) {
        return NO;
    }
    [self activate];
    return YES;
}

- (BOOL)accessibilityPerformShowMenu {
    if (rowIndex >= g_result_count) {
        return NO;
    }
    [self showActions];
    return YES;
}

@end

static BOOL bc_has_selection(void) {
    return (uint32_t)g_selected < g_result_count;
}

static BOOL bc_is_welcome(void) {
    return bc_is_opening() && (g_mode_flags & BC_MODE_NEW_USER) && g_hotkey_label.length;
}

static void bc_set_button(NSButton *button, NSString *title, uint32_t tag) {
    button.tag = tag;
    if (![button.title isEqualToString:title]) {
        button.title = title;
    }
}

static BOOL bc_has_locations(void) {
    return (g_mode_flags & BC_MODE_FILTER) && g_search_context.length;
}

static BOOL bc_can_help(void) {
    return ((g_mode_flags & BC_MODE_FILTER) || g_folder) && !g_capture;
}

static BOOL bc_offers_search(void) {
    return !g_details_open && (g_mode_flags & (BC_MODE_FINDER | BC_MODE_BROWSING)) == BC_MODE_FINDER;
}

static void bc_layout_footer(void) {
    BOOL picked = bc_has_selection();
    NSString *keys = g_capture ? @"Esc to cancel" : g_page_keys ?: picked ? g_result_keys[g_selected] : @"";
    BOOL finder = (g_mode_flags & BC_MODE_FINDER) != 0u;
    BOOL actions = picked && !(g_mode_flags & (BC_MODE_ACTIONS | BC_MODE_HELP)) && (g_result_caps[g_selected] & BC_CAP_ACTIONS);
    BOOL tool = g_details_open && !g_folder;
    BOOL into = actions && !g_folder && g_result_kinds[g_selected] == 3;
    BOOL preview = into || (actions && g_result_kinds[g_selected] == 2 && g_panel_w >= 555);
    BOOL help = !tool && bc_can_help();
    BOOL files = (g_mode_flags & BC_MODE_FILE_SEARCH) != 0u;
    CGFloat midY = BC_FOOTER_H * 0.5, right = g_panel_w - BC_EDGE + 2.0 * BC_LABEL_INSET;
    BOOL offer = bc_offers_search();
    NSString *primary = offer && g_selected ? (files ? @"Include apps  Return" : @"Review query  Return") : finder ? @"Search in Finder  Return" : nil;
    if (picked && !g_page_keys && !g_capture && g_result_kinds[g_selected] != 4) {
        primary = [keys stringByAppendingString:@"  Return"];
        keys = g_result_count > 1 ? @"↑↓ Select" : @"";
    }
    g_primary_button.hidden = !primary;
    if (primary) {
        CGFloat width = NSWidth(g_primary_button.frame);
        if (![g_primary_button.title isEqualToString:primary]) {
            g_primary_button.title = primary;
            width = bc_text_width(primary, g_primary_button.font) + 26;
        }
        g_primary_button.frame = NSMakeRect(g_panel_w - BC_EDGE - width, midY - 15, width, 30);
        right -= width + 8;
    }
    g_action_button.hidden = !actions && !offer;
    g_help_button.hidden = !help;
    g_preview_button.hidden = !preview && !offer;
    if (g_details_open) keys = g_page && !g_page.hidden ? @"↑↓ Scroll   Esc Close" : @"Esc to close";
    if (offer) {
        keys = @"↑↓ Select";
        BOOL brief = g_current_query.length > 16;
        bc_set_button(g_preview_button, brief ? @"Search in Finder" : [NSString stringWithFormat:@"Search for “%@” in Finder", g_current_query], BC_EV_ACTIVATE);
        bc_set_button(g_action_button, files ? @"Include apps  ⌘F" : brief ? @"Search Google…  ⌘G" : [NSString stringWithFormat:@"Search Google for “%@”  ⌘G", g_current_query], files ? BC_EV_TOGGLE_FILES : BC_EV_TOGGLE_WEB);
        g_preview_button.frame = NSMakeRect(10, BC_FOOTER_H + BC_LIST_PAD + 36, g_panel_w - 20, 36);
        g_action_button.frame = NSOffsetRect(g_preview_button.frame, 0, -36);
        g_preview_button.needsDisplay = g_action_button.needsDisplay = YES;
    } else if (actions) {
        bc_set_button(g_action_button, @"Actions  ⌘K", BC_EV_ACTIONS);
        g_action_button.frame = NSMakeRect(right - 90, midY - 16, 90, 32);
        right -= 98;
    }
    if (preview) {
        bc_set_button(g_preview_button, into ? @"Browse  Tab" : @"Quick Look  ⌘Y", into ? BC_EV_TAB : BC_EV_QUICKLOOK);
        CGFloat width = 100;
        g_preview_button.frame = NSMakeRect(right - width, midY - 16, width, 32);
        right -= width + 8;
    }
    CGFloat left = BC_EDGE;
    BOOL back = (g_mode_flags & (BC_MODE_BROWSING | BC_MODE_CHOICES)) != 0u;
    BOOL search = (g_mode_flags & (BC_MODE_FILTER | BC_MODE_WEB_OR_SCRIPTS)) == BC_MODE_FILTER && !g_details_open;
    if (g_folder) bc_set_button(g_back_button, g_editing_path ? @"Filter  Esc" : g_panel_w >= 540 ? @"‹ Back to search  Esc" : @"‹ Back  Esc", BC_EV_BACK);
    if (search) left += 78;
    else if (!picked && !keys.length && !back) keys = @"Esc to go back";
    if (!g_folder) {
        g_up_button.hidden = !actions || !bc_has_locations() || g_keys_shown || !(g_result_caps[g_selected] & BC_CAP_FILE);
        if (!g_up_button.hidden) {
            bc_set_button(g_up_button, g_panel_w < 560 ? @"⌘↑" : @"Parent folder  ⌘↑", BC_EV_TAB_BACK);
            CGFloat edge = g_panel_w - BC_EDGE - (g_result_dates[g_selected] ? BC_DATE_WIDTH + 12 : 0);
            g_up_button.frame = NSMakeRect(edge - bc_parent_width(), NSMinY(g_row_views[g_selected].frame) + 4, bc_parent_width(), 26);
        }
    }
    g_tool_button.hidden = !tool;
    if (tool) {
        g_tool_button.frame = NSMakeRect(left, midY - 11, 100, 22);
        left += 106;
    }
    if (!g_page_keys && right - left < (g_details_open ? bc_text_width(keys, g_keys_label.font) + 4 : 62)) {
        keys = g_details_open && right - left >= 30 ? @"Esc" : @"";
    }
    if (![g_keys_label.stringValue isEqualToString:keys]) g_keys_label.stringValue = keys;
    CGFloat w = keys.length ? MAX(0, MIN(right - left, bc_label_width(g_keys_label))) : 0;
    if (search) {
        g_back_button.frame = NSMakeRect(BC_EDGE + (w ? w + 8 : -12), midY - 15, 70, 30);
        left += w + 12;
    }
    g_keys_label.frame = bc_label_frame(g_keys_label, back || search ? BC_EDGE : (g_mode_flags & BC_MODE_FILTER) || !g_note.length ? left : right - w, midY, w);
    NSString *note = (g_mode_flags & BC_MODE_FILTER) ? nil : g_note;
    g_hint_label.hidden = g_capture || (g_mode_flags & BC_MODE_CAREFUL) || !note.length;
    if (g_hint_label.hidden) return;
    if (![g_hint_label.stringValue isEqualToString:note]) g_hint_label.stringValue = note;
    CGFloat hw = bc_label_width(g_hint_label);
    if (g_folder) {
        g_hint_label.frame = bc_label_frame(g_hint_label, g_panel_w - BC_EDGE - hw, g_laid_out_h - BC_HEADER_H - BC_HEADING_MID, hw);
        return;
    }
    g_hint_label.frame = bc_label_frame(g_hint_label, left, midY, hw);
    g_hint_label.hidden = hw + left + 10.0 > right - (back ? 0 : w);
}

static void bc_refresh_selection_visuals(void) {
    for (uint32_t i = 0; i < g_result_count; i++) {
        [g_row_views[i] applySelected:((int32_t)i == g_selected) kind:g_result_kinds[i]];
    }
    bc_layout_footer();
}

static void bc_show_keys(BOOL shown) {
    if (g_keys_shown == shown) {
        return;
    }
    g_keys_shown = shown;
    bc_refresh_selection_visuals();
}

static BOOL bc_scroll_to(int64_t first) {
    int64_t last = (int64_t)g_total - (int64_t)g_result_count;
    first = MAX(0, first);
    if (last <= 0 || MIN(first, last) == (int64_t)g_first) {
        return NO;
    }
    g_first = (uint32_t)MIN(first, last);
    bc_emit_event(BC_EV_SCROLL, (uint32_t)first);
    return YES;
}

void bc_announce(NSWindow *from, NSString *words) {
    if ([NSWorkspace sharedWorkspace].isVoiceOverEnabled) {
        NSAccessibilityPostNotificationWithUserInfo(from, NSAccessibilityAnnouncementRequestedNotification, @{
            NSAccessibilityAnnouncementKey: words,
            NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh),
        });
    }
}

static void bc_announce_selection(void) {
    bc_announce(g_panel, g_row_views[(NSUInteger)g_selected].accessibilityLabel);
}

static void bc_move_selection(int32_t by) {
    if (g_page && !g_page.hidden) {
        NSPoint at = g_page.contentView.bounds.origin;
        CGFloat last = MAX(0.0, g_page.documentView.frame.size.height - g_page.contentView.bounds.size.height);
        [g_page.contentView scrollToPoint:NSMakePoint(0.0, MAX(0.0, MIN(last, at.y + (CGFloat)by * 48.0)))];
        [g_page reflectScrolledClipView:g_page.contentView];
        return;
    }
    if (g_result_count == 0) {
        if (bc_offers_search()) {
            g_selected = !g_selected;
            bc_layout_footer();
            bc_announce(g_panel, g_selected ? g_action_button.title : g_preview_button.title);
        }
        return;
    }
    int32_t n = (int32_t)g_result_count;
    int32_t to = g_selected + by;
    if (to < 0 || to >= n) {
        BOOL down = to >= n;
        if (bc_scroll_to((int64_t)g_first + by)) {
            g_announce = YES;
            return;
        }
        BOOL page = by * by > 1;
        g_selected = down == page ? n - 1 : 0;
        if (!page && bc_scroll_to(down ? 0 : UINT32_MAX)) {
            g_announce = YES;
            return;
        }
    } else {
        g_selected = to;
    }
    bc_refresh_selection_visuals();
    bc_announce_selection();
}

static void bc_apply_placeholder(void) {
    g_title_changed = NO;
    g_droplet_view.image = g_folder ? [NSImage imageNamed:NSImageNameFolder] : (g_mode_flags & BC_MODE_CHOICES) && g_search_context.length && g_result_count ? bc_icon_for_result((g_result_caps[0] & BC_CAP_FOLDER) ? 3 : 2, 0, g_search_context) : g_search_icon;
    BOOL titled = g_title.length && !(g_mode_flags & BC_MODE_CHOICES);
    NSString *ph = (g_mode_flags & BC_MODE_CHOICES) ? (g_result_count && !g_result_kinds[0] ? @"Filter apps" : @"Filter actions") : g_title.length ? g_title : g_folder ? @"Filter this folder"
        : (g_mode_flags & BC_MODE_FILE_SEARCH) ? @"File name"
        : g_cfg_placeholder;
    g_search_field.placeholderAttributedString = [[NSAttributedString alloc]
        initWithString:ph
            attributes:@{
                NSForegroundColorAttributeName: titled
                    ? g_theme.primary
                    : bc_muted(0.94),
                NSFontAttributeName: titled ? [NSFont systemFontOfSize:17.0 weight:NSFontWeightSemibold] : [NSFont systemFontOfSize:g_panel_w < 555 ? 12 : 17],
                NSBaselineOffsetAttributeName: @-3.0,
            }];
    g_prompt_pending = g_search_field.currentEditor.string.length != 0;
}

static NSScreen *bc_target_screen(void) {
    NSPoint mouse = [NSEvent mouseLocation];
    for (NSScreen *s in [NSScreen screens]) {
        if (NSPointInRect(mouse, s.frame)) {
            return s;
        }
    }
    return [NSScreen mainScreen];
}

static void bc_position_panel_for_height(CGFloat totalH) {
    if (NSIsEmptyRect(g_open_screen) || !g_panel.isVisible) g_open_screen = bc_target_screen().visibleFrame;
    NSRect vf = g_open_screen;
    if (NSIsEmptyRect(vf)) return;
    CGFloat pw = g_panel_w;
    CGFloat x = floor(vf.origin.x + (vf.size.width - pw) * 0.5);
    CGFloat topAnchor = vf.origin.y + vf.size.height * 0.80;
    CGFloat y = floor(topAnchor - totalH);
    if (y < vf.origin.y + 40.0) {
        y = vf.origin.y + 40.0;
    }
    NSRect targetFrame = NSMakeRect(x, y, pw, totalH);
    if (!NSEqualRects(g_panel.frame, targetFrame)) [g_panel setFrame:targetFrame display:NO];

    CGFloat headerY = totalH - BC_HEADER_H;
    BOOL browsing = (g_mode_flags & BC_MODE_BROWSING) != 0u;
    BOOL show = (g_mode_flags & BC_MODE_FILTER) != 0u;
    BOOL files = (g_mode_flags & BC_MODE_FILE_SEARCH) != 0u;
    BOOL back = browsing || (g_mode_flags & BC_MODE_ACTIONS) || ((g_mode_flags & BC_MODE_HELP) && !g_current_query.length);
    uint32_t header = g_mode_flags & (BC_MODE_BROWSING | BC_MODE_FILTER | BC_MODE_WEB_OR_SCRIPTS);
    BOOL choices = g_mode_flags & BC_MODE_CHOICES;
    if (back) header |= choices ? BC_MODE_CHOICES : BC_MODE_ACTIONS;
    BOOL welcome = bc_is_welcome();
    BOOL where = files || g_details_open || !g_result_count;
    for (uint32_t i = 0; i < g_result_count; i++) where |= (g_result_caps[i] & BC_CAP_FILE) != 0;
    where &= bc_has_locations();
    BOOL context = g_folder || where || welcome;
    if (header != g_header_mode) g_laid_out_h = 0.0;
    g_context_button.hidden = !context;
    g_header_mode = header;
    BOOL scoped = (g_mode_flags & BC_MODE_WEB_OR_SCRIPTS) != 0u;
    g_scope_button.hidden = !show || scoped;
    if (g_scope_button.state != files) g_scope_button.state = files;
    g_clear_button.hidden = (!show && !choices) || !g_current_query.length;
    g_back_button.hidden = !back && !scoped && (!show || g_details_open);
    g_browse_button.hidden = !show;
    if (!g_back_button.hidden && !g_folder) bc_set_button(g_back_button, scoped ? @"‹ All results" : show ? (g_current_query.length || files ? @"Clear  Esc" : @"Close  Esc") : @"‹ Back  Esc", BC_EV_BACK);
    if (pw != g_laid_out_w || totalH != g_laid_out_h) {
        g_laid_out_w = pw;
        g_laid_out_h = totalH;
        CGFloat midY = headerY + BC_HEADER_H * 0.5;
        CGFloat tools = browsing ? 112 : show ? 156 : 0;
        g_browse_button.frame = NSMakeRect(pw - 196, midY - 15, 144, 30);
        g_context_button.frame = browsing ? NSMakeRect(pw - 158, midY - 15, 106, 30) : NSMakeRect(pw - BC_EDGE - 276, headerY - 31, 154, 30);
        CGFloat fieldW = pw - BC_TEXT_X - BC_EDGE + 2.0 * BC_LABEL_INSET + 18;
        CGFloat offset = !back ? 0 : browsing && pw >= 540 ? 136 : 94;
        g_search_field.frame = bc_label_frame(g_search_field, BC_TEXT_X + 2.0 + offset, midY, fieldW - offset - tools - (show ? 81 : browsing ? 57 : choices ? 42 : 21));
        CGFloat end = NSMaxX(g_search_field.frame);
        g_scope_button.frame = NSMakeRect(pw - BC_EDGE - 110, headerY - 31, 110, 30);
        if (scoped || back) g_back_button.frame = scoped ? g_scope_button.frame : NSMakeRect(16, midY - 14, offset - 8, 28);
        g_clear_button.frame = NSMakeRect(end, midY - 15, 30, 30);
        g_help_button.frame = NSMakeRect(pw - BC_EDGE - 23, midY - 15, 30, 30);
        g_droplet_view.frame = NSMakeRect(BC_EDGE + 3 + offset, midY - 10, 20, 20);
        g_divider_bottom.frame = NSMakeRect(BC_EDGE, BC_FOOTER_H, pw - 2 * BC_EDGE, 1);
        g_search_well.frame = NSMakeRect(16 + offset, midY - 20, end + (show || choices ? 13 : -12) - offset, 40);
    }

    CGFloat listTop = headerY - BC_LIST_PAD - g_heading_h - g_whole_h;
    BOOL scrolling = g_details_open && g_page && !g_page.hidden;
    if (scrolling) [g_page setFrameOrigin:NSMakePoint(BC_EDGE + 3, listTop)];
    g_whole.hidden = g_whole_h == 0.0 || scrolling;
    if (!g_whole.hidden) {
        g_whole.frame = NSMakeRect(BC_EDGE, listTop + 4.0, pw - 2 * BC_EDGE, g_whole_h - 4.0);
    }
    g_context_button.toolTip = where ? g_search_context : welcome ? @"Change shortcut" : nil;
    g_path.hidden = !g_folder;
    g_heading.hidden = g_heading_h == 0.0 || g_folder;
    if (g_folder) {
        g_up_button.hidden = !g_search_context.length;
        bc_set_button(g_up_button, g_current_query.length > g_folder.length ? @"Clear  ⌘↑" : @"Parent  ⌘↑", BC_EV_TAB_BACK);
        CGFloat parent = g_up_button.hidden ? 0 : 102;
        CGFloat x = pw - BC_EDGE - parent - (g_note.length ? bc_text_width(g_note, g_hint_label.font) + 12 : 0);
        g_path.frame = NSMakeRect(BC_EDGE + parent, headerY - BC_HEADING_MID - 12, x - BC_EDGE, 24);
        g_up_button.frame = NSMakeRect(BC_EDGE, headerY - BC_HEADING_MID - 15, 92, 30);
        bc_set_button(g_context_button, @"Go to folder  ⌘L", 0);
    } else if (welcome) {
        bc_set_button(g_context_button, [NSString stringWithFormat:@"Opens with  %@", g_hotkey_label], BC_EV_CHANGE_HOTKEY);
    } else if (where) {
        bc_set_button(g_context_button, g_details_open ? @"Hide folders  ⌘I" : g_note, 0);
    }
    if (!g_heading.hidden) {
        CGFloat right = show ? pw - 310 : pw - BC_EDGE;
        CGFloat width = right - BC_EDGE - 4;
        g_heading.frame = bc_label_frame(g_heading, BC_EDGE, headerY - BC_HEADING_MID, width);
    }
    for (uint32_t i = 0; i < BC_MAX_RESULTS; i++) {
        ClaretRowView *rv = g_row_views[i];
        if (i < g_result_count) {
            CGFloat ry = listTop - (CGFloat)(i + 1) * g_row_h;
            NSRect rf = NSMakeRect(10, ry, pw - 20, g_row_h);
            if (!NSEqualRects(rv.frame, rf)) {
                rv.frame = rf;
            }
            rv.hidden = NO;
        } else {
            rv.hidden = YES;
        }
    }
    bc_refresh_selection_visuals();
}

static void bc_capture_prev_app(void) {
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    pid_t self_pid = getpid();
    if (front != nil && front.processIdentifier > 0 && front.processIdentifier != self_pid) {
        g_prev_pid = front.processIdentifier;
    }
}

static NSText *bc_focus_search_editor(NSString *text, BOOL update_text, BOOL select_all, BOOL clear_undo) {
    if (g_panel == nil || g_search_field == nil) {
        return nil;
    }
    NSString *q = text ?: @"";
    if (g_folder && select_all && !update_text && !clear_undo) {
        q = g_current_query;
        update_text = YES;
        g_editing_path = YES;
        bc_layout_footer();
    }
    if (!g_panel.isVisible) {
        if (update_text) {
            g_search_field.stringValue = q;
        }
        return nil;
    }
    NSText *editor = g_search_field.currentEditor;
    BOOL acquire = !editor || g_panel.firstResponder != editor;
    if (acquire) {
        if (update_text && !editor) g_search_field.stringValue = q;
        [g_panel makeFirstResponder:g_search_field];
        editor = g_search_field.currentEditor;
    }
    if (editor) {
        if (update_text && ![editor.string isEqualToString:q]) {
            [editor replaceCharactersInRange:NSMakeRange(0, editor.string.length) withString:q];
            clear_undo = YES;
        }
        if ((acquire || clear_undo) && [editor isKindOfClass:NSTextView.class]) {
            NSTextView *tv = (NSTextView *)editor;
            tv.insertionPointColor = g_theme.accent;
            tv.allowsUndo = YES;
            if (clear_undo) [tv.undoManager removeAllActions];
        }
        if (select_all && editor.string.length > 0) {
            [editor selectAll:nil];
        } else {
            NSRange end = NSMakeRange(editor.string.length, 0);
            if (!NSEqualRanges(editor.selectedRange, end)) editor.selectedRange = end;
        }
    }
    return editor;
}

static BOOL bc_has_query_text(void) {
    return g_current_query.length || g_search_field.currentEditor.string.length || g_search_field.stringValue.length;
}

static NSString *bc_edited_query(void) {
    NSString *text = [g_search_field.currentEditor.string copy] ?: g_search_field.stringValue;
    return g_folder && !g_editing_path ? [g_folder stringByAppendingString:text] : text;
}

static void bc_clear_search_field(void) {
    NSText *editor = bc_focus_search_editor(nil, NO, YES, NO);
    if (editor.string.length) {
        [editor delete:nil];
        return;
    }
    g_current_query = @"";
    g_search_field.stringValue = @"";
    g_selected = 0;
    bc_emit_event(BC_EV_QUERY, 0);
}

static void bc_return_pressed(void) {
    if (g_confirming_text) {
        NSTextView *editor = (NSTextView *)g_search_field.currentEditor;
        [editor unmarkText];
        [editor didChangeText];
        return;
    }
    if (bc_has_selection()) {
        bc_trigger_activate((uint32_t)g_selected);
    } else if (bc_offers_search() && g_selected) {
        bc_emit_event((uint32_t)g_action_button.tag, 0);
    } else if (!g_page_busy && (g_page_keys != nil || (g_result_count == 0 && !g_capture && bc_has_query_text()))) {
        bc_emit_event(BC_EV_ACTIVATE, UINT32_MAX);
    }
}

static void bc_escape(void) {
    if (g_details_open) {
        g_details_open = NO;
        bc_ui_render_results(g_mode_flags);
    } else if (g_editing_path && g_folder) {
        g_editing_path = NO;
        bc_focus_search_editor([g_current_query substringFromIndex:g_folder.length], YES, NO, NO);
        bc_layout_footer();
    } else if (g_capture || bc_show_back() || (g_mode_flags & BC_MODE_FILE_SEARCH)) {
        bc_emit_event(BC_EV_BACK, 0);
    } else if (bc_has_query_text()) {
        bc_clear_search_field();
    } else {
        bc_dismiss_panel_visual(BC_DISMISS_ESCAPE, 1);
    }
}

static void bc_request_show_panel(void) {
    if (g_panel == nil) {
        return;
    }
    bc_ql_close_if_visible();
    bc_capture_prev_app();
    bc_emit_event(BC_EV_SHOW, 0);
}

void bc_ui_present_panel(void) {
    if (g_panel == nil) {
        return;
    }
    @autoreleasepool {
        bc_guard_start();
        bc_take_keyboard();
        bc_focus_search_editor(nil, NO, g_pending_select_all, YES);
        g_pending_select_all = NO;
        [g_panel displayIfNeeded];
        [CATransaction flush];
        g_opened_at = CACurrentMediaTime();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (g_panel != nil && g_panel.isVisible) {
                bc_start_outside_click_watch();
            }
        });
    }
}

static void bc_toggle_panel(void) {
    if (g_panel == nil) {
        return;
    }
    if (g_panel.isVisible) {
        bc_dismiss_panel_visual(BC_DISMISS_HOTKEY, 1);
    } else {
        bc_request_show_panel();
    }
}

static const char BC_PRINTABLES[] = {
    [kVK_ANSI_A] = 'a', [kVK_ANSI_B] = 'b', [kVK_ANSI_C] = 'c',
    [kVK_ANSI_D] = 'd', [kVK_ANSI_E] = 'e', [kVK_ANSI_F] = 'f',
    [kVK_ANSI_G] = 'g', [kVK_ANSI_H] = 'h', [kVK_ANSI_I] = 'i',
    [kVK_ANSI_J] = 'j', [kVK_ANSI_K] = 'k', [kVK_ANSI_L] = 'l',
    [kVK_ANSI_M] = 'm', [kVK_ANSI_N] = 'n', [kVK_ANSI_O] = 'o',
    [kVK_ANSI_P] = 'p', [kVK_ANSI_Q] = 'q', [kVK_ANSI_R] = 'r',
    [kVK_ANSI_S] = 's', [kVK_ANSI_T] = 't', [kVK_ANSI_U] = 'u',
    [kVK_ANSI_V] = 'v', [kVK_ANSI_W] = 'w', [kVK_ANSI_X] = 'x',
    [kVK_ANSI_Y] = 'y', [kVK_ANSI_Z] = 'z', [kVK_ANSI_0] = '0',
    [kVK_ANSI_1] = '1', [kVK_ANSI_2] = '2', [kVK_ANSI_3] = '3',
    [kVK_ANSI_4] = '4', [kVK_ANSI_5] = '5', [kVK_ANSI_6] = '6',
    [kVK_ANSI_7] = '7', [kVK_ANSI_8] = '8', [kVK_ANSI_9] = '9',
    [kVK_ANSI_Slash] = '/', [kVK_ANSI_Period] = '.', [kVK_ANSI_Comma] = ',',
    [kVK_ANSI_Semicolon] = ';', [kVK_ANSI_Quote] = '\'', [kVK_ANSI_LeftBracket] = '[',
    [kVK_ANSI_RightBracket] = ']', [kVK_ANSI_Backslash] = '\\', [kVK_ANSI_Minus] = '-',
    [kVK_ANSI_Equal] = '=', [kVK_ANSI_Grave] = '`',
};

static const struct { char name[7]; uint8_t code; } BC_KEYS[] = {
    { "space", kVK_Space },
    { "return", kVK_Return },
    { "tab", kVK_Tab },
    { "escape", kVK_Escape },
    { "f1", kVK_F1 }, { "f2", kVK_F2 }, { "f3", kVK_F3 },
    { "f4", kVK_F4 }, { "f5", kVK_F5 }, { "f6", kVK_F6 },
    { "f7", kVK_F7 }, { "f8", kVK_F8 }, { "f9", kVK_F9 },
    { "f10", kVK_F10 }, { "f11", kVK_F11 }, { "f12", kVK_F12 },
    { "", 0 }
};

static void bc_capture_key(NSEvent *event) {
    NSEventModifierFlags m = event.modifierFlags;
    if (event.isARepeat) {
        return;
    }
    if (event.keyCode == kVK_Escape && (m & BC_MODS) == 0) {
        bc_escape();
        return;
    }
    UInt16 code = event.keyCode;
    char printable[2] = {code < sizeof(BC_PRINTABLES) ? BC_PRINTABLES[code] : 0};
    const char *key = printable;
    for (int i = 0; BC_KEYS[i].name[0] != '\0'; i++) {
        if (BC_KEYS[i].code == code) {
            key = BC_KEYS[i].name;
            break;
        }
    }
    snprintf(g_picked_hotkey, sizeof(g_picked_hotkey), "%s%s%s%s%s",
             (m & NSEventModifierFlagControl) ? "ctrl+" : "",
             (m & NSEventModifierFlagOption) ? "opt+" : "",
             (m & NSEventModifierFlagShift) ? "shift+" : "",
             (m & NSEventModifierFlagCommand) ? "cmd+" : "",
             key);
    bc_emit_event(BC_EV_HOTKEY, 0);
}

@implementation ClaretPanel

- (void)changeFolder:(NSPathControl *)sender {
    NSUInteger i = [sender.pathItems indexOfObject:sender.clickedPathItem];
    if (!g_folder || i == NSNotFound) return;
    NSArray *parts = [g_folder componentsSeparatedByString:@"/"];
    if (i + 1 >= parts.count) return;
    g_current_query = [[[parts subarrayWithRange:NSMakeRange(0, i + 1)] componentsJoinedByString:@"/"] stringByAppendingString:@"/"];
    g_editing_path = NO;
    g_selected = 0;
    bc_focus_search_editor(@"", YES, NO, NO);
    bc_emit_event(BC_EV_QUERY, 0);
}

- (void)clickAction:(NSButton *)sender {
    if (sender == g_back_button && (g_editing_path || (g_mode_flags & (BC_MODE_FILTER | BC_MODE_WEB_OR_SCRIPTS)) == BC_MODE_FILTER)) {
        bc_escape();
    } else if (sender == g_clear_button) {
        g_details_open = NO;
        bc_clear_search_field();
    } else if ((sender == g_context_button && !bc_is_welcome()) || (g_folder && sender == g_help_button)) {
        if (g_folder && sender == g_context_button) {
            bc_focus_search_editor(nil, NO, YES, NO);
        } else if (bc_has_locations() || g_folder) {
            g_details_open = !g_details_open;
            bc_ui_render_results(g_mode_flags);
        }
    } else if (sender.tag == BC_EV_OPEN_CONFIG) {
        bc_dismiss_panel_visual(BC_DISMISS_ACTIVATED, 0);
        bc_emit_event(BC_EV_OPEN_CONFIG, 0);
    } else if (sender == g_up_button) {
        bc_emit_event(BC_EV_TAB_BACK, (uint32_t)g_selected);
    } else if (sender.tag == BC_EV_TAB) {
        if (bc_has_selection()) bc_emit_event(BC_EV_TAB, (uint32_t)g_selected);
    } else if (sender.tag == BC_EV_QUICKLOOK) {
        if (bc_has_selection()) bc_trigger_path_action(BC_EV_QUICKLOOK, (uint32_t)g_selected);
    } else if (sender.tag == BC_EV_ACTIVATE) {
        if (sender == g_preview_button) g_selected = 0;
        bc_return_pressed();
    } else if (sender.tag == BC_EV_ACTIONS) {
        if (bc_has_selection()) {
            [g_row_views[g_selected] showActions];
        }
    } else {
        bc_emit_event((uint32_t)sender.tag, 0);
    }
}

- (BOOL)canBecomeKeyWindow {
    return YES;
}

- (BOOL)canBecomeMainWindow {
    return NO;
}

- (void)scrollWheel:(NSEvent *)event {
    g_wheel += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * g_row_h;
    int64_t steps = (int64_t)(g_wheel / g_row_h);
    if (steps != 0) {
        g_wheel -= (CGFloat)steps * g_row_h;
        bc_scroll_to((int64_t)g_first - steps);
    }
}

- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeFlagsChanged) {
        bc_cmd_changed(event.modifierFlags);
    } else if (event.type == NSEventTypeKeyDown) {
        g_keys_gen++;
        if (g_capture) {
            bc_capture_key(event);
            return;
        }
        unsigned short code = event.keyCode;
        NSEventModifierFlags mods = event.modifierFlags & BC_MODS;
        if (code == kVK_Space && !mods && bc_is_opening() && !bc_has_query_text()) {
            if (!event.isARepeat) bc_emit_event(BC_EV_TOGGLE_FILES, 0);
            return;
        }
        BOOL enter = code == kVK_Return || code == kVK_ANSI_KeypadEnter;
        BOOL arrow = code == kVK_DownArrow || code == kVK_UpArrow;
        if (enter || arrow || code == kVK_Escape || code == kVK_Tab) {
            if (event.isARepeat && (enter || (code == kVK_Escape && !mods))) return;
            NSTextView *editor = (NSTextView *)g_search_field.currentEditor;
            if (editor.hasMarkedText) {
                g_confirming_text = enter;
                [super sendEvent:event];
                g_confirming_text = NO;
                return;
            }
            if (arrow && mods == NSEventModifierFlagOption) {
                bc_move_selection(code == kVK_DownArrow ? BC_MAX_RESULTS : -BC_MAX_RESULTS);
                return;
            }
            BOOL backTab = code == kVK_Tab && mods == NSEventModifierFlagShift;
            if ((!mods || backTab) && !g_ev_count && !g_edit_pending && editor && self.firstResponder == editor) {
                [self keyDown:event];
                return;
            }
        }
    }
    [super sendEvent:event];
}

- (void)keyDown:(NSEvent *)event {
    unsigned short kc = event.keyCode;
    if (kc == kVK_Return || kc == kVK_ANSI_KeypadEnter) {
        bc_return_pressed();
        return;
    }
    if (kc == kVK_Escape) {
        bc_escape();
        return;
    }
    if (kc == kVK_DownArrow || kc == kVK_UpArrow) {
        bc_move_selection(kc == kVK_DownArrow ? 1 : -1);
        return;
    }
    if (kc == kVK_Tab) {
        bc_emit_event((event.modifierFlags & NSEventModifierFlagShift) ? BC_EV_TAB_BACK : BC_EV_TAB, (uint32_t)g_selected);
        return;
    }
    NSText *ed = bc_focus_search_editor(nil, NO, NO, NO);
    if (ed != nil) {
        [ed keyDown:event];
        return;
    }
    [super keyDown:event];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    g_keys_gen++;
    if (g_capture) {
        bc_capture_key(event);
        return YES;
    }
    NSEventModifierFlags mods = event.modifierFlags & BC_MODS;
    NSString *chars = event.charactersIgnoringModifiers;
    unichar ch = chars.length == 1 ? [chars characterAtIndex:0] : 0;
    if (ch >= 'A' && ch <= 'Z') ch += 'a' - 'A';
    if (mods == NSEventModifierFlagCommand && event.keyCode == kVK_UpArrow &&
        ((g_mode_flags & BC_MODE_BROWSING) || (bc_has_selection() && (g_result_caps[g_selected] & BC_CAP_FILE) && (!(g_mode_flags & BC_MODE_ACTIONS) || !(g_result_caps[g_selected] & BC_CAP_FOLDER))))) {
        bc_emit_event(BC_EV_TAB_BACK, (uint32_t)g_selected);
        return YES;
    }
    if (mods == NSEventModifierFlagCommand && event.keyCode == kVK_DownArrow && bc_has_selection() &&
        (g_result_caps[g_selected] & BC_CAP_TABBABLE)) {
        bc_emit_event(BC_EV_TAB, (uint32_t)g_selected);
        return YES;
    }
    if (mods == NSEventModifierFlagCommand && (event.keyCode == 36 || event.keyCode == 76)) {
        if (event.isARepeat) {
            return YES;
        }
        if (bc_has_selection()) {
            bc_trigger_path_action(BC_EV_REVEAL, (uint32_t)g_selected);
            return YES;
        }
        if (g_page_keys != nil) {
            bc_emit_event(BC_EV_REVEAL, UINT32_MAX - (uint32_t)g_page_busy);
            return YES;
        }
    }
    if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && ch) {
        if (ch == 'g' && bc_can_help()) {
            if (!event.isARepeat) {
                if (g_folder) bc_focus_search_editor(nil, NO, YES, NO);
                else bc_emit_event(BC_EV_BROWSE_HOME, 1);
            }
            return YES;
        }
        if ((ch == '?' || ch == '/') && bc_can_help()) {
            if (!event.isARepeat) [self clickAction:g_help_button];
            return YES;
        }
        if (ch == 'o') {
            if (bc_has_selection()) {
                if ((g_mode_flags & BC_MODE_CAREFUL) == 0u) {
                    bc_trigger_path_action(BC_EV_REVEAL, (uint32_t)g_selected);
                }
                return YES;
            }
        }
        if (ch == 'c') {
            if (bc_has_selection()) {
                bc_trigger_path_action(BC_EV_COPY_PATH, (uint32_t)g_selected);
                return YES;
            }
        }
    }
    if (ch == 'z' && (mods & ~NSEventModifierFlagShift) == NSEventModifierFlagCommand) {
        NSText *editor = g_search_field.currentEditor ?: bc_focus_search_editor(nil, NO, NO, NO);
        if (mods & NSEventModifierFlagShift) [editor.undoManager redo];
        else [editor.undoManager undo];
        if ([editor isKindOfClass:NSTextView.class] && ![bc_edited_query() isEqualToString:g_current_query]) {
            [(NSTextView *)editor didChangeText];
        }
        return YES;
    }
    if (mods == NSEventModifierFlagCommand && ch) {
        unichar key = ch;
        if ((key < '0' || key > '9') && event.keyCode < sizeof(BC_PRINTABLES)) key = BC_PRINTABLES[event.keyCode];
        uint32_t idx = key >= '1' && key <= '8' ? (uint32_t)(key - '1') : UINT32_MAX;
        if (idx != UINT32_MAX) {
            if (event.isARepeat) {
                return YES;
            }
            if (idx < g_result_count) {
                g_selected = (int32_t)idx;
                bc_refresh_selection_visuals();
                bc_pick(idx);
                return YES;
            }
        }
        if (ch == 'c' || ch == 'v' || ch == 'x' || ch == 'a') {
            NSText *ed = g_search_field.currentEditor ?: bc_focus_search_editor(nil, NO, NO, NO);
            if (ch == 'c') {
                if (ed && ed.selectedRange.length == 0 && bc_has_selection()) {
                    bc_trigger_path_action(BC_EV_COPY_FILE, (uint32_t)g_selected);
                } else {
                    [ed copy:self];
                }
            } else if (ch == 'v') [ed paste:self];
            else if (ch == 'x') [ed cut:self];
            else [ed selectAll:self];
            return YES;
        }
        if (ch == 'i' && bc_has_locations()) {
            if (!event.isARepeat) [self clickAction:g_context_button];
            return YES;
        }
        if (ch == 'l' && (g_mode_flags & BC_MODE_BROWSING)) {
            bc_focus_search_editor(nil, NO, YES, NO);
            return YES;
        }
        if (ch == 'b' || ch == 'f' || ch == 'g') {
            if (!event.isARepeat) bc_emit_event(ch == 'b' ? BC_EV_BROWSE_HOME : ch == 'f' ? BC_EV_TOGGLE_FILES : BC_EV_TOGGLE_WEB, 0);
            return YES;
        }
        if (ch == 'r') {
            bc_emit_event(BC_EV_REFRESH, 0);
            return YES;
        }
        if (ch == ',') {
            bc_dismiss_panel_visual(BC_DISMISS_ACTIVATED, 0);
            bc_emit_event(BC_EV_OPEN_CONFIG, 0);
            return YES;
        }
        if ((ch == 'y' || ch == 't') && bc_has_selection()) {
            if (!event.isARepeat) bc_trigger_path_action(ch == 'y' ? BC_EV_QUICKLOOK : BC_EV_TERMINAL, (uint32_t)g_selected);
            return YES;
        }
        if (ch == 'o' && bc_has_selection() && (g_result_caps[g_selected] & BC_CAP_FILE)) {
            if (!event.isARepeat && ((g_mode_flags & BC_MODE_ACTIONS) || g_result_kinds[g_selected] == 2)) {
                bc_emit_event(BC_EV_OPEN_WITH, (uint32_t)g_selected);
            }
            return YES;
        }
        if (ch == 'k') {
            if ((g_mode_flags & BC_MODE_ACTIONS) != 0u) {
                bc_emit_event(BC_EV_BACK, 0);
            } else if (bc_has_selection()) {
                bc_emit_event(BC_EV_ACTIONS, (uint32_t)g_selected);
            }
            return YES;
        }
        if (ch == 'w' || ch == 'q') {
            bc_dismiss_panel_visual(BC_DISMISS_HOTKEY, 1);
            return YES;
        }
    }
    if (mods == NSEventModifierFlagControl && (ch == 'n' || ch == 'p')) {
        bc_move_selection(ch == 'n' ? 1 : -1);
        return YES;
    }
    return [super performKeyEquivalent:event];
}

@end

@interface ClaretDelegate : NSResponder
@end

@implementation ClaretDelegate

- (BOOL)acceptsPreviewPanelControl:(id)panel {
    return bc_ql_accepts_panel(panel);
}

- (void)beginPreviewPanelControl:(id)panel {
    bc_ql_begin_panel(panel);
}

- (void)endPreviewPanelControl:(id)panel {
    bc_ql_end_panel(panel);
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)notification {
    (void)notification;
    g_open_screen = NSZeroRect;
    if (g_panel.isVisible) bc_position_panel_for_height(g_panel.frame.size.height);
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    (void)notification;
    bc_ql_handle_resign_active();
}

- (void)windowDidResignKey:(NSNotification *)notification {
    (void)notification;
    bc_cmd_reset();
    BOOL just_opened = bc_within(BC_JUST_OPENED_SECS, g_opened_at);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, just_opened ? BC_SPACE_NEWS_MS * (int64_t)NSEC_PER_MSEC : 0), dispatch_get_main_queue(), ^{
        if (g_panel == nil || !g_panel.isVisible || g_panel.isKeyWindow || g_dragging) {
            return;
        }
        if (just_opened && bc_within(BC_SPACE_CHANGE_SECS, g_space_changed_at)) {
            bc_take_keyboard();
        } else {
            bc_dismiss_panel_visual(BC_DISMISS_BLUR, 1);
        }
    });
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender;
    (void)flag;
    bc_request_show_panel();
    return YES;
}

static void bc_begin_edit(void) {
    if (!g_edit_pending) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        g_edit_pending = YES;
    }
}

- (void)controlTextDidChange:(NSNotification *)obj {
    (void)obj;
    g_details_open = NO;
    bc_begin_edit();
    if (g_mode_flags & BC_MODE_FILTER) g_search_row = nil;
    g_current_query = bc_edited_query();
    if (g_editing_path && [g_current_query hasSuffix:@"/"]) g_editing_path = NO;
    g_selected = 0;
    bc_emit_event(BC_EV_QUERY, 0);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    (void)control;
    if (commandSelector == @selector(moveDown:)) {
        bc_move_selection(1);
        return YES;
    }
    if (commandSelector == @selector(moveUp:)) {
        bc_move_selection(-1);
        return YES;
    }
    if (commandSelector == @selector(insertNewline:) ||
        commandSelector == @selector(insertLineBreak:) ||
        commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
        bc_return_pressed();
        return YES;
    }
    if (commandSelector == @selector(insertTab:)) {
        bc_emit_event(BC_EV_TAB, (uint32_t)g_selected);
        return YES;
    }
    if (commandSelector == @selector(insertBacktab:)) {
        bc_emit_event(BC_EV_TAB_BACK, (uint32_t)g_selected);
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        bc_escape();
        return YES;
    }
    if (g_folder && !g_editing_path && !textView.string.length) {
        if (commandSelector == @selector(deleteBackward:) || commandSelector == @selector(moveLeft:)) {
            bc_emit_event(BC_EV_TAB_BACK, 0);
            return YES;
        }
        if (commandSelector == @selector(moveRight:) && bc_has_selection() && (g_result_caps[g_selected] & BC_CAP_TABBABLE)) {
            bc_emit_event(BC_EV_TAB, (uint32_t)g_selected);
            return YES;
        }
    }
    if (commandSelector == @selector(deleteBackward:) && (g_mode_flags & BC_MODE_FILE_SEARCH) && !bc_has_query_text()) {
        bc_emit_event(BC_EV_TOGGLE_FILES, 0);
        return YES;
    }
    return NO;
}

- (void)menuOpen:(id)sender {
    (void)sender;
    bc_request_show_panel();
}

- (void)menuRefresh:(id)sender {
    (void)sender;
    bc_emit_event(BC_EV_REFRESH, 0);
}

- (void)menuEditConfig:(id)sender {
    (void)sender;
    bc_emit_event(BC_EV_OPEN_CONFIG, 0);
}

- (void)menuQuit:(id)sender {
    (void)sender;
    atomic_store(&g_should_stop, 1);
    bc_emit_event(BC_EV_QUIT, 0);
}

@end

static OSStatus bc_hotkey_handler(EventHandlerCallRef next_handler, EventRef event, void *user_data) {
    (void)next_handler;
    (void)user_data;
    EventHotKeyID hk_id;
    OSStatus st = GetEventParameter(
        event,
        kEventParamDirectObject,
        typeEventHotKeyID,
        NULL,
        sizeof(hk_id),
        NULL,
        &hk_id
    );
    if (st == noErr && hk_id.signature == 'BCST' && !(g_panel.isVisible && bc_within(BC_DOUBLE_PRESS_SECS, g_opened_at))) {
        bc_toggle_panel();
    }
    return noErr;
}

static dispatch_source_t bc_install_signal(int sig) {
    signal(sig, SIG_IGN);
    dispatch_source_t src = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_SIGNAL,
        (uintptr_t)sig,
        0,
        dispatch_get_main_queue()
    );
    if (src != nil) {
        dispatch_source_set_event_handler(src, ^{
            atomic_store(&g_should_stop, 1);
            bc_emit_event(BC_EV_QUIT, 0);
        });
        dispatch_resume(src);
    }
    return src;
}

static void bc_update_status_bar_visuals(void) {
    if (g_status_item == nil) return;
    bc_ensure_theme();
    NSString *suffix = g_hotkey_label.length > 0 ? [NSString stringWithFormat:@" (%@)", g_hotkey_label] : @"";
    NSStatusBarButton *button = g_status_item.button;
    button.image = bc_look_image(g_look, 16.0, g_theme.accent);
    button.toolTip = [NSString stringWithFormat:@"Claret%@", suffix];
    g_open_menu_item.title = [NSString stringWithFormat:@"Open%@", suffix];
}

static void bc_float(NSPanel *panel) {
    panel.level = NSPopUpMenuWindowLevel;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    panel.backgroundColor = NSColor.clearColor;
    panel.opaque = NO;
    panel.hasShadow = YES;
    panel.hidesOnDeactivate = NO;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
}

static NSArray *bc_backdrop_colors(void) {
    return @[
        (__bridge id)g_theme.bottom.CGColor,
        (__bridge id)g_theme.top.CGColor,
    ];
}

static void bc_apply_theme_to_views(void) {
    if (g_panel == nil) return;
    bc_ensure_theme();
    g_path_folder = nil;
    g_panel.appearance = [NSAppearance appearanceNamed:(g_theme.is_light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua)];
    g_content.layer.borderColor = bc_muted(0.23).CGColor;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    g_bg_gradient.colors = bc_backdrop_colors();
    [CATransaction commit];
    g_divider_bottom.layer.backgroundColor = bc_muted(0.14).CGColor;
    g_search_well.layer.backgroundColor = bc_muted(0.07).CGColor;
    g_scroll_thumb.layer.backgroundColor = bc_muted(0.66).CGColor;
    NSColor *primary = g_theme.primary;
    g_search_field.textColor = primary;
    g_search_icon = bc_look_image(g_look, 20.0, g_theme.accent);
    bc_apply_placeholder();
    NSText *editor = g_search_field.currentEditor;
    if ([editor isKindOfClass:[NSTextView class]]) {
        [(NSTextView *)editor setInsertionPointColor:g_theme.accent];
    }
    NSColor *secondary = bc_muted(0.94);
    g_empty_label.textColor = secondary;
    g_hint_label.textColor = g_keys_label.textColor = bc_muted(0.84);
    g_primary_button.layer.backgroundColor = bc_muted(0.09).CGColor;
    g_up_button.contentTintColor = g_browse_button.contentTintColor = g_theme.path;
    g_help_button.contentTintColor = secondary;
    g_heading.textColor = g_theme.muted;
    g_whole.textColor = primary;
    bc_position_panel_for_height(g_panel.frame.size.height);
    bc_update_status_bar_visuals();
}

static int bc_lookup_keycode(const char *k, UInt32 *out_code, NSString **out_label) {
    if (k[0] && !k[1]) {
        const char *key = memchr(BC_PRINTABLES, k[0], sizeof(BC_PRINTABLES));
        if (!key) return -1;
        *out_code = (UInt32)(key - BC_PRINTABLES);
        *out_label = [NSString stringWithUTF8String:k].capitalizedString;
        return 0;
    }
    for (int i = 0; BC_KEYS[i].name[0] != '\0'; i++) {
        if (strcmp(k, BC_KEYS[i].name) == 0) {
            *out_code = BC_KEYS[i].code;
            *out_label = *out_code == kVK_Return ? @"↩" : *out_code == kVK_Tab ? @"⇥"
                : *out_code == kVK_Escape ? @"⎋" : [NSString stringWithUTF8String:k].capitalizedString;
            return 0;
        }
    }
    return -1;
}

static int bc_parse_hotkey_spec(const char *spec, UInt32 *out_code, UInt32 *out_mods, NSString **out_label) {
    if (!spec) return -1;
    UInt32 mods = 0;
    if (!strncmp(spec, "ctrl+", 5)) { mods |= controlKey; spec += 5; }
    if (!strncmp(spec, "opt+", 4)) { mods |= optionKey; spec += 4; }
    if (!strncmp(spec, "shift+", 6)) { mods |= shiftKey; spec += 6; }
    if (!strncmp(spec, "cmd+", 4)) { mods |= cmdKey; spec += 4; }
    NSString *key_label = nil;
    if (!mods || bc_lookup_keycode(spec, out_code, &key_label)) return -1;
    NSMutableString *lbl = [NSMutableString string];
    if (mods & controlKey) [lbl appendString:@"⌃"];
    if (mods & optionKey) [lbl appendString:@"⌥"];
    if (mods & shiftKey) [lbl appendString:@"⇧"];
    if (mods & cmdKey) [lbl appendString:@"⌘"];
    [lbl appendString:key_label];
    *out_mods = mods;
    *out_label = lbl;
    return 0;
}

static BOOL bc_system_uses_hotkey(UInt32 code, UInt32 mods) {
    CFArrayRef raw = NULL;
    if (CopySymbolicHotKeys(&raw) != noErr || raw == NULL) {
        return NO;
    }
    for (NSDictionary *key in (__bridge_transfer NSArray *)raw) {
        if ([key[(__bridge NSString *)kHISymbolicHotKeyEnabled] boolValue] &&
            [key[(__bridge NSString *)kHISymbolicHotKeyCode] unsignedIntValue] == code &&
            [key[(__bridge NSString *)kHISymbolicHotKeyModifiers] unsignedIntValue] == mods) {
            return YES;
        }
    }
    return NO;
}

static void bc_register_configured_hotkey(void) {
    if (strcmp(g_cfg_hotkey, g_active_hotkey) == 0 &&
        (g_hotkey_ref != NULL || strcmp(g_cfg_hotkey, "none") == 0)) {
        return;
    }
    if (g_hotkey_ref != NULL) {
        UnregisterEventHotKey(g_hotkey_ref);
        g_hotkey_ref = NULL;
    }
    strcpy(g_active_hotkey, g_cfg_hotkey);

    EventHotKeyID hk_id;
    hk_id.signature = 'BCST';
    hk_id.id = 1;

    if (strcmp(g_cfg_hotkey, "none") == 0) {
        g_hotkey_label = @"";
        bc_update_status_bar_visuals();
        return;
    }
    if (g_cfg_hotkey[0] == '\0') {
        OSStatus reg = bc_system_uses_hotkey(kVK_Space, cmdKey)
            ? eventHotKeyExistsErr
            : RegisterEventHotKey(kVK_Space, cmdKey, hk_id, GetApplicationEventTarget(), 0, &g_hotkey_ref);
        if (reg == noErr) {
            g_hotkey_label = @"⌘Space";
        } else {
            fprintf(stderr, "claret: Cmd+Space unavailable (status=%d); falling back to Option+Space\n", (int)reg);
            reg = RegisterEventHotKey(kVK_Space, optionKey, hk_id, GetApplicationEventTarget(), 0, &g_hotkey_ref);
            if (reg == noErr) {
                g_hotkey_label = @"⌥Space";
            } else {
                g_hotkey_label = @"";
                fprintf(stderr, "claret: Option+Space unavailable too (status=%d); use menu bar icon\n", (int)reg);
            }
        }
        bc_update_status_bar_visuals();
        return;
    }
    UInt32 code = 0, mods = 0;
    NSString *lbl = @"";
    if (bc_parse_hotkey_spec(g_cfg_hotkey, &code, &mods, &lbl) != 0) {
        fprintf(stderr, "claret: invalid hotkey '%s'; use menu bar icon\n", g_cfg_hotkey);
        g_hotkey_label = @"";
        bc_update_status_bar_visuals();
        return;
    }
    OSStatus reg = RegisterEventHotKey(code, mods, hk_id, GetApplicationEventTarget(), 0, &g_hotkey_ref);
    if (reg == noErr) {
        g_hotkey_label = lbl;
    } else {
        g_hotkey_label = @"";
        fprintf(stderr, "claret: hotkey '%s' unavailable (status=%d); use menu bar icon\n", g_cfg_hotkey, (int)reg);
    }
    bc_update_status_bar_visuals();
}

bc_card_t bc_card(CGFloat width, CGFloat height) {
    bc_ensure_theme();
    NSRect box = NSMakeRect(0, 0, width, height), over = g_panel.frame;
    NSPanel *window = [[NSPanel alloc] initWithContentRect:NSMakeRect(floor(NSMidX(over) - width * 0.5), NSMaxY(over) - height, width, height)
                                                 styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
    window.releasedWhenClosed = NO;
    window.ignoresMouseEvents = YES;
    window.appearance = g_panel.appearance;
    bc_float(window);
    NSVisualEffectView *back = [[NSVisualEffectView alloc] initWithFrame:box];
    back.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    back.state = NSVisualEffectStateActive;
    back.material = g_theme.is_light ? NSVisualEffectMaterialPopover : NSVisualEffectMaterialHUDWindow;
    back.wantsLayer = YES;
    back.layer.cornerRadius = 10.0;
    back.layer.masksToBounds = YES;
    back.layer.borderWidth = 1.0;
    back.layer.borderColor = g_content.layer.borderColor;
    NSView *tint = [[NSView alloc] initWithFrame:box];
    tint.wantsLayer = YES;
    CAGradientLayer *shade = [CAGradientLayer layer];
    shade.frame = box;
    shade.colors = bc_backdrop_colors();
    [tint.layer addSublayer:shade];
    [back addSubview:tint];
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    label.textColor = g_theme.primary;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [back addSubview:label];
    window.contentView = back;
    return (bc_card_t){
        .window = window,
        .label = label,
        .accent = g_theme.accent,
        .quiet = g_theme.muted,
    };
}

BOOL bc_panel_open(void) {
    return g_panel.isVisible;
}

void bc_say(NSString *words) {
    bc_card_t card = bc_card(480.0, 40.0);
    card.label.stringValue = words;
    card.label.alignment = NSTextAlignmentCenter;
    card.label.frame = NSMakeRect(12.0, 11.0, 456.0, 18.0);
    NSPanel *window = card.window;
    if (g_panel.isVisible) {
        [window setFrameOrigin:NSMakePoint(NSMinX(window.frame), NSMaxY(g_panel.frame) + 8.0)];
    }
    [window orderFrontRegardless];
    bc_announce(window, words);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [window orderOut:nil];
    });
}

@interface ClaretButton : NSButton
@end

@implementation ClaretButton
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}

- (NSView *)hitTest:(NSPoint)point {
    if (self == g_up_button && !g_folder) {
        NSEvent *event = NSApp.currentEvent;
        if (event.type == NSEventTypeRightMouseDown || (event.modifierFlags & NSEventModifierFlagControl)) return nil;
    }
    return [super hitTest:point];
}

- (NSString *)accessibilityLabel {
    return self == g_up_button && !g_folder ? self.toolTip : self.title;
}

- (void)drawRect:(NSRect)rect {
    if ((self == g_back_button && bc_show_back()) || self == g_browse_button || (g_folder && (self == g_context_button || self == g_up_button))) {
        [bc_muted(0.065) setFill];
        NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    }
    if (self == g_clear_button) {
        bc_draw_label(@"⊗", [NSFont systemFontOfSize:16], self.highlighted ? g_theme.primary : g_theme.muted, 0, NSMidY(self.bounds), NSWidth(self.bounds), NSLineBreakByClipping, NSTextAlignmentCenter);
        return;
    }
    if (self.image && (self != g_up_button || !g_folder)) {
        [super drawRect:rect];
        return;
    }
    BOOL option = bc_offers_search() && (self == g_preview_button || self == g_action_button);
    BOOL selected = option && self == (g_selected ? g_action_button : g_preview_button);
    if (selected || self.highlighted) {
        [(option ? g_theme.selection : bc_muted(0.21)) setFill];
        NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    }
    if (option) {
        unsigned icon = self == g_preview_button ? 23 : self.tag == BC_EV_TOGGLE_WEB ? 3 : 0;
        NSImage *symbol = bc_icon_for_result(1, icon << 8, nil);
        [[symbol imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[g_theme.muted]]] drawInRect:NSMakeRect(20, 9, 18, 18)];
    }
    NSString *text = self.title;
    NSRect box = self.bounds;
    CGFloat mid = NSMidY(box), width = box.size.width;
    if (option) {
        NSRange split = [text rangeOfString:@"  " options:NSBackwardsSearch];
        BOOL shortcut = self == g_action_button;
        if (shortcut) bc_keycap([text substringFromIndex:NSMaxRange(split)], g_theme.path, width - 46, mid, 30);
        bc_draw_label(shortcut ? [text substringToIndex:split.location] : text, [NSFont systemFontOfSize:14 weight:selected ? NSFontWeightMedium : NSFontWeightRegular], g_theme.primary, 52, mid, width - 120, NSLineBreakByTruncatingMiddle, NSTextAlignmentLeft);
        return;
    }
    NSColor *ink = self == g_primary_button ? g_theme.primary : g_theme.muted;
    if (self == g_scope_button) {
        NSBezierPath *mark = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(7.5, mid - 6, 12, 12) xRadius:3 yRadius:3];
        if (self.state) {
            [g_theme.selection setFill];
            [mark fill];
            [mark moveToPoint:NSMakePoint(10, mid)];
            [mark lineToPoint:NSMakePoint(12.5, mid + 2.5)];
            [mark lineToPoint:NSMakePoint(17, mid - 3)];
        }
        [ink setStroke];
        [mark stroke];
        bc_draw_label(text, self.font, ink, 25, mid, 54, NSLineBreakByClipping, NSTextAlignmentLeft);
        bc_keycap(@"⌘F", ink, 81, mid, 28);
        return;
    }
    if (self == g_primary_button) {
        text = [text substringToIndex:text.length - @"  Return".length];
        [bc_muted(0.085) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(width - 53, mid - 9, 46, 18) xRadius:4 yRadius:4] fill];
        bc_keycap(@"Return", ink, width - 53, mid, 46);
        width -= 55;
    }
    bc_draw_label(text, self.font, ink, 0, mid, width, NSLineBreakByTruncatingTail, NSTextAlignmentCenter);
}
@end

static NSButton *bc_button(NSString *title, uint32_t event) {
    NSButton *button = [ClaretButton buttonWithTitle:title target:g_panel action:@selector(clickAction:)];
    button.tag = event;
    button.bordered = NO;
    button.focusRingType = NSFocusRingTypeNone;
    button.font = [NSFont systemFontOfSize:11.5];
    button.lineBreakMode = NSLineBreakByTruncatingTail;
    button.wantsLayer = YES;
    button.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
    button.layer.cornerRadius = 6.0;
    button.hidden = YES;
    [g_content addSubview:button];
    return button;
}

static NSView *bc_rule(void) {
    NSView *line = [[NSView alloc] initWithFrame:NSZeroRect];
    line.wantsLayer = YES;
    [g_content addSubview:line];
    return line;
}

static NSTextField *bc_label(NSFont *font) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = font;
    label.wantsLayer = YES;
    [g_content addSubview:label];
    return label;
}

static NSButton *bc_symbol_button(NSString *title, uint32_t event, NSString *symbol, NSCellImagePosition position) {
    NSButton *button = bc_button(title, event);
    button.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    button.imagePosition = position;
    button.imageHugsTitle = YES;
    if (position == NSImageOnly) button.toolTip = title;
    return button;
}

static void bc_build_panel(void) {
    bc_ensure_theme();
    CGFloat initH = BC_HEADER_H + BC_FOOTER_H + BC_LIST_PAD * 2 + g_row_h * BC_MAX_RESULTS;
    g_panel = [[ClaretPanel alloc] initWithContentRect:NSMakeRect(0, 0, g_panel_w, initH)
                                                styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    bc_float(g_panel);
    g_panel.movableByWindowBackground = YES;
    g_panel.delegate = (id<NSWindowDelegate>)g_delegate;

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, g_panel_w, initH)];
    content.wantsLayer = YES;
    CALayer *layer = content.layer;
    layer.cornerRadius = 16.0;
    layer.masksToBounds = YES;
    layer.borderWidth = 1.0;
    g_content = content;
    content.autoresizesSubviews = NO;

    g_bg_gradient = [CAGradientLayer layer];
    g_bg_gradient.frame = content.bounds;
    g_bg_gradient.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    [layer addSublayer:g_bg_gradient];

    g_search_well = bc_rule();
    g_search_well.layer.cornerRadius = 10;
    g_droplet_view = [[NSImageView alloc] initWithFrame:NSZeroRect];
    [content addSubview:g_droplet_view];

    g_search_field = [[NSTextField alloc] initWithFrame:NSMakeRect(48, initH - 45, g_panel_w - 68, 30)];
    g_search_field.wantsLayer = YES;
    g_search_field.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
    g_search_field.bordered = NO;
    g_search_field.drawsBackground = NO;
    g_search_field.focusRingType = NSFocusRingTypeNone;
    g_search_field.font = [NSFont systemFontOfSize:20];
    g_search_field.cell.wraps = NO;
    g_search_field.cell.scrollable = YES;
    g_search_field.delegate = (id<NSTextFieldDelegate>)g_delegate;
    [content addSubview:g_search_field];

    g_divider_bottom = bc_rule();
    g_scroll_thumb = bc_rule();
    g_scroll_thumb.layer.cornerRadius = 1.5;
    g_scroll_thumb.hidden = YES;

    for (uint32_t i = 0; i < BC_MAX_RESULTS; i++) {
        ClaretRowView *rv = [[ClaretRowView alloc] initWithFrame:NSMakeRect(10, 0, g_panel_w - 20, g_row_h) rowIndex:i];
        rv.hidden = YES;
        [content addSubview:rv];
        g_row_views[i] = rv;
    }

    g_hint_label = bc_label([NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightRegular]);
    g_keys_label = bc_label([NSFont systemFontOfSize:11.5 weight:NSFontWeightLight]);
    g_action_button = bc_button(@"", BC_EV_ACTIONS);
    g_help_button = bc_symbol_button(@"Help  ⌘?", BC_EV_HELP, bc_symbol_for_icon_id(22), NSImageOnly);
    g_preview_button = bc_button(@"", BC_EV_QUICKLOOK);
    g_primary_button = bc_button(@"", BC_EV_ACTIVATE);
    g_primary_button.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    g_back_button = bc_button(@"", BC_EV_BACK);
    g_tool_button = bc_button(@"Edit config  ⌘,", BC_EV_OPEN_CONFIG);
    g_scope_button = bc_button(@"Files only", BC_EV_TOGGLE_FILES);
    [g_scope_button setButtonType:NSButtonTypeToggle];
    g_clear_button = bc_button(@"Clear search", 0);
    g_clear_button.toolTip = g_clear_button.title;
    g_clear_button.imagePosition = NSImageOnly;
    g_browse_button = bc_symbol_button(@"Browse folders  ⌘B", BC_EV_BROWSE_HOME, @"folder", NSImageLeft);
    g_context_button = bc_button(@"", 0);
    g_up_button = bc_symbol_button(@"", BC_EV_TAB_BACK, @"folder", NSImageLeft);
    g_path = [[NSPathControl alloc] initWithFrame:NSZeroRect];
    g_path.editable = NO;
    g_path.target = g_panel;
    g_path.action = @selector(changeFolder:);
    g_path.hidden = YES;
    [content addSubview:g_path];
    g_heading = bc_label([NSFont systemFontOfSize:12]);
    g_heading.cell.usesSingleLineMode = NO;
    g_heading.lineBreakMode = NSLineBreakByTruncatingMiddle;
    g_whole = [NSTextField wrappingLabelWithString:@""];
    g_whole.selectable = NO;
    g_whole.hidden = YES;
    [content addSubview:g_whole];

    g_empty_label = bc_label([NSFont systemFontOfSize:13 weight:NSFontWeightMedium]);

    g_panel.contentView = content;
    bc_apply_theme_to_views();
    [g_panel setAlphaValue:0.0];
    [g_panel orderFrontRegardless];
    [g_panel orderOut:nil];
    [g_panel setAlphaValue:1.0];
}

static void bc_setup_status_bar(void) {
    g_status_item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Claret"];
    g_open_menu_item = [menu addItemWithTitle:@"Open" action:@selector(menuOpen:) keyEquivalent:@""];
    g_open_menu_item.target = g_delegate;
    [menu addItemWithTitle:@"Refresh" action:@selector(menuRefresh:) keyEquivalent:@""].target = g_delegate;
    [menu addItemWithTitle:@"Edit Config…" action:@selector(menuEditConfig:) keyEquivalent:@","].target = g_delegate;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit" action:@selector(menuQuit:) keyEquivalent:@""].target = g_delegate;
    g_status_item.menu = menu;
    bc_update_status_bar_visuals();
}

void bc_ui_apply_config(
    const uint8_t *hotkey_ptr,
    size_t hotkey_len,
    uint32_t theme_id,
    uint32_t accent_rgb,
    uint32_t has_accent,
    uint32_t bg_rgb,
    uint32_t has_bg,
    const uint8_t *placeholder_ptr,
    size_t placeholder_len,
    uint32_t panel_width,
    uint32_t look
) {
    @autoreleasepool {
        size_t hlen = hotkey_ptr != NULL ? hotkey_len : 0;
        if (hlen >= sizeof(g_cfg_hotkey)) hlen = sizeof(g_cfg_hotkey) - 1;
        if (hlen > 0) memcpy(g_cfg_hotkey, hotkey_ptr, hlen);
        g_cfg_hotkey[hlen] = '\0';

        g_cfg_placeholder = placeholder_len ? bc_text(placeholder_ptr, placeholder_len) : @"Claret";

        uint32_t pw = panel_width;
        if (pw < 480) pw = 480;
        if (pw > 960) pw = 960;
        g_panel_w = (CGFloat)pw;

        g_look = look < 10u ? look : 0u;
        bc_compute_theme(theme_id, accent_rgb, has_accent, bg_rgb, has_bg);
        if (g_initialized) {
            bc_apply_theme_to_views();
            if (!g_capture) bc_register_configured_hotkey();
        }
    }
}

static void bc_arm_config_file_watch(void);

static void bc_schedule_config_changed(void) {
    uint64_t gen = ++g_cfg_debounce_gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (gen == g_cfg_debounce_gen && !atomic_load(&g_should_stop)) {
            bc_arm_config_file_watch();
            g_config_changed_flag = 1;
            bc_wake_app();
        }
    });
}

static void bc_arm_config_file_watch(void) {
    if (g_cfg_watch_dir[0] == '\0' || atomic_load(&g_should_stop)) {
        return;
    }
    char file_path[4096];
    int n = snprintf(file_path, sizeof(file_path), "%s/config.tsv", g_cfg_watch_dir);
    if (n <= 0 || (size_t)n >= sizeof(file_path)) {
        return;
    }
    struct stat st;
    if (stat(file_path, &st) != 0) {
        if (g_cfg_file_watch_src != nil) {
            dispatch_source_cancel(g_cfg_file_watch_src);
            g_cfg_file_watch_src = nil;
        }
        g_cfg_file_ino = 0;
        g_cfg_file_dev = 0;
        return;
    }
    if (g_cfg_file_watch_src != nil && g_cfg_file_ino == st.st_ino && g_cfg_file_dev == st.st_dev) {
        return;
    }
    int ffd = open(file_path, O_EVTONLY | O_CLOEXEC);
    if (ffd < 0) {
        return;
    }
    if (g_cfg_file_watch_src != nil) {
        dispatch_source_cancel(g_cfg_file_watch_src);
        g_cfg_file_watch_src = nil;
    }
    dispatch_source_t fsrc = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_VNODE,
        (uintptr_t)ffd,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_ATTRIB | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE,
        dispatch_get_main_queue()
    );
    if (fsrc == nil) {
        close(ffd);
        g_cfg_file_ino = 0;
        g_cfg_file_dev = 0;
        return;
    }
    g_cfg_file_ino = st.st_ino;
    g_cfg_file_dev = st.st_dev;
    dispatch_source_set_event_handler(fsrc, ^{
        unsigned long flags = dispatch_source_get_data(fsrc);
        if (flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME)) {
            if (g_cfg_file_watch_src == fsrc) {
                dispatch_source_cancel(fsrc);
                g_cfg_file_watch_src = nil;
                g_cfg_file_ino = 0;
                g_cfg_file_dev = 0;
            }
        }
        bc_schedule_config_changed();
    });
    dispatch_source_set_cancel_handler(fsrc, ^{
        close(ffd);
    });
    g_cfg_file_watch_src = fsrc;
    dispatch_resume(fsrc);
}

void bc_ui_watch_config(const uint8_t *dir_ptr, size_t dir_len) {
    if (dir_ptr == NULL || dir_len == 0 || dir_len >= sizeof(g_cfg_watch_dir) || atomic_load(&g_should_stop)) {
        return;
    }
    char dir[4096];
    memcpy(dir, dir_ptr, dir_len);
    dir[dir_len] = '\0';
    if (g_cfg_watch_src != nil && strcmp(g_cfg_watch_dir, dir) == 0) {
        bc_arm_config_file_watch();
        return;
    }
    int fd = open(dir, O_EVTONLY | O_CLOEXEC);
    if (fd < 0) {
        return;
    }
    if (g_cfg_watch_src != nil) {
        dispatch_source_cancel(g_cfg_watch_src);
        g_cfg_watch_src = nil;
    }
    if (g_cfg_file_watch_src != nil) {
        dispatch_source_cancel(g_cfg_file_watch_src);
        g_cfg_file_watch_src = nil;
        g_cfg_file_ino = 0;
        g_cfg_file_dev = 0;
    }
    memcpy(g_cfg_watch_dir, dir, dir_len + 1);
    dispatch_source_t src = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_VNODE,
        (uintptr_t)fd,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_ATTRIB | DISPATCH_VNODE_EXTEND,
        dispatch_get_main_queue()
    );
    if (src == nil) {
        close(fd);
        g_cfg_watch_dir[0] = '\0';
        return;
    }
    dispatch_source_set_event_handler(src, ^{
        unsigned long flags = dispatch_source_get_data(src);
        if (flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME)) {
            if (g_cfg_watch_src == src) {
                dispatch_source_cancel(src);
                g_cfg_watch_src = nil;
                g_cfg_watch_dir[0] = '\0';
            }
        }
        bc_schedule_config_changed();
    });
    dispatch_source_set_cancel_handler(src, ^{
        close(fd);
    });
    g_cfg_watch_src = src;
    dispatch_resume(src);
    bc_arm_config_file_watch();
}

uint64_t bc_ui_config_stamp(const uint8_t *path_ptr, size_t path_len) {
    if (path_ptr == NULL || path_len == 0 || path_len >= 4096) {
        return 0;
    }
    char path[4096];
    memcpy(path, path_ptr, path_len);
    path[path_len] = '\0';
    struct stat st;
    if (stat(path, &st) != 0) {
        return 0;
    }
    uint64_t vals[4] = {
        (uint64_t)st.st_mtimespec.tv_sec,
        (uint64_t)st.st_mtimespec.tv_nsec,
        (uint64_t)st.st_size,
        (uint64_t)st.st_ino,
    };
    uint64_t h = 14695981039346656037ULL;
    const uint8_t *p = (const uint8_t *)vals;
    for (size_t i = 0; i < sizeof(vals); i++) {
        h = (h ^ (uint64_t)p[i]) * 1099511628211ULL;
    }
    return h == 0 ? 1ULL : h;
}

uint32_t bc_is_app_bundle(void) {
    @autoreleasepool {
        NSString *p = [[NSBundle mainBundle] bundlePath];
        return (p != nil && [p hasSuffix:@".app"]) ? 1u : 0u;
    }
}

int32_t bc_ui_init(uint32_t open_immediately) {
    if (g_initialized) {
        return 0;
    }
    atomic_store(&g_should_stop, 0);
    g_ev_head = 0;
    g_ev_tail = 0;
    g_ev_count = 0;
    g_files_ready_flag = 0;
    g_recent_ready_flag = 0;
    g_apps_refresh_flag = 0;
    g_apps_delivered = 0;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        g_delegate = [[ClaretDelegate alloc] init];
        app.delegate = (id<NSApplicationDelegate>)g_delegate;
        [app finishLaunching];
        bc_guard_only_copy(open_immediately != 0);

        bc_build_panel();

        EventTypeSpec spec;
        spec.eventClass = kEventClassKeyboard;
        spec.eventKind = kEventHotKeyPressed;
        OSStatus st = InstallEventHandler(
            GetApplicationEventTarget(),
            bc_hotkey_handler,
            1,
            &spec,
            NULL,
            &g_event_handler
        );
        if (st != noErr) {
            return (int32_t)st;
        }

        bc_apps_track_start();
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            g_space_changed_at = CACurrentMediaTime();
        }];
        bc_setup_status_bar();
        bc_register_configured_hotkey();

        g_sigterm_src = bc_install_signal(SIGTERM);
        g_sigint_src = bc_install_signal(SIGINT);
        g_initialized = 1;

        if (open_immediately != 0) {
            bc_request_show_panel();
        }
    }
    return 0;
}

static void bc_finish_edit(void) {
    if (g_edit_pending) {
        g_edit_pending = NO;
        [CATransaction commit];
    }
}

int32_t bc_ui_wait_event(
    uint8_t *query_buf,
    size_t query_cap,
    bc_ui_event_t *out_ev
) {
    bc_finish_edit();
    if (out_ev == NULL) {
        return -1;
    }
    out_ev->kind = BC_EV_QUIT;
    out_ev->query_len = 0;
    out_ev->row_index = 0;
    g_kept_row = nil;
    g_top_is_new = NO;
    if (atomic_load(&g_should_stop)) {
        return 0;
    }
    while (!atomic_load(&g_should_stop) &&
           g_ev_count == 0 &&
           !g_config_changed_flag &&
           !g_cartridge_flag &&
           !(bc_can_deliver_bg_ready() && (g_files_ready_flag || g_recent_ready_flag)) &&
           !(bc_can_deliver_apps_refresh() && g_apps_refresh_flag)) {
        @autoreleasepool {
            NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                             untilDate:[NSDate distantFuture]
                                                inMode:NSDefaultRunLoopMode
                                               dequeue:YES];
            if (ev != nil) {
                BOOL is_wake = (ev.type == NSEventTypeApplicationDefined &&
                                ev.subtype == BC_WAKE_SUBTYPE &&
                                ev.data1 == BC_WAKE_DATA1);
                if (!is_wake) {
                    [NSApp sendEvent:ev];
                }
            }
        }
    }
    if (atomic_load(&g_should_stop)) {
        out_ev->kind = BC_EV_QUIT;
        return 0;
    }
    @autoreleasepool {
        if (g_ev_count > 0) {
            out_ev->kind = g_ev_q[g_ev_head].kind;
            out_ev->row_index = g_ev_q[g_ev_head].row_index;
            g_ev_head = (g_ev_head + 1u) % BC_EV_Q_CAP;
            g_ev_count--;
            if (out_ev->kind == BC_EV_BACK) {
                if (g_mode_flags & BC_MODE_CHOICES) g_kept_row = g_menu_row;
                else if (g_mode_flags & BC_MODE_BROWSING) g_kept_row = g_search_row;
            }
        } else if (g_config_changed_flag) {
            out_ev->kind = BC_EV_CONFIG_CHANGED;
            out_ev->row_index = 0;
            g_config_changed_flag = 0;
        } else if (g_cartridge_flag) {
            out_ev->kind = BC_EV_CARTRIDGE;
            g_cartridge_flag = NO;
            g_top_is_new = g_cartridge_answer && g_first == 0u && (g_mode_flags & BC_MODE_ACTIONS) == 0u;
            g_cartridge_answer = NO;
            if (bc_has_selection()) {
                g_kept_row = bc_row_identity((uint32_t)g_selected);
            }
        } else if (bc_can_deliver_bg_ready() && g_recent_ready_flag) {
            out_ev->kind = BC_EV_RECENT_READY;
            g_kept_row = bc_selected_row();
            out_ev->row_index = 0;
            g_recent_ready_flag = 0;
        } else if (bc_can_deliver_bg_ready() && g_files_ready_flag) {
            out_ev->kind = BC_EV_FILES_READY;
            g_kept_row = bc_selected_row();
            out_ev->row_index = 0;
            g_files_ready_flag = 0;
        } else {
            out_ev->kind = BC_EV_REFRESH;
            out_ev->row_index = 1;
            g_apps_refresh_flag = 0;
            g_apps_delivered = 1;
        }
        g_select_path = out_ev->kind == BC_EV_BROWSE_HOME && out_ev->row_index;
        if (query_buf != NULL && query_cap > 0) {
            const char *utf8 = out_ev->kind == BC_EV_HOTKEY ? g_picked_hotkey : out_ev->kind == BC_EV_FAILED ? g_failure : ([g_current_query UTF8String] ?: "");
            size_t len = bc_utf8_truncate_len(utf8, strlen(utf8), query_cap);
            if (out_ev->kind == BC_EV_QUERY && len != [g_current_query lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) {
                out_ev->kind = BC_EV_FAILED;
                utf8 = "Use a shorter search without hidden characters. Nothing was run.";
                len = MIN(query_cap, strlen(utf8));
            }
            if (len > 0) {
                memcpy(query_buf, utf8, len);
            }
            out_ev->query_len = (uint32_t)len;
        }
    }
    return 0;
}

void bc_ui_clear_results(void) {
    while (g_result_count > 0) {
        uint32_t i = --g_result_count;
        g_result_names[i] = nil;
        g_result_targets[i] = nil;
        g_result_details[i] = nil;
        g_result_dates[i] = nil;
        g_result_keys[i] = nil;
    }
}

void bc_ui_push_result(
    uint8_t kind,
    uint32_t caps,
    const uint8_t *name_ptr,
    size_t name_len,
    const uint8_t *target_ptr,
    size_t target_len,
    const uint8_t *detail_ptr,
    size_t detail_len,
    const uint8_t *keys_ptr,
    size_t keys_len,
    int64_t mtime
) {
    if (g_result_count >= BC_MAX_RESULTS) {
        return;
    }
    @autoreleasepool {
        g_result_kinds[g_result_count] = kind;
        g_result_caps[g_result_count] = caps;
        g_result_dates[g_result_count] = kind == 2 && mtime > 0 ? bc_date_words(mtime) : nil;
        g_result_names[g_result_count] = bc_text(name_ptr, name_len);
        g_result_targets[g_result_count] = bc_text(target_ptr, target_len);
        NSString *detail = bc_text(detail_ptr, detail_len);
        if (!detail.length && (caps & BC_CAP_SHOWS_HOTKEY) && g_hotkey_label.length) {
            detail = [@"Currently " stringByAppendingString:g_hotkey_label];
        }
        g_result_details[g_result_count] = detail;
        g_result_keys[g_result_count] = bc_text(keys_ptr, keys_len);
        g_result_count++;
    }
}

static void bc_refresh_row_icons(void) {
    for (uint32_t i = 0; i < g_result_count; i++) {
        NSImage *icon = bc_icon_for_result(g_result_kinds[i], g_result_caps[i], g_result_targets[i]);
        ClaretRowView *rv = g_row_views[i];
        if (rv.image != icon) {
            rv.image = icon;
        }
    }
}

static CGFloat bc_layout_page(NSString *text, BOOL fixed, CGFloat limit) {
    if (g_page == nil) {
        g_page = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, g_panel_w, 100)];
        g_page.drawsBackground = NO;
        g_page.hasVerticalScroller = YES;
        g_page.scrollerStyle = NSScrollerStyleOverlay;
        NSTextView *made = [[NSTextView alloc] initWithFrame:g_page.bounds];
        made.editable = NO;
        made.selectable = NO;
        made.drawsBackground = NO;
        made.textContainerInset = NSMakeSize(0, 12);
        made.textContainer.lineFragmentPadding = 0;
        g_page.documentView = made;
        [g_content addSubview:g_page];
    }
    NSMutableParagraphStyle *roomy = [[NSMutableParagraphStyle alloc] init];
    roomy.lineSpacing = 3.0;
    NSFont *font = [NSFont systemFontOfSize:14.0];
    if (fixed) {
        font = [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightRegular];
        roomy.tabStops = @[];
        roomy.defaultTabInterval = 8.0 * font.maximumAdvancement.width;
    }
    NSTextView *tv = (NSTextView *)g_page.documentView;
    [tv.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: g_theme.primary,
        NSParagraphStyleAttributeName: roomy,
    }]];
    CGFloat w = g_panel_w - 2.0 * (BC_EDGE + 3.0);
    [tv setFrameSize:NSMakeSize(w, 10)];
    [tv.layoutManager ensureLayoutForTextContainer:tv.textContainer];
    CGFloat full = ceil([tv.layoutManager usedRectForTextContainer:tv.textContainer].size.height) + 24.0;
    CGFloat h = MIN(full, limit);
    [tv setFrameSize:NSMakeSize(w, full)];
    g_page.frame = NSMakeRect(BC_EDGE + 3.0, BC_FOOTER_H, w, h);
    g_page.hidden = NO;
    g_page.accessibilityLabel = text;
    return h;
}

static CGFloat bc_whole_height(CGFloat listH) {
    if (g_details_open) {
        g_whole.stringValue = g_folder ? @"Type to filter this folder. Return opens the selection.\nWith an empty filter, Left goes up and Right enters a folder." : g_search_context;
        g_whole.lineBreakMode = NSLineBreakByWordWrapping;
        g_whole.font = [NSFont systemFontOfSize:13];
        CGFloat height = ceil([g_whole.cell cellSizeForBounds:NSMakeRect(0, 0, g_panel_w - 2 * BC_EDGE, CGFLOAT_MAX)].height) + 14;
        CGFloat room = MIN(260, g_open_screen.size.height - listH - BC_HEADER_H - BC_FOOTER_H - g_heading_h - 48);
        if (height <= room) return height;
        CGFloat h = bc_layout_page(g_whole.stringValue, NO, MAX(48, room));
        [g_page.contentView scrollToPoint:NSZeroPoint];
        return h;
    }
    if ((g_mode_flags & BC_MODE_CAREFUL) == 0u) {
        return 0.0;
    }
    g_whole.lineBreakMode = NSLineBreakByCharWrapping;
    g_whole.stringValue = g_note;
    CGFloat room = bc_target_screen().visibleFrame.size.height - 40.0 - BC_HEADER_H - BC_FOOTER_H - listH, height = 0.0;
    for (CGFloat size = 13.0; size == 13.0 || (height > room && size >= 9.0); size -= 1.0) {
        g_whole.font = [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
        height = ceil([g_whole.cell cellSizeForBounds:NSMakeRect(0, 0, g_panel_w - 2 * BC_EDGE, CGFLOAT_MAX)].height) + 10.0;
    }
    return height;
}

static void bc_render_results(uint32_t mode_flags, BOOL capture) {
    @autoreleasepool {
        bc_set_capture(capture);
        g_page_keys = nil;
        g_page.hidden = YES;
        BOOL changed = ((g_mode_flags ^ mode_flags) & (BC_MODE_FILE_SEARCH | BC_MODE_BROWSING)) != 0u;
        g_mode_flags = mode_flags;
        NSString *field = g_current_query;
        if ((mode_flags & BC_MODE_BROWSING) && ![g_current_query isEqualToString:@"~"]) {
            NSRange slash = [g_current_query rangeOfString:@"/" options:NSBackwardsSearch];
            if (slash.location != NSNotFound) {
                NSString *folder = [g_current_query substringToIndex:NSMaxRange(slash)];
                if (!g_folder) changed = YES;
                g_folder = folder;
                if (![folder isEqualToString:g_path_folder]) {
                    g_path_folder = folder;
                    NSMutableArray *items = [NSMutableArray array];
                    NSArray *parts = [[folder substringToIndex:slash.location] componentsSeparatedByString:@"/"];
                    for (NSString *name in parts) {
                        NSPathControlItem *item = [NSPathControlItem new];
                        item.title = items.count ? name : [folder hasPrefix:@"~"] ? @"Home" : @"Mac";
                        BOOL last = items.count + 1 == parts.count;
                        item.attributedTitle = [[NSAttributedString alloc] initWithString:item.title attributes:@{NSForegroundColorAttributeName:last ? g_search_field.textColor : g_theme.path, NSFontAttributeName:last ? [NSFont boldSystemFontOfSize:13] : [NSFont systemFontOfSize:13], NSUnderlineStyleAttributeName:last ? @0 : @1}];
                        [items addObject:item];
                    }
                    g_path.pathItems = items;
                }
                if (!g_editing_path && (g_sync_query || [g_search_field.stringValue hasPrefix:folder])) {
                    field = [g_current_query substringFromIndex:folder.length];
                    g_sync_query = YES;
                }
                g_up_button.toolTip = g_search_context;
            }
        } else {
            if (g_folder || !g_up_button.toolTip) g_up_button.toolTip = @"Browse containing folder  ⌘↑";
            g_folder = nil;
            g_editing_path = NO;
        }
        BOOL prompt = changed || g_title_changed;
        if (prompt && !field.length) {
            bc_apply_placeholder();
            prompt = NO;
        }
        if (g_sync_query) {
            bc_focus_search_editor(field, YES, g_pending_select_all, NO);
            if (g_panel.isVisible) g_pending_select_all = NO;
            g_sync_query = NO;
        }
        if (!bc_has_locations() && !g_folder) g_details_open = NO;
        if (prompt) bc_apply_placeholder();
        if (g_prompt_pending && !g_search_field.stringValue.length) {
            NSText *editor = g_search_field.currentEditor;
            if (editor) [g_search_field.cell setUpFieldEditorAttributes:editor];
            g_prompt_pending = NO;
        }
        if (g_note_is_new && (mode_flags & BC_MODE_CAREFUL) != 0u) {
            bc_hold_for_reading();
        }
        g_note_is_new = NO;
        bc_reselect_kept_row();
        if (g_selected >= (int32_t)g_result_count) {
            g_selected = 0;
        }
        BOOL runningList = bc_is_opening();
        for (uint32_t i = 0; runningList && i < g_result_count; i++) {
            runningList = (g_result_caps[i] & BC_CAP_RUNNING) != 0u;
        }
        g_row_h = (mode_flags & BC_MODE_BROWSING) ? 40.0 : (mode_flags & BC_MODE_ACTIONS) ? 35.0 : BC_ROW_H;
        for (uint32_t i = 0; i < g_result_count; i++) {
            ClaretRowView *rv = g_row_views[i];
            NSString *nm = g_result_names[i];
            NSString *detail = bc_row_detail(i, runningList);
            if (detail.length) {
                if (mode_flags & BC_MODE_WEB_OR_SCRIPTS) g_row_h = 72;
                else if (g_result_kinds[i] == 2 || g_result_kinds[i] == 3) g_row_h = BC_FILE_ROW_H;
            }
            g_result_details[i] = detail;
            NSString *title = detail.length ? [NSString stringWithFormat:@"%@  %@", nm, detail] : nm;
            if (detail.length && g_result_dates[i]) title = [NSString stringWithFormat:@"%@  ·  %@", title, g_result_dates[i]];
            if (![rv.title isEqualToString:title]) rv.title = title;
            NSString *path = (g_result_kinds[i] == 2 || g_result_kinds[i] == 3) ? g_result_targets[i] : nil;
            if (path != rv.toolTip && ![path isEqualToString:rv.toolTip]) rv.toolTip = path;
        }
        bc_refresh_row_icons();

        BOOL browsing = (mode_flags & BC_MODE_BROWSING) != 0u;
        BOOL finder = (mode_flags & BC_MODE_FINDER) != 0u;
        CGFloat listH = BC_LIST_PAD * 2 + (finder && !browsing ? 72 : MAX(browsing ? 2u : 1u, g_result_count) * g_row_h);
        g_empty_label.hidden = g_result_count > 0 || (finder && !browsing);
        if (!g_empty_label.hidden) {
            g_empty_label.stringValue = (mode_flags & BC_MODE_ACTIONS) ? @"No matching options"
                : browsing ? (finder ? @"No matches in this folder" : @"No visible items") : @"Type a name to search";
            g_empty_label.frame = bc_label_frame(g_empty_label, BC_EDGE, BC_FOOTER_H + listH * 0.5, g_panel_w - BC_EDGE * 2);
        }
        NSString *heading = nil;
        g_heading_h = 28;
        if ((mode_flags & BC_MODE_FILTER) && !bc_is_opening()) {
            heading = finder ? @"No local matches"
                : !bc_has_locations() && g_note.length ? g_note
                : g_total == 1 ? @"1 result" : g_total > g_result_count ? [NSString stringWithFormat:@"Results %u–%u", g_first + 1, g_first + g_result_count] : [NSString stringWithFormat:@"%u results", g_total];
        } else if (mode_flags & BC_MODE_HELP) {
            heading = g_search_context;
        } else if (mode_flags & BC_MODE_CHOICES) {
            heading = g_search_context.length ? [NSString stringWithFormat:@"%@   ·   %@", g_title, bc_display_parent_path(g_search_context)] : g_title;
        } else if (bc_is_opening()) {
            heading = runningList ? @"Running apps" : @"Recent";
        } else {
            if (!g_folder) g_heading_h = 0;
        }
        if (heading && ![heading isEqualToString:g_heading.stringValue]) g_heading.stringValue = heading;
        if (g_details_open && finder && !browsing) listH = BC_LIST_PAD * 2;
        g_whole_h = bc_whole_height(listH);
        bc_position_panel_for_height(BC_HEADER_H + BC_FOOTER_H + listH + g_heading_h + g_whole_h);
        g_scroll_thumb.hidden = g_total <= g_result_count;
        if (!g_scroll_thumb.hidden) {
            CGFloat track = (CGFloat)g_result_count * g_row_h;
            CGFloat h = MAX(28.0, track * (CGFloat)g_result_count / (CGFloat)g_total);
            CGFloat down = (track - h) * (CGFloat)g_first / (CGFloat)(g_total - g_result_count);
            g_scroll_thumb.frame = NSMakeRect(g_panel_w - 6.0, BC_FOOTER_H + BC_LIST_PAD + track - h - down, 3.0, h);
        }
        bc_finish_edit();
        if (g_announce) {
            g_announce = NO;
            bc_announce_selection();
        }
    }
}

void bc_ui_render_results(uint32_t mode_flags) {
    bc_render_results(mode_flags, NO);
}

void bc_ui_set_note(const uint8_t *note_ptr, size_t note_len, uint32_t first, uint32_t total) {
    g_first = first;
    g_total = total;
    g_note_is_new = YES;
    @autoreleasepool {
        g_note = bc_text(note_ptr, note_len);
    }
}

void bc_ui_set_header(const uint8_t *title_ptr, size_t title_len, const uint8_t *context_ptr, size_t context_len) {
    @autoreleasepool {
        g_search_context = bc_text(context_ptr, context_len);
        NSString *t = bc_text(title_ptr, title_len);
        if (![t isEqualToString:g_title]) g_title_changed = YES;
        g_title = t;
    }
}

void bc_ui_show_notice(const uint8_t *msg_ptr, size_t msg_len, uint32_t capture) {
    @autoreleasepool {
        bc_ui_clear_results();
        bc_render_results(0u, capture != 0u);
        g_empty_label.stringValue = bc_text(msg_ptr, msg_len);
    }
}

void bc_ui_show_page(const uint8_t *text_ptr, size_t text_len, const uint8_t *other_ptr, size_t other_len, uint32_t early) {
    @autoreleasepool {
        if (g_page_keys == nil) {
            bc_ui_clear_results();
            bc_ui_render_results(BC_MODE_ACTIONS);
            g_empty_label.hidden = YES;
        }
        BOOL busy = g_page_busy, ended = !busy && text_len > 0;
        NSString *other = other_len > 0 && (early != 0u || ended) ? [bc_text(other_ptr, other_len) stringByAppendingString:@"  ·  "] : @"";
        g_page_keys = [other stringByAppendingString:busy ? @"↑↓ to scroll  ·  Esc or click away to stop" : ended ? @"↑↓ to scroll  ·  Return to copy  ·  Esc to go back" : @"Esc to go back"];
        NSString *text = text_len > 0 ? bc_text(text_ptr, text_len) : @"Working…";
        CGFloat h = bc_layout_page(text, g_page_fixed, 380);
        bc_position_panel_for_height(BC_HEADER_H + BC_FOOTER_H + h);
    }
}

int32_t bc_ui_try_hotkey(const uint8_t *spec_ptr, size_t spec_len) {
    if (spec_ptr == NULL || spec_len == 0 || spec_len >= sizeof(g_cfg_hotkey)) {
        return -1;
    }
    @autoreleasepool {
        char old[sizeof(g_cfg_hotkey)];
        strcpy(old, g_cfg_hotkey);
        memcpy(g_cfg_hotkey, spec_ptr, spec_len);
        g_cfg_hotkey[spec_len] = '\0';
        UInt32 code = 0, mods = 0;
        NSString *label = nil;
        BOOL taken = bc_parse_hotkey_spec(g_cfg_hotkey, &code, &mods, &label) == 0 && bc_system_uses_hotkey(code, mods);
        if (!taken) {
            bc_register_configured_hotkey();
        }
        if (!taken && g_hotkey_label.length > 0) {
            return 0;
        }
        strcpy(g_cfg_hotkey, old);
        return -1;
    }
}

void bc_ui_hide(void) {
    @autoreleasepool {
        bc_dismiss_panel_visual(BC_DISMISS_ACTIVATED, 0);
    }
}

void bc_ui_set_query(const uint8_t *query_ptr, size_t query_len, uint32_t select_all) {
    @autoreleasepool {
        NSString *q = bc_text(query_ptr, query_len);
        g_details_open = NO;
        if (g_mode_flags & (BC_MODE_FILTER | BC_MODE_BROWSING)) {
            g_menu_row = bc_selected_row();
            if (g_mode_flags & BC_MODE_FILTER) g_search_row = g_menu_row;
        }
        g_current_query = q;
        g_editing_path = g_select_path;
        g_selected = 0;
        g_pending_select_all = select_all || g_select_path;
        g_sync_query = YES;
        bc_wake_if_deferred_ready();
    }
}

void bc_ui_shutdown(void) {
    bc_finish_edit();
    atomic_store(&g_should_stop, 1);
    bc_stop_outside_click_watch();
    bc_actions_shutdown();
    bc_apps_shutdown();
    bc_dropins_shutdown();
    if (g_hotkey_ref != NULL) {
        UnregisterEventHotKey(g_hotkey_ref);
        g_hotkey_ref = NULL;
    }
    if (g_event_handler != NULL) {
        RemoveEventHandler(g_event_handler);
        g_event_handler = NULL;
    }
    if (g_cfg_file_watch_src != nil) {
        dispatch_source_cancel(g_cfg_file_watch_src);
        g_cfg_file_watch_src = nil;
        g_cfg_file_ino = 0;
        g_cfg_file_dev = 0;
    }
    if (g_cfg_watch_src != nil) {
        dispatch_source_cancel(g_cfg_watch_src);
        g_cfg_watch_src = nil;
        g_cfg_watch_dir[0] = '\0';
    }
    g_active_hotkey[0] = '\0';
    if (g_sigterm_src != nil) {
        dispatch_source_cancel(g_sigterm_src);
        g_sigterm_src = nil;
    }
    if (g_sigint_src != nil) {
        dispatch_source_cancel(g_sigint_src);
        g_sigint_src = nil;
    }
    bc_walker_shutdown();
    bc_frecency_shutdown();
    g_launch_gen = 0;
    g_ev_head = 0;
    g_ev_tail = 0;
    g_ev_count = 0;
    g_mode_flags = 0u;
    g_pending_select_all = NO;
    g_laid_out_w = 0.0;
    g_laid_out_h = 0.0;
    g_open_screen = NSZeroRect;
    g_files_ready_flag = 0;
    g_recent_ready_flag = 0;
    g_apps_refresh_flag = 0;
    g_initialized = 0;
}

static const bc_ui_api_t G_UI_API = {
    .abi_version = BC_UI_ABI_VERSION,
    .apply_config = bc_ui_apply_config,
    .set_walk_config = bc_ui_set_walk_config,
    .watch_config = bc_ui_watch_config,
    .config_stamp = bc_ui_config_stamp,
    .init = bc_ui_init,
    .wait_event = bc_ui_wait_event,
    .clear_results = bc_ui_clear_results,
    .push_result = bc_ui_push_result,
    .render_results = bc_ui_render_results,
    .set_header = bc_ui_set_header,
    .set_note = bc_ui_set_note,
    .show_notice = bc_ui_show_notice,
    .try_hotkey = bc_ui_try_hotkey,
    .present_panel = bc_ui_present_panel,
    .hide = bc_ui_hide,
    .set_query = bc_ui_set_query,
    .open_app = bc_ui_open_app,
    .open_path = bc_ui_open_path,
    .open_url = bc_ui_open_url,
    .run_shell_cmd = bc_ui_run_shell_cmd,
    .open_text_file = bc_ui_open_text_file,
    .reveal_path = bc_ui_reveal_path,
    .quicklook_path = bc_ui_quicklook_path,
    .copy_text = bc_ui_copy_text,
    .copy_file = bc_ui_copy_file,
    .search_finder = bc_ui_search_finder,
    .run_window_cmd = bc_ui_run_window_cmd,
    .files_start = bc_ui_files_start,
    .files_len = bc_ui_files_len,
    .files_copy = bc_ui_files_copy,
    .recent_start = bc_ui_recent_start,
    .recent_copy = bc_ui_recent_copy,
    .record_usage_async = bc_ui_record_usage_async,
    .frecency_pending = bc_ui_frecency_pending,
    .persist_errors = bc_ui_persist_errors,
    .apps_check_start = bc_ui_apps_check_start,
    .app_names_copy = bc_ui_app_names_copy,
    .running_apps_copy = bc_ui_running_apps_copy,
    .apps_for_file_copy = bc_ui_apps_for_file_copy,
    .open_with = bc_ui_open_with,
    .quit_app = bc_ui_quit_app,
    .cartridge_start = bc_ui_cartridge_start,
    .cartridge_copy = bc_ui_cartridge_copy,
    .page_copy = bc_ui_page_copy,
    .page_stop = bc_ui_page_stop,
    .show_page = bc_ui_show_page,
    .shutdown = bc_ui_shutdown,
};

const bc_ui_api_t *bc_ui_api(uint32_t expected_version) {
    if (expected_version != BC_UI_ABI_VERSION) {
        return NULL;
    }
    return &G_UI_API;
}
