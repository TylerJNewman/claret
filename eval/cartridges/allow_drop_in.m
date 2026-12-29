#include "../../blood/mac/bc_dropins.m"

_Atomic BOOL g_page_busy = NO;
void bc_cartridge_put(NSString *id, NSString *news, BOOL answer) { (void)id, (void)news, (void)answer; }
void bc_page_put(NSString *text) { (void)text; }
uint64_t bc_begin(void) { return 1; }
void bc_fail(uint64_t gen, NSString *message) { (void)gen, (void)message; }
void bc_failed(uint64_t gen, NSDate *began, NSString *soon, NSString *late) { (void)gen, (void)began, (void)soon, (void)late; }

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
