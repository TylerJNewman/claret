#import "saved.h"
#import "tabs.h"

#import <errno.h>
#import <unistd.h>

enum { BROWSER_KEEP = 60 };

static dispatch_queue_t g_work = nil;
static NSString *g_query = @"";
static uint64_t g_now = 0;
static NSMutableDictionary<NSNumber *, BrowserKnown *> *g_known = nil;
static uint64_t g_used = 0;
static _Atomic uint64_t g_newest = 0;

static void browser_say(NSDictionary *answer) {
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:answer options:NSJSONWritingWithoutEscapingSlashes error:NULL] mutableCopy];
    [line appendBytes:"\n" length:1];
    static NSLock *turn = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        turn = [NSLock new];
    });
    [turn lock];
    const char *at = line.bytes;
    size_t left = line.length;
    while (left > 0) {
        ssize_t n = write(1, at, left);
        if (n < 0 && errno != EINTR) {
            break;
        }
        at += MAX(n, 0);
        left -= (size_t)MAX(n, 0);
    }
    [turn unlock];
}

static NSArray<BrowserKnown *> *browser_all(void) {
    NSMutableArray<BrowserKnown *> *all = [NSMutableArray array];
    for (size_t i = 0; i < BROWSER_COUNT; i++) {
        [all addObject:g_known[@(i)] ?: [BrowserKnown new]];
    }
    return all;
}

static void browser_answer(void) {
    browser_say(@{ @"query": g_query, @"rows": browser_rows(g_query, browser_all(), g_now) });
}

static void browser_add(BrowserKnown *known, BrowserKnown *open) {
    known->access = open->access;
    known->pages = browser_with_visits([open->pages arrayByAddingObjectsFromArray:known->pages]);
}

static BrowserKnown *browser_look(size_t browser, NSMutableArray<void (^)(dispatch_time_t)> *waits) {
    BrowserKnown *known = [BrowserKnown new];
    if (access(browser_folder(browser).fileSystemRepresentation, R_OK) != 0) {
        return known;
    }
    BrowserKnown *open = [BrowserKnown new];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block BOOL added = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            open->access = browser_access(browser, NO);
            open->pages = open->access == BROWSER_ALLOWED ? browser_tabs(browser) : @[];
        }
        dispatch_semaphore_signal(done);
        dispatch_async(g_work, ^{
            if (!added && g_known[@(browser)] == known) {
                browser_add(known, open);
                browser_answer();
            }
        });
    });
    known->pages = browser_with_visits(browser_saved(browser));
    [waits addObject:^(dispatch_time_t until) {
        if (dispatch_semaphore_wait(done, until) == 0) {
            browser_add(known, open);
            added = YES;
        }
    }];
    return known;
}

static void browser_learn(unsigned wanted) {
    NSMutableArray<void (^)(dispatch_time_t)> *waits = [NSMutableArray array];
    dispatch_time_t until = dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC);
    for (size_t i = 0; i < BROWSER_COUNT; i++) {
        if ((wanted & 1u << i) != 0 && g_known[@(i)] == nil) {
            g_known[@(i)] = browser_look(i, waits);
        }
    }
    for (void (^wait)(dispatch_time_t) in waits) {
        wait(until);
    }
    uint64_t used = ++g_used;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, BROWSER_KEEP * (int64_t)NSEC_PER_SEC), g_work, ^{
        if (used == g_used) {
            [g_known removeAllObjects];
        }
    });
}

static void browser_typed(NSString *query, uint64_t now) {
    unsigned wanted = browser_scope(query).browsers;
    g_query = query;
    g_now = now;
    if (wanted != 0) {
        browser_learn(wanted);
    }
    browser_answer();
    unsigned soon = wanted == 0 ? browser_scope([query stringByAppendingString:@" "]).browsers : 0;
    if (soon != 0) {
        browser_learn(soon);
    }
}

static NSString *browser_do(NSString *what, size_t browser, NSString *which) {
    if ([what isEqual:@"tab"]) {
        return browser_switch(browser, which);
    }
    if ([what isEqual:@"page"]) {
        return browser_page(BROWSER_PAGE, browser, @"", which) != nil ? browser_open(browser, which) : @"That is not a web page.";
    }
    browser_access_t access = browser_access(browser, YES);
    dispatch_async(g_work, ^{
        [g_known removeAllObjects];
    });
    return access == BROWSER_ALLOWED ? nil
        : access == BROWSER_CLOSED ? [NSString stringWithFormat:@"Open %s first, then try again.", BROWSERS[browser].name]
        : @"Open tabs stay off. You can allow them under Privacy & Security, Automation.";
}

static void browser_run(NSString *request) {
    NSArray<NSString *> *parts = [NSJSONSerialization JSONObjectWithData:[request dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    if (![parts isKindOfClass:NSArray.class] || parts.count < 2 || ![@[ @"tab", @"page", @"allow" ] containsObject:parts[0]] || (parts.count == 2) != [parts[0] isEqual:@"allow"]) {
        return;
    }
    for (size_t i = 0; i < BROWSER_COUNT; i++) {
        if ([parts[1] isEqual:@(BROWSERS[i].bundle)]) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *failed = browser_do(parts[0], i, parts.lastObject);
                if (failed != nil) {
                    browser_say(@{ @"request": request, @"failed": failed });
                }
            });
        }
    }
}

static void browser_hear(NSDictionary *event) {
    NSString *kind = event[@"event"], *text = event[[kind isEqual:@"typed"] ? @"query" : @"request"];
    NSNumber *now = event[@"now"];
    if ([kind isEqual:@"off"]) {
        _exit(0);
    } else if ([kind isEqual:@"open"]) {
        dispatch_async(g_work, ^{
            [g_known removeAllObjects];
        });
    } else if ([kind isEqual:@"typed"] && [text isKindOfClass:NSString.class]) {
        uint64_t number = ++g_newest, at = [now isKindOfClass:NSNumber.class] ? now.unsignedLongLongValue : 0;
        dispatch_async(g_work, ^{
            if (number == g_newest) {
                browser_typed(text, at);
            }
        });
    } else if ([kind isEqual:@"run"] && [text isKindOfClass:NSString.class]) {
        browser_run(text);
    }
}

static void browser_listen(void) {
    NSMutableData *left = [NSMutableData data];
    char *buf = malloc(65536);
    ssize_t n;
    while (buf != NULL && ((n = read(0, buf, 65536)) > 0 || (n < 0 && errno == EINTR))) {
        [left appendBytes:buf length:(NSUInteger)MAX(n, 0)];
        const char *from = left.bytes, *end = from + left.length, *stop;
        while ((stop = memchr(from, '\n', (size_t)(end - from))) != NULL) {
            @autoreleasepool {
                NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:from length:(NSUInteger)(stop - from)] options:0 error:NULL];
                from = stop + 1;
                if ([event isKindOfClass:NSDictionary.class]) {
                    browser_hear(event);
                }
            }
        }
        [left replaceBytesInRange:NSMakeRange(0, (NSUInteger)(from - (const char *)left.bytes)) withBytes:NULL length:0];
    }
    _exit(0);
}

int main(void) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        g_work = dispatch_queue_create("claret.browser", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
        g_known = [NSMutableDictionary dictionary];
        [NSThread detachNewThreadWithBlock:^{
            browser_listen();
        }];
        [NSRunLoop.mainRunLoop addPort:[NSPort port] forMode:NSDefaultRunLoopMode];
        for (;;) {
            [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantFuture];
        }
    }
}
