#import "names.h"

#import <dirent.h>
#import <sys/stat.h>

NSSet<NSString *> *terminal_names(NSArray<NSString *> *folders) {
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (NSString *folder in folders) {
        DIR *dir = [folder hasPrefix:@"/"] ? opendir(folder.fileSystemRepresentation) : NULL;
        for (struct dirent *e; dir != NULL && (e = readdir(dir)) != NULL;) {
            struct stat st;
            if (fstatat(dirfd(dir), e->d_name, &st, 0) == 0 && S_ISREG(st.st_mode) && (st.st_mode & 0111) != 0) {
                NSString *name = @(e->d_name);
                if (name != nil) {
                    [names addObject:name];
                }
            }
        }
        if (dir != NULL) {
            closedir(dir);
        }
    }
    return names;
}

NSSet<NSString *> *terminal_no_words(NSSet<NSString *> *names, NSString *dictionary) {
    if (dictionary.length == 0) {
        return [NSSet set];
    }
    NSMutableSet<NSString *> *ours = [NSMutableSet set], *ordinary = [NSMutableSet set];
    for (NSString *name in names) {
        [ours addObject:name.lowercaseString];
    }
    [dictionary enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        (void)stop;
        NSString *word = line.lowercaseString;
        if ([ours containsObject:word]) {
            [ordinary addObject:word];
        }
    }];
    return [names objectsPassingTest:^(NSString *name, BOOL *stop) {
        (void)stop;
        return (BOOL)![ordinary containsObject:name.lowercaseString];
    }];
}
