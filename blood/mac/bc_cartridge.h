#ifndef CLARET_CARTRIDGE_H
#define CLARET_CARTRIDGE_H

#import "mac/bc_internal.h"

typedef struct {
    const char *name;
    int32_t (*start)(NSString *request);
    void (*stop)(void);
    BOOL at_launch;
} bc_cartridge_t;

void bc_cartridge_add(bc_cartridge_t cartridge);
void bc_cartridge_news(const char *name, NSString *news);
void bc_page_put(NSString *text);
void bc_cartridge_event(void);
void bc_cartridge_answer(const char *name, NSString *news);
NSString *bc_screen_refusal(BOOL allowed);
BOOL bc_can_paste(void);
int32_t bc_paste_text(NSString *text);

#endif
