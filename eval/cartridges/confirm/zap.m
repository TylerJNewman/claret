#import "mac/bc_cartridge.h"

static int32_t zap_start(NSString *request) {
    if (request.length == 0 || [@[ @"on", @"off" ] containsObject:request]) {
        return 0;
    }
    NSString *path = [@(getenv("HOME")) stringByAppendingPathComponent:@"did"];
    NSString *before = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    [[before stringByAppendingFormat:@"%@\n", request] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    bc_page_put([@"Finished: " stringByAppendingString:request]);
    return 0;
}

__attribute__((constructor)) static void zap_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "zap", .start = zap_start });
}
