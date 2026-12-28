#import <AppKit/AppKit.h>

static NSPasteboard *check_board(void);
static NSInteger g_access = 2;
@interface NSPasteboard (Check)
+ (NSPasteboard *)pasteboardForCheck;
- (NSInteger)accessForCheck;
@end
@implementation NSPasteboard (Check)
+ (NSPasteboard *)pasteboardForCheck { return check_board(); }
- (NSInteger)accessForCheck { return g_access; }
@end
#define generalPasteboard pasteboardForCheck
#define accessBehavior accessForCheck
#include "../../blood/cartridges/clips/clips.m"
#include "../../blood/cartridges/emoji/emoji.m"
#undef generalPasteboard
#undef accessBehavior

static NSPasteboard *check_board(void) {
    static NSPasteboard *board = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ board = [NSPasteboard pasteboardWithUniqueName]; });
    return board;
}

static NSMutableDictionary<NSString *, NSString *> *g_told = nil;
static NSString *g_pasted = nil;
static BOOL g_can = YES;
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
void bc_cartridge_news(const char *name, NSString *news) { g_told[@(name)] = news; }
BOOL bc_can_paste(void) { return g_can; }
int32_t bc_paste_text(NSString *text) { g_pasted = text; return 0; }

static int g_failed = 0;
static void check(BOOL ok, const char *what) {
    printf("%s: %s\n", ok ? "ok" : "FAILED", what);
    g_failed += !ok;
}
static void run(double secs) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]]; }
static void copy_as(NSString *text, NSString *extra) {
    [check_board() clearContents];
    [check_board() setString:text forType:NSPasteboardTypeString];
    if (extra != nil) [check_board() setString:@"" forType:extra];
    run(1.0);
}
static NSArray<NSString *> *listed(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *line in [g_told[@"clips"] componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
        if (parts.count == 5) [out addObject:parts[4]];
    }
    return out;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        g_told = [NSMutableDictionary dictionary];
        [check_board() clearContents];
        [check_board() setString:@"from before" forType:NSPasteboardTypeString];
        clips_start(@"launch");
        run(1.0);
        check(listed().count == 0, "what was copied before Claret started is left alone");
        copy_as(@"first\n\tline", nil);
        copy_as(@"second", nil);
        check([listed() isEqual:@[ @"second", @"first line" ]], "copied text is listed on one line each, newest first");
        copy_as(@"hunter2", @"org.nspasteboard.ConcealedType");
        copy_as(@"passing", @"org.nspasteboard.TransientType");
        check(listed().count == 2, "a password or passing text is not kept");
        copy_as(@"first\n\tline", nil);
        check([listed() isEqual:@[ @"first line", @"second" ]], "copying something again moves it up instead of listing it twice");
        NSString *line = [g_told[@"clips"] componentsSeparatedByString:@"\n"][1];
        clips_start([@"use " stringByAppendingString:[line componentsSeparatedByString:@"\t"][0]]);
        check([g_pasted isEqualToString:@"first\n\tline"], "using one gives back the text exactly as it was copied");
        [check_board() clearContents];
        [check_board() setData:[NSData dataWithBytes:"x" length:1] forType:NSPasteboardTypePNG];
        run(1.0);
        copy_as([@"" stringByPaddingToLength:CLIPS_LONGEST + 1 withString:@"x" startingAtIndex:0], nil);
        copy_as(@" \n ", nil);
        check(listed().count == 2, "pictures, very long text and blank text are not kept");
        copy_as([[@"" stringByPaddingToLength:CLIPS_SHOWN - 1 withString:@"a" startingAtIndex:0] stringByAppendingString:@"🎉 end"], nil);
        check(listed().count == 3 && [listed()[0] length] == CLIPS_SHOWN - 1, "a long line is cut without splitting an emoji");
        for (int i = 0; i < 60; i++) clips_keep([NSString stringWithFormat:@"item %d", i], @"App\tName", nil);
        check(listed().count == CLIPS_KEPT && [listed()[0] isEqualToString:@"item 59"], "only the newest 50 are kept");
        g_can = NO;
        clips_start(@"");
        check([g_told[@"clips"] hasPrefix:@"copy\n"], "without Accessibility access it says it copies");
        g_can = YES;
        clips_start(@"clear");
        check(listed().count == 0 && g_clips.count == 0, "clear forgets everything");
        [check_board() clearContents];
        [check_board() setString:@"just before" forType:NSPasteboardTypeString];
        clips_start(@"clear");
        run(1.5);
        check(g_clips.count == 0, "clear also drops what was copied a moment before it");
        [check_board() clearContents];
        [check_board() setString:@"being read" forType:NSPasteboardTypeString];
        usleep(900000);
        clips_start(@"clear");
        run(1.5);
        check(g_clips.count == 0, "and what was being read when it was cleared");
        copy_as(@"after", nil);
        check([listed() isEqual:@[ @"after" ]], "what is copied after that is kept");
        clips_start(@"clear");
        g_access = 3;
        copy_as(@"not allowed", nil);
        clips_start(@"");
        check([g_told[@"clips"] isEqualToString:@"no"] && g_clips.count == 0, "when macOS does not allow it, nothing is read and it says so");
        g_access = 1;
        copy_as(@"would ask", nil);
        check(g_clips.count == 0, "it never makes macOS ask again on every copy");
        g_access = 2;
        copy_as(@"last", nil);
        check(listed().count == 1, "it works again once it is allowed");
        clips_start(@"off");
        copy_as(@"after off", nil);
        check(g_clips == nil && [g_told[@"clips"] isEqualToString:@""], "turning it off forgets everything and stops looking");
        clips_start(@"on");
        run(1.0);
        check([listed() isEqual:@[ @"after off" ]], "turning it on starts with what is on the clipboard");
        clips_start(@"off");

        uint64_t began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        NSString *all = emoji_list();
        double ms = (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began) / 1e6;
        NSArray<NSString *> *lines = [all componentsSeparatedByString:@"\n"];
        printf("%lu emoji, %lu bytes, %.1f ms\n", (unsigned long)lines.count - 1, (unsigned long)[all lengthOfBytesUsingEncoding:NSUTF8StringEncoding], ms);
        check(lines.count > 1400 && [all lengthOfBytesUsingEncoding:NSUTF8StringEncoding] < 200000, "macOS names well over a thousand emoji");
        for (NSString *want in @[ @"🚀\tRocket", @"🎉\tParty popper", @"❤️\tHeavy black heart", @"👍\tThumbs up sign", @"⚠️\tWarning sign", @"🇯🇵\tJapan flag" ]) {
            check([lines containsObject:want], want.UTF8String);
        }
        NSString *source = [NSString stringWithContentsOfFile:@(__FILE__ "/../../../blood/cartridges/emoji/emoji.blood").stringByStandardizingPath encoding:NSUTF8StringEncoding error:NULL];
        NSRegularExpression *known = [NSRegularExpression regularExpressionWithPattern:@"^    \\(\"([^\"]+)\", \"" options:NSRegularExpressionAnchorsMatchLines error:NULL];
        NSUInteger found = 0;
        for (NSTextCheckingResult *hit in [known matchesInString:source options:0 range:NSMakeRange(0, source.length)]) {
            NSString *glyph = [source substringWithRange:[hit rangeAtIndex:1]];
            BOOL here = [all containsString:[NSString stringWithFormat:@"%@\t", glyph]];
            if (!here) printf("not in the list: %s\n", glyph.UTF8String);
            found += here;
        }
        check(found == 32, "every popular emoji is in the list");
        for (NSString *l in lines) if (l.length > 0 && [l componentsSeparatedByString:@"\t"].count != 2) check(NO, l.UTF8String);
        emoji_start(@"");
        run(1.0);
        check([g_told[@"emoji"] hasPrefix:@"paste\n"], "the list arrives when Claret opens");
        emoji_start(@"use 🚀");
        check([g_pasted isEqualToString:@"🚀"], "using one pastes it");
    }
    return g_failed != 0;
}
