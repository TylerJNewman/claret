#import "find.h"

#import <math.h>

enum { BROWSER_ROWS = 8, BROWSER_REQUEST = 3500, BROWSER_COPY = 20000 };

const browser_t BROWSERS[BROWSER_COUNT] = {
    { "chrome", "Chrome", "com.google.Chrome", "Google/Chrome" },
    { "chrome", "Chrome Beta", "com.google.Chrome.beta", "Google/Chrome Beta" },
    { "thorium", "Thorium", "org.chromium.Thorium", "Thorium" },
    { "brave", "Brave", "com.brave.Browser", "BraveSoftware/Brave-Browser" },
    { "edge", "Edge", "com.microsoft.edgemac", "Microsoft Edge" },
    { "vivaldi", "Vivaldi", "com.vivaldi.Vivaldi", "Vivaldi" },
    { "chromium", "Chromium", "org.chromium.Chromium", "Chromium" },
};

@implementation BrowserPage
@end

@implementation BrowserKnown
@end

static NSString *browser_fold(NSString *text) {
    return [text stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
}

static NSString *browser_before(NSString *text, NSString *marks) {
    NSUInteger at = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:marks]].location;
    return at == NSNotFound ? text : [text substringToIndex:at];
}

static NSString *browser_place(NSString *url) {
    NSString *place = browser_before(url, @"?#");
    NSRange scheme = [place rangeOfString:@"://"];
    place = scheme.location == NSNotFound ? place : [place substringFromIndex:NSMaxRange(scheme)];
    place = [place hasPrefix:@"www."] ? [place substringFromIndex:4] : place;
    return place.stringByRemovingPercentEncoding ?: place;
}

static NSString *browser_key(NSString *url) {
    NSString *key = browser_before(url, @"#");
    return [key hasSuffix:@"/"] ? [key substringToIndex:key.length - 1] : key;
}

static BOOL browser_is_web(NSString *url) {
    if (![url hasPrefix:@"https://"] && ![url hasPrefix:@"http://"]) {
        return NO;
    }
    for (NSUInteger i = 0; i < url.length; i++) {
        unichar c = [url characterAtIndex:i];
        if (c <= ' ' || c > '~') {
            return NO;
        }
    }
    return url.length <= BROWSER_REQUEST;
}

BrowserPage *browser_page(browser_kind_t kind, size_t browser, NSString *title, NSString *url) {
    if (![title isKindOfClass:NSString.class] || ![url isKindOfClass:NSString.class] || url.length == 0 || (kind != BROWSER_TAB && !browser_is_web(url))) {
        return nil;
    }
    BrowserPage *page = [BrowserPage new];
    NSString *place = browser_place(url);
    page->kind = kind;
    page->browser = browser;
    page->url = url;
    page->site = browser_before(place, @"/");
    page->title = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0 ? title : place;
    page->match_title = browser_fold(page->title);
    page->match_site = browser_fold(place);
    return page;
}

browser_scope_t browser_scope(NSString *query) {
    NSUInteger end = [query rangeOfString:@" "].location;
    NSString *word = end == NSNotFound ? @"" : [query substringToIndex:end].lowercaseString;
    unsigned every = (1u << BROWSER_COUNT) - 1;
    if ([word isEqualToString:@"tabs"]) {
        return (browser_scope_t){ every, 1u << BROWSER_TAB };
    }
    if ([word isEqualToString:@"bookmarks"]) {
        return (browser_scope_t){ every, 1u << BROWSER_BOOKMARK };
    }
    browser_scope_t scope = { 0, 0 };
    for (size_t i = 0; i < BROWSER_COUNT; i++) {
        if ([word isEqualToString:@(BROWSERS[i].word)]) {
            scope.browsers |= 1u << i;
            scope.kinds = 1u << BROWSER_TAB | 1u << BROWSER_BOOKMARK | 1u << BROWSER_PAGE;
        }
    }
    return scope;
}

NSArray<NSString *> *browser_words(NSString *query) {
    NSMutableArray<NSString *> *words = [[browser_fold(query) componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] mutableCopy];
    [words removeObjectAtIndex:0];
    [words removeObject:@""];
    return words;
}

int64_t browser_frecency(uint64_t visits, uint64_t last, uint64_t now) {
    if (visits == 0) {
        return 0;
    }
    uint64_t days = now > last ? (now - last) / 86400 : 0;
    int64_t recent = days == 0 ? 120 : days <= 2 ? 80 : days <= 6 ? 50 : days <= 29 ? 20 : 0;
    return MIN((int64_t)(log((double)MIN(visits, 1000000u) + 1) * 60) + recent, 400);
}

NSArray<BrowserPage *> *browser_with_visits(NSArray<BrowserPage *> *pages) {
    NSMutableDictionary<NSString *, BrowserPage *> *seen = [NSMutableDictionary dictionary];
    for (BrowserPage *page in pages) {
        if (page->kind == BROWSER_PAGE) {
            NSString *key = browser_key(page->url);
            BrowserPage *old = seen[key];
            if (old == nil || page->visits > old->visits) {
                seen[key] = page;
            }
        }
    }
    for (BrowserPage *page in pages) {
        BrowserPage *visited = page->kind == BROWSER_PAGE ? nil : seen[browser_key(page->url)];
        if (visited != nil) {
            page->visits = visited->visits;
            page->last = visited->last;
        }
    }
    return pages;
}

static int64_t browser_finds(NSString *text, NSString *word, int64_t start, int64_t inside) {
    NSRange left = NSMakeRange(0, text.length);
    int64_t best = -1;
    while (left.length > 0) {
        NSRange at = [text rangeOfString:word options:NSLiteralSearch range:left];
        if (at.location == NSNotFound) {
            break;
        }
        if (at.location == 0 || ![NSCharacterSet.alphanumericCharacterSet characterIsMember:[text characterAtIndex:at.location - 1]]) {
            return start;
        }
        best = word.length > 1 ? inside : best;
        left = NSMakeRange(at.location + 1, text.length - at.location - 1);
    }
    return best;
}

static BOOL browser_site_has(NSString *place, NSString *word) {
    NSUInteger end = [place rangeOfString:@"/" options:NSLiteralSearch].location;
    return [place rangeOfString:word options:NSLiteralSearch range:NSMakeRange(0, MIN(end, place.length))].location != NSNotFound;
}

static int64_t browser_score(BrowserPage *page, NSArray<NSString *> *words, uint64_t now) {
    static const int64_t kinds[] = { 150, 80, 0 };
    BOOL all_shown = YES;
    int64_t total = 0;
    for (NSString *word in words) {
        int64_t in_title = browser_finds(page->match_title, word, 100, 40);
        int64_t found = MAX(in_title, browser_finds(page->match_site, word, 90, 25));
        if (found < 0) {
            return -1;
        }
        all_shown = all_shown && (in_title >= 0 || [page->match_title containsString:word] || browser_site_has(page->match_site, word));
        total += found;
    }
    int64_t match = words.count > 0 ? total * 4 / (int64_t)words.count : kinds[page->kind] * 10;
    int64_t used = browser_frecency(page->visits, page->last, now);
    return match + kinds[page->kind] + (all_shown ? used : used / 10);
}

NSString *browser_request(NSArray<NSString *> *parts) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:parts options:NSJSONWritingWithoutEscapingSlashes error:NULL] encoding:NSUTF8StringEncoding];
}

static NSDictionary *browser_row(BrowserPage *page) {
    static NSString *const icons[] = { @"macwindow", @"bookmark", @"clock" };
    static NSString *const kinds[] = { @"Open tab", @"Bookmark", @"History" };
    NSString *bundle = @(BROWSERS[page->browser].bundle);
    NSMutableDictionary *row = [@{
        @"name": page->title,
        @"detail": [@[ kinds[page->kind], page->site, @(BROWSERS[page->browser].name) ] componentsJoinedByString:@"  ·  "],
        @"icon": icons[page->kind],
        @"run": browser_request(page->kind == BROWSER_TAB ? @[ @"tab", bundle, page->tab ] : @[ @"page", bundle, page->url ]),
    } mutableCopy];
    if (page->url.length <= BROWSER_COPY) {
        row[@"other"] = @{ @"copy": page->url };
    }
    return row;
}

static NSArray<NSDictionary *> *browser_notices(browser_scope_t scope, NSArray<BrowserKnown *> *known, BOOL looking) {
    NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
    for (size_t i = 0; i < BROWSER_COUNT && (scope.kinds & 1u << BROWSER_TAB) != 0; i++) {
        browser_access_t access = (scope.browsers & 1u << i) != 0 ? known[i]->access : BROWSER_CLOSED;
        NSString *name = @(BROWSERS[i].name);
        if (access == BROWSER_NOT_ASKED) {
            [rows addObject:@{ @"name": [NSString stringWithFormat:@"Search %@’s Open Tabs Too", name], @"detail": @"macOS will ask you to allow it, once", @"icon": @"macwindow.badge.plus", @"run": browser_request(@[ @"allow", @(BROWSERS[i].bundle) ]) }];
        } else if (access == BROWSER_REFUSED && !looking) {
            [rows addObject:@{ @"name": [NSString stringWithFormat:@"%@’s Open Tabs Are Off", name], @"detail": @"Allow Browser for Claret (or “run”) under Privacy & Security, Automation", @"icon": @"lock", @"open": @"x-apple.systempreferences:com.apple.preference.security?Privacy_Automation" }];
        }
    }
    return rows;
}

NSArray<NSDictionary *> *browser_rows(NSString *query, NSArray<BrowserKnown *> *known, uint64_t now) {
    browser_scope_t scope = browser_scope(query);
    if (scope.browsers == 0) {
        return @[];
    }
    NSArray<NSString *> *words = browser_words(query);
    NSMutableDictionary<NSString *, BrowserPage *> *best = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *scores = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < BROWSER_COUNT; i++) {
        for (BrowserPage *page in (scope.browsers & 1u << i) != 0 ? known[i]->pages : nil) {
            if ((scope.kinds & 1u << page->kind) == 0 || (words.count == 0 && page->kind == BROWSER_PAGE)) {
                continue;
            }
            int64_t score = browser_score(page, words, now);
            if (score < 0) {
                continue;
            }
            NSString *key = [NSString stringWithFormat:@"%zu %@", i, browser_key(page->url)];
            BrowserPage *old = best[key];
            best[key] = old == nil || page->kind < old->kind ? page : old;
            scores[key] = @(MAX(score, scores[key].longLongValue));
        }
    }
    NSArray<NSString *> *order = [best.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult by = [scores[b] compare:scores[a]];
        return by != NSOrderedSame ? by : [a compare:b];
    }];
    NSArray<NSDictionary *> *notices = browser_notices(scope, known, words.count > 0 && order.count > 0);
    NSUInteger room = BROWSER_ROWS - MIN(notices.count, (NSUInteger)BROWSER_ROWS);
    NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
    NSMutableSet<NSString *> *shown = [NSMutableSet set];
    for (NSString *key in order) {
        BrowserPage *page = best[key];
        NSString *looks = [NSString stringWithFormat:@"%zu %@ %@", page->browser, page->site, page->match_title];
        if (rows.count == room) {
            break;
        }
        if (page->kind == BROWSER_PAGE && [shown containsObject:looks]) {
            continue;
        }
        [shown addObject:looks];
        [rows addObject:browser_row(page)];
    }
    return [rows arrayByAddingObjectsFromArray:notices];
}
