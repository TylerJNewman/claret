#import "mac/bc_internal.h"
#ifdef BC_GETS_FILE
#import BC_GETS_FILE
#else
#import "../downloads/gets.h"
#endif

#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>
#import <spawn.h>
#import <sys/mount.h>
#import <sys/wait.h>

enum { BC_DROP_FILES = 500, BC_DROP_BYTES = 20 << 20, BC_DROP_LINE = 1 << 20, BC_DROP_ROWS = 8, BC_DROP_TEXT = 20000, BC_DROP_REQUEST = 4000, BC_DROP_NEWEST = 100, BC_DROP_ASK = 600 };

static dispatch_queue_t g_disk_queue = nil;
static dispatch_queue_t g_drop_queue = nil;

static BOOL bc_drop_skips(NSString *path) {
    return [@[ @".git", @".DS_Store" ] containsObject:path.lastPathComponent];
}

@interface BCDrop : NSObject {
@public
    NSString *name, *title, *about, *hash, *fault;
    pid_t pid;
    int input;
    BOOL again;
}
@end
@implementation BCDrop
- (BOOL)fileManager:(NSFileManager *)files shouldCopyItemAtPath:(NSString *)from toPath:(NSString *)to {
    (void)files;
    (void)to;
    return !bc_drop_skips(from);
}
@end

static NSMutableDictionary<NSString *, BCDrop *> *g_drops = nil;
static NSMutableDictionary<NSString *, NSString *> *g_allowed = nil;
static NSString *g_drop_page = nil;
static NSString *g_drop_ran = nil;
static NSDate *g_drop_began = nil;
static uint64_t g_drop_turn = 0;
static NSString *const BC_DROP_STOPPED = @"That cartridge stopped. Open Claret again to restart it.";
static NSString *const BC_DROP_UNSAVED = @"Claret couldn’t save this. Is the disk full?";
static NSString *g_warned = nil;
static NSMutableDictionary<NSString *, NSString *> *g_getting = nil;
static NSMutableDictionary<NSString *, NSString *> *g_notes = nil;
static NSMutableDictionary<NSString *, NSString *> *g_got = nil;
static NSString *g_typed = @"";
static NSString *g_sent = @"";
static NSMutableDictionary<NSString *, NSString *> *g_said = nil;
static atomic_bool g_any_on = NO;

static NSString *bc_drop_home(void) {
    const char *home = getenv("HOME");
    return home != NULL ? @(home) : NSHomeDirectory();
}

static NSString *bc_drop_in(NSString *folder, NSString *name) {
    return [NSString stringWithFormat:@"%@/%@/%@", bc_drop_home(), folder, name];
}

static NSString *bc_drop_dir(NSString *name) {
    return bc_drop_in(@".config/claret/cartridges", name).stringByResolvingSymlinksInPath;
}

static NSString *bc_drop_copy(NSString *name) {
    return bc_drop_in(@".local/state/claret/running", name);
}

static NSString *bc_allowed_path(void) {
    return bc_drop_in(@".local/state/claret", @"allowed_cartridges.plist");
}

__attribute__((constructor)) static void bc_drop_ready(void) {
    g_disk_queue = dispatch_queue_create("claret.dropins.disk", DISPATCH_QUEUE_SERIAL);
    g_drop_queue = dispatch_queue_create("claret.dropins", DISPATCH_QUEUE_SERIAL);
    dispatch_async(g_drop_queue, ^{
        g_drops = [NSMutableDictionary dictionary];
        g_notes = [NSMutableDictionary dictionary];
        g_got = [NSMutableDictionary dictionaryWithContentsOfFile:bc_drop_in(@".local/state/claret", @"downloaded_cartridges.plist")] ?: [NSMutableDictionary dictionary];
        g_getting = [NSMutableDictionary dictionary];
        g_allowed = [NSMutableDictionary dictionaryWithContentsOfFile:bc_allowed_path()] ?: [NSMutableDictionary dictionary];
        atomic_store(&g_any_on, g_allowed.count > 0);
    });
}

static NSString *bc_clean(id text, NSUInteger most, BOOL lines) {
    if (![text isKindOfClass:NSString.class]) {
        return @"";
    }
    NSMutableCharacterSet *bad = [NSCharacterSet.controlCharacterSet mutableCopy];
    [bad addCharactersInString:@"\u2028\u2029"];
    if (lines) {
        [bad removeCharactersInString:@"\n\t"];
    }
    NSString *clean = [[text componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:lines ? @"" : @" "];
    return clean.length <= most ? clean : [clean substringToIndex:[clean rangeOfComposedCharacterSequenceAtIndex:most].location];
}

static NSString *bc_drop_query(void) {
    return g_typed.length > 600 ? @"" : bc_clean(g_typed, 600, NO);
}

static NSString *bc_drop_hash(NSString *dir, NSString **fault) {
    CC_SHA256_CTX sha;
    CC_SHA256_Init(&sha);
    struct statfs disk;
    off_t bytes = statfs(dir.fileSystemRepresentation, &disk) == 0 && (disk.f_flags & MNT_LOCAL) != 0 ? 0 : -1;
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSDirectoryEnumerator<NSString *> *found = bytes < 0 ? nil : [NSFileManager.defaultManager enumeratorAtPath:dir];
    for (NSString *path in found) {
        if (bc_drop_skips(path)) {
            [found skipDescendants];
        } else {
            [paths addObject:path];
        }
        if (paths.count > BC_DROP_FILES) {
            bytes = BC_DROP_BYTES + 1;
            break;
        }
    }
    [paths sortUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i < paths.count && bytes >= 0 && bytes <= BC_DROP_BYTES; i++) {
        @autoreleasepool {
            NSString *full = [dir stringByAppendingPathComponent:paths[i]];
            struct stat st = { 0 };
            if (lstat(full.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) {
                continue;
            }
            bytes += st.st_size;
            NSData *data = S_ISREG(st.st_mode) && (st.st_flags & SF_DATALESS) == 0 && bytes <= BC_DROP_BYTES ? [NSData dataWithContentsOfFile:full] : nil;
            if (data == nil) {
                bytes = bytes > BC_DROP_BYTES ? bytes : -1;
                break;
            }
            const char *path = paths[i].UTF8String;
            CC_SHA256_Update(&sha, path, (CC_LONG)strlen(path) + 1);
            CC_SHA256_Update(&sha, &bytes, sizeof(bytes));
            CC_SHA256_Update(&sha, data.bytes, (CC_LONG)data.length);
        }
    }
    unsigned char sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(sum, &sha);
    *fault = bytes < 0 ? @"Its files have to be real files on this Mac, not links" : bytes > BC_DROP_BYTES ? @"Its folder is too big. The limit is 500 files and 20 MB"
        : access([dir stringByAppendingPathComponent:@"run"].fileSystemRepresentation, X_OK) != 0 ? @"It needs a file named run that can be started" : nil;
    return *fault != nil ? *fault : [[NSData dataWithBytes:sum length:sizeof(sum)] base64EncodedStringWithOptions:0];
}

static void bc_drop_kill(BCDrop *drop) {
    if (drop != nil && drop->pid != 0) {
        kill(-drop->pid, SIGKILL);
        kill(drop->pid, SIGKILL);
    }
}

static void bc_drop_shut(BCDrop *drop) {
    if (drop->input >= 0) {
        close(drop->input);
        drop->input = -1;
    }
}

static void bc_drop_begin(NSString *name);

static BOOL bc_drop_send(BCDrop *drop, NSDictionary *event) {
    if (drop == nil || drop->input < 0) {
        return NO;
    }
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:event options:0 error:NULL] mutableCopy];
    [line appendBytes:"\n" length:1];
    if (write(drop->input, line.bytes, line.length) != (ssize_t)line.length) {
        bc_drop_shut(drop);
        bc_drop_kill(drop);
        return NO;
    }
    return YES;
}

static void bc_drop_stop(BCDrop *drop) {
    if (drop == nil || drop->pid == 0) {
        return;
    }
    pid_t pid = drop->pid;
    drop->again = NO;
    bc_drop_send(drop, @{ @"event": @"off" });
    bc_drop_shut(drop);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), g_drop_queue, ^{
        if (drop->pid == pid) {
            bc_drop_kill(drop);
        }
    });
}

static NSString *bc_drop_does(NSString *name, NSDictionary *from, NSString **does) {
    static const struct { char kind[5], start[6], does[8]; } ways[] = { { "copy", "copy", "copy" }, { "open", "open", "open" }, { "type", "query", "type it" }, { "file", "open", "open" }, { "run", "run", "run" }, { "page", "page", "see it" } };
    NSString *target = nil;
    *does = nil;
    for (NSUInteger i = 0; i < 6 && [from isKindOfClass:NSDictionary.class]; i++) {
        NSString *said = from[@(ways[i].kind)];
        if (said != nil) {
            NSString *text = bc_clean(said, BC_DROP_TEXT, i == 0);
            if (*does != nil || text.length == 0 || said.length > (i < 4 ? BC_DROP_TEXT : BC_DROP_REQUEST) || (i == 3 && ![text hasPrefix:@"/"]) || (i > 3 && ![text isEqual:said])) {
                *does = @"";
                return nil;
            }
            *does = @(ways[i].does);
            target = i > 3 ? [NSString stringWithFormat:@"%s:+%@:%c%@", ways[i].start, name, ways[i].kind[0], text] : [NSString stringWithFormat:@"%s:%@", ways[i].start, text];
        }
    }
    return target;
}

static NSString *bc_drop_row(NSString *name, NSDictionary *row, NSString *asked) {
    if (![row isKindOfClass:NSDictionary.class]) {
        return nil;
    }
    NSString *does = nil, *does_too = nil, *keys = nil, *inside = @"";
    NSString *target = bc_drop_does(name, row, &does);
    NSDictionary *ask = row[@"ask"], *other = row[@"other"];
    NSString *second = bc_drop_does(name, other, &does_too);
    if (ask != nil && asked == nil && does == nil && other == nil && [ask isKindOfClass:NSDictionary.class]) {
        NSString *text = bc_clean(ask[@"text"], BC_DROP_ASK * 2, NO);
        NSArray *rows = ask[@"rows"];
        BOOL blank = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length == 0;
        if (blank || ![text isEqual:ask[@"text"]] || [text lengthOfBytesUsingEncoding:NSUTF32LittleEndianStringEncoding] > BC_DROP_ASK * 4 || ![rows isKindOfClass:NSArray.class] || rows.count == 0 || rows.count > 4) {
            return nil;
        }
        NSString *whose = [NSString stringWithFormat:@"+%@:%@", name, text];
        for (NSDictionary *each in rows) {
            NSString *line = bc_drop_row(name, each, whose);
            if (line == nil) {
                return nil;
            }
            inside = [inside stringByAppendingString:line];
        }
        target = [@"sure:" stringByAppendingString:whose];
        does = @"check first";
    } else if (ask != nil || target == nil || (other != nil && (second == nil || other[@"ask"] != nil || other[@"other"] != nil))) {
        return nil;
    }
    BOOL file = asked == nil && second == nil && row[@"file"] != nil;
    keys = file ? @"" : [NSString stringWithFormat:@"Return to %@%@%@%@", does, second != nil ? @"  ·  ⌘Return to " : @"", does_too ?: @"", asked != nil ? @"  ·  Esc to go back" : @""];
    NSString *icon = bc_clean(row[@"icon"], 80, NO);
    return [inside stringByAppendingFormat:@"\x1e%@\x1f%@\x1f%@\x1f%@\x1f%@\x1f%@\x1f%@", asked ?: [row[@"place"] isEqual:@"last"] ? @"last" : @"first", bc_clean(row[@"name"], 200, NO), bc_clean(row[@"detail"], 300, NO),
        [icon containsString:@"/"] ? @"" : icon, keys, file ? [target substringFromIndex:5] : target, second ?: @""];
}

static NSString *bc_drop_rows(NSString *name, NSDictionary *said) {
    NSArray *rows = [said[@"rows"] isKindOfClass:NSArray.class] ? said[@"rows"] : @[];
    NSMutableString *news = [NSMutableString stringWithString:bc_clean(said[@"query"], 600, NO)];
    for (NSUInteger at = 0; at < MIN(rows.count, BC_DROP_ROWS); at++) {
        NSString *line = bc_drop_row(name, rows[at], nil);
        NSUInteger end = [line rangeOfString:@"\x1f"].location;
        if (line != nil && !([line hasPrefix:@"\x1e+"] && [news containsString:[line substringToIndex:end + 1]])) {
            [news appendString:line];
        }
    }
    return news;
}

static NSString *bc_drop_key(NSString *name, id request) {
    return [NSString stringWithFormat:@"%@\n%@\n", name, request];
}

static void bc_drop_say(NSString *name, NSString *title, NSArray<NSDictionary *> *said) {
    dispatch_sync(dispatch_get_main_queue(), ^{
        if (said == nil && [g_drop_page hasPrefix:[name stringByAppendingString:@"\n"]]) {
            g_page_busy = NO;
            bc_page_put(BC_DROP_STOPPED);
        }
        for (NSDictionary *each in g_drop_page != nil || g_drop_ran != nil ? said : nil) {
            NSString *key = bc_drop_key(name, each[@"request"]);
            NSNumber *busy = each[@"busy"], *fixed = each[@"fixed"];
            if ([each[@"page"] isKindOfClass:NSString.class] && [g_drop_page isEqualToString:key] && (busy == nil || [busy isKindOfClass:NSNumber.class]) && (fixed == nil || [fixed isKindOfClass:NSNumber.class])) {
                g_page_fixed = fixed.boolValue;
                g_page_busy = busy.boolValue;
                bc_page_put(bc_clean(each[@"page"], BC_DROP_TEXT * 5, YES));
                break;
            }
            NSString *failed = bc_clean(each[@"failed"], 200, NO);
            if (failed.length > 0 && [g_drop_ran isEqualToString:key]) {
                g_drop_ran = nil;
                failed = [NSString stringWithFormat:@"%@: %@", title, failed];
                bc_failed(g_drop_turn, g_drop_began, failed, failed);
                break;
            }
        }
        g_said = g_said ?: [NSMutableDictionary dictionary];
        NSString *typed = bc_drop_query();
        g_said[name] = said == nil ? nil : g_said[name];
        NSUInteger at = [[said valueForKey:@"query"] indexOfObject:typed];
        if (typed.length > 0 && said != nil && at != NSNotFound) {
            g_said[name] = bc_drop_rows(name, said[at]);
        }
        typed = [typed stringByAppendingString:@"\x1e"];
        NSMutableString *all = [NSMutableString string];
        for (NSString *each in [g_said.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *rows = g_said[each];
            if (typed.length > 1 && [rows hasPrefix:typed] && all.length + rows.length < 170000) {
                [all appendString:[rows substringFromIndex:typed.length - 1]];
            }
        }
        bc_cartridge_put(@"+", all.length > 0 ? [g_typed stringByAppendingString:all] : @"", NO);
    });
}

static void bc_drop_listen(BCDrop *drop, pid_t pid, int output) {
    NSString *name = drop->name, *title = drop->title;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableData *left = [NSMutableData data];
        NSFileHandle *from = [[NSFileHandle alloc] initWithFileDescriptor:output closeOnDealloc:YES];
        BOOL more = YES;
        while (more && left.length < BC_DROP_LINE) {
            @autoreleasepool {
                NSData *got = from.availableData;
                more = got.length > 0;
                [left appendData:got];
                NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
                const uint8_t *start = left.bytes;
                const uint8_t *end = start + left.length;
                const uint8_t *stop;
                while ((stop = memchr(start, '\n', (size_t)(end - start))) != NULL) {
                    NSDictionary *said = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:start length:(NSUInteger)(stop - start)] options:0 error:NULL];
                    if ([said isKindOfClass:NSDictionary.class]) {
                        [rows insertObject:said atIndex:0];
                        if (rows.count > BC_DROP_NEWEST) {
                            [rows removeLastObject];
                        }
                    }
                    start = stop + 1;
                }
                [left replaceBytesInRange:NSMakeRange(0, (NSUInteger)(start - (const uint8_t *)left.bytes)) withBytes:NULL length:0];
                if (rows.count > 0) {
                    bc_drop_say(name, title, rows);
                    usleep(20000);
                }
            }
        }
        bc_drop_say(name, title, nil);
        dispatch_sync(g_drop_queue, ^{
            bc_drop_kill(drop);
            waitpid(pid, NULL, 0);
            bc_drop_shut(drop);
            drop->pid = 0;
            if (drop->again) {
                drop->again = NO;
                bc_drop_begin(name);
            }
        });
    });
}

static NSString *bc_drop_spawn(BCDrop *drop) {
    int (*disclaim)(posix_spawnattr_t *, int) = dlsym(RTLD_DEFAULT, "responsibility_spawnattrs_setdisclaim");
    pid_t (*responsible)(pid_t) = dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid");
    int in[2] = { -1, -1 };
    int out[2] = { -1, -1 };
    posix_spawnattr_t attr;
    posix_spawn_file_actions_t files;
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_init(&attr);
    posix_spawn_file_actions_init(&files);
    NSString *dir = bc_drop_copy(drop->name);
    const char *run = [dir stringByAppendingPathComponent:@"run"].fileSystemRepresentation;
    pid_t pid = 0;
    BOOL ready = disclaim != NULL && responsible != NULL && disclaim(&attr, 1) == 0;
    BOOL started = NO;
    if (ready && pipe(in) == 0 && pipe(out) == 0) {
        posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_START_SUSPENDED | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK);
        posix_spawnattr_setsigdefault(&attr, &all);
        posix_spawnattr_setsigmask(&attr, &none);
        posix_spawn_file_actions_adddup2(&files, in[0], 0);
        posix_spawn_file_actions_adddup2(&files, out[1], 1);
        posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0);
        _Pragma("clang diagnostic push") _Pragma("clang diagnostic ignored \"-Wdeprecated-declarations\"")
        posix_spawn_file_actions_addchdir_np(&files, dir.fileSystemRepresentation);
        _Pragma("clang diagnostic pop")
        const char *home = [@"HOME=" stringByAppendingString:bc_drop_home()].UTF8String;
        const char *tmp = [@"TMPDIR=" stringByAppendingString:NSTemporaryDirectory()].UTF8String;
        char *env[] = { (char *)home, (char *)tmp, "PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", "LANG=en_US.UTF-8", "PYTHONDONTWRITEBYTECODE=1", "PYTHONUNBUFFERED=1", NULL };
        char *args[] = { (char *)run, NULL };
        started = posix_spawn(&pid, run, &files, &attr, args, env) == 0;
        if (started && responsible(pid) != pid) {
            kill(pid, SIGKILL);
            waitpid(pid, NULL, 0);
            started = ready = NO;
        }
    }
    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&files);
    close(in[0]);
    close(out[1]);
    if (!started) {
        close(in[1]);
        close(out[0]);
        return ready ? @"Its run file would not start" : @"This version of macOS can’t keep it apart from Claret";
    }
    fcntl(in[1], F_SETFD, FD_CLOEXEC);
    fcntl(out[0], F_SETFD, FD_CLOEXEC);
    fcntl(in[1], F_SETFL, O_NONBLOCK);
    fcntl(in[1], F_SETNOSIGPIPE, 1);
    drop->pid = pid;
    drop->input = in[1];
    bc_drop_listen(drop, pid, out[0]);
    kill(pid, SIGCONT);
    return nil;
}

static BOOL bc_drop_allow(NSString *name, NSString *hash) {
    NSString *old = g_allowed[name];
    BOOL saved = YES;
    if (old != hash) {
        NSString *path = bc_allowed_path();
        g_allowed[name] = hash;
        [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        saved = [g_allowed writeToURL:[NSURL fileURLWithPath:path] error:NULL];
        g_allowed[name] = saved ? hash : old;
        g_notes[name] = saved ? g_notes[name] : BC_DROP_UNSAVED;
        atomic_store(&g_any_on, g_allowed.count > 0);
    }
    return saved;
}

static BOOL bc_drop_on(BCDrop *drop) {
    return drop->fault == nil && [g_allowed[drop->name] isEqualToString:drop->hash];
}

static const bc_get_t *bc_get_named(NSString *name) {
    for (size_t i = 0; i < sizeof(BC_GETS) / sizeof(BC_GETS[0]); i++) {
        if (BC_GETS[i].bytes > 0 && [name isEqualToString:@(BC_GETS[i].name)]) {
            return &BC_GETS[i];
        }
    }
    return NULL;
}

static BOOL bc_get_ours(BCDrop *drop) {
    return drop != nil && bc_get_named(drop->name) != NULL && [g_got[drop->name] isEqualToString:drop->hash];
}

static void bc_get_note(NSString *name, NSString *tree) {
    g_got[name] = tree;
    g_notes[name] = [g_got writeToURL:[NSURL fileURLWithPath:bc_drop_in(@".local/state/claret", @"downloaded_cartridges.plist")] error:NULL] ? nil : BC_DROP_UNSAVED;
}

static void bc_list_row(NSMutableString *list, NSString *title, NSString *detail, NSString *icon, NSString *does, NSString *target) {
    [list appendFormat:@"\x1e" "first\x1f%@\x1f%@\x1f%@\x1f%@\x1ftoggle:+%@\x1f", title, detail, icon, does.length > 0 ? [does stringByAppendingString:@"  ·  Esc to go back"] : @"Esc to go back", target];
}

static void bc_drop_show(void) {
    BCDrop *asked = g_drops[g_warned ?: @""];
    NSString *warned = asked != nil ? asked->title : nil;
    const bc_get_t *get = warned == nil ? bc_get_named(g_warned) : NULL;
    NSMutableString *list = [NSMutableString string];
    if (warned != nil || get != NULL) {
        warned = warned ?: @(get->title);
        [list appendFormat:@"\x1e" "warn\x1fKeep %@ Off\x1f%@\x1fxmark.circle\x1fReturn to keep it off\x1ftoggle:+\x1f"
                            "\x1e" "warn\x1f%@ %@\x1fIt can use your files and the internet, and see what you type here\x1f" "exclamationmark.triangle\x1fReturn only if you trust who made it\x1ftoggle:+%@\x1f",
            warned, get != NULL || bc_get_ours(asked) ? @"It comes from Claret’s GitHub page, as its own app" : @"Claret did not make or check it", get != NULL ? @"Get and Turn On" : @"Turn On", warned, g_warned];
    } else {
        for (size_t i = 0; i < sizeof(BC_GETS) / sizeof(BC_GETS[0]); i++) {
            NSString *name = @(BC_GETS[i].name);
            if (BC_GETS[i].bytes > 0 && g_drops[name] == nil) {
                bc_list_row(list, @(BC_GETS[i].title), g_notes[name] ?: [NSString stringWithFormat:@"%s  ·  %lu KB to download", BC_GETS[i].about, (BC_GETS[i].bytes + 999) / 1000], @"arrow.down.circle", @"Return to get it", name);
            }
        }
        for (NSString *name in [g_drops.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            BCDrop *drop = g_drops[name];
            BOOL on = bc_drop_on(drop);
            get = bc_get_named(name);
            BOOL ours = bc_get_ours(drop);
            bc_list_row(list, drop->title, [NSString stringWithFormat:@"%@  ·  %@  ·  %@", g_notes[name] ?: drop->fault ?: drop->about, ours ? @"Downloaded" : @"Added by you", on ? @"On" : @"Off"],
                on ? @"checkmark.circle.fill" : @"circle", drop->fault != nil ? nil : on ? @"Return to turn off" : @"Return to turn on", name);
            if (ours && ![drop->hash isEqualToString:@(get->tree)]) {
                bc_list_row(list, [@"Update " stringByAppendingString:drop->title], @"Gets the version made for this Claret, and puts the old one in the Trash", @"arrow.down.circle", @"Return to update", [name stringByAppendingString:@":get"]);
            }
            if (ours && !on) {
                bc_list_row(list, [@"Remove " stringByAppendingString:drop->title], @"Puts it in the Trash", @"trash", @"Return to remove", [name stringByAppendingString:@":remove"]);
            }
        }
    }
    bc_cartridge_put(@"+list", list, NO);
}

static void bc_drop_show_soon(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_sync(g_drop_queue, ^{
            bc_drop_show();
        });
    });
}

static void bc_drop_forget(NSString *name) {
    bc_drop_stop(g_drops[name]);
    bc_drop_allow(name, nil);
}

static BCDrop *bc_drop_look(NSString *name) {
    NSString *dir = bc_drop_dir(name);
    BCDrop *seen = [BCDrop new];
    BOOL folder = NO;
    seen->name = name;
    seen->input = -1;
    if ([NSFileManager.defaultManager fileExistsAtPath:dir isDirectory:&folder] && folder) {
        NSString *fault = nil;
        seen->hash = bc_drop_hash(dir, &fault);
        NSArray<NSString *> *card = fault != nil ? nil : [[NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"card"] encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"];
        NSString *title = bc_clean(card.firstObject, 40, NO);
        seen->title = title.length > 0 ? title : name;
        seen->about = bc_clean(card.count > 1 ? card[1] : @"", 80, NO);
        seen->fault = fault ?: title.length == 0 ? @"Its card file needs a name on the first line" : nil;
    }
    return seen;
}

static void bc_drop_seen(BCDrop *seen) {
    NSString *name = seen->name;
    BCDrop *drop = g_drops[name];
    if (drop != nil && [seen->hash isEqualToString:drop->hash]) {
        drop->fault = seen->fault;
        return;
    }
    BOOL allowed = [g_allowed[name] isEqualToString:seen->hash];
    allowed ? bc_drop_stop(drop) : bc_drop_forget(name);
    if (drop != nil) {
        drop->again = allowed && drop->pid != 0;
    }
    g_warned = [g_warned isEqualToString:name] ? nil : g_warned;
    if (seen->hash == nil) {
        bc_drop_kill(drop);
        g_drops[name] = nil;
    } else if (drop == nil) {
        g_drops[name] = seen;
    } else {
        drop->hash = seen->hash;
        drop->title = seen->title;
        drop->about = seen->about;
        drop->fault = seen->fault;
    }
}

static void bc_drops_list(void) {
    NSArray<NSString *> *known = g_drops.allKeys;
    dispatch_async(g_disk_queue, ^{
        NSArray *found = [NSFileManager.defaultManager contentsOfDirectoryAtPath:bc_drop_dir(@"") error:NULL] ?: @[];
        for (NSString *name in [NSSet setWithArray:[known arrayByAddingObjectsFromArray:found]]) {
            if ([name rangeOfString:@"^[a-z][a-z0-9_-]{0,31}$" options:NSRegularExpressionSearch].location != NSNotFound) {
                BCDrop *seen = bc_drop_look(name);
                dispatch_sync(g_drop_queue, ^{
                    bc_drop_seen(seen);
                });
            }
        }
        bc_drop_show_soon();
    });
}

static void bc_drop_typed(BCDrop *drop) {
    if (g_sent.length > 0) {
        bc_drop_send(drop, @{ @"event": @"typed", @"query": g_sent, @"now": @((uint64_t)time(NULL)) });
    }
}

static BOOL bc_drop_copied(BCDrop *seen) {
    NSString *copy = bc_drop_copy(seen->name);
    NSFileManager *files = [NSFileManager new];
    files.delegate = (id)seen;
    [files removeItemAtPath:copy error:NULL];
    [files createDirectoryAtPath:copy.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [files copyItemAtPath:bc_drop_dir(seen->name) toPath:copy error:NULL];
    NSString *fault = nil;
    return [bc_drop_hash(copy, &fault) isEqualToString:seen->hash];
}

static BOOL bc_drop_waits(NSString *name) {
    BCDrop *drop = g_drops[name];
    return drop != nil && drop->pid == 0 && bc_drop_on(drop);
}

static void bc_drop_begin(NSString *name) {
    BCDrop *drop = g_drops[name];
    siginfo_t gone = { 0 };
    if (drop != nil && drop->pid != 0 && (waitid(P_PID, (id_t)drop->pid, &gone, WEXITED | WNOHANG | WNOWAIT) != 0 || gone.si_pid != 0 || !bc_drop_send(drop, @{ @"event": @"open" }))) {
        bc_drop_kill(drop);
        drop->again = YES;
        return;
    }
    dispatch_async(g_disk_queue, ^{
        BCDrop *seen = bc_drop_look(name);
        __block BOOL start = NO;
        dispatch_sync(g_drop_queue, ^{
            bc_drop_seen(seen);
            start = bc_drop_waits(name);
        });
        BOOL copied = start && bc_drop_copied(seen);
        dispatch_sync(g_drop_queue, ^{
            BCDrop *now = g_drops[name];
            if (start && bc_drop_waits(name)) {
                now->fault = copied ? bc_drop_spawn(now) : @"Claret couldn’t make its own copy to run";
                if (now->fault != nil) {
                    bc_drop_forget(name);
                }
            }
            bc_drop_typed(now);
            bc_drop_show_soon();
        });
    });
}

static NSString *bc_get_unpack(NSData *zip, const bc_get_t *get, NSString *dir) {
    unsigned char sum[CC_SHA256_DIGEST_LENGTH];
    NSString *file = [dir stringByAppendingString:@".zip"], *fault = nil;
    NSFileManager *files = NSFileManager.defaultManager;
    CC_SHA256(zip.bytes, (CC_LONG)zip.length, sum);
    if (zip.length != get->bytes || ![[[NSData dataWithBytes:sum length:sizeof(sum)] base64EncodedStringWithOptions:0] isEqualToString:@(get->zip)]) {
        return @"The download was not what Claret expected, so it was thrown away";
    }
    [files removeItemAtPath:dir error:NULL];
    [files createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSTask *unzip = [NSTask new];
    unzip.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ditto"];
    unzip.arguments = @[ @"-x", @"-k", file, dir ];
    if ([zip writeToFile:file atomically:YES] && [unzip launchAndReturnError:NULL]) {
        [unzip waitUntilExit];
    }
    [files removeItemAtPath:file error:NULL];
    return [bc_drop_hash(dir, &fault) isEqualToString:@(get->tree)] ? nil : @"Claret couldn’t unpack it. Is the disk full?";
}

static NSString *bc_get_swap(NSString *name, NSString *from, NSString *old, BOOL (^wanted)(void)) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *dir = bc_drop_in(@".config/claret/cartridges", name), *next = bc_drop_in(@".config/claret/cartridges", [NSString stringWithFormat:@".%@-%@", name, NSUUID.UUID.UUIDString]), *fault = nil;
    NSURL *bin = nil;
    [files createDirectoryAtPath:dir.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    if (from != nil && ![files moveItemAtPath:from toPath:next error:NULL]) {
        fault = @"Claret couldn’t put it in place. Is the disk full?";
    } else if (old != nil && ![bc_drop_hash(dir, &fault) isEqualToString:old]) {
        fault = @"Its folder changed, so Claret left it alone";
    } else if (!wanted()) {
        fault = @"";
    } else if (old != nil && ![files trashItemAtURL:[NSURL fileURLWithPath:dir] resultingItemURL:&bin error:NULL]) {
        fault = @"Claret couldn’t move the old one to the Trash";
    } else if (from != nil && ![files moveItemAtPath:next toPath:dir error:NULL]) {
        fault = [NSString stringWithFormat:@"Claret couldn’t put it in %@. Is that name taken?", dir.stringByAbbreviatingWithTildeInPath];
        if (bin != nil) {
            [files moveItemAtURL:bin toURL:[NSURL fileURLWithPath:dir] error:NULL];
        }
    }
    [files removeItemAtPath:next error:NULL];
    return fault;
}

static void bc_get(NSString *name) {
    const bc_get_t *get = bc_get_named(name);
    BCDrop *drop = g_drops[name];
    NSString *old = drop != nil ? drop->hash : nil, *job = [NSUUID UUID].UUIDString;
    BOOL on = drop == nil || bc_drop_on(drop);
    if (get == NULL || g_getting[name] != nil) {
        return;
    }
    g_getting[name] = job;
    g_notes[name] = @"Downloading…";
    NSMutableURLRequest *ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@(get->url)] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30.0];
    [ask setValue:[NSString stringWithFormat:@"bytes=0-%lu", get->bytes] forHTTPHeaderField:@"Range"];
    [[[NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration] dataTaskWithRequest:ask completionHandler:^(NSData *zip, NSURLResponse *reply, NSError *error) {
        BOOL reached = error == nil && (![reply isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse *)reply).statusCode / 100 == 2);
        dispatch_async(g_disk_queue, ^{
            NSString *dir = bc_drop_in(@".local/state/claret", @"getting");
            NSString *fault = reached ? bc_get_unpack(zip, get, dir) : @"Couldn’t download it. Are you online?";
            fault = fault ?: bc_get_swap(name, dir, old, ^{
                __block BOOL wanted = NO;
                dispatch_sync(g_drop_queue, ^{
                    wanted = [g_getting[name] isEqualToString:job];
                });
                return wanted;
            });
            BCDrop *seen = bc_drop_look(name);
            dispatch_sync(g_drop_queue, ^{
                BOOL still = [g_getting[name] isEqualToString:job];
                g_getting[name] = still ? nil : g_getting[name];
                g_notes[name] = still ? fault : g_notes[name];
                if (fault == nil) {
                    bc_get_note(name, @(get->tree));
                    BOOL start = still && on && bc_drop_allow(name, @(get->tree));
                    bc_drop_seen(seen);
                    if (start) {
                        bc_drop_begin(name);
                    }
                }
                bc_drops_list();
            });
        });
    }] resume];
}

static void bc_get_remove(NSString *name) {
    bc_drop_forget(name);
    dispatch_async(g_disk_queue, ^{
        __block NSString *old = nil;
        dispatch_sync(g_drop_queue, ^{
            old = g_got[name];
        });
        NSString *fault = bc_get_swap(name, nil, old ?: @"", ^{ return YES; });
        if (fault == nil) {
            [NSFileManager.defaultManager removeItemAtPath:bc_drop_copy(name) error:NULL];
        }
        dispatch_sync(g_drop_queue, ^{
            g_notes[name] = fault;
            if (fault == nil) {
                bc_get_note(name, nil);
            }
            bc_drops_list();
        });
    });
}

static void bc_drop_toggle(NSString *id) {
    NSArray<NSString *> *parts = [id componentsSeparatedByString:@":"];
    NSString *name = parts[0];
    BCDrop *drop = g_drops[name];
    BOOL sure = [g_warned isEqualToString:name];
    g_warned = nil;
    if (parts.count > 1) {
        if (!bc_get_ours(drop)) {
            g_notes[name] = nil;
        } else if ([parts[1] isEqualToString:@"get"]) {
            bc_get(name);
        } else if (!bc_drop_on(drop)) {
            g_getting[name] = nil;
            bc_get_remove(name);
        }
    } else if (drop == nil && bc_get_named(name) != NULL) {
        if (sure) {
            bc_get(name);
        } else if (g_getting[name] == nil) {
            g_warned = name;
        }
    } else if (drop != nil && drop->fault == nil) {
        g_getting[name] = nil;
        g_notes[name] = nil;
        if (bc_drop_on(drop)) {
            bc_drop_forget(name);
        } else if (!sure) {
            g_warned = name;
        } else if (bc_drop_allow(name, drop->hash)) {
            bc_drop_begin(name);
        }
    }
    bc_drop_show();
}

int32_t bc_dropin_start(NSString *id, NSString *request) {
    NSString *name = [id substringFromIndex:1];
    if ([request isEqualToString:@"toggle"]) {
        dispatch_sync(g_drop_queue, ^{
            bc_drop_toggle(name);
            if (name.length == 0) {
                bc_drops_list();
            }
        });
        return 0;
    }
    if (name.length == 0) {
        g_typed = request.length > 0 ? [request substringFromIndex:6] : g_typed;
        NSString *typed = bc_drop_query();
        if (request.length == 0 || atomic_load(&g_any_on)) {
            dispatch_async(g_drop_queue, ^{
                g_sent = typed;
                for (NSString *each in g_allowed.allKeys) {
                    request.length == 0 ? bc_drop_begin(each) : bc_drop_typed(g_drops[each]);
                }
            });
        }
        return 0;
    }
    if (request.length == 0) {
        return 0;
    }
    BOOL page = [request hasPrefix:@"p"];
    NSString *text = [request substringFromIndex:1];
    uint64_t turn = bc_begin();
    NSString *key = bc_drop_key(name, text);
    g_drop_page = page ? key : nil;
    g_drop_ran = page ? nil : key;
    g_drop_turn = turn;
    g_drop_began = [NSDate date];
    dispatch_async(g_drop_queue, ^{
        if (!bc_drop_send(g_drops[name], @{ @"event": page ? @"page" : @"run", @"request": text })) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!page) {
                    bc_fail(turn, BC_DROP_STOPPED);
                } else if (g_drop_turn == turn && g_drop_page != nil) {
                    bc_page_put(BC_DROP_STOPPED);
                }
            });
        }
    });
    return 0;
}

void bc_dropin_page_stop(void) {
    NSString *name = [g_drop_page componentsSeparatedByString:@"\n"].firstObject;
    g_drop_page = nil;
    if (name != nil) {
        dispatch_async(g_drop_queue, ^{
            bc_drop_send(g_drops[name], @{ @"event": @"stop" });
        });
    }
}

void bc_dropins_shutdown(void) {
    dispatch_sync(g_drop_queue, ^{
        for (BCDrop *drop in g_drops.allValues) {
            bc_drop_kill(drop);
        }
        g_allowed = nil;
    });
}
