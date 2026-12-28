#define main drop_in_check_main
#include "../../../eval/cartridges/drop_in_check.m"
#undef main

int main(void) {
    @autoreleasepool {
        NSString *input = [[NSString alloc] initWithData:[NSFileHandle.fileHandleWithStandardInput readDataToEndOfFile] encoding:NSUTF8StringEncoding];
        int answers = 0, bad = 0;
        for (NSString *line in [input componentsSeparatedByString:@"\n"]) {
            NSDictionary *said = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
            if (said == nil) {
                continue;
            }
            NSString *read = bc_drop_rows(@"terminal", said);
            NSUInteger kept = [read componentsSeparatedByString:@"\x1e" "first\x1f"].count + [read componentsSeparatedByString:@"\x1e" "last\x1f"].count - 2;
            answers++;
            if (kept == 0 || kept != [said[@"rows"] count]) {
                printf("FAIL Claret drops a row for %s\n", [said[@"query"] UTF8String]);
                bad++;
            }
        }
        printf("Claret keeps every row in %d of %d answers\n", answers - bad, answers);
        return bad > 0 || answers == 0;
    }
}
