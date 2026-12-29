#import "mac/bc_internal.h"

int main(int argc, char **argv) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        if (argc < 3 || strcmp(argv[2], "unguarded") != 0) {
            bc_guard_only_copy(NO);
        }
        if (argc > 1) {
            [@"running" writeToFile:@(argv[1]) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        [app run];
    }
    return 0;
}
