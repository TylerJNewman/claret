#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

typedef struct { double x, y; } judge_spot_t;
typedef struct { NSData *red; CGRect box, blue; BOOL square; NSSize size; } judge_picture_t;

static BOOL judge_say(BOOL ok, NSString *what, NSString *seen) {
    printf("  %s: %s (%s)\n", ok ? "ok" : "FAILED", what.UTF8String, seen.UTF8String);
    return ok;
}

static CGRect judge_grow(CGRect box, double x, double y) {
    return CGRectUnion(box, CGRectMake(x, y, 0.0, 0.0));
}

static judge_picture_t judge_read(NSBitmapImageRep *rep) {
    judge_picture_t out = {.box = CGRectNull, .blue = CGRectNull, .size = rep.size};
    double scale = rep.pixelsWide / rep.size.width;
    NSMutableData *red = [NSMutableData data];
    NSUInteger blue = 0;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++) {
        for (NSInteger x = 0; x < rep.pixelsWide; x++) {
            NSUInteger p[5] = {0};
            [rep getPixel:p atX:x y:y];
            judge_spot_t at = {(x + 0.5) / scale, (y + 0.5) / scale};
            if (p[0] > 150 && p[0] > p[1] + 75 && p[0] > p[2] + 70) {
                [red appendBytes:&at length:sizeof at];
                out.box = judge_grow(out.box, at.x, at.y);
            } else if (p[2] > 180 && p[0] < 80 && p[1] < 120) {
                out.blue = judge_grow(out.blue, at.x, at.y);
                blue++;
            }
        }
    }
    out.red = red;
    out.square = blue / (scale * scale) > 1000.0;
    return out;
}

static BOOL judge_basics(judge_picture_t p) {
    NSUInteger n = p.red.length / sizeof(judge_spot_t);
    BOOL shown = judge_say(p.square, @"the picture shows the blue square from the target page", p.square ? [NSString stringWithFormat:@"%.0f by %.0f points", p.blue.size.width, p.blue.size.height] : @"not found");
    return judge_say(n > 500, @"the picture has a red mark", [NSString stringWithFormat:@"%lu red pixels", n]) && shown;
}

static BOOL judge_circle(judge_picture_t p) {
    if (!judge_basics(p)) {
        return NO;
    }
    const judge_spot_t *red = p.red.bytes;
    NSUInteger n = p.red.length / sizeof *red;
    double mx = CGRectGetMidX(p.box), my = CGRectGetMidY(p.box), a = p.box.size.width * 0.5 - 2.0, b = p.box.size.height * 0.5 - 2.0, off = 0.0;
    BOOL seen[72] = {NO};
    int around = 0, inside = 0;
    for (NSUInteger i = 0; i < n; i++) {
        double x = red[i].x - mx, y = red[i].y - my, turn = atan2(y / b, x / a);
        off = fmax(off, fabs(hypot(x, y) - hypot(a * cos(turn), b * sin(turn))));
        int slot = (int)((turn + M_PI) / (2.0 * M_PI) * 72.0) % 72;
        around += !seen[slot];
        seen[slot] = YES;
    }
    for (int i = 0; i < 4; i++) {
        double x = (i & 1 ? CGRectGetMaxX(p.blue) : CGRectGetMinX(p.blue)) - mx, y = (i & 2 ? CGRectGetMaxY(p.blue) : CGRectGetMinY(p.blue)) - my;
        inside += hypot(x / a, y / b) < 1.0;
    }
    BOOL clean = judge_say(off <= 4.0, @"it is a clean circle or oval", [NSString stringWithFormat:@"red strays %.1f points at most, limit 4", off]);
    BOOL whole = judge_say(around == 72, @"it goes all the way round", [NSString stringWithFormat:@"%d of 72 directions", around]);
    BOOL round = judge_say(inside == 4, @"it goes round the blue square", [NSString stringWithFormat:@"%d of 4 corners inside", inside]);
    return clean && whole && round;
}

static BOOL judge_arrow(judge_picture_t p) {
    if (!judge_basics(p)) {
        return NO;
    }
    const judge_spot_t *red = p.red.bytes;
    NSUInteger n = p.red.length / sizeof *red;
    judge_spot_t ends[2] = {red[0], red[0]};
    for (int pass = 0; pass < 4; pass++) {
        judge_spot_t from = ends[pass % 2], *far = &ends[(pass + 1) % 2];
        for (NSUInteger i = 0; i < n; i++) {
            if (hypot(red[i].x - from.x, red[i].y - from.y) > hypot(far->x - from.x, far->y - from.y)) {
                *far = red[i];
            }
        }
    }
    double length = hypot(ends[1].x - ends[0].x, ends[1].y - ends[0].y), wide[2][2] = {{0.0}}, off = 0.0;
    judge_spot_t ahead = {(ends[1].x - ends[0].x) / length, (ends[1].y - ends[0].y) / length};
    double reach = fmin(28.0, length * 0.4);
    for (int pass = 0; pass < 2; pass++) {
        BOOL first = fmax(wide[0][0], wide[0][1]) > fmax(wide[1][0], wide[1][1]);
        for (NSUInteger i = 0; i < n; i++) {
            double x = red[i].x - ends[0].x, y = red[i].y - ends[0].y, along = x * ahead.x + y * ahead.y, away = y * ahead.x - x * ahead.y;
            if (pass == 0 && (along < reach || along > length - reach)) {
                double *side = &wide[along > length * 0.5][away > 0.0];
                *side = fmax(*side, fabs(away));
            } else if (pass == 1 && (first ? along > reach : along < length - reach)) {
                off = fmax(off, fabs(away));
            }
        }
    }
    int front = fmax(wide[1][0], wide[1][1]) >= fmax(wide[0][0], wide[0][1]);
    judge_spot_t tip = ends[front];
    double miss = hypot(fmax(0.0, fmax(CGRectGetMinX(p.blue) - tip.x, tip.x - CGRectGetMaxX(p.blue))), fmax(0.0, fmax(CGRectGetMinY(p.blue) - tip.y, tip.y - CGRectGetMaxY(p.blue))));
    BOOL straight = judge_say(off <= 5.0, @"its line is straight", [NSString stringWithFormat:@"red strays %.1f points at most over %.0f, limit 5", off, length]);
    BOOL head = judge_say(fmin(wide[front][0], wide[front][1]) >= 6.0 && fmax(wide[!front][0], wide[!front][1]) <= 5.0, @"it has a head at one end only", [NSString stringWithFormat:@"head %.1f and %.1f points each side, other end %.1f", wide[front][0], wide[front][1], fmax(wide[!front][0], wide[!front][1])]);
    BOOL aimed = judge_say(miss <= 20.0, @"its head is at the blue square", [NSString stringWithFormat:@"%.1f points away, limit 20", miss]);
    return straight && head && aimed;
}

static BOOL judge_video(NSString *path) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
    double length = CMTimeGetSeconds(asset.duration);
    if (!judge_say(length >= 2.0, @"the video opens and lasts at least 2 seconds", [NSString stringWithFormat:@"%.1f seconds", isfinite(length) ? length : 0.0])) {
        return NO;
    }
    AVAssetImageGenerator *frames = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    frames.requestedTimeToleranceBefore = frames.requestedTimeToleranceAfter = CMTimeMake(1, 10);
    frames.maximumSize = CGSizeMake(1280.0, 1280.0);
    int shown = 0;
    for (int i = 0; i < 10; i++) {
        CGImageRef image = [frames copyCGImageAtTime:CMTimeMakeWithSeconds(length * (i + 0.5) / 10.0, 600) actualTime:NULL error:NULL];
        if (image != NULL) {
            shown += judge_read([[NSBitmapImageRep alloc] initWithCGImage:image]).square;
            CGImageRelease(image);
        }
    }
    return judge_say(shown >= 9, @"the blue square is in the video throughout", [NSString stringWithFormat:@"%d of 10 frames", shown]);
}

static BOOL judge(NSString *kind, NSString *path) {
    printf("%s: %s\n", kind.UTF8String, path.lastPathComponent.UTF8String);
    if ([kind isEqualToString:@"video"]) {
        return judge_video(path);
    }
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data];
    if (rep == nil || rep.size.width <= 0.0) {
        return judge_say(NO, @"the picture opens", @"it does not");
    }
    judge_picture_t picture = judge_read(rep);
    return [kind isEqualToString:@"circle"] ? judge_circle(picture) : judge_arrow(picture);
}
