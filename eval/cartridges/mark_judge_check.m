#import "mark_judge.h"
#import <Vision/Vision.h>
#include "../../blood/cartridges/mark/mark.m"

uint64_t g_launch_gen = 0;
BOOL g_cartridge_answer = NO;
void bc_fail(uint64_t gen, NSString *message) { (void)gen, (void)message; }
void bc_announce(NSWindow *from, NSString *words) { (void)from, (void)words; }
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
NSString *bc_screen_refusal(BOOL allowed) { return allowed ? nil : @"no"; }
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

static NSArray<NSString *> *g_lines;

static CGImageRef page(BOOL dark) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, 2560, 1600, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    CGContextScaleCTM(ctx, 2.0, 2.0);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [[NSColor colorWithSRGBRed:dark ? 0.11 : 1.0 green:dark ? 0.11 : 1.0 blue:dark ? 0.12 : 1.0 alpha:1.0] setFill];
    NSRectFill(NSMakeRect(0.0, 0.0, 1280.0, 800.0));
    NSDictionary *look = @{ NSFontAttributeName : [NSFont systemFontOfSize:13.0], NSForegroundColorAttributeName : [NSColor colorWithSRGBRed:dark ? 0.92 : 0.12 green:dark ? 0.92 : 0.12 blue:dark ? 0.92 : 0.12 alpha:1.0] };
    for (NSUInteger i = 0; i < g_lines.count; i++) {
        [g_lines[i] drawAtPoint:NSMakePoint(400.0, 500.0 - 20.0 * i) withAttributes:look];
    }
    NSGraphicsContext.currentContext = nil;
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

static int words_lost(NSData *png) {
    VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection = NO;
    request.recognitionLanguages = @[ @"en-US" ];
    [[[VNImageRequestHandler alloc] initWithData:png options:@{}] performRequests:@[ request ] error:nil];
    NSCountedSet *read = [NSCountedSet set];
    for (VNRecognizedTextObservation *each in request.results) {
        for (NSString *word in [[each topCandidates:1].firstObject.string componentsSeparatedByString:@" "]) {
            [read addObject:word];
        }
    }
    int lost = 0;
    for (NSString *line in g_lines) {
        for (NSString *word in [line componentsSeparatedByString:@" "]) {
            if ([read countForObject:word] > 0) {
                [read removeObject:word];
            } else {
                lost++;
            }
        }
    }
    return lost;
}

static NSData *solid_png(CGImageRef image, CGPathRef path) {
    CGContextRef ctx = CGBitmapContextCreate(NULL, 2560, 1600, 8, 0, CGImageGetColorSpace(image), (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextScaleCTM(ctx, 2.0, 2.0);
    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, 1280.0, 800.0), image);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    for (int pass = 0; pass < 2; pass++) {
        CGContextAddPath(ctx, path);
        CGContextSetLineWidth(ctx, pass == 0 ? 8.0 : 4.0);
        CGContextSetStrokeColorWithColor(ctx, (pass == 0 ? NSColor.whiteColor : NSColor.systemRedColor).CGColor);
        CGContextStrokePath(ctx);
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx), crop = CGImageCreateWithImageInRect(out, CGRectMake(640.0, 380.0, 1280.0, 840.0));
    CGContextRelease(ctx);
    NSData *png = [[[NSBitmapImageRep alloc] initWithCGImage:crop] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CGImageRelease(crop);
    CGImageRelease(out);
    return png;
}

static void words(BOOL dark, BOOL arrow) {
    CGImageRef image = page(dark);
    int plain = 0, soft = 0, solid = 0;
    for (int i = 0; i < 5; i++) {
        double x = 520.0 + 23.0 * i, y = 400.0 + 7.0 * i;
        CGMutablePathRef path = CGPathCreateMutable(), none = CGPathCreateMutable();
        mark_add_shape(path, arrow ? (mark_shape_t){MARK_ARROW, {x - 90.0, y - 40.0}, {x, y}, {x + 90.0, y + 40.0}} : (mark_shape_t){MARK_ROUND, {x, y}, {0.0, 0.0}, {70.0, 50.0}});
        CGPathMoveToPoint(none, NULL, x, y);
        NSData *png = mark_png(image, path, CGSizeMake(1280.0, 800.0)), *old = solid_png(image, path);
        plain += words_lost(mark_png(image, none, CGSizeMake(1280.0, 800.0)));
        soft += words_lost(png);
        solid += words_lost(old);
        if (i == 2) {
            NSString *name = [NSString stringWithFormat:@"%@ on %@ words", arrow ? @"arrow" : @"circle", dark ? @"dark" : @"light"];
            [png writeToFile:[g_folder stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
            [old writeToFile:[g_folder stringByAppendingPathComponent:[name stringByAppendingString:@", solid.png"]] atomically:YES];
        }
        CGPathRelease(path);
        CGPathRelease(none);
    }
    CGImageRelease(image);
    BOOL ok = soft <= plain + 4 && solid > soft * 5;
    printf("%s: words under %s on a %s page stay readable (misread in 5 pictures: %d with no mark, %d with this mark, %d with the solid one)\n", ok ? "ok" : "FAILED", arrow ? "an arrow" : "a circle", dark ? "dark" : "light", plain, soft, solid);
    g_wrong += !ok;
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
        g_lines = @[ @"Send the signed form back before Friday morning", @"Total due 1,250 for seven rooms and two halls", @"Marta moved the meeting from Leeds to Bristol", @"Keep every receipt above forty pounds this month", @"The blue folder holds last winter and spring", @"Nobody has booked the small van for Tuesday", @"Please check page nineteen against the old plan", @"Three boxes arrived without a label or number", @"Water the plants near the north window twice", @"Lunch is at noon beside the garden entrance" ];
        for (int i = 0; i < 4; i++) {
            words(i & 1, i & 2);
        }
        printf("%s\n", g_wrong == 0 ? "All 11 judgements and 4 reading checks are right" : "Something is wrong");
        return g_wrong != 0;
    }
}
