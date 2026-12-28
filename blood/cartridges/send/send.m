#import "mac/bc_cartridge.h"
#import <copyfile.h>
#import <fts.h>

static const time_t SEND_CLOCK_SECS = 3;

static dispatch_queue_t g_send_queue = nil;
static NSString *g_send_at = nil;
static NSString *g_send_from = nil;
static struct timespec g_send_born;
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
    for (NSString *line in @[ g_send_busy ?: @"", g_send_failed ?: @"", g_send_busy == nil && g_send_moved != nil ? g_send_moved : @"" ]) {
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
    if (code == EBUSY) {
        return [NSString stringWithFormat:@"%@ changed while it was being copied, so it stayed where it was.", name];
    }
    if (code == EROFS || code == EACCES || code == EPERM) {
        return [NSString stringWithFormat:@"macOS would not let Claret move %@ to %@.", name, place];
    }
    return [NSString stringWithFormat:@"%@ could not be moved to %@.", name, place];
}

static NSSet<NSData *> *send_contents(NSString *path, NSString *copy, time_t began) {
    char *roots[] = { (char *)path.fileSystemRepresentation, NULL };
    FTS *tree = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (tree == NULL) {
        return nil;
    }
    size_t skip = strlen(roots[0]);
    NSMutableSet<NSData *> *items = [NSMutableSet set];
    BOOL whole = YES;
    for (FTSENT *e; (e = fts_read(tree)) != NULL;) {
        if (e->fts_info == FTS_ERR || e->fts_info == FTS_DNR || e->fts_info == FTS_NS) {
            whole = NO;
            break;
        }
        if (e->fts_info == FTS_DP || strcmp(e->fts_name, ".DS_Store") == 0) {
            continue;
        }
        NSMutableData *item = [NSMutableData dataWithBytes:e->fts_path + skip length:e->fts_pathlen - skip];
        mode_t kind = e->fts_statp->st_mode & S_IFMT;
        [item appendBytes:&kind length:sizeof kind];
        if (kind != S_IFDIR) {
            [item appendBytes:&e->fts_statp->st_size length:sizeof e->fts_statp->st_size];
            [item appendBytes:&e->fts_statp->st_mtimespec length:sizeof e->fts_statp->st_mtimespec];
            if (copy != nil && kind == S_IFREG && e->fts_statp->st_mtimespec.tv_sec >= began - SEND_CLOCK_SECS) {
                NSString *twin = [copy stringByAppendingString:@(e->fts_path + skip)];
                if (![[NSFileManager defaultManager] contentsEqualAtPath:@(e->fts_path) andPath:twin]) {
                    whole = NO;
                    break;
                }
            }
        }
        [items addObject:item];
    }
    fts_close(tree);
    return whole ? items : nil;
}

static BOOL send_is(int file, const char *path) {
    struct stat a, b;
    return fstat(file, &a) == 0 && lstat(path, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

static int send_rename(const char *from, const char *to) {
    if (renamex_np(from, to, RENAME_EXCL) == 0) {
        return 0;
    }
    if (errno != ENOTSUP || mkdir(to, 0700) != 0) {
        return errno;
    }
    int held = open(to, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    int code = held < 0 || !send_is(held, to) ? EEXIST : rename(from, to) != 0 ? errno : 0;
    if (code != 0 && held >= 0 && send_is(held, to)) {
        rmdir(to);
    }
    if (held >= 0) {
        close(held);
    }
    return code;
}

static int send_copy_new(NSString *source, const char *to, NSSet<NSData *> *before, time_t began) {
    int in = open(source.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (in < 0) {
        return errno;
    }
    int out = open(to, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, 0600);
    if (out < 0) {
        int code = errno;
        close(in);
        return code;
    }
    int code = fcopyfile(in, out, NULL, COPYFILE_ALL) != 0 || fsync(out) != 0 ? errno : 0;
    if (code == 0 && ![before isEqual:send_contents(source, @(to), began)]) {
        code = EBUSY;
    }
    if (!send_is(out, to)) {
        code = EEXIST;
    } else if (code != 0) {
        unlink(to);
    }
    close(out);
    close(in);
    return code;
}

static NSString *send_across(NSString *from, NSString *folder, NSString *to, BOOL direct) {
    NSString *name = from.lastPathComponent;
    NSString *home = from.stringByDeletingLastPathComponent;
    if (access(home.fileSystemRepresentation, W_OK) != 0) {
        return [NSString stringWithFormat:@"%@ is read-only, so %@ stayed there.", home.lastPathComponent, name];
    }
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *part = direct ? to : [folder stringByAppendingPathComponent:[@".claret-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    const char *half = part.fileSystemRepresentation;
    time_t began = time(NULL);
    NSSet<NSData *> *before = send_contents(from, nil, began);
    int code = 0;
    if (direct) {
        code = send_copy_new(from, half, before, began);
    } else if (copyfile(from.fileSystemRepresentation, half, NULL, COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL) != 0) {
        code = errno;
    }
    if (!direct) {
        if (code == 0) {
            code = before != nil && [before isEqual:send_contents(from, part, began)] ? send_rename(half, to.fileSystemRepresentation) : EBUSY;
        }
        if (code != 0) {
            [files removeItemAtPath:part error:nil];
        }
    }
    if (code != 0) {
        return send_why(code, name, folder);
    }
    NSURL *trashed = nil;
    if (![files trashItemAtURL:[NSURL fileURLWithPath:from] resultingItemURL:&trashed error:nil]) {
        return [NSString stringWithFormat:@"%@ was copied to %@, but the original could not be removed.", name, folder.lastPathComponent];
    }
    if (trashed != nil && ![before isEqual:send_contents(trashed.path, to, began)]) {
        return [NSString stringWithFormat:@"%@ changed as it was moved. The newest version is in the Trash.", name];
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
    BOOL file = lstat(from.fileSystemRepresentation, &st) == 0 && !S_ISDIR(st.st_mode);
    NSNumber *exclusive = nil;
    [[NSURL fileURLWithPath:folder] getResourceValue:&exclusive forKey:NSURLVolumeSupportsExclusiveRenamingKey error:nil];
    if (file && !exclusive.boolValue) {
        return send_across(from, folder, to, YES);
    }
    int code = send_rename(from.fileSystemRepresentation, to.fileSystemRepresentation);
    return code == 0 ? nil : code == EXDEV ? send_across(from, folder, to, NO) : send_why(code, name, folder);
}

static struct timespec send_born(NSString *path) {
    struct stat st;
    return lstat(path.fileSystemRepresentation, &st) == 0 ? st.st_birthtimespec : (struct timespec){0};
}

static void send_report(NSString *problem, NSString *from, NSString *folder, uint64_t gen) {
    g_send_failed = send_line(@"failed", from, folder, problem, from.stringByDeletingLastPathComponent);
    g_send_failure_seen = NO;
    bc_fail(gen, problem);
}

static void send_finished(NSString *problem, NSString *from, NSString *folder, BOOL undone, struct timespec born, uint64_t gen) {
    NSString *home = from.stringByDeletingLastPathComponent;
    g_send_busy = nil;
    if (undone) {
        g_send_moved = nil;
    }
    if (problem != nil) {
        send_report(problem, from, folder, gen);
    } else if (!undone) {
        g_send_at = [folder stringByAppendingPathComponent:from.lastPathComponent];
        g_send_from = home;
        g_send_born = born;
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
    if (g_send_busy != nil) {
        send_report([NSString stringWithFormat:@"%@ was not moved, because Claret was still moving something else.", from.lastPathComponent], from, folder, g_launch_gen);
        send_tell();
        return 0;
    }
    if (g_send_queue == nil) {
        g_send_queue = dispatch_queue_create("claret.send", DISPATCH_QUEUE_SERIAL);
    }
    uint64_t gen = ++g_launch_gen;
    struct timespec was = g_send_born;
    g_send_failed = nil;
    g_send_busy = send_line(@"busy", from, folder, @"", folder);
    send_tell();
    dispatch_async(g_send_queue, ^{
        @autoreleasepool {
            struct timespec now = send_born(from);
            BOOL other = undo && (now.tv_sec != was.tv_sec || now.tv_nsec != was.tv_nsec);
            NSString *problem = other
                ? [NSString stringWithFormat:@"The %@ that was moved is no longer in %@, so it could not be put back.", from.lastPathComponent, from.stringByDeletingLastPathComponent.lastPathComponent]
                : send_move(from, folder);
            struct timespec born = send_born([folder stringByAppendingPathComponent:from.lastPathComponent]);
            dispatch_async(dispatch_get_main_queue(), ^{
                send_finished(problem, from, folder, undo && (other || problem == nil), born, gen);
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
