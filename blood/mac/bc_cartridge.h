#ifndef CLARET_CARTRIDGE_H
#define CLARET_CARTRIDGE_H

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#import <dirent.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <pthread.h>
#import <signal.h>
#import <stdatomic.h>
#import <string.h>
#import <strings.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <unistd.h>

typedef struct {
    const char *name;
    int32_t (*start)(NSString *request);
    void (*stop)(void);
    BOOL at_launch;
} bc_cartridge_t;

typedef struct {
    NSPanel *window;
    NSTextField *label;
    NSColor *accent;
    NSColor *quiet;
} bc_card_t;

void bc_cartridge_add(bc_cartridge_t cartridge);
void bc_cartridge_news(const char *name, NSString *news);
void bc_cartridge_answer(const char *name, NSString *news);
NSString *bc_screen_refusal(BOOL allowed);
void bc_page_put(NSString *text);
extern _Atomic BOOL g_page_busy, g_page_fixed;

uint64_t bc_begin(void);
uint64_t bc_turn(void);
void bc_fail(uint64_t gen, NSString *message);
BOOL bc_quitting(void);

bc_card_t bc_card(CGFloat width, CGFloat height);
void bc_announce(NSWindow *from, NSString *words);
void bc_files_changed(void);
BOOL bc_can_paste(void);
int32_t bc_paste_text(NSString *text);
int bc_write_file_atomic(
    const char *path,
    const uint8_t *hdr,
    size_t hdr_len,
    const uint8_t *body,
    size_t body_len
);

#endif
