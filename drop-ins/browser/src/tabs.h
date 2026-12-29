#import "find.h"

browser_access_t browser_access(size_t browser, BOOL ask);
NSArray<BrowserPage *> *browser_tabs(size_t browser);
NSString *browser_switch(size_t browser, NSString *tab);
NSString *browser_open(size_t browser, NSString *url);
