#import <Foundation/Foundation.h>

NSArray<NSString *> *terminal_apps(void);
NSArray<NSArray<NSString *> *> *terminal_hosts(void);
NSString *terminal_open(NSString *app, NSString *host, NSString *command);
