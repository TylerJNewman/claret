#import "../../blood/mac/bc_cartridges.m"

BOOL g_cartridge_answer = NO;
void bc_cartridge_event(void) {}
uint64_t g_launch_gen = 0;
atomic_int g_should_stop = 0;
int32_t bc_dropin_start(NSString *id, NSString *request) { (void)id, (void)request; return 0; }
void bc_dropin_page_stop(void) {}
void bc_ui_files_start(const uint8_t *home, size_t len) { (void)home, (void)len; }
void bc_ui_recent_start(const uint8_t *home, size_t len) { (void)home, (void)len; }

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *said = bc_screen_refusal(argc > 1 && strcmp(argv[1], "allowed") == 0);
        printf("%s\n", said == nil ? "allowed" : said.UTF8String);
    }
    return 0;
}
