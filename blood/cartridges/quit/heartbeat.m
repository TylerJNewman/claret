#import "cartridges/quit/heartbeat.h"

static const CGFloat BEAT_W = 72.0;
static const double BEAT_SECS = 0.9;
static const double BEAT_REPEATS = 7.0;
static const double FLAT_SECS = 1.2;
static const double STILL_SECS = 1.5;

static bc_card_t g_card;
static CAShapeLayer *g_line = nil;
static dispatch_source_t g_exit = nil;
static uint64_t g_step = 0;

static CGPathRef heartbeat_path(CGFloat width, CGFloat midY, CGFloat height) {
    static const CGPoint shape[] = {{0, 0}, {20, 0}, {24, 0.2}, {28, 0}, {33, 0}, {36, -0.25}, {40, 1}, {44, -0.6}, {47, 0}, {54, 0}, {58, 0.28}, {63, 0}};
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, 0, midY);
    for (CGFloat x = 0; x < width + BEAT_W; x += BEAT_W) {
        for (size_t i = 0; i < sizeof shape / sizeof *shape; i++) {
            CGPathAddLineToPoint(path, NULL, x + shape[i].x, midY + shape[i].y * height);
        }
    }
    return path;
}

static BOOL heartbeat_moves(void) {
    return ![NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
}

static void heartbeat_after(double secs, dispatch_block_t then) {
    uint64_t step = ++g_step;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(secs * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (step == g_step) {
            then();
        }
    });
}

static void heartbeat_watch_end(void) {
    if (g_exit != nil) {
        dispatch_source_cancel(g_exit);
        g_exit = nil;
    }
}

void heartbeat_stop(void) {
    g_step++;
    heartbeat_watch_end();
    [g_line removeAllAnimations];
    [g_card.window orderOut:nil];
    g_line = nil;
    g_card = (bc_card_t){0};
}

static void heartbeat_leave(double secs) {
    heartbeat_after(secs, ^{
        if (heartbeat_moves()) {
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *fade) {
                fade.duration = 0.2;
                g_card.window.animator.alphaValue = 0.0;
            }];
        }
        heartbeat_after(heartbeat_moves() ? 0.25 : 0.0, ^{
            heartbeat_stop();
        });
    });
}

static void heartbeat_say(NSString *words) {
    g_card.label.stringValue = words;
    bc_announce(g_card.window, words);
}

static void heartbeat_flat(NSString *name) {
    heartbeat_watch_end();
    CGSize room = g_line.superlayer.bounds.size;
    CGPathRef flat = heartbeat_path(room.width, room.height * 0.5, 0.0);
    if (heartbeat_moves()) {
        CABasicAnimation *settle = [CABasicAnimation animationWithKeyPath:@"path"];
        settle.fromValue = (__bridge id)g_line.path;
        settle.duration = 0.3;
        settle.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [g_line addAnimation:settle forKey:@"settle"];
    } else {
        [g_line removeAllAnimations];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:!heartbeat_moves()];
    g_line.path = flat;
    g_line.strokeColor = g_card.quiet.CGColor;
    [CATransaction commit];
    CGPathRelease(flat);
    heartbeat_say([NSString stringWithFormat:@"%@ has quit", name]);
    heartbeat_leave(FLAT_SECS);
}

void heartbeat_start(pid_t pid, NSString *name, double wait_secs, BOOL say_still_open) {
    heartbeat_stop();
    g_card = bc_card(320.0, 52.0);
    NSView *box = g_card.window.contentView;
    NSRect room = NSMakeRect(212.0, 6.0, 92.0, 40.0);
    g_card.label.frame = NSMakeRect(16.0, 17.0, 186.0, 18.0);
    g_card.label.stringValue = [NSString stringWithFormat:@"Quitting %@", name];

    NSView *view = [[NSView alloc] initWithFrame:room];
    view.wantsLayer = YES;
    view.layer.masksToBounds = YES;
    CAGradientLayer *edges = [CAGradientLayer layer];
    edges.frame = view.bounds;
    edges.startPoint = CGPointMake(0.0, 0.5);
    edges.endPoint = CGPointMake(1.0, 0.5);
    edges.colors = @[ (__bridge id)NSColor.clearColor.CGColor, (__bridge id)NSColor.blackColor.CGColor, (__bridge id)NSColor.blackColor.CGColor, (__bridge id)NSColor.clearColor.CGColor ];
    edges.locations = @[ @0.0, @0.2, @0.8, @1.0 ];
    view.layer.mask = edges;
    [box addSubview:view];

    CGPathRef path = heartbeat_path(room.size.width, room.size.height * 0.5, 15.0);
    g_line = [CAShapeLayer layer];
    g_line.path = path;
    g_line.fillColor = nil;
    g_line.strokeColor = g_card.accent.CGColor;
    g_line.lineWidth = 1.5;
    g_line.lineJoin = kCALineJoinRound;
    CGPathRelease(path);
    [view.layer addSublayer:g_line];
    if (heartbeat_moves()) {
        CABasicAnimation *scroll = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
        scroll.fromValue = @0.0;
        scroll.toValue = @(-BEAT_W);
        scroll.duration = BEAT_SECS;
        scroll.repeatCount = BEAT_REPEATS;
        [g_line addAnimation:scroll forKey:@"scroll"];
    }
    [g_card.window orderFrontRegardless];

    dispatch_source_t watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    g_exit = watch;
    dispatch_source_set_event_handler(watch, ^{
        if (g_exit == watch) {
            heartbeat_flat(name);
        }
    });
    dispatch_resume(watch);
    heartbeat_after(wait_secs, ^{
        if (say_still_open) {
            heartbeat_say([NSString stringWithFormat:@"%@ is still open", name]);
            heartbeat_leave(STILL_SECS);
        } else {
            heartbeat_stop();
        }
    });
}
