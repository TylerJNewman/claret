#include "../blood/mac/bc_dropins.m"

_Atomic BOOL g_page_busy = NO;
void bc_cartridge_put(NSString *id, NSString *news, BOOL answer) { (void)id, (void)news, (void)answer; }
void bc_page_put(NSString *text) { (void)text; }
uint64_t bc_begin(void) { return 1; }
void bc_failed(uint64_t gen, NSDate *began, NSString *soon, NSString *late) { (void)gen, (void)began, (void)soon, (void)late; }
void bc_fail(uint64_t gen, NSString *message) { (void)gen, (void)message; }

int main(int argc, char **argv) {
    if (argc != 5) {
        return 2;
    }
    @autoreleasepool {
        NSArray<NSString *> *card = [[NSString stringWithContentsOfFile:[@(argv[2]) stringByAppendingPathComponent:@"card"] encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"];
        NSData *zip = [NSData dataWithContentsOfFile:@(argv[3])];
        NSString *fault = nil, *tree = bc_drop_hash(@(argv[2]), &fault);
        unsigned char sum[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(zip.bytes, (CC_LONG)zip.length, sum);
        if (fault != nil || card.count < 2 || zip.length == 0) {
            fprintf(stderr, "%s\n", (fault ?: @"It needs a card with two lines").UTF8String);
            return 1;
        }
        printf("    { \"%s\", \"%s\", \"%s\", \"%s\", \"%s\", \"%s\", %lu },\n", argv[1], card[0].UTF8String, card[1].UTF8String, argv[4],
            [[NSData dataWithBytes:sum length:sizeof(sum)] base64EncodedStringWithOptions:0].UTF8String, tree.UTF8String, zip.length);
    }
    return 0;
}
