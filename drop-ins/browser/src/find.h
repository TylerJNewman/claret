#import <Foundation/Foundation.h>

typedef enum { BROWSER_TAB, BROWSER_BOOKMARK, BROWSER_PAGE } browser_kind_t;
typedef enum { BROWSER_CLOSED, BROWSER_ALLOWED, BROWSER_NOT_ASKED, BROWSER_REFUSED } browser_access_t;

typedef struct {
    char word[12];
    char name[16];
    char bundle[28];
    char folder[32];
} browser_t;

enum { BROWSER_COUNT = 7 };
extern const browser_t BROWSERS[BROWSER_COUNT];

@interface BrowserPage : NSObject {
@public
    browser_kind_t kind;
    size_t browser;
    NSString *title, *url, *site, *match_title, *match_site, *tab;
    uint64_t visits, last;
}
@end

@interface BrowserKnown : NSObject {
@public
    browser_access_t access;
    NSArray<BrowserPage *> *pages;
}
@end

typedef struct {
    unsigned browsers, kinds;
} browser_scope_t;

BrowserPage *browser_page(browser_kind_t kind, size_t browser, NSString *title, NSString *url);
browser_scope_t browser_scope(NSString *query);
NSArray<NSString *> *browser_words(NSString *query);
int64_t browser_frecency(uint64_t visits, uint64_t last, uint64_t now);
NSArray<BrowserPage *> *browser_with_visits(NSArray<BrowserPage *> *pages);
NSArray<NSDictionary *> *browser_rows(NSString *query, NSArray<BrowserKnown *> *known, uint64_t now);
NSString *browser_request(NSArray<NSString *> *parts);
