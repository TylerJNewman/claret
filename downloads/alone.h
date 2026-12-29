_Atomic BOOL g_page_busy = NO, g_page_fixed = NO;
void bc_cartridge_put(NSString *id, NSString *news, BOOL answer) { (void)id, (void)news, (void)answer; }
void bc_page_put(NSString *text) { (void)text; }
uint64_t bc_begin(void) { return 1; }
void bc_failed(uint64_t gen, NSDate *began, NSString *soon, NSString *late) { (void)gen, (void)began, (void)soon, (void)late; }
void bc_fail(uint64_t gen, NSString *message) { (void)gen, (void)message; }
