#import "mac/bc_cartridge.h"
#import <copyfile.h>

static dispatch_queue_t g_send_queue = nil;
static NSString *g_send_at = nil;
static NSString *g_send_from = nil;
static NSString *g_send_moved = nil;
static NSString *g_send_busy = nil;
static NSString *g_send_failed = nil;
static BOOL g_send_failure_seen = NO;

static NSString *send_line(NSString *state, NSString *file, NSString *folder, NSString *note, NSString *shows) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in @[ state, [NSString stringWithFormat:@"%ld", time(NULL)], file.lastPathComponent, folder.lastPathComponent, note, shows ]) {
        [parts addObject:[[part componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "]];
    }
    return [parts componentsJoinedByString:@"\t"];
}

static void send_tell(void) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in @[ g_send_busy ?: @"", g_send_failed ?: @"", g_send_moved ?: @"" ]) {
        if (line.length > 0) {
            [lines addObject:line];
        }
    }
    bc_cartridge_news("send", [lines componentsJoinedByString:@"\n"]);
}

static NSString *send_why(int code, NSString *name, NSString *folder) {
    NSString *place = folder.lastPathComponent;
    if (code == EEXIST || code == ENOTEMPTY) {
        return [NSString stringWithFormat:@"%@ already has %@. Nothing was moved.", place, name];
    }
    if (code == ENOSPC || code == EDQUOT) {
        return [NSString stringWithFormat:@"%@ does not have enough room for %@.", place, name];
    }
    if (code == EROFS || code == EACCES || code == EPERM) {
        return [NSString stringWithFormat:@"macOS would not let Claret move %@ to %@.", name, place];
    }
    return [NSString stringWithFormat:@"%@ could not be moved to %@.", name, place];
}

static int send_put(const char *from, const char *to) {
    if (renamex_np(from, to, RENAME_EXCL) == 0) {
        return 0;
    }
    struct stat st;
    if (errno != ENOTSUP || lstat(from, &st) != 0) {
        return errno;
    }
    BOOL folder = S_ISDIR(st.st_mode);
    int held = folder ? mkdir(to, 0700) : open(to, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600);
    if (held < 0) {
        return errno;
    }
    if (!folder) {
        close(held);
    }
    if (rename(from, to) == 0) {
        return 0;
    }
    int code = errno;
    if (folder) {
        rmdir(to);
    } else {
        unlink(to);
    }
    return code;
}

static NSString *send_across(NSString *from, NSString *folder, NSString *to) {
    NSString *name = from.lastPathComponent;
    NSString *home = from.stringByDeletingLastPathComponent;
    if (access(home.fileSystemRepresentation, W_OK) != 0) {
        return [NSString stringWithFormat:@"%@ is read-only, so %@ stayed there.", home.lastPathComponent, name];
    }
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *part = [folder stringByAppendingPathComponent:[@".claret-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    const char *half = part.fileSystemRepresentation;
    int copied = copyfile(from.fileSystemRepresentation, half, NULL, COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL);
    int code = copied != 0 ? errno : send_put(half, to.fileSystemRepresentation);
    if (code != 0) {
        [files removeItemAtPath:part error:nil];
        return send_why(code, name, folder);
    }
    if (![files trashItemAtURL:[NSURL fileURLWithPath:from] resultingItemURL:nil error:nil]) {
        return [NSString stringWithFormat:@"%@ was copied to %@, but the original could not be removed.", name, folder.lastPathComponent];
    }
    return nil;
}

static NSString *send_move(NSString *from, NSString *folder) {
    NSString *name = from.lastPathComponent, *place = folder.lastPathComponent;
    struct stat st;
    if (lstat(from.fileSystemRepresentation, &st) != 0) {
        return [NSString stringWithFormat:@"%@ is no longer there. It may have been moved or deleted.", name];
    }
    if (stat(folder.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) {
        return [NSString stringWithFormat:@"%@ is no longer there, so %@ stayed where it was.", place, name];
    }
    if (access(folder.fileSystemRepresentation, W_OK) != 0) {
        return [NSString stringWithFormat:@"%@ is read-only, so %@ stayed where it was.", place, name];
    }
    NSString *to = [folder stringByAppendingPathComponent:name];
    if (lstat(to.fileSystemRepresentation, &st) == 0) {
        return send_why(EEXIST, name, folder);
    }
    int code = send_put(from.fileSystemRepresentation, to.fileSystemRepresentation);
    return code == 0 ? nil : code == EXDEV ? send_across(from, folder, to) : send_why(code, name, folder);
}

static void send_finished(NSString *problem, NSString *from, NSString *folder, BOOL undo, uint64_t gen) {
    NSString *home = from.stringByDeletingLastPathComponent;
    g_send_busy = nil;
    if (problem != nil) {
        g_send_failed = send_line(@"failed", from, folder, problem, home);
        g_send_failure_seen = NO;
        bc_fail(gen, problem);
    } else if (undo) {
        g_send_moved = nil;
    } else {
        g_send_at = [folder stringByAppendingPathComponent:from.lastPathComponent];
        g_send_from = home;
        g_send_moved = send_line(@"moved", from, folder, @"", folder);
    }
    send_tell();
    const char *root = getenv("HOME");
    if (root != NULL) {
        bc_ui_files_start((const uint8_t *)root, strlen(root));
        bc_ui_recent_start((const uint8_t *)root, strlen(root));
    }
}

static int32_t send_begin(NSString *from, NSString *folder, BOOL undo) {
    if (g_send_queue == nil) {
        g_send_queue = dispatch_queue_create("claret.send", DISPATCH_QUEUE_SERIAL);
    }
    uint64_t gen = ++g_launch_gen;
    g_send_failed = nil;
    g_send_busy = send_line(@"busy", from, folder, @"", folder);
    send_tell();
    dispatch_async(g_send_queue, ^{
        @autoreleasepool {
            NSString *problem = send_move(from, folder);
            dispatch_async(dispatch_get_main_queue(), ^{
                send_finished(problem, from, folder, undo, gen);
            });
        }
    });
    return 0;
}

static int32_t send_start(NSString *request) {
    NSArray<NSString *> *parts = [request componentsSeparatedByString:@"\t"];
    if ([request isEqualToString:@"undo"]) {
        return g_send_moved != nil ? send_begin(g_send_at, g_send_from, YES) : -1;
    }
    if (parts.count == 3 && [parts[0] isEqualToString:@"move"] && [parts[1] hasPrefix:@"/"] && [parts[2] hasPrefix:@"/"]) {
        return send_begin(parts[1], parts[2], NO);
    }
    if ([request isEqualToString:@"off"]) {
        g_send_moved = g_send_failed = nil;
        send_tell();
    } else if (request.length == 0 && g_send_failed != nil) {
        if (g_send_failure_seen) {
            g_send_failed = nil;
            send_tell();
        }
        g_send_failure_seen = YES;
    }
    return 0;
}

__attribute__((constructor)) static void send_plug_in(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "send", .start = send_start });
}
