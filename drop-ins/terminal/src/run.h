#import <Foundation/Foundation.h>

typedef void (^terminal_show_t)(NSString *text, BOOL last);

NSString *terminal_home(void);
void terminal_learn(void);
NSArray<NSString *> *terminal_folders(void);
uint64_t terminal_stops(void);
void terminal_run(NSString *command, uint64_t stops, terminal_show_t show);
void terminal_stop(void);
void terminal_stop_and_wait(double secs);
int terminal_guard_main(const char *session);
