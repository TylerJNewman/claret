#import <AppKit/AppKit.h>

#undef NSEC_PER_SEC
#define NSEC_PER_SEC 15000000ull
#include "../../blood/cartridges/ask/ask.m"

_Atomic BOOL g_page_busy = NO;
static NSString *g_page = nil;
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
void bc_cartridge_news(const char *name, NSString *news) { (void)name; (void)news; }
void bc_page_put(NSString *text) { g_page = text; }

static int g_failed = 0;

static void check(NSString *what, BOOL ok) {
    printf("%s  %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    g_failed += !ok;
}

static void wait_until(BOOL (^done)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!done() && end.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
}

static NSString *ask_with(NSString *command, NSString *script) {
    NSString *tool = [NSHomeDirectory() stringByAppendingPathComponent:[@".local/bin/" stringByAppendingString:command]];
    [script writeToFile:tool atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [NSFileManager.defaultManager setAttributes:@{ NSFilePosixPermissions: @0755 } ofItemAtPath:tool error:nil];
    g_page = nil;
    if (ask_start([command stringByAppendingString:@" what is two and two"]) == 0) {
        wait_until(^BOOL { return g_ask_task == nil; });
    } else {
        wait_until(^BOOL { return g_page != nil; });
    }
    return g_page ?: @"";
}

int main(void) {
    @autoreleasepool {
        NSString *start = @"#!/bin/sh\ncat > /dev/null\n";
        NSString *says = [start stringByAppendingString:@"echo '{\"event\":{\"delta\":{\"text\":\"Four.\"}}}'\n"];
        NSString *page = ask_with(@"claude", says);
        check(@"a finished answer is shown as it is", [page isEqualToString:@"Four."]);
        page = ask_with(@"claude", [says stringByAppendingString:@"exec sleep 30\n"]);
        check(@"an answer that ran out of time says it was cut off", [page hasPrefix:@"Four.\n\n"] && [page containsString:@"cut off"] && [page containsString:@"2 minutes"]);
        page = ask_with(@"claude", [start stringByAppendingString:@"exec sleep 30\n"]);
        check(@"no answer in time says how long it had", [page containsString:@"took longer than 2 minutes"] && ![page containsString:@"signed in"]);
        page = ask_with(@"claude", [says stringByAppendingString:@"exit 1\n"]);
        check(@"an answer that stopped early says so", [page hasPrefix:@"Four.\n\n"] && [page containsString:@"may be incomplete"]);
        page = ask_with(@"claude", [start stringByAppendingString:@"exit 1\n"]);
        check(@"a command that fails says to check the sign-in", [page containsString:@"did not answer"] && [page containsString:@"signed in"]);
        page = ask_with(@"claude", @"#!/no/such/shell\n");
        check(@"a command that cannot start says so", [page containsString:@"did not start"]);
        page = ask_with(@"claude", says);
        check(@"the next answer is clean again", [page isEqualToString:@"Four."]);
        NSString *args = [NSHomeDirectory() stringByAppendingPathComponent:@"args"];
        page = ask_with(@"codex", [NSString stringWithFormat:@"#!/bin/sh\necho \"$*\" > '%@'\ncat > /dev/null\necho '{\"item\":{\"type\":\"agent_message\",\"text\":\"Four.\"}}'\n", args]);
        NSString *got = [NSString stringWithContentsOfFile:args encoding:NSUTF8StringEncoding error:nil] ?: @"";
        check(@"Codex answers with its command and file tools off", [page isEqualToString:@"Four."] && [got containsString:@"--sandbox read-only"] && [got containsString:@"--disable shell_tool"] && [got containsString:@"--disable view_image"]);
    }
    return g_failed != 0;
}
