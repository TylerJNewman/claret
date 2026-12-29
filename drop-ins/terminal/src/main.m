#import "apps.h"
#import "names.h"
#import "rules.h"
#import "run.h"

#import <errno.h>
#import <unistd.h>

static NSString *g_query = @"";
static TerminalKnown *g_known = nil;
static dispatch_queue_t g_looking = nil, g_asking = nil;
static _Atomic uint64_t g_newest = 0;

static void terminal_say(NSDictionary *answer) {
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

static void terminal_answer(void) {
    if (g_query.length > 0) {
        terminal_say(@{ @"query": g_query, @"rows": terminal_rows(g_query, g_known) });
    }
}

static void terminal_learned(void (^change)(TerminalKnown *known)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        TerminalKnown *known = [TerminalKnown new];
        known.installed = g_known.installed;
        known.no_word = g_known.no_word;
        known.apps = g_known.apps;
        known.hosts = g_known.hosts;
        change(known);
        g_known = known;
        terminal_answer();
    });
}

static void terminal_look(void) {
    dispatch_async(g_looking, ^{
        terminal_learn();
        static NSSet<NSString *> *last = nil;
        NSSet<NSString *> *names = terminal_names(terminal_folders());
        BOOL same = [names isEqualToSet:last ?: [NSSet set]];
        NSSet<NSString *> *no_word = same ? nil : terminal_no_words(names, [NSString stringWithContentsOfFile:@"/usr/share/dict/words" encoding:NSUTF8StringEncoding error:NULL]);
        last = names;
        NSArray<NSString *> *apps = terminal_apps();
        terminal_learned(^(TerminalKnown *known) {
            known.apps = apps;
            known.installed = names;
            known.no_word = no_word ?: known.no_word;
        });
    });
    dispatch_async(g_asking, ^{
        NSArray<NSArray<NSString *> *> *hosts = terminal_hosts();
        terminal_learned(^(TerminalKnown *known) {
            known.hosts = hosts;
        });
    });
}

static void terminal_page(NSString *command, uint64_t stops) {
    terminal_show_t show = ^(NSString *text, BOOL last) {
        terminal_say(last ? @{ @"request": command, @"page": text } : @{ @"request": command, @"page": text, @"busy": @YES });
    };
    terminal_run(command, stops, show);
}

static void terminal_away(NSString *request) {
    NSArray<NSString *> *parts = [NSJSONSerialization JSONObjectWithData:[request dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    if (![parts isKindOfClass:NSArray.class] || parts.count != 3) {
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *failed = terminal_open(parts[0], parts[1], parts[2]);
        if (failed != nil) {
            terminal_say(@{ @"request": request, @"failed": failed });
        }
    });
}

static void terminal_leave(void) {
    terminal_stop_and_wait(0.8);
    _exit(0);
}

static void terminal_hear(NSDictionary *event, uint64_t number, uint64_t stops) {
    NSString *kind = event[@"event"], *request = event[@"request"] ?: @"", *query = event[@"query"] ?: @"";
    if ([kind isEqual:@"typed"]) {
        g_query = query;
        if (number == g_newest) {
            terminal_answer();
        }
    } else if ([kind isEqual:@"open"]) {
        g_query = @"";
        terminal_look();
    } else if ([kind isEqual:@"page"] && request.length > 0) {
        g_query = @"";
        terminal_page(request, stops);
    } else if ([kind isEqual:@"run"]) {
        g_query = @"";
        terminal_away(request);
    }
}

static void terminal_listen(void) {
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
                if (![event isKindOfClass:NSDictionary.class]) {
                    continue;
                }
                if ([event[@"event"] isEqual:@"off"]) {
                    terminal_leave();
                }
                if ([event[@"event"] isEqual:@"stop"]) {
                    terminal_stop();
                }
                uint64_t number = [event[@"event"] isEqual:@"typed"] ? ++g_newest : 0, stops = terminal_stops();
                dispatch_async(dispatch_get_main_queue(), ^{
                    terminal_hear(event, number, stops);
                });
            }
        }
        [left replaceBytesInRange:NSMakeRange(0, (NSUInteger)(from - (const char *)left.bytes)) withBytes:NULL length:0];
    }
    terminal_leave();
}

int main(int argc, char **argv) {
    if (argc == 3 && strcmp(argv[1], "--guard") == 0) {
        return terminal_guard_main(argv[2]);
    }
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        g_known = [TerminalKnown new];
        g_looking = dispatch_queue_create("claret.terminal.looking", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
        g_asking = dispatch_queue_create("claret.terminal.asking", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
        terminal_look();
        [NSThread detachNewThreadWithBlock:^{
            terminal_listen();
        }];
        [NSRunLoop.mainRunLoop addPort:[NSPort port] forMode:NSDefaultRunLoopMode];
        for (;;) {
            [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantFuture];
        }
    }
}
