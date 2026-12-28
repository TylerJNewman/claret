#import "mark_judge.h"
#include "../../blood/cartridges/mark/mark.m"

uint64_t g_launch_gen = 0;
BOOL g_cartridge_answer = NO;
void bc_fail(uint64_t gen, NSString *message) { (void)gen, (void)message; }
void bc_announce(NSWindow *from, NSString *words) { (void)from, (void)words; }
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
void bc_cartridge_news(const char *name, NSString *news) { (void)name, (void)news; }
bc_card_t bc_card(CGFloat width, CGFloat height) { (void)width, (void)height; return (bc_card_t){0}; }

static int g_wrong = 0;
static NSString *g_folder;

static NSString *render(NSString *name, const mark_point_t *points, int n, BOOL clean, BOOL square) {
    CGSize screen = CGSizeMake(1280.0, 800.0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, 2560, 1600, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    CGContextScaleCTM(ctx, 2.0, 2.0);
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(0.0, 0.0, 1280.0, 800.0));
    if (square) {
        CGContextSetRGBFillColor(ctx, 0.102, 0.302, 0.851, 1.0);
        CGContextFillRect(ctx, CGRectMake(590.0, 350.0, 100.0, 100.0));
    }
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGMutablePathRef path = CGPathCreateMutable();
    if (clean) {
        mark_add_shape(path, mark_shape(points, (size_t)n));
    } else {
        CGPathMoveToPoint(path, NULL, points[0].x, points[0].y);
        for (int i = 1; i < n; i++) {
            CGPathAddLineToPoint(path, NULL, points[i].x, points[i].y);
        }
    }
    NSString *file = [g_folder stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
    [mark_png(image, path, screen) writeToFile:file atomically:YES];
    CGPathRelease(path);
    CGImageRelease(image);
    return file;
}

static void expect(BOOL want, NSString *kind, NSString *file) {
    BOOL got = judge(kind, file);
    printf("%s: %s should %s\n\n", got == want ? "ok" : "FAILED", file.lastPathComponent.UTF8String, want ? "pass" : "not pass");
    g_wrong += got != want;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        g_folder = argc > 1 ? @(argv[1]) : NSTemporaryDirectory();
        mark_point_t ring[90], beside[90], line[60], bow[60], open[60];
        for (int i = 0; i < 90; i++) {
            double a = 0.4 + 6.2 * i / 89.0, r = 110.0 + 7.0 * sin(3.0 * a) + 4.0 * sin(7.0 * a);
            ring[i] = (mark_point_t){640.0 + r * cos(a), 400.0 + r * sin(a)};
            beside[i] = (mark_point_t){ring[i].x + 90.0, ring[i].y};
        }
        for (int i = 0; i < 60; i++) {
            double t = i / 59.0;
            line[i] = (mark_point_t){300.0 + 295.0 * t, 330.0 + 60.0 * t + 6.0 * sin(t * 2.0 * M_PI)};
            bow[i] = (mark_point_t){300.0 + 295.0 * t, 330.0 + 60.0 * t + 70.0 * sin(t * M_PI)};
            open[i] = ring[i];
        }
        mark_point_t back[60];
        for (int i = 0; i < 60; i++) {
            back[i] = line[59 - i];
        }
        expect(YES, @"circle", render(@"clean circle", ring, 90, YES, YES));
        expect(NO, @"circle", render(@"rough circle left as drawn", ring, 90, NO, YES));
        expect(NO, @"circle", render(@"half a circle", open, 60, NO, YES));
        expect(NO, @"circle", render(@"circle beside the square", beside, 90, YES, YES));
        expect(NO, @"circle", render(@"circle on an empty screen", ring, 90, YES, NO));
        expect(NO, @"circle", render(@"arrow judged as a circle", line, 60, YES, YES));
        expect(YES, @"arrow", render(@"clean arrow", line, 60, YES, YES));
        expect(NO, @"arrow", render(@"rough line with no head", line, 60, NO, YES));
        expect(NO, @"arrow", render(@"curved arrow", bow, 60, YES, YES));
        expect(NO, @"arrow", render(@"arrow pointing away", back, 60, YES, YES));
        expect(NO, @"arrow", render(@"circle judged as an arrow", ring, 90, YES, YES));
        printf("%s\n", g_wrong == 0 ? "The judge is right about all 11 pictures" : "The judge is wrong");
        return g_wrong != 0;
    }
}
