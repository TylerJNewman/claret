#include "../../blood/cartridges/terminal/terminal.m"

_Atomic BOOL g_page_busy = NO;
static NSString *g_shown = nil;
void bc_cartridge_add(bc_cartridge_t cartridge) { (void)cartridge; }
void bc_cartridge_news(const char *name, NSString *news) { (void)name, (void)news; }
void bc_page_put(NSString *text) { g_shown = text; }
uint64_t bc_begin(void) { return 0; }
void bc_fail(uint64_t gen, NSString *message) { (void)gen, (void)message; }

static int g_failed = 0;
static void check(BOOL ok, const char *what) {
    printf("%s: %s\n", ok ? "ok" : "FAILED", what);
    g_failed += !ok;
}

static void put(NSString *path, NSString *text, int mode) {
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    chmod(path.fileSystemRepresentation, (mode_t)mode);
}

static NSString *ending(NSString *command) {
    g_shown = nil;
    terminal_run(command);
    for (int i = 0; i < 200 && (g_shown == nil || g_page_busy); i++) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
    return g_shown;
}

int main(void) {
    @autoreleasepool {
        NSString *home = @(getenv("HOME")), *tools = [home stringByAppendingPathComponent:@"tools"];
        mkdir(tools.fileSystemRepresentation, 0755);
        put([tools stringByAppendingPathComponent:@"claretsignin"], @"#!/bin/sh\n", 0755);
        put([tools stringByAppendingPathComponent:@"make"], @"#!/bin/sh\n", 0755);
        for (NSString *file in @[ @".zshrc", @".bash_profile" ]) {
            put([home stringByAppendingPathComponent:file], @"export PATH=\"$HOME/tools:$PATH\"\n", 0644);
        }
        g_terminal_path = terminal_ask_path();
        NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
        terminal_add_commands(names);
        check([names containsObject:@"claretsignin"], "a command only the shell's startup file adds is found");
        NSString *marked = terminal_marked(@[ @"claretsignin", @"make", @"Rake" ], @"Make\nrake\ndinner\n");
        check([marked isEqualToString:@"claretsignin\t\nmake\nRake\n"], "only a name that is no ordinary word is marked");
        check([terminal_marked(@[ @"claretsignin" ], nil) isEqualToString:@"claretsignin\n"], "without a list of words nothing is marked");
        check([ending(@"echo first; sleep 6; echo late; exit 4") isEqualToString:@"first\nlate\n\nFailed with exit status 4."], "a failure after more than five seconds shows its status and output");
        setenv("SHELL", "/bin/echo", 1);
        check([ending(terminal_line(0, @"echo why; false # note")) isEqualToString:@"why\n-l\n"], "in Rex a shell takes over after a command fails, so its tab stays");
        check([terminal_line(1, @"x") isEqualToString:@"x\n"] && [terminal_line(2, @"x") isEqualToString:@"x"], "Ghostty and Terminal get the command typed into a shell");
    }
    return g_failed != 0;
}
