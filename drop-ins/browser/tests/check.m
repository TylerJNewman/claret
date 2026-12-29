#import "../src/find.m"
#import "../src/saved.m"

static int g_failed = 0, g_checked = 0;

static void check_at(BOOL ok, int line, NSString *what) {
    g_checked++;
    if (!ok) {
        g_failed++;
        printf("FAILED line %d: %s\n", line, what.UTF8String);
    }
}
#define CHECK(ok) check_at((ok), __LINE__, @#ok)

enum { CHROME = 0, THORIUM = 2, NOW = 1800000000, DAY = 86400 };

static BrowserPage *made(browser_kind_t kind, size_t browser, NSString *title, NSString *url, uint64_t visits, uint64_t days) {
    BrowserPage *page = browser_page(kind, browser, title, url);
    if (page != nil) {
        page->visits = visits;
        page->last = NOW - days * DAY;
        page->tab = kind == BROWSER_TAB ? @"1 2 3" : nil;
    }
    return page;
}

static NSArray<BrowserKnown *> *known_of(NSArray<BrowserPage *> *pages, browser_access_t access) {
    NSMutableArray *all = [NSMutableArray array];
    for (size_t i = 0; i < BROWSER_COUNT; i++) {
        BrowserKnown *known = [BrowserKnown new];
        known->access = i == CHROME ? access : BROWSER_CLOSED;
        known->pages = [pages filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(BrowserPage *page, id bindings) {
            (void)bindings;
            return page->browser == i;
        }]];
        [all addObject:known];
    }
    return all;
}

static NSArray<NSString *> *names_of(NSString *query, NSArray<BrowserKnown *> *known) {
    return [browser_rows(query, known, NOW) valueForKey:@"name"];
}

static void check_scope(void) {
    for (NSString *quiet in @[ @"", @"chrome", @"thorium", @"tabs", @"bookmarks", @"chromes x", @"my chrome x", @"tab x", @"notes chrome ", @" chrome x", @"google x" ]) {
        CHECK(browser_scope(quiet).browsers == 0);
        CHECK(names_of(quiet, known_of(@[ made(BROWSER_TAB, CHROME, @"x", @"https://x.com/", 1, 0) ], BROWSER_NOT_ASKED)).count == 0);
    }
    CHECK(browser_scope(@"chrome ").browsers == 3u && browser_scope(@"Chrome x").browsers == 3u);
    CHECK(browser_scope(@"thorium x").browsers == 1u << THORIUM);
    CHECK(browser_scope(@"tabs x").kinds == 1u << BROWSER_TAB && browser_scope(@"tabs x").browsers == (1u << BROWSER_COUNT) - 1);
    CHECK(browser_scope(@"bookmarks x").kinds == 1u << BROWSER_BOOKMARK);
    CHECK([browser_words(@"chrome  Résumé  B ") isEqualToArray:(@[ @"resume", @"b" ])]);
}

static void check_frecency(void) {
    CHECK(browser_frecency(0, NOW, NOW) == 0);
    CHECK(browser_frecency(1, NOW, NOW) == 161);
    CHECK(browser_frecency(1, NOW - 2 * DAY, NOW) == 121);
    CHECK(browser_frecency(1, NOW - 6 * DAY, NOW) == 91);
    CHECK(browser_frecency(1, NOW - 29 * DAY, NOW) == 61);
    CHECK(browser_frecency(1, NOW - 30 * DAY, NOW) == 41);
    CHECK(browser_frecency(1000000, NOW + 5, NOW) == 400);
}

static void check_pages(void) {
    CHECK(made(BROWSER_BOOKMARK, 0, @"x", @"javascript:alert(1)", 0, 0) == nil);
    CHECK(made(BROWSER_BOOKMARK, 0, @"x", @"file:///etc/passwd", 0, 0) == nil);
    CHECK(made(BROWSER_PAGE, 0, @"x", @"https://x.com/a b", 0, 0) == nil);
    CHECK(made(BROWSER_PAGE, 0, @"x", @"https://x.com/\n", 0, 0) == nil);
    CHECK(made(BROWSER_PAGE, 0, @"x", [@"https://x.com/" stringByPaddingToLength:4000 withString:@"a" startingAtIndex:0], 0, 0) == nil);
    CHECK(made(BROWSER_TAB, 0, @"Settings", @"chrome://settings/", 0, 0) != nil);
    CHECK(browser_page(BROWSER_TAB, 0, (id)@5, @"https://x.com") == nil && browser_page(BROWSER_TAB, 0, @"x", nil) == nil);
    BrowserPage *page = made(BROWSER_PAGE, 0, @" ", @"https://www.x.com/caf%C3%A9?token=secret#y", 0, 0);
    CHECK([page->title isEqual:@"x.com/café"] && [page->site isEqual:@"x.com"] && [page->match_site isEqual:@"x.com/cafe"]);
    CHECK(names_of(@"chrome secret", known_of(@[ page ], BROWSER_ALLOWED)).count == 0);
}

static void check_order(void) {
    NSArray *pages = browser_with_visits(@[
        made(BROWSER_TAB, CHROME, @"Budget – Sheets", @"https://docs.google.com/spreadsheets/1#gid=0", 0, 0),
        made(BROWSER_TAB, CHROME, @"Team budget notes", @"https://notion.so/budget", 0, 0),
        made(BROWSER_BOOKMARK, CHROME, @"Budget rules", @"https://intranet.example/budget", 0, 0),
        made(BROWSER_BOOKMARK, CHROME, @"Old budget rules", @"https://intranet.example/old", 0, 0),
        made(BROWSER_PAGE, CHROME, @"Budget – Sheets", @"https://docs.google.com/spreadsheets/1", 90, 0),
        made(BROWSER_PAGE, CHROME, @"Budget rules", @"https://intranet.example/budget/", 40, 1),
        made(BROWSER_PAGE, CHROME, @"budget airlines", @"https://search.example/a", 2, 20),
        made(BROWSER_PAGE, CHROME, @"budget airlines", @"https://search.example/b", 1, 20),
        made(BROWSER_PAGE, THORIUM, @"Budget in Thorium", @"https://thorium.example/", 300, 0),
        made(BROWSER_TAB, THORIUM, @"Thorium tab", @"https://thorium.example/tab", 0, 0),
    ]);
    NSArray *known = known_of(pages, BROWSER_ALLOWED);
    NSArray *got = names_of(@"chrome budget", known);
    CHECK([got isEqualToArray:(@[ @"Budget – Sheets", @"Budget rules", @"Team budget notes", @"budget airlines", @"Old budget rules" ])] || (printf("%s\n", got.description.UTF8String), NO));
    NSDictionary *first = browser_rows(@"chrome sheets budget", known, NOW).firstObject;
    CHECK([first[@"run"] isEqual:@"[\"tab\",\"com.google.Chrome\",\"1 2 3\"]"] && [first[@"icon"] isEqual:@"macwindow"]);
    CHECK([first[@"detail"] isEqual:@"Open tab  ·  docs.google.com  ·  Chrome"]);
    CHECK([first[@"other"] isEqual:@{ @"copy": @"https://docs.google.com/spreadsheets/1#gid=0" }]);
    CHECK([names_of(@"chrome ", known) isEqualToArray:(@[ @"Budget – Sheets", @"Team budget notes", @"Budget rules", @"Old budget rules" ])]);
    CHECK([names_of(@"thorium budget", known) isEqualToArray:@[ @"Budget in Thorium" ]]);
    CHECK([names_of(@"tabs t", known) isEqualToArray:(@[ @"Thorium tab", @"Team budget notes" ])] || [names_of(@"tabs t", known) isEqualToArray:(@[ @"Team budget notes", @"Thorium tab" ])]);
    CHECK([names_of(@"bookmarks ", known) isEqualToArray:(@[ @"Budget rules", @"Old budget rules" ])]);
    CHECK(names_of(@"chrome budget zebra", known).count == 0);
    CHECK([browser_rows(@"chrome airlines", known, NOW).firstObject[@"run"] isEqual:@"[\"page\",\"com.google.Chrome\",\"https://search.example/a\"]"]);
}

static void check_unseen_address(void) {
    BrowserPage *named = made(BROWSER_PAGE, CHROME, @"Copper", @"https://crm.example/", 1, 30);
    BrowserPage *busy = made(BROWSER_PAGE, CHROME, @"Inbox", @"https://mail.example/company/1", 1000000, 0);
    BrowserPage *quiet = made(BROWSER_PAGE, CHROME, @"Drafts", @"https://mail.example/company/2", 1, 30);
    NSArray *known = known_of(@[ quiet, busy, named ], BROWSER_ALLOWED);
    CHECK([names_of(@"chrome co", known) isEqualToArray:(@[ @"Copper", @"Inbox", @"Drafts" ])]);
    CHECK([names_of(@"chrome company", known) isEqualToArray:(@[ @"Inbox", @"Drafts" ])]);
    CHECK([names_of(@"chrome crm", known) isEqualToArray:@[ @"Copper" ]]);
    BrowserPage *inside = made(BROWSER_PAGE, CHROME, @"Inbox", @"https://mail.example/b", 1000000, 0);
    BrowserPage *start = made(BROWSER_PAGE, CHROME, @"Other", @"https://site.example/b", 1000, 0);
    CHECK([names_of(@"chrome b", known_of(@[ start, inside ], BROWSER_ALLOWED)) isEqualToArray:(@[ @"Inbox", @"Other" ])]);
}

static void check_kinds(void) {
    BrowserPage *tab = made(BROWSER_TAB, CHROME, @"Inbox (3)", @"https://mail.example/", 0, 0);
    BrowserPage *mark = made(BROWSER_BOOKMARK, CHROME, @"Mail", @"https://mail.example", 0, 0);
    NSArray *rows = browser_rows(@"chrome mail", known_of(@[ mark, tab ], BROWSER_ALLOWED), NOW);
    CHECK(rows.count == 1 && [rows[0][@"icon"] isEqual:@"macwindow"]);
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i < 30; i++) {
        [many addObject:made(BROWSER_TAB, CHROME, [NSString stringWithFormat:@"Tab %d", i], [NSString stringWithFormat:@"https://x.com/%d", i], 0, 0)];
    }
    CHECK(names_of(@"chrome tab", known_of(many, BROWSER_ALLOWED)).count == 8);
    NSArray *asking = names_of(@"chrome tab", known_of(many, BROWSER_NOT_ASKED));
    CHECK(asking.count == 8 && [asking.lastObject isEqual:@"Search Chrome’s Open Tabs Too"]);
    CHECK([names_of(@"tabs x", known_of(@[], BROWSER_NOT_ASKED)) isEqualToArray:@[ @"Search Chrome’s Open Tabs Too" ]]);
    CHECK(names_of(@"bookmarks x", known_of(@[], BROWSER_NOT_ASKED)).count == 0);
    CHECK([names_of(@"chrome mail", known_of(@[ mark ], BROWSER_REFUSED)) isEqualToArray:@[ @"Mail" ]]);
    CHECK([names_of(@"chrome ", known_of(@[ mark ], BROWSER_REFUSED)) isEqualToArray:(@[ @"Mail", @"Chrome’s Open Tabs Are Off" ])]);
    CHECK(names_of(@"chrome x", known_of(@[], BROWSER_CLOSED)).count == 0);
}

int main(void) {
    @autoreleasepool {
        check_scope();
        check_frecency();
        check_pages();
        check_order();
        check_unseen_address();
        check_kinds();
        printf("%d of %d checks passed\n", g_checked - g_failed, g_checked);
        return g_failed > 0;
    }
}
