#include "../../blood/mac/bc_dropins.m"
#include "../../downloads/alone.h"

int main(int argc, char **argv) {
    if (argc != 2) {
        return 2;
    }
    @autoreleasepool {
        NSString *id = [@"+" stringByAppendingString:@(argv[1])];
        bc_dropin_start(@"+", @"toggle");
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
        bc_dropin_start(id, @"toggle");
        bc_dropin_start(id, @"toggle");
        BOOL on = NO;
        for (int i = 0; i < 20 && !on; i++) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
            on = g_allowed[@(argv[1])] != nil && g_drops[@(argv[1])] != nil && g_drops[@(argv[1])]->pid != 0;
        }
        bc_dropins_shutdown();
        printf("%s\n", on ? "allowed" : "not allowed");
        return !on;
    }
}
