#import "saved.h"

#import <sqlite3.h>
#import <unistd.h>

enum { BROWSER_HISTORY = 10000 };

NSString *browser_folder(size_t browser) {
    const char *home = getenv("HOME");
    return [NSString stringWithFormat:@"%@/Library/Application Support/%s", home != NULL ? @(home) : NSHomeDirectory(), BROWSERS[browser].folder];
}

static void browser_add_bookmarks(NSDictionary *node, size_t browser, NSMutableArray<BrowserPage *> *pages, int depth) {
    if (![node isKindOfClass:NSDictionary.class] || depth > 50) {
        return;
    }
    if ([node[@"type"] isEqual:@"url"]) {
        BrowserPage *page = browser_page(BROWSER_BOOKMARK, browser, node[@"name"], node[@"url"]);
        if (page != nil) {
            [pages addObject:page];
        }
        return;
    }
    NSArray *children = node[@"children"];
    for (NSDictionary *child in [children isKindOfClass:NSArray.class] ? children : nil) {
        browser_add_bookmarks(child, browser, pages, depth + 1);
    }
}

static NSArray<BrowserPage *> *browser_bookmarks(NSString *file, size_t browser) {
    NSMutableArray<BrowserPage *> *pages = [NSMutableArray array];
    NSData *data = [NSData dataWithContentsOfFile:file];
    NSDictionary *all = data == nil ? nil : [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSDictionary *roots = [all isKindOfClass:NSDictionary.class] ? all[@"roots"] : nil;
    for (NSDictionary *root in [roots isKindOfClass:NSDictionary.class] ? roots.allValues : nil) {
        browser_add_bookmarks(root, browser, pages, 0);
    }
    return pages;
}

static NSString *browser_column(sqlite3_stmt *rows, int at) {
    const unsigned char *text = sqlite3_column_text(rows, at);
    return text == NULL ? @"" : [NSString stringWithUTF8String:(const char *)text] ?: @"";
}

static BOOL browser_read_history(NSString *file, size_t browser, NSMutableArray<BrowserPage *> *pages) {
    NSString *path = [file stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    sqlite3 *db = NULL;
    sqlite3_stmt *rows = NULL;
    int got = sqlite3_open_v2([NSString stringWithFormat:@"file:%@?immutable=1", path].UTF8String, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, NULL);
    if (got == SQLITE_OK) {
        got = sqlite3_prepare_v2(db, "SELECT url, title, visit_count, last_visit_time / 1000000 - 11644473600 FROM urls WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT ?", -1, &rows, NULL);
    }
    if (got == SQLITE_OK) {
        sqlite3_bind_int(rows, 1, BROWSER_HISTORY);
        while ((got = sqlite3_step(rows)) == SQLITE_ROW) {
            @autoreleasepool {
                BrowserPage *page = browser_page(BROWSER_PAGE, browser, browser_column(rows, 1), browser_column(rows, 0));
                if (page != nil) {
                    page->visits = (uint64_t)MAX(sqlite3_column_int64(rows, 2), 0);
                    page->last = (uint64_t)MAX(sqlite3_column_int64(rows, 3), 0);
                    [pages addObject:page];
                }
            }
        }
    }
    sqlite3_finalize(rows);
    sqlite3_close(db);
    return got == SQLITE_DONE;
}

static NSArray<BrowserPage *> *browser_history(NSString *file, size_t browser) {
    NSMutableArray<BrowserPage *> *pages = [NSMutableArray array];
    for (int turn = 0; turn < 2 && access(file.fileSystemRepresentation, R_OK) == 0; turn++) {
        NSMutableArray<BrowserPage *> *now = [NSMutableArray array];
        BOOL whole = browser_read_history(file, browser, now);
        pages = whole || now.count > pages.count ? now : pages;
        if (whole) {
            break;
        }
    }
    return pages;
}

NSArray<BrowserPage *> *browser_saved(size_t browser) {
    NSString *folder = browser_folder(browser);
    NSMutableArray<BrowserPage *> *pages = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL]) {
        if ([name isEqualToString:@"Default"] || [name hasPrefix:@"Profile "]) {
            NSString *profile = [folder stringByAppendingPathComponent:name];
            [pages addObjectsFromArray:browser_bookmarks([profile stringByAppendingPathComponent:@"Bookmarks"], browser)];
            [pages addObjectsFromArray:browser_bookmarks([profile stringByAppendingPathComponent:@"AccountBookmarks"], browser)];
            [pages addObjectsFromArray:browser_history([profile stringByAppendingPathComponent:@"History"], browser)];
        }
    }
    return pages;
}
