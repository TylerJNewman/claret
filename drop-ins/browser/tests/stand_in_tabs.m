#import "../src/tabs.h"

static NSString *stand_in_path(NSString *name) {
    return [@(getenv("HOME")) stringByAppendingPathComponent:name];
}

browser_access_t browser_access(size_t browser, BOOL ask) {
    if (browser != 0) {
        return BROWSER_CLOSED;
    }
    if ([NSFileManager.defaultManager fileExistsAtPath:stand_in_path(@"slow")]) {
        [NSThread sleepForTimeInterval:3];
    }
    if (ask) {
        [@"" writeToFile:stand_in_path(@"allowed") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    return [NSFileManager.defaultManager fileExistsAtPath:stand_in_path(@"allowed")] ? BROWSER_ALLOWED : BROWSER_NOT_ASKED;
}

NSArray<BrowserPage *> *browser_tabs(size_t browser) {
    NSString *all = [NSString stringWithContentsOfFile:stand_in_path(@"tabs") encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray<BrowserPage *> *pages = [NSMutableArray array];
    for (NSString *line in [all componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *p = [line componentsSeparatedByString:@"\t"];
        BrowserPage *page = p.count == 3 ? browser_page(BROWSER_TAB, browser, p[1], p[2]) : nil;
        if (page != nil) {
            page->tab = p[0];
            [pages addObject:page];
        }
    }
    return pages;
}

static NSString *stand_in_note(NSString *what) {
    [what writeToFile:stand_in_path(@"opened") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return nil;
}

NSString *browser_switch(size_t browser, NSString *tab) {
    return [tab hasSuffix:@"gone"] ? @"That tab is not open any more, or it moved to another window." : stand_in_note([NSString stringWithFormat:@"%s switch %@", BROWSERS[browser].name, tab]);
}

NSString *browser_open(size_t browser, NSString *url) {
    return stand_in_note([NSString stringWithFormat:@"%s open %@", BROWSERS[browser].name, url]);
}
