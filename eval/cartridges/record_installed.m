#import "installed.h"
#import <AVFoundation/AVFoundation.h>

static NSString *newest(void) {
    NSString *home = [NSHomeDirectory() stringByAppendingPathComponent:@"Movies/Claret"];
    NSArray *folders = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:home error:nil] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *each in folders.reverseObjectEnumerator) {
        NSString *video = [NSString stringWithFormat:@"%@/%@/recording.mp4", home, each];
        if ([NSFileManager.defaultManager fileExistsAtPath:video]) {
            return video;
        }
    }
    return @"";
}

static void shift(BOOL down) {
    CGEventSourceRef keyboard = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef event = CGEventCreateKeyboardEvent(keyboard, kVK_Shift, down);
    CGEventSetType(event, kCGEventFlagsChanged);
    CGEventSetFlags(event, down ? kCGEventFlagMaskShift : 0);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
    CFRelease(keyboard);
}

static void point_around(spot_t middle, double secs) {
    double from = now();
    while (now() - from < secs) {
        double a = (now() - from) * 2.0;
        CGEventRef event = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, CGPointMake(middle.x + 130.0 * cos(a), middle.y + 130.0 * sin(a)), kCGMouseButtonLeft);
        CGEventSetFlags(event, kCGEventFlagMaskShift);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
        run(0.02);
    }
}

static NSUInteger most_red(NSString *video) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:video] options:nil];
    AVAssetImageGenerator *frames = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    frames.requestedTimeToleranceBefore = frames.requestedTimeToleranceAfter = kCMTimeZero;
    double length = CMTimeGetSeconds(asset.duration);
    NSUInteger most = 0;
    for (int i = 0; i < 6; i++) {
        CGImageRef image = [frames copyCGImageAtTime:CMTimeMakeWithSeconds(length * (i + 0.5) / 6.0, 600) actualTime:NULL error:NULL];
        if (image == NULL) {
            continue;
        }
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
        CGImageRelease(image);
        NSUInteger red = 0;
        for (NSInteger y = 0; y < rep.pixelsHigh; y++) {
            for (NSInteger x = 0; x < rep.pixelsWide; x++) {
                NSUInteger p[5] = {0};
                [rep getPixel:p atX:x y:y];
                red += p[0] > 150 && p[0] > p[1] + 75 && p[0] > p[2] + 60;
            }
        }
        if (red >= most) {
            most = red;
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[g_out stringByAppendingPathComponent:@"recording-frame.png"] atomically:YES];
        }
    }
    return most;
}

static void record(spot_t middle) {
    NSWindow *square = backdrop(CGRectMake(middle.x - 50.0, middle.y - 50.0, 100.0, 100.0), [NSColor colorWithSRGBRed:0.1 green:0.3 blue:0.85 alpha:1.0]);
    NSString *before = newest();
    NSInteger count = NSPasteboard.generalPasteboard.changeCount;
    if (!opens(@"record", kVK_ANSI_R, @": Ctrl+Option+R asks what to record")) {
        return;
    }
    run(0.3);
    spot_t from = {middle.x - 320.0, middle.y - 200.0}, to = {middle.x + 320.0, middle.y + 200.0};
    mouse(kCGEventMouseMoved, from);
    mouse(kCGEventLeftMouseDown, from);
    for (int i = 1; i <= 20; i++) {
        run(0.01);
        mouse(kCGEventLeftMouseDragged, (spot_t){from.x + (to.x - from.x) * i / 20.0, from.y + (to.y - from.y) * i / 20.0});
    }
    mouse(kCGEventLeftMouseUp, to);
    run(2.0);
    shift(YES);
    point_around(middle, 4.0);
    shift(NO);
    run(0.3);
    key(kVK_ANSI_R, kCGEventFlagMaskControl | kCGEventFlagMaskAlternate);
    double asked = now();
    while (now() - asked < 20.0 && ([newest() isEqualToString:before] || NSPasteboard.generalPasteboard.changeCount == count || [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString].length == 0)) {
        run(0.1);
    }
    NSString *video = newest(), *copied = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @"";
    if (!check(![video isEqualToString:before], @"record: Ctrl+Option+R stops and saves a video", [NSString stringWithFormat:@"%.1f s after stopping, %@", now() - asked, video.length > 0 ? video : @"no video"])) {
        g_report[@"says"] = claret_says();
        return;
    }
    check([copied containsString:video], @"record: it copies where the video is", [NSString stringWithFormat:@"%lu characters", copied.length]);
    [NSFileManager.defaultManager copyItemAtPath:video toPath:[g_out stringByAppendingPathComponent:@"recording.mp4"] error:nil];
    NSUInteger red = most_red(video);
    check(red > 100, @"record: the red ring follows the pointer while Shift is held", [NSString stringWithFormat:@"%lu red pixels in the clearest frame", red]);
    [square orderOut:nil];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        return with_claret(argc, argv, NSColor.whiteColor, record);
    }
}
