#import "mark_judge.h"

int main(int argc, const char **argv) {
    @autoreleasepool {
        BOOL passed = argc > 2 && argc % 2 == 1;
        for (int i = 1; i + 1 < argc; i += 2) {
            NSString *kind = @(argv[i]);
            if (![@[ @"circle", @"arrow", @"video" ] containsObject:kind]) {
                passed = NO;
                break;
            }
            passed = judge(kind, @(argv[i + 1])) && passed;
        }
        if (argc < 3 || argc % 2 == 0) {
            fprintf(stderr, "usage: mark_judge circle PICTURE arrow PICTURE video RECORDING\n");
            return 2;
        }
        printf("%s\n", passed ? "PASSED" : "NOT PASSED");
        return !passed;
    }
}
