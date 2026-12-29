#import "mac/bc_internal.h"

int main(int argc, char **argv) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        NSString *how = argc > 2 ? @(argv[2]) : @"";
        if (![how isEqualToString:@"unguarded"]) {
            bc_guard_only_copy(NO);
        }
        signal(SIGTERM, SIG_IGN);
        dispatch_source_t quit = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(quit, ^{
            if ([how isEqualToString:@"slow"]) {
                sleep(2);
            }
            exit(0);
        });
        dispatch_resume(quit);
        if (argc > 1) {
            [@"running" writeToFile:@(argv[1]) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        [app run];
    }
    return 0;
}
