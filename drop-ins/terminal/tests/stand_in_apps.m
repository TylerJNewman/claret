#import "../src/apps.h"
#import "../src/run.h"

NSArray<NSString *> *terminal_apps(void) {
    return @[ @"Rex", @"Ghostty" ];
}

NSArray<NSArray<NSString *> *> *terminal_hosts(void) {
    return @[ @[ @"h1", @"devbox" ] ];
}

NSString *terminal_open(NSString *app, NSString *host, NSString *command) {
    if ([command hasSuffix:@"broken"]) {
        return [app stringByAppendingString:@" did not open that command."];
    }
    NSString *line = [NSString stringWithFormat:@"%@|%@|%@\n", app, host, command];
    [line writeToFile:[terminal_home() stringByAppendingPathComponent:@"opened"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return nil;
}
