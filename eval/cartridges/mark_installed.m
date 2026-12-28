#import "installed.h"

static NSBitmapImageRep *draw(NSString *name, const spot_t *points, int n) {
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSInteger before = board.changeCount;
    mouse(kCGEventMouseMoved, points[0]);
    run(0.05);
    mouse(kCGEventLeftMouseDown, points[0]);
    for (int i = 1; i < n; i++) {
        run(0.008);
        mouse(kCGEventLeftMouseDragged, points[i]);
    }
    run(0.02);
    mouse(kCGEventLeftMouseUp, points[n - 1]);
    double from = now();
    while (board.changeCount == before && now() - from < 4.0) {
        run(0.01);
    }
    double ms = (now() - from) * 1000.0;
    run(0.05);
    NSData *png = board.changeCount == before ? nil : [board dataForType:NSPasteboardTypePNG];
    check(png != nil, [name stringByAppendingString:@": letting go copies a picture"], png == nil ? @"no picture" : [NSString stringWithFormat:@"%.0f ms, %lu bytes", ms, png.length]);
    if (png == nil) {
        key(kVK_Escape, 0);
        return nil;
    }
    g_report[[name stringByAppendingString:@"_copy_ms"]] = @(round(ms));
    [png writeToFile:[g_out stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
    run(1.8);
    return [NSBitmapImageRep imageRepWithData:png];
}

static spot_t corner(CGRect box, NSSize size) {
    double x = fmin(fmax(0.0, CGRectGetMidX(box) - size.width * 0.5), g_screen.width - size.width);
    double y = fmin(fmax(0.0, CGRectGetMidY(box) - size.height * 0.5), g_screen.height - size.height);
    return (spot_t){floor(x), floor(y)};
}

static NSArray<NSValue *> *red_spots(NSBitmapImageRep *rep, spot_t origin, NSUInteger *backdrop) {
    double scale = rep.pixelsWide / rep.size.width;
    NSMutableArray *red = [NSMutableArray array];
    NSUInteger blue = 0;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++) {
        for (NSInteger x = 0; x < rep.pixelsWide; x++) {
            NSUInteger p[5] = {0};
            [rep getPixel:p atX:x y:y];
            if (p[0] > 150 && p[0] > p[1] + 75 && p[0] > p[2] + 70) {
                [red addObject:[NSValue valueWithPoint:NSMakePoint(origin.x + (x + 0.5) / scale, origin.y + (y + 0.5) / scale)]];
            } else if (p[2] > 150 && p[0] < 90 && p[1] < 130) {
                blue++;
            }
        }
    }
    *backdrop = blue;
    return red;
}

static void circle(spot_t middle) {
    const double radius = 90.0;
    spot_t points[90];
    double x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
    for (int i = 0; i < 90; i++) {
        double a = 0.4 + 6.2 * i / 89.0, r = radius + 5.0 * sin(3.0 * a) + 3.0 * sin(7.0 * a);
        points[i] = (spot_t){round(middle.x + r * cos(a)), round(middle.y + r * sin(a))};
        x0 = fmin(x0, points[i].x), x1 = fmax(x1, points[i].x), y0 = fmin(y0, points[i].y), y1 = fmax(y1, points[i].y);
    }
    if (!opens(@"circle", kVK_ANSI_M, @": Ctrl+Option+M opens the drawing screen")) {
        return;
    }
    NSBitmapImageRep *rep = draw(@"circle", points, 90);
    if (rep == nil) {
        return;
    }
    NSUInteger blue = 0;
    NSArray<NSValue *> *red = red_spots(rep, corner(CGRectMake(x0, y0, x1 - x0, y1 - y0), rep.size), &blue);
    check(blue > (NSUInteger)(rep.pixelsWide * rep.pixelsHigh) / 4, @"circle: the picture shows the test window behind the mark", [NSString stringWithFormat:@"%lu of %ld pixels", blue, rep.pixelsWide * rep.pixelsHigh]);
    if (!check(red.count > 500, @"circle: the picture has a red mark", [NSString stringWithFormat:@"%lu red pixels", red.count])) {
        return;
    }
    double left = 1e9, right = -1e9, top = 1e9, bottom = -1e9;
    for (NSValue *each in red) {
        left = fmin(left, each.pointValue.x), right = fmax(right, each.pointValue.x);
        top = fmin(top, each.pointValue.y), bottom = fmax(bottom, each.pointValue.y);
    }
    spot_t at = {(left + right) * 0.5, (top + bottom) * 0.5};
    double mean = 0.0, off = 0.0;
    for (NSValue *each in red) {
        mean += hypot(each.pointValue.x - at.x, each.pointValue.y - at.y) / red.count;
    }
    for (NSValue *each in red) {
        off = fmax(off, fabs(hypot(each.pointValue.x - at.x, each.pointValue.y - at.y) - mean));
    }
    double moved = hypot(at.x - middle.x, at.y - middle.y);
    g_report[@"circle"] = @{ @"drawn_radius": @(radius), @"clean_radius": @(mean), @"middle_moved": @(moved), @"furthest_from_round": @(off), @"rough_input_wobble": @8 };
    check(off < 4.0, @"circle: the rough loop became a clean circle", [NSString stringWithFormat:@"no red further than %.1f points from the ring", off]);
    check(moved < 10.0 && fabs(mean - radius) < 10.0, @"circle: it is where it was drawn", [NSString stringWithFormat:@"middle moved %.1f points, radius %.1f drawn as %.0f", moved, mean, radius]);
}

static void arrow(spot_t middle) {
    const double angle = -0.35, length = 260.0;
    spot_t ahead = {cos(angle), sin(angle)}, side = {-sin(angle), cos(angle)}, points[60];
    spot_t tail = {middle.x - ahead.x * length * 0.5, middle.y - ahead.y * length * 0.5};
    double x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
    for (int i = 0; i < 60; i++) {
        double t = i / 59.0, wobble = 6.0 * sin(t * 2.0 * M_PI) * sin(t * M_PI);
        points[i] = (spot_t){round(tail.x + ahead.x * length * t + side.x * wobble), round(tail.y + ahead.y * length * t + side.y * wobble)};
        x0 = fmin(x0, points[i].x), x1 = fmax(x1, points[i].x), y0 = fmin(y0, points[i].y), y1 = fmax(y1, points[i].y);
    }
    if (!opens(@"arrow", kVK_ANSI_M, @": Ctrl+Option+M opens the drawing screen")) {
        return;
    }
    NSBitmapImageRep *rep = draw(@"arrow", points, 60);
    if (rep == nil) {
        return;
    }
    NSUInteger blue = 0;
    NSArray<NSValue *> *red = red_spots(rep, corner(CGRectMake(x0, y0, x1 - x0, y1 - y0), rep.size), &blue);
    check(blue > (NSUInteger)(rep.pixelsWide * rep.pixelsHigh) / 4, @"arrow: the picture shows the test window behind the mark", [NSString stringWithFormat:@"%lu of %ld pixels", blue, rep.pixelsWide * rep.pixelsHigh]);
    if (!check(red.count > 500, @"arrow: the picture has a red mark", [NSString stringWithFormat:@"%lu red pixels", red.count])) {
        return;
    }
    double back = 1e9, front = -1e9, off = 0.0, head = 0.0;
    for (NSValue *each in red) {
        double x = each.pointValue.x - tail.x, y = each.pointValue.y - tail.y, along = x * ahead.x + y * ahead.y, away = fabs(x * side.x + y * side.y);
        back = fmin(back, along), front = fmax(front, along);
        if (along < length * 0.8) {
            off = fmax(off, away);
        } else {
            head = fmax(head, away);
        }
    }
    g_report[@"arrow"] = @{ @"drawn_length": @(length), @"tail_off": @(fabs(back)), @"tip_off": @(fabs(front - length)), @"furthest_from_straight": @(off), @"head_half_width": @(head), @"rough_input_wobble": @6 };
    check(off < 5.0, @"arrow: the rough line became straight", [NSString stringWithFormat:@"no red further than %.1f points from the line", off]);
    check(fabs(back) < 8.0 && fabs(front - length) < 8.0, @"arrow: it starts and ends where it was drawn", [NSString stringWithFormat:@"tail off by %.1f points, tip by %.1f", fabs(back), fabs(front - length)]);
    check(head > 8.0 && head < 24.0, @"arrow: it has a head at the end", [NSString stringWithFormat:@"%.1f points each side", head]);
}

static void both(spot_t middle) {
    circle(middle);
    if (!g_failed) {
        arrow(middle);
    } else {
        check(NO, @"arrow: drawn and checked", @"not run, because the circle did not pass");
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        return with_claret(argc, argv, [NSColor colorWithSRGBRed:0.1 green:0.3 blue:0.8 alpha:1.0], both);
    }
}
