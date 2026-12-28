#import <AppKit/AppKit.h>

#define BC_LATE_SECONDS 0.6
#include "../blood/mac/bc_command.m"

uint64_t g_launch_gen = 0;
static BOOL g_open = NO;
static BOOL g_quits = NO;
static NSString *g_failure = nil;
static NSString *g_said = nil;
BOOL bc_quitting(void) { return g_quits; }
BOOL bc_panel_open(void) { return g_open; }
void bc_say(NSString *words) { g_said = words; }
void bc_fail(uint64_t gen, NSString *words) { if (gen == g_launch_gen) g_failure = words; }

static int g_failed = 0;
static void check(NSString *script, dispatch_block_t change, NSString *fails, NSString *says, const char *what) {
    g_open = g_quits = NO;
    g_failure = g_said = nil;
    NSData *bytes = [script dataUsingEncoding:NSUTF8StringEncoding];
    bc_ui_run_shell_cmd(bytes.bytes, bytes.length);
    if (change != nil) change();
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.6]];
    BOOL ok = (fails == g_failure || [fails isEqualToString:g_failure]) && (says == g_said || [says isEqualToString:g_said]);
    printf("%s: %s\n", ok ? "ok" : "FAILED", what);
    g_failed += !ok;
}

int main(void) {
    @autoreleasepool {
        NSString *soon = @"That command did not work.", *late = @"A command you started in Claret did not work.";
        NSString *allow = @"To do that, allow Claret under Privacy & Security, Automation.";
        check(@"exit 3", nil, soon, nil, "a command that fails at once opens Claret and says so");
        check(@"sleep 0.9; exit 3", nil, nil, late, "one that fails late says so without opening Claret");
        check(@"sleep 0.9; kill -9 $$", nil, nil, late, "so does one that is killed late");
        check(@"exit 3", ^{ g_open = YES; }, nil, late, "one that fails while Claret is open says so above it");
        check(@"true", nil, nil, nil, "one that works says nothing");
        check(@"sleep 0.9", nil, nil, nil, "nor does one that works late");
        check(@"sleep 0.9; exit 3", ^{ g_launch_gen++; }, nil, nil, "nothing is said once the person did something else in Claret");
        check(@"sleep 0.9; exit 3", ^{ g_quits = YES; }, nil, nil, "nor while Claret is quitting");
        g_open = NO;
        g_failure = g_said = nil;
        bc_failed(g_launch_gen, [NSDate date], @"soon", @"late");
        g_launch_gen++;
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        BOOL quiet = g_failure == nil && g_said == nil;
        printf("%s: nor after something else was started\n", quiet ? "ok" : "FAILED");
        g_failed += !quiet;
        check(@"exit 3 # System Events", nil, allow, nil, "a missing permission is named");
        check(@"sleep 0.9; exit 3 # System Events", nil, nil, allow, "also when it is noticed late");
    }
    return g_failed != 0;
}
