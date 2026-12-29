#import <Foundation/Foundation.h>

@interface TerminalKnown : NSObject
@property(nonatomic, copy) NSSet<NSString *> *installed;
@property(nonatomic, copy) NSSet<NSString *> *no_word;
@property(nonatomic, copy) NSArray<NSString *> *apps;
@property(nonatomic, copy) NSArray<NSArray<NSString *> *> *hosts;
@end

BOOL terminal_clean(NSString *text);
NSArray<NSDictionary *> *terminal_rows(NSString *query, TerminalKnown *known);
