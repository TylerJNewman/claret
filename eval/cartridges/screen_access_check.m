#import "../../blood/mac/bc_cartridges.m"

BOOL g_cartridge_answer = NO;
void bc_cartridge_event(void) {}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *said = bc_screen_refusal(argc > 1 && strcmp(argv[1], "allowed") == 0);
        printf("%s\n", said == nil ? "allowed" : said.UTF8String);
    }
    return 0;
}
