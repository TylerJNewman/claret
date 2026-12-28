#import "mac/bc_cartridge.h"

static NSString *g_emoji_all = nil;

static void emoji_add(NSMutableString *all, NSString *glyph, NSString *name) {
    if (name.length > 0) {
        [all appendFormat:@"%@\t%@%@\n", glyph, [name substringToIndex:1].uppercaseString, [name substringFromIndex:1]];
    }
}

static NSString *emoji_list(void) {
    NSMutableString *all = [NSMutableString string];
    NSMutableData *codes = [NSMutableData data];
    for (uint32_t c = 0xA9; c <= 0x1FAFF; c = c == 0x3299 ? 0x1F000 : c + 1) {
        if ((c < 0x1F1E6 || c > 0x1F1FF) && (c < 0x1F3FB || c > 0x1F3FF)) {
            [codes appendBytes:&c length:sizeof c];
        }
    }
    NSString *text = [[NSString alloc] initWithData:codes encoding:NSUTF32LittleEndianStringEncoding];
    NSRegularExpression *find = [NSRegularExpression regularExpressionWithPattern:@"(\\p{Emoji_Presentation})|\\p{Emoji}" options:0 error:NULL];
    [find enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *hit, NSMatchingFlags flags, BOOL *stop) {
        (void)flags, (void)stop;
        NSString *glyph = [text substringWithRange:hit.range];
        NSString *name = [glyph stringByApplyingTransform:NSStringTransformToUnicodeName reverse:NO];
        if ([name hasPrefix:@"\\N{"] && ![name containsString:@"<"]) {
            BOOL plain = [hit rangeAtIndex:1].location == NSNotFound;
            emoji_add(all, plain ? [glyph stringByAppendingString:@"\uFE0F"] : glyph, [name substringWithRange:NSMakeRange(3, name.length - 4)].lowercaseString);
        }
    }];
    for (NSString *code in NSLocale.ISOCountryCodes) {
        if (code.length == 2) {
            uint32_t pair[] = {0x1F1E6 + [code characterAtIndex:0] - 'A', 0x1F1E6 + [code characterAtIndex:1] - 'A'};
            NSString *glyph = [[NSString alloc] initWithBytes:pair length:sizeof pair encoding:NSUTF32LittleEndianStringEncoding];
            emoji_add(all, glyph, [[[NSLocale localeWithLocaleIdentifier:@"en_US"] localizedStringForCountryCode:code] stringByAppendingString:@" flag"]);
        }
    }
    return all;
}

static void emoji_tell(void) {
    bc_cartridge_news("emoji", [(bc_can_paste() ? @"paste\n" : @"copy\n") stringByAppendingString:g_emoji_all]);
}

static int32_t emoji_start(NSString *request) {
    if ([request hasPrefix:@"use "]) {
        return bc_paste_text([request substringFromIndex:4]);
    }
    if ([request isEqualToString:@"off"]) {
        g_emoji_all = nil;
        bc_cartridge_news("emoji", @"");
        return 0;
    }
    if (g_emoji_all != nil) {
        emoji_tell();
        return 0;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSString *all = emoji_list();
            dispatch_async(dispatch_get_main_queue(), ^{
                g_emoji_all = all;
                emoji_tell();
            });
        }
    });
    return 0;
}

__attribute__((constructor)) static void emoji_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "emoji", .start = emoji_start });
}
