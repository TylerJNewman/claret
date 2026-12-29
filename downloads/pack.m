#include "../blood/mac/bc_dropins.m"
#include "alone.h"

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
