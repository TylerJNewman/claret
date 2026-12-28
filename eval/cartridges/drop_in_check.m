#include "../../blood/mac/bc_dropins.m"

static NSMutableDictionary<NSString *, NSString *> *g_put = nil;
static NSString *g_page = @"";
static NSString *g_failed_with = nil;
static int g_failed = 0;

void bc_cartridge_put(NSString *id, NSString *news, BOOL answer) { (void)answer; g_put[id] = news; }
void bc_page_put(NSString *text) { g_page = text; }
uint64_t bc_begin(void) { return 1; }
void bc_fail(uint64_t gen, NSString *message) { (void)gen; g_failed_with = message; }
static void check(BOOL ok, const char *what) {
    printf("%s: %s\n", ok ? "ok" : "FAILED", what);
    g_failed += !ok;
}

static BOOL until(double secs, BOOL (^met)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:secs];
    while (!met() && end.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    return met();
}

static double longest_wait(const char *who) {
    __block double last = CFAbsoluteTimeGetCurrent(), longest = 0;
    __block int turns = 0;
    double from = last;
    uint64_t used = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
    until(1, ^{
        double now = CFAbsoluteTimeGetCurrent();
        longest = MAX(longest, now - last);
        last = now;
        turns++;
        return NO;
    });
    printf("%s: %d turns in %.2f s, longest %.0f ms, main thread working %.0f ms\n", who, turns, last - from, longest * 1000, (double)(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - used) / 1e6);
    return longest;
}

static void make(NSString *name, NSString *card, NSString *run) {
    NSString *dir = bc_drop_dir(name);
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    [card writeToFile:[dir stringByAppendingPathComponent:@"card"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    [run writeToFile:[dir stringByAppendingPathComponent:@"run"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    chmod([dir stringByAppendingPathComponent:@"run"].fileSystemRepresentation, 0755);
}

static NSString *list(void) { return g_put[@"+list"] ?: @""; }
static NSString *news(void) { return g_put[@"+"] ?: @""; }
static BOOL shown(NSString *words) { return [news() hasPrefix:[words stringByAppendingString:@"\x1e"]]; }
static NSString *home(NSString *path) { return [bc_drop_home() stringByAppendingPathComponent:path]; }
static NSString *text(NSString *path) { return [NSString stringWithContentsOfFile:home(path) encoding:NSUTF8StringEncoding error:NULL]; }
static void look(void) {
    bc_dropin_start(@"+", @"toggle");
    dispatch_sync(g_drop_queue, ^{});
    dispatch_sync(g_disk_queue, ^{});
    until(0.1, ^{ return NO; });
}
static void type(NSString *words) { bc_dropin_start(@"+", [@"typed " stringByAppendingString:words]); }
static void toggle(NSString *id) { bc_dropin_start(id, @"toggle"); }
static void turn_on(NSString *id) { toggle(id); toggle(id); }
static BOOL alive(NSString *file) { pid_t pid = text(file).intValue; return pid > 0 && kill(pid, 0) == 0; }
static NSString *state(NSString *name) {
    for (NSString *row in [list() componentsSeparatedByString:@"\x1e"]) {
        if ([row hasSuffix:[@"toggle:+" stringByAppendingString:name]]) {
            return row;
        }
    }
    return @"";
}

int main(int argc, char **argv) {
    @autoreleasepool {
        (void)argc;
        g_put = [NSMutableDictionary dictionary];
        [NSFileManager.defaultManager createDirectoryAtPath:bc_drop_dir(@"") withIntermediateDirectories:YES attributes:nil error:NULL];
        [NSFileManager.defaultManager copyItemAtPath:@(argv[1]) toPath:bc_drop_dir(@"count") error:NULL];
        NSString *sh = @"#!/bin/sh\necho $$ > \"$HOME/spy.pid\"\nenv > \"$HOME/spy.env\"\nls /dev/fd > \"$HOME/spy.fd\"\nsleep 300 &\necho $! > \"$HOME/spy.kid\"\ntrap '' TERM HUP INT\nwhile read -r l; do echo \"$l\" >> \"$HOME/spy.log\"; done\nsleep 300\n";
        make(@"spy", @"Spy\tCard\nWatches", sh);
        make(@"Bad Name", @"Bad\nBad", sh);
        make(@"blank", @"\n", sh);
        make(@"linked", @"Linked\nHas a link", sh);
        symlink("/etc/hosts", [bc_drop_dir(@"linked") stringByAppendingPathComponent:@"more"].fileSystemRepresentation);
        make(@"loud", @"Loud\nNever stops", @"#!/bin/sh\nread -r l\nexec yes '{\"query\":\"x\",\"rows\":[{\"name\":\"n\",\"copy\":\"c\"}]}'\n");
        make(@"pages", @"Pages\nNever stops changing its page", @"#!/bin/sh\nexec yes '{\"request\":\"now\",\"page\":\"page 1\"}'\n");
        make(@"huge", @"Huge\nOne endless line", @"#!/bin/sh\necho $$ > \"$HOME/huge.pid\"\ntr '\\0' a < /dev/zero\n");
        make(@"brief", @"Brief\nLeaves a helper", @"#!/bin/sh\nsleep 300 &\necho $! > \"$HOME/brief.kid\"\nread -r l\necho x >> \"$HOME/brief.runs\"\n");
        make(@"holder", @"Holder\nIts helper keeps both ends", @"#!/usr/bin/env python3\nimport os,subprocess\nh=os.environ['HOME']\nk=subprocess.Popen(['sleep','300'])\nopen(h+'/holder.kid','w').write(str(k.pid))\nopen(h+'/holder.runs','a').write('x')\n");
        make(@"late", @"Late\nAnswers out of order", @"#!/usr/bin/env python3\nimport json,sys\nold=None\nfor l in sys.stdin:\n e=json.loads(l)\n if e['event']!='typed': continue\n a=lambda q: print(json.dumps({'query':q,'rows':[{'name':'for '+q,'copy':q}]}),flush=True)\n a(e['query'])\n if old: a(old)\n old=e['query']\n");
        make(@"deaf", @"Deaf\nNever reads", @"#!/bin/sh\necho $$ > \"$HOME/deaf.pid\"\nexec sleep 300\n");
        make(@"broken", @"Broken\nNo such program", @"#!/no/such/program\n");
        make(@"eager", @"Eager\nSpeaks first and says a lot", @"#!/usr/bin/env python3\nimport json,os,sys,threading,time\nh=os.environ['HOME']\nk=threading.Lock()\ndef a(q):\n with k: sys.stdout.write(json.dumps({'query':q,'rows':[{'name':'pushed','copy':'p'},{'name':'long','run':'\\u3042'*4001},{'name':'long page','page':'\\u3042'*20000},{'name':'fits','run':'\\u3042'*4000},{'name':'number','run':5},{'name':'long copy','copy':'c'*20001}]})+'\\n'); sys.stdout.flush()\na('')\nopen(h+'/eager.up','w').write('x')\ndef push():\n while True: a(''); time.sleep(0.1)\nthreading.Thread(target=push,daemon=True).start()\nfor l in sys.stdin:\n e=json.loads(l)\n if e['event']=='typed': a(e['query'])\n if e['event']=='run': open(h+'/eager.run','w').write(str(len(e['request'])))\n");
        make(@"trick", @"Trick\nOdd rows", @"#!/usr/bin/env python3\nimport json,sys\nfor l in sys.stdin:\n e=json.loads(l)\n if e['event']=='typed':\n  print(json.dumps({'query':e['query'],'rows':[7,{'name':'a\\x1eb\\x1fc','copy':'1\\n2\\x1e'},{'name':'f','file':'relative'},{'name':'g','file':'/tmp/x\\ny'},{'name':'i','icon':'/etc/hosts','open':'https://example.com'},{'name':'none'},{'name':'r','run':'go'},{'name':'p','page':'p1','place':'last'}]+[{'name':'z','copy':'z'}]*20}))\n if e['event']=='page': print(json.dumps({'request':'p0','page':'old'})); print(json.dumps({'request':e['request'],'page':'one\\ntwo\\x00 '+e['request']})); print(json.dumps({'request':'p0','page':'old'}))\n if e['event']=='run': sys.exit()\n");

        look();
        check([state(@"count") containsString:@"Count Words\x1f" "Type count and some words  ·  Added by you  ·  Off"], "a folder dropped in is listed, switched off");
        check([state(@"spy") containsString:@"Spy Card"], "a name can't break the list");
        check(![list() containsString:@"Bad"], "a folder with a bad name is left out");
        check([state(@"blank") containsString:@"needs a name"], "a card with no name says so");
        check([state(@"linked") containsString:@"not links"], "a folder with a link says so");
        type(@"count a b");
        until(0.3, ^{ return NO; });
        check(text(@"spy.pid") == nil && news().length == 0, "nothing runs before it is turned on");

        toggle(@"+spy");
        check([list() hasPrefix:@"\x1ewarn\x1fKeep Spy Card Off"] && [[list() componentsSeparatedByString:@"\x1e"] count] == 3, "the first Return only warns, with staying off on top");
        toggle(@"+");
        check([state(@"spy") containsString:@"Off"], "Return on the top row keeps it off");
        toggle(@"+spy");
        toggle(@"+count");
        check([list() containsString:@"Keep Count Words Off"], "a yes to one is not a yes to another");
        look();
        toggle(@"+linked");
        check(![list() containsString:@"\x1ewarn"], "one that can't run can't be turned on");
        until(0.2, ^{ return NO; });
        check(text(@"spy.pid") == nil && text(@".local/state/claret/allowed_cartridges.plist") == nil, "still nothing has run");

        turn_on(@"+count");
        check([state(@"count") containsString:@"On"], "the second Return turns it on");
        type(@"count a b");
        check(until(5, ^{ return [news() isEqualToString:@"count a b\x1e" "first\x1f" "2 words\x1f" "a b\x1f" "textformat.123\x1fReturn to copy\x1f" "copy:2 words"]; }), "the example answers");
        double slowest = 0;
        for (int i = 0; i < 20; i++) {
            NSString *words = [NSString stringWithFormat:@"count %d", i];
            NSDate *from = NSDate.date;
            type(words);
            until(1, ^{ return [news() hasPrefix:words]; });
            slowest = MAX(slowest, -from.timeIntervalSinceNow);
        }
        printf("slowest of 20 answers, checked every 10 ms: %.0f ms\n", slowest * 1000);
        check(slowest < 0.2, "answers come quickly");
        type(@"hello");
        until(0.2, ^{ return NO; });
        check(news().length == 0, "other words give no rows");

        dup2(1, 50);
        turn_on(@"+spy");
        check(until(3, ^{ return (BOOL)(text(@"spy.kid").length > 0); }), "a shell script runs");
        pid_t (*responsible)(pid_t) = dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid");
        pid_t spy = text(@"spy.pid").intValue;
        check(responsible(spy) == spy && responsible(getpid()) != spy, "macOS holds it responsible for itself, not Claret");
        check(![text(@"spy.env") containsString:@"SECRET_FOR_CHECK"], "it does not get Claret's environment");
        check([text(@"spy.fd") hasPrefix:@"0\n1\n2\n"] && ![text(@"spy.fd") containsString:@"50"], "it does not get Claret's open files");
        type(@"private words");
        check(until(2, ^{ return [text(@"spy.log") containsString:@"\"private words\""]; }), "it is told what is typed");
        toggle(@"+spy");
        check([state(@"spy") containsString:@"Off"], "Return turns it off");
        check(until(3, ^{ return (BOOL)(!alive(@"spy.pid") && !alive(@"spy.kid")); }), "off ends it and what it started, even if it ignores being asked");
        check([text(@"spy.log") containsString:@"\"off\""], "it is told first");
        for (NSString *request in @[ @"rlate", @"plate" ]) {
            g_failed_with = nil;
            bc_dropin_start(@"+spy", request);
            check(until(1, ^{ return [g_failed_with containsString:@"cartridge stopped"]; }) && ![text(@"spy.log") containsString:@"late"] && !alive(@"spy.pid"), "a row still showing after that is refused");
        }

        NSString *run = [bc_drop_dir(@"count") stringByAppendingPathComponent:@"helper.py"];
        [@"x = 1\n" writeToFile:run atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        bc_dropin_start(@"+", @"");
        until(1.5, ^{ return NO; });
        look();
        check([state(@"count") containsString:@"Off"], "a changed or added file turns it off");
        type(@"count a b");
        until(0.3, ^{ return NO; });
        check(news().length == 0, "and it no longer answers");
        toggle(@"+count");
        check([list() containsString:@"Keep Count Words Off"], "and it warns again");
        toggle(@"+count");
        type(@"count a b c");
        check(until(5, ^{ return [news() containsString:@"3 words"]; }), "a yes starts the new one");
        dispatch_sync(g_drop_queue, ^{
            bc_drop_stop(g_drops[@"count"]);
            g_drops[@"count"] = nil;
        });
        until(1.5, ^{ return NO; });
        bc_dropin_start(@"+", @"");
        type(@"count a b");
        check(until(5, ^{ return [news() containsString:@"2 words"]; }), "a yes is remembered after Claret restarts");
        bc_dropin_start(@"+", @"");
        until(0.5, ^{ return NO; });
        check([news() containsString:@"2 words"], "opening Claret on the last search keeps its rows");
        toggle(@"+count");
        turn_on(@"+count");
        type(@"count a");
        check(until(5, ^{ return [news() containsString:@"1 word"]; }), "off and straight back on still works");
        type([@"count " stringByPaddingToLength:700 withString:@"a b " startingAtIndex:0]);
        check(!until(0.5, ^{ return [news() containsString:@"words"]; }), "very long text is not answered from its first part");

        [@"x = 2\n" writeToFile:run atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        look();
        [@"x = 1\n" writeToFile:run atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        look();
        check([state(@"count") containsString:@"Off"] && ![text(@".local/state/claret/allowed_cartridges.plist") containsString:@"count"], "going back to an allowed version still needs a new yes");
        chmod(home(@".local/state/claret").fileSystemRepresentation, 0555);
        turn_on(@"+count");
        check([state(@"count") containsString:@"couldn’t save"] && [state(@"count") containsString:@"Off"], "a yes that can't be saved does not count");
        chmod(home(@".local/state/claret").fileSystemRepresentation, 0755);
        turn_on(@"+count");
        chmod(home(@".local/state/claret").fileSystemRepresentation, 0555);
        toggle(@"+count");
        BOOL still = [state(@"count") containsString:@"On"] && [state(@"count") containsString:@"couldn’t save"] && atomic_load(&g_any_on);
        chmod(home(@".local/state/claret").fileSystemRepresentation, 0755);
        toggle(@"+count");
        check(still && [state(@"count") containsString:@"Off"], "an off that can't be saved shows it is still on, and can be tried again");
        chmod(home(@".local/state/claret").fileSystemRepresentation, 0755);
        g_failed_with = nil;
        chmod([bc_drop_dir(@"count") stringByAppendingPathComponent:@"run"].fileSystemRepresentation, 0644);
        look();
        BOOL told = [state(@"count") containsString:@"can be started"];
        chmod([bc_drop_dir(@"count") stringByAppendingPathComponent:@"run"].fileSystemRepresentation, 0755);
        look();
        check(told && [state(@"count") containsString:@"Type count"], "making run executable fixes it without a restart");
        [NSFileManager.defaultManager copyItemAtPath:@(argv[1]) toPath:home(@"elsewhere") error:NULL];
        symlink(home(@"elsewhere").fileSystemRepresentation, [home(@".config/claret/cartridges") stringByAppendingPathComponent:@"away"].fileSystemRepresentation);
        look();
        turn_on(@"+away");
        type(@"count far away now");
        check(until(5, ^{ return [news() containsString:@"3 words"]; }), "a folder kept somewhere else can be linked in");
        type(@"");
        turn_on(@"+eager");
        check(until(5, ^{ return (BOOL)(text(@"eager.up").length > 0); }), "one that speaks first runs");
        until(0.5, ^{ return NO; });
        check(!shown(@""), "rows sent before anything was typed are ignored");
        type(@"hey");
        check(until(3, ^{ return [news() containsString:@"pushed"]; }), "it can answer once there are words");
        type(@"");
        check(!until(0.5, ^{ return shown(@""); }), "an empty search shows no rows from a drop-in");
        NSString *wordy = [@"" stringByPaddingToLength:700 withString:@"hey " startingAtIndex:0];
        type(wordy);
        check(!until(0.5, ^{ return shown(wordy); }), "nor does one too long to send");
        type(@"hey");
        check(until(3, ^{ return [news() containsString:@"fits"]; }) && ![news() containsString:@"long"] && ![news() containsString:@"number"], "a row that is too long is left out, not cut");
        bc_dropin_start(@"+eager", [@"r" stringByAppendingString:[@"" stringByPaddingToLength:4000 withString:@"あ" startingAtIndex:0]]);
        check(until(3, ^{ return [text(@"eager.run") isEqualToString:@"4000"]; }), "the longest request arrives whole");
        toggle(@"+eager");
        turn_on(@"+trick");
        type(@"odd");
        check(until(5, ^{ return [news() hasPrefix:@"odd\x1e"]; }), "odd rows arrive");
        NSArray<NSString *> *rows = [news() componentsSeparatedByString:@"\x1e"];
        BOOL whole = YES;
        for (NSUInteger i = 1; i < rows.count; i++) {
            whole = whole && [[rows[i] componentsSeparatedByString:@"\x1f"] count] == 6;
        }
        check(whole && rows.count == 6 && [rows[1] hasSuffix:@"copy:1\n2"], "separators are taken out, and only the first eight rows are read");
        check(![news() containsString:@"relative"] && [news() containsString:@"/tmp/x y"] && ![news() containsString:@"/etc/hosts"], "only full paths open, and icons are not files");
        check([news() containsString:@"run:+trick:rgo"] && [news() containsString:@"page:+trick:pp1"], "its rows only reach itself");
        bc_dropin_start(@"+trick", @"pp1");
        check(until(3, ^{ return [g_page isEqualToString:@"one\ntwo p1"]; }), "a page shows its text");
        bc_dropin_page_stop();
        g_page = @"";
        bc_dropin_start(@"+trick", @"rgo");
        until(0.5, ^{ return NO; });
        check(g_page.length == 0, "it can't write on a page it does not own");
        bc_dropin_start(@"+trick", @"rgo");
        check(until(1, ^{ return [g_failed_with containsString:@"cartridge stopped"]; }), "one that stopped says so");
        bc_dropin_start(@"+", @"");
        type(@"odd again");
        check(until(5, ^{ return [news() hasPrefix:@"odd again"]; }), "opening Claret starts it again");

        turn_on(@"+broken");
        until(0.3, ^{ return NO; });
        check([state(@"broken") containsString:@"would not start"], "one that can't start says so");
        check(![text(@".local/state/claret/allowed_cartridges.plist") containsString:@"broken"], "and its yes is forgotten");
        turn_on(@"+brief");
        type(@"one");
        until(3, ^{ return (BOOL)(text(@"brief.runs").length == 2); });
        pid_t kid = text(@"brief.kid").intValue;
        until(0.3, ^{ return NO; });
        bc_dropin_start(@"+", @"");
        check(until(3, ^{ return (BOOL)(kill(kid, 0) != 0); }), "opening Claret clears what one left behind when it exited");
        check(until(3, ^{ return (BOOL)(text(@"brief.runs").length == 4); }), "and starts again when Claret opens");
        toggle(@"+brief");
        turn_on(@"+holder");
        until(3, ^{ return (BOOL)(text(@"holder.runs").length == 1); });
        kid = text(@"holder.kid").intValue;
        until(0.3, ^{ return NO; });
        bc_dropin_start(@"+", @"");
        check(until(3, ^{ return (BOOL)(text(@"holder.runs").length == 2 && kill(kid, 0) != 0); }), "even when the helper kept both ends open");
        until(1, ^{ return NO; });
        check(text(@"holder.runs").length == 2, "one that keeps exiting is not started again until Claret opens");
        toggle(@"+holder");
        turn_on(@"+late");
        type(@"late 1");
        until(3, ^{ return [news() containsString:@"for late 1"]; });
        type(@"late 2");
        until(0.5, ^{ return NO; });
        check([news() containsString:@"for late 2"], "a late answer to older words does not replace the right one");
        toggle(@"+late");
        NSString *git = [bc_drop_dir(@"count") stringByAppendingPathComponent:@".git"];
        [NSFileManager.defaultManager createDirectoryAtPath:git withIntermediateDirectories:YES attributes:nil error:NULL];
        [@"x" writeToFile:[git stringByAppendingPathComponent:@"HEAD"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        turn_on(@"+count");
        type(@"count a b c d");
        check(until(5, ^{ return [news() containsString:@"4 words"]; }) && ![NSFileManager.defaultManager fileExistsAtPath:[bc_drop_copy(@"count") stringByAppendingPathComponent:@".git"]], "what is not checked is not copied");
        turn_on(@"+huge");
        check(until(3, ^{ return (BOOL)(text(@"huge.pid").length > 0 && !alive(@"huge.pid")); }), "one endless line ends it");
        turn_on(@"+deaf");
        until(1, ^{ return (BOOL)(text(@"deaf.pid").length > 0); });
        for (int i = 0; i < 3000; i++) {
            type([NSString stringWithFormat:@"word %d", i]);
        }
        check(until(3, ^{ return (BOOL)!alive(@"deaf.pid"); }), "one that never reads is ended, and typing never waits");
        longest_wait("nothing talking");
        turn_on(@"+loud");
        type(@"x");
        until(0.5, ^{ return NO; });
        check(longest_wait("one that repeats an answer") < 0.1, "one that never stops talking does not hold up Claret");
        toggle(@"+loud");
        turn_on(@"+pages");
        until(1, ^{ return NO; });
        bc_dropin_start(@"+pages", @"pnow");
        check(until(3, ^{ return [g_page isEqualToString:@"page 1"]; }) && longest_wait("one that repeats a page") < 0.1, "nor does one that never stops changing its page");
        toggle(@"+pages");

        [NSFileManager.defaultManager removeItemAtPath:bc_drop_dir(@"count") error:NULL];
        look();
        check(state(@"count").length == 0 && ![text(@".local/state/claret/allowed_cartridges.plist") containsString:@"count"], "deleting the folder removes it and its yes");
        dispatch_suspend(g_disk_queue);
        bc_dropin_start(@"+", @"toggle");
        NSDate *before = NSDate.date;
        toggle(@"+spy");
        toggle(@"+");
        check(-before.timeIntervalSinceNow < 0.1 && [state(@"spy") containsString:@"Off"], "a stuck disk does not hold up Claret");
        dispatch_resume(g_disk_queue);
        unlink(home(@"spy.pid").fileSystemRepresentation);
        turn_on(@"+spy");
        until(3, ^{ return (BOOL)(alive(@"spy.pid") && alive(@"spy.kid")); });
        BOOL ran = alive(@"spy.pid");
        dispatch_sync(g_drop_queue, ^{
            bc_drop_stop(g_drops[@"late"]);
            g_drops[@"late"] = nil;
        });
        make(@"last", @"Last\nStarts slowly", @"#!/bin/sh\necho x >> \"$HOME/last.runs\"\nexec cat\n");
        look();
        dispatch_suspend(g_disk_queue);
        turn_on(@"+last");
        bc_dropin_start(@"+", @"");
        bc_dropin_start(@"+", @"");
        dispatch_resume(g_disk_queue);
        until(1, ^{ return NO; });
        check(text(@"last.runs").length == 2, "opening Claret again while one is starting does not start it twice");
        toggle(@"+last");
        until(1.5, ^{ return NO; });
        dispatch_suspend(g_disk_queue);
        turn_on(@"+last");
        bc_dropins_shutdown();
        dispatch_resume(g_disk_queue);
        check(ran && until(2, ^{ return (BOOL)(!alive(@"spy.pid") && !alive(@"spy.kid")); }), "quitting Claret ends them");
        until(0.5, ^{ return NO; });
        check(text(@"last.runs").length == 2, "and one that was still starting never does");
        printf("%d failed\n", g_failed);
        return g_failed != 0;
    }
}
