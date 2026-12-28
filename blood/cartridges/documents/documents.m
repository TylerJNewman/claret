#import "mac/bc_cartridge.h"
#import <CommonCrypto/CommonDigest.h>
#import <ctype.h>
#import <sys/mman.h>

#define DOCS_ROWS 8

static const NSUInteger DOCS_MOST = 5000;
static const NSUInteger DOCS_TEXT_MOST = 2u << 20;
static const NSUInteger DOCS_COPY_MOST = 64u << 20;
static const off_t DOCS_FILE_MOST = 100ll << 20;
static const double DOCS_LIMIT_SECS = 20.0;
static const double DOCS_REST_SECS = 60.0;
static const NSStringCompareOptions DOCS_LOOSE = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch;

typedef struct {
    const char *path;
    const char *problem;
    const char *folded;
    size_t folded_len;
    const char *plain;
    size_t plain_len;
    void *map;
    size_t map_len;
    struct timespec changed;
} docs_page_t;

typedef struct {
    int score;
    time_t changed;
    char *file;
} docs_hit_t;

static atomic_uint g_docs_life;
static atomic_uint g_docs_turn;
static atomic_uint g_docs_read, g_docs_total, g_docs_unread;
static BOOL g_docs_sweeping = NO;
static double g_docs_rested = 0.0;
static double g_docs_asked = 0.0;
static struct timespec g_docs_listed;
static NSString *g_docs_words = nil;
static BOOL g_docs_waiting = NO;

static dispatch_queue_t docs_queue(BOOL finding) {
    static dispatch_queue_t reader, finder;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        reader = dispatch_queue_create("claret.documents.read", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        finder = dispatch_queue_create("claret.documents.find", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    return finding ? finder : reader;
}

static double docs_now(void) {
    return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

static NSString *docs_home(void) {
    const char *home = getenv("HOME");
    return home != NULL && home[0] == '/' ? @(home) : NSHomeDirectory();
}

static NSString *docs_state(NSString *name) {
    return [[docs_home() stringByAppendingPathComponent:@".local/state/claret"] stringByAppendingPathComponent:name];
}

static NSString *docs_tool(void) {
    for (NSString *folder in @[ [docs_home() stringByAppendingPathComponent:@".local/bin"], @"/opt/homebrew/bin", @"/usr/local/bin" ]) {
        NSString *path = [folder stringByAppendingPathComponent:@"anydoc"];
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

static BOOL docs_can_read(const char *name, size_t len) {
    static const char KINDS[][6] = { ".pdf", ".docx", ".doc", ".docm", ".pptx", ".ppt", ".pptm", ".ppsx", ".xlsx", ".xls", ".xlsm", ".xlsb", ".odt", ".odp", ".ods", ".rtf", ".epub" };
    if (len < 5 || (name[0] == '~' && name[1] == '$') || name[0] == '.') {
        return NO;
    }
    for (size_t i = 0; i < sizeof(KINDS) / sizeof(KINDS[0]); i++) {
        size_t n = strlen(KINDS[i]);
        if (len > n && strncasecmp(name + len - n, KINDS[i], n) == 0) {
            return YES;
        }
    }
    return NO;
}

static NSArray<NSString *> *docs_listed(void) {
    NSData *file = [NSData dataWithContentsOfFile:docs_state(@"files.bin") options:NSDataReadingMappedIfSafe error:nil];
    const uint8_t *b = file.bytes;
    size_t len = file.length, at = 20;
    if (len < at || memcmp(b, "BCFI", 4) != 0) {
        return @[];
    }
    NSMutableData *starts = [NSMutableData data];
    NSMutableArray<NSArray *> *found = [NSMutableArray array];
    while (at + 16 <= len) {
        uint32_t start = (uint32_t)at;
        uint16_t n;
        uint64_t changed;
        memcpy(&n, b + at + 6, 2);
        memcpy(&changed, b + at + 8, 8);
        if (at + 16 + n > len) {
            break;
        }
        [starts appendBytes:&start length:4];
        if (b[at + 5] == 0 && docs_can_read((const char *)b + at + 16, n)) {
            [found addObject:@[ @(changed), @(at) ]];
        }
        at += 16 + (size_t)n;
    }
    [found sortUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) {
        return [y[0] compare:x[0]];
    }];
    const uint32_t *offsets = starts.bytes;
    size_t count = starts.length / 4;
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSArray *one in found) {
        if (out.count >= DOCS_MOST) {
            break;
        }
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        size_t rec = [one[1] unsignedLongValue];
        for (int depth = 0; depth < 64; depth++) {
            uint32_t parent;
            uint16_t n;
            memcpy(&parent, b + rec, 4);
            memcpy(&n, b + rec + 6, 2);
            NSString *name = [[NSString alloc] initWithBytes:b + rec + 16 length:n encoding:NSUTF8StringEncoding];
            if (name == nil) {
                break;
            }
            [parts insertObject:name atIndex:0];
            if (parent >= count) {
                break;
            }
            rec = offsets[parent];
        }
        NSString *path = [parts componentsJoinedByString:@"/"];
        if ([path hasPrefix:@"/"] && [path rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound) {
            [out addObject:path];
        }
    }
    return out;
}

static NSString *docs_kept_name(NSString *path) {
    NSData *raw = [path dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(raw.bytes, (CC_LONG)raw.length, sum);
    NSMutableString *out = [NSMutableString string];
    for (int i = 0; i < 16; i++) {
        [out appendFormat:@"%02x", sum[i]];
    }
    return out;
}

static NSData *docs_convert(NSString *tool, NSString *path, NSUInteger most, NSString **problem) {
    NSTask *task = [[NSTask alloc] init];
    NSPipe *out = [NSPipe pipe], *err = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:tool];
    task.arguments = @[ path ];
    task.environment = @{ @"HOME": docs_home(), @"PATH": @"/usr/bin:/bin" };
    task.currentDirectoryURL = [NSURL fileURLWithPath:@"/"];
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    task.standardOutput = out;
    task.standardError = err;
    task.qualityOfService = most == DOCS_COPY_MOST ? NSQualityOfServiceUserInitiated : NSQualityOfServiceUtility;
    if (![task launchAndReturnError:nil]) {
        *problem = @"anydoc did not start";
        return nil;
    }
    __block atomic_bool late = false;
    dispatch_block_t stop = dispatch_block_create(0, ^{
        atomic_store(&late, true);
        [task terminate];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DOCS_LIMIT_SECS * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), stop);
    NSMutableData *text = [NSMutableData data];
    BOOL full = NO;
    for (;;) {
        @autoreleasepool {
            NSData *more = out.fileHandleForReading.availableData;
            if (more.length == 0) {
                break;
            }
            [text appendData:more];
            if (text.length > most) {
                full = YES;
                [task terminate];
                break;
            }
        }
    }
    NSString *said = full ? @"" : [[NSString alloc] initWithData:[err.fileHandleForReading readDataToEndOfFileAndReturnError:nil] ?: [NSData data] encoding:NSUTF8StringEncoding];
    [task waitUntilExit];
    dispatch_block_cancel(stop);
    if (full) {
        text.length = most;
        return text;
    }
    if (!atomic_load(&late) && task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0) {
        return text;
    }
    *problem = atomic_load(&late) ? @"it took too long"
        : [said containsString:@"OCR"] ? @"it has scanned pages"
        : [said containsString:@"encrypted"] || [said containsString:@"password"] ? @"it is locked with a password"
        : @"anydoc could not open it";
    return nil;
}

static NSString *docs_plain(NSData *markdown) {
    const uint8_t *b = markdown.bytes;
    size_t len = markdown.length, n = 0;
    while (len > 0 && (b[len - 1] & 0xC0) == 0x80) {
        len--;
    }
    if (len > 0 && b[len - 1] >= 0xC0) {
        len--;
    } else {
        len = markdown.length;
    }
    NSMutableData *out = [NSMutableData dataWithLength:len];
    uint8_t *o = out.mutableBytes;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = b[i];
        if (c == '\\' && i + 1 < len && ispunct(b[i + 1])) {
            o[n++] = b[++i];
        } else if (c == '*' || c == '`') {
            continue;
        } else if (c == '-' && i + 2 < len && b[i + 1] == '-' && b[i + 2] == '-') {
            while (i + 1 < len && b[i + 1] == '-') {
                i++;
            }
        } else if (c <= ' ' || c == '|' || c == 127) {
            if (n > 0 && o[n - 1] != ' ') {
                o[n++] = ' ';
            }
        } else {
            o[n++] = c;
        }
    }
    return [[NSString alloc] initWithBytes:o length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static NSString *docs_fold(NSString *text) {
    return [text stringByFoldingWithOptions:DOCS_LOOSE locale:nil];
}

static BOOL docs_keep(NSString *kept, NSString *path, struct timespec changed, NSString *problem, NSString *plain) {
    NSString *folded = docs_fold([NSString stringWithFormat:@"%@ %@", path.lastPathComponent, plain]);
    NSMutableData *body = [NSMutableData data];
    for (NSString *part in @[ path, problem ?: @"", folded, plain ]) {
        [body appendData:[[part stringByReplacingOccurrencesOfString:@"\0" withString:@" "] dataUsingEncoding:NSUTF8StringEncoding]];
        [body appendBytes:"" length:1];
    }
    if (bc_write_file_atomic(kept.fileSystemRepresentation, NULL, 0, body.bytes, body.length) != 0) {
        return NO;
    }
    struct timespec times[2] = { changed, changed };
    return utimensat(AT_FDCWD, kept.fileSystemRepresentation, times, 0) == 0;
}

static BOOL docs_open(const char *file, docs_page_t *page) {
    int fd = open(file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    struct stat st;
    if (fd < 0) {
        return NO;
    }
    void *map = fstat(fd, &st) == 0 && st.st_size >= 4 ? mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0) : MAP_FAILED;
    close(fd);
    if (map == MAP_FAILED) {
        return NO;
    }
    const char *parts[4];
    size_t lens[4];
    const char *at = map, *end = at + st.st_size;
    for (int i = 0; i < 4; i++) {
        const char *stop = at < end ? memchr(at, 0, (size_t)(end - at)) : NULL;
        if (stop == NULL) {
            munmap(map, (size_t)st.st_size);
            return NO;
        }
        parts[i] = at;
        lens[i] = (size_t)(stop - at);
        at = stop + 1;
    }
    *page = (docs_page_t){ parts[0], parts[1], parts[2], lens[2], parts[3], lens[3], map, (size_t)st.st_size, st.st_mtimespec };
    return YES;
}

static void docs_close(docs_page_t *page) {
    munmap(page->map, page->map_len);
}

static BOOL docs_has(const char *text, size_t len, const char *word, size_t n) {
    const char *at = text, *end = text + len;
    while (at < end && (at = memmem(at, (size_t)(end - at), word, n)) != NULL) {
        if (at == text || (uint8_t)word[0] >= 0x80 || !isalnum((uint8_t)word[0]) || !isalnum((uint8_t)at[-1])) {
            return YES;
        }
        at++;
    }
    return NO;
}

static NSRange docs_spot(NSString *text, NSString *word) {
    NSRange all = NSMakeRange(0, text.length);
    while (all.length > 0) {
        NSRange at = [text rangeOfString:word options:DOCS_LOOSE range:all];
        if (at.location == NSNotFound || at.location == 0 || ![NSCharacterSet.alphanumericCharacterSet characterIsMember:[text characterAtIndex:at.location - 1]]) {
            return at;
        }
        all = NSMakeRange(at.location + 1, text.length - at.location - 1);
    }
    return NSMakeRange(NSNotFound, 0);
}

static NSString *docs_excerpt(docs_page_t *page, NSArray<NSString *> *words) {
    if (page->problem[0] != '\0') {
        return [NSString stringWithFormat:@"Only the name was searched: %s", page->problem];
    }
    NSString *text = [[NSString alloc] initWithBytes:page->plain length:page->plain_len encoding:NSUTF8StringEncoding] ?: @"";
    NSRange at = docs_spot(text, [words componentsJoinedByString:@" "]);
    for (NSString *word in words) {
        if (at.location == NSNotFound) {
            at = docs_spot(text, word);
        }
    }
    NSUInteger from = at.location == NSNotFound || at.location < 24 ? 0 : at.location - 24;
    if (from > 0) {
        NSRange gap = [text rangeOfString:@" " options:0 range:NSMakeRange(from, at.location - from)];
        from = gap.location == NSNotFound ? from : gap.location + 1;
    }
    if (text.length == 0) {
        return @"No text inside";
    }
    NSRange shown = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(from, MIN(text.length - from, 120))];
    return [(from > 0 ? @"…" : @"") stringByAppendingString:[text substringWithRange:shown]];
}

static int docs_score(docs_page_t *page, const char *phrase, size_t phrase_len, NSArray<NSData *> *needles) {
    int in_name = 1;
    size_t name_len = strlen(strrchr(page->path, '/') ?: page->path);
    name_len = MIN(name_len, page->folded_len);
    for (NSData *word in needles) {
        if (!docs_has(page->folded, page->folded_len, word.bytes, word.length)) {
            return 0;
        }
        in_name = in_name && docs_has(page->folded, name_len, word.bytes, word.length);
    }
    return 1 + 2 * in_name + (needles.count > 1 && docs_has(page->folded, page->folded_len, phrase, phrase_len));
}

static void docs_scan(NSString *asked, unsigned turn, unsigned life) {
    NSMutableArray<NSString *> *words = [[docs_fold(asked) componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] mutableCopy];
    [words removeObject:@""];
    NSMutableArray<NSData *> *needles = [NSMutableArray array];
    for (NSString *word in words) {
        [needles addObject:[word dataUsingEncoding:NSUTF8StringEncoding]];
    }
    NSData *phrase = [[words componentsJoinedByString:@" "] dataUsingEncoding:NSUTF8StringEncoding];
    docs_hit_t best[DOCS_ROWS + 1] = { 0 };
    int shown = 0;
    unsigned found = 0;
    NSString *folder = docs_state(@"documents");
    DIR *dir = words.count > 0 ? opendir(folder.fileSystemRepresentation) : NULL;
    BOOL current = YES;
    for (struct dirent *entry; dir != NULL && (entry = readdir(dir)) != NULL;) {
        if (turn != atomic_load(&g_docs_turn) || life != atomic_load(&g_docs_life)) {
            current = NO;
            break;
        }
        char file[4096];
        docs_page_t page;
        if (strlen(entry->d_name) != 32 || snprintf(file, sizeof(file), "%s/%s", folder.fileSystemRepresentation, entry->d_name) >= (int)sizeof(file) || !docs_open(file, &page)) {
            continue;
        }
        int score = docs_score(&page, phrase.bytes, phrase.length, needles);
        if (score > 0 && access(page.path, F_OK) == 0) {
            found++;
            int at = shown;
            while (at > 0 && (score > best[at - 1].score || (score == best[at - 1].score && page.changed.tv_sec > best[at - 1].changed))) {
                best[at] = best[at - 1];
                at--;
            }
            best[at] = (docs_hit_t){ score, page.changed.tv_sec, NULL };
            if (at < DOCS_ROWS) {
                best[at].file = strdup(file);
            }
            if (shown < DOCS_ROWS) {
                shown++;
            } else {
                free(best[DOCS_ROWS].file);
            }
            best[DOCS_ROWS] = (docs_hit_t){ 0 };
        }
        docs_close(&page);
    }
    if (dir != NULL) {
        closedir(dir);
    }
    NSMutableString *news = [NSMutableString stringWithFormat:@"ok\t%@\t%u\t%u\t%u\t%u\n", asked, found, atomic_load(&g_docs_read), atomic_load(&g_docs_total), atomic_load(&g_docs_unread)];
    for (int i = 0; i < shown; i++) {
        docs_page_t page;
        if (current && docs_open(best[i].file, &page)) {
            [news appendFormat:@"%s\t%@\n", page.path, docs_excerpt(&page, words)];
            docs_close(&page);
        }
        free(best[i].file);
    }
    if (current) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (turn == atomic_load(&g_docs_turn) && life == atomic_load(&g_docs_life)) {
                if (g_docs_waiting) {
                    bc_cartridge_answer("documents", news);
                } else {
                    bc_cartridge_news("documents", news);
                }
                g_docs_waiting = NO;
            }
        });
    }
}

static void docs_find(void) {
    if (g_docs_words == nil) {
        return;
    }
    if (docs_tool() == nil) {
        bc_cartridge_news("documents", @"no");
        return;
    }
    NSString *words = g_docs_words;
    unsigned turn = atomic_fetch_add(&g_docs_turn, 1) + 1, life = atomic_load(&g_docs_life);
    dispatch_async(docs_queue(YES), ^{
        @autoreleasepool {
            if (turn == atomic_load(&g_docs_turn)) {
                docs_scan(words, turn, life);
            }
        }
    });
}

static BOOL docs_stopped(unsigned life) {
    return life != atomic_load(&g_docs_life) || bc_quitting();
}

static BOOL docs_sweep(NSString *tool, unsigned life) {
    NSArray<NSString *> *paths = docs_listed();
    if (paths.count == 0) {
        return NO;
    }
    NSString *folder = docs_state(@"documents");
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
    NSMutableSet<NSString *> *live = [NSMutableSet set];
    atomic_store(&g_docs_total, (unsigned)paths.count);
    unsigned done = 0, unread = 0;
    double told = docs_now();
    for (NSString *path in paths) {
        @autoreleasepool {
            if (docs_stopped(life)) {
                return NO;
            }
            NSString *name = docs_kept_name(path), *kept = [folder stringByAppendingPathComponent:name], *problem = nil;
            struct stat doc, old;
            docs_page_t page;
            BOOL here = stat(path.fileSystemRepresentation, &doc) == 0 && S_ISREG(doc.st_mode);
            BOOL away = here && (doc.st_flags & SF_DATALESS) != 0;
            BOOL known = here && stat(kept.fileSystemRepresentation, &old) == 0 && (away || (old.st_mtimespec.tv_sec == doc.st_mtimespec.tv_sec && old.st_mtimespec.tv_nsec == doc.st_mtimespec.tv_nsec));
            if (known && docs_open(kept.fileSystemRepresentation, &page)) {
                unread += page.problem[0] != '\0';
                docs_close(&page);
            } else if (here) {
                NSData *text = nil;
                if (away) {
                    problem = @"it is only in iCloud";
                } else if (doc.st_size > DOCS_FILE_MOST) {
                    problem = @"it is larger than 100 MB";
                } else {
                    text = docs_convert(tool, path, DOCS_TEXT_MOST, &problem);
                }
                if (docs_stopped(life)) {
                    return NO;
                }
                unread += text == nil;
                struct timespec stamp = away ? (struct timespec){ 0 } : doc.st_mtimespec;
                docs_keep(kept, path, stamp, problem, text != nil ? docs_plain(text) : @"");
            }
            if (here) {
                [live addObject:name];
            }
            atomic_store(&g_docs_read, ++done);
            atomic_store(&g_docs_unread, unread);
            if (docs_now() - told > 1.0) {
                told = docs_now();
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!docs_stopped(life) && docs_now() - g_docs_asked < DOCS_REST_SECS) {
                        docs_find();
                    }
                });
            }
        }
    }
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:nil]) {
        if (![live containsObject:name] && !docs_stopped(life)) {
            unlink([folder stringByAppendingPathComponent:name].fileSystemRepresentation);
        }
    }
    return YES;
}

static void docs_look(void) {
    NSString *tool = docs_tool();
    if (tool == nil) {
        bc_cartridge_news("documents", @"no");
        return;
    }
    struct stat list = { 0 };
    stat(docs_state(@"files.bin").fileSystemRepresentation, &list);
    BOOL same = list.st_mtimespec.tv_sec == g_docs_listed.tv_sec && list.st_mtimespec.tv_nsec == g_docs_listed.tv_nsec;
    if (g_docs_sweeping || (same && g_docs_rested > 0.0 && docs_now() - g_docs_rested < DOCS_REST_SECS)) {
        return;
    }
    g_docs_listed = list.st_mtimespec;
    g_docs_sweeping = YES;
    unsigned life = atomic_load(&g_docs_life);
    dispatch_async(docs_queue(NO), ^{
        @autoreleasepool {
            BOOL finished = docs_sweep(tool, life);
            dispatch_async(dispatch_get_main_queue(), ^{
                g_docs_sweeping = NO;
                if (finished && !docs_stopped(life)) {
                    g_docs_rested = docs_now();
                    docs_find();
                }
            });
        }
    });
}

static void docs_forget(void) {
    atomic_fetch_add(&g_docs_life, 1);
    g_docs_words = nil;
    g_docs_rested = 0.0;
    dispatch_async(docs_queue(NO), ^{
        [[NSFileManager defaultManager] removeItemAtPath:docs_state(@"documents") error:nil];
    });
}

static int32_t docs_copy(NSString *path) {
    NSString *tool = docs_tool();
    uint64_t gen = bc_begin();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSString *problem = tool == nil ? @"anydoc is not installed" : nil;
            NSData *text = tool == nil ? nil : docs_convert(tool, path, DOCS_COPY_MOST, &problem);
            if (text.length >= DOCS_COPY_MOST) {
                problem = @"it is too long";
                text = nil;
            }
            NSString *markdown = text == nil ? nil : [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding];
            dispatch_async(dispatch_get_main_queue(), ^{
                NSPasteboard *board = NSPasteboard.generalPasteboard;
                if (markdown != nil) {
                    [board clearContents];
                }
                if (markdown == nil || ![board setString:markdown forType:NSPasteboardTypeString]) {
                    bc_fail(gen, [NSString stringWithFormat:@"%@ was not copied: %@.", path.lastPathComponent, problem ?: @"its text could not be used"]);
                }
            });
        }
    });
    return 0;
}

static int32_t docs_start(NSString *request) {
    if ([request isEqualToString:@"off"]) {
        docs_forget();
    } else if ([request hasPrefix:@"copy /"]) {
        return docs_copy([request substringFromIndex:5]);
    } else if ([request hasPrefix:@"find"]) {
        g_docs_words = [[request substringFromIndex:4] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        g_docs_asked = docs_now();
        g_docs_waiting = YES;
        docs_find();
    } else {
        docs_look();
    }
    return 0;
}

__attribute__((constructor)) static void docs_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "documents", .start = docs_start });
}
