#import "mac/bc_internal.h"
#import <Security/Security.h>

static bc_cartridge_t *g_cartridges = NULL;
static uint32_t g_cartridge_count = 0;
static NSMutableDictionary<NSString *, NSString *> *g_news = nil;
static NSString *g_page_text = @"";
_Atomic BOOL g_page_busy = NO;
_Atomic BOOL g_page_fixed = NO;

NSString *bc_text(const uint8_t *ptr, size_t len) {
    return ptr != NULL && len > 0 ? ([[NSString alloc] initWithBytes:ptr length:len encoding:NSUTF8StringEncoding] ?: @"") : @"";
}

static uint64_t bc_copy_out(NSString *text, uint8_t *buf, size_t cap) {
    NSUInteger used = 0;
    if (buf != NULL && text.length > 0) {
        [text getBytes:buf maxLength:cap usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, text.length) remainingRange:NULL];
    }
    return used;
}

void bc_cartridge_add(bc_cartridge_t cartridge) {
    bc_cartridge_t *more = realloc(g_cartridges, (g_cartridge_count + 1) * sizeof(*more));
    if (more != NULL) {
        g_cartridges = more;
        g_cartridges[g_cartridge_count++] = cartridge;
    }
}

uint64_t bc_begin(void) {
    return ++g_launch_gen;
}

uint64_t bc_turn(void) {
    return g_launch_gen;
}

BOOL bc_quitting(void) {
    return atomic_load(&g_should_stop) != 0;
}

void bc_files_changed(void) {
    const char *home = getenv("HOME");
    if (home != NULL) {
        bc_ui_files_start((const uint8_t *)home, strlen(home));
        bc_ui_recent_start((const uint8_t *)home, strlen(home));
    }
}

void bc_cartridge_put(NSString *id, NSString *news, BOOL answer) {
    if (g_news == nil) {
        g_news = [NSMutableDictionary dictionary];
    }
    if (![g_news[id] isEqualToString:news]) {
        g_news[id] = news;
        g_cartridge_answer = g_cartridge_answer || answer;
        bc_cartridge_event();
    }
}

static void bc_cartridge_tell(const char *name, NSString *news, BOOL answer) {
    NSString *id = @(name);
    dispatch_async(dispatch_get_main_queue(), ^{
        bc_cartridge_put(id, news, answer);
    });
}

void bc_cartridge_news(const char *name, NSString *news) {
    bc_cartridge_tell(name, news, NO);
}

void bc_cartridge_answer(const char *name, NSString *news) {
    bc_cartridge_tell(name, news, YES);
}

NSString *bc_screen_refusal(BOOL allowed) {
    SecCodeRef code = NULL;
    CFDictionaryRef info = NULL;
    if (SecCodeCopySelf(kSecCSDefaultFlags, &code) == errSecSuccess) {
        SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &info);
        CFRelease(code);
    }
    NSData *build = ((__bridge_transfer NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoUnique];
    NSUserDefaults *kept = NSUserDefaults.standardUserDefaults;
    NSData *last = [kept dataForKey:@"screen-build"];
    if (!allowed) {
        return last != nil && build != nil && ![last isEqualToData:build] ? @"updated" : @"no";
    }
    if (build != nil && ![last isEqualToData:build]) {
        [kept setObject:build forKey:@"screen-build"];
    }
    return nil;
}

void bc_page_put(NSString *text) {
    g_page_text = text;
    bc_cartridge_event();
}

int32_t bc_ui_cartridge_start(const uint8_t *id_ptr, size_t id_len, const uint8_t *request_ptr, size_t request_len) {
    @autoreleasepool {
        NSString *id = bc_text(id_ptr, id_len);
        if ([id hasPrefix:@"+"]) {
            return bc_dropin_start(id, bc_text(request_ptr, request_len));
        }
        for (uint32_t i = 0; i < g_cartridge_count; i++) {
            if ([id isEqualToString:@(g_cartridges[i].name)]) {
                NSString *request = bc_text(request_ptr, request_len);
                if ([request isEqualToString:@"launch"] && !g_cartridges[i].at_launch) {
                    return 0;
                }
                return g_cartridges[i].start(request);
            }
        }
        return 0;
    }
}

uint64_t bc_ui_cartridge_copy(const uint8_t *id_ptr, size_t id_len, uint8_t *buf_ptr, size_t buf_cap) {
    @autoreleasepool {
        return bc_copy_out(g_news[bc_text(id_ptr, id_len)], buf_ptr, buf_cap);
    }
}

uint64_t bc_ui_page_copy(uint8_t *buf_ptr, size_t buf_cap) {
    @autoreleasepool {
        return bc_copy_out(g_page_text, buf_ptr, buf_cap);
    }
}

void bc_ui_page_stop(void) {
    @autoreleasepool {
        for (uint32_t i = 0; i < g_cartridge_count; i++) {
            if (g_cartridges[i].stop != NULL) {
                g_cartridges[i].stop();
            }
        }
        bc_dropin_page_stop();
        g_page_text = @"";
        g_page_busy = g_page_fixed = NO;
    }
}
