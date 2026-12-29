#ifndef CLARET_INTERNAL_H
#define CLARET_INTERNAL_H

#import "mac/claret_abi.h"

#import "mac/bc_cartridge.h"

#ifndef O_NOFOLLOW_ANY
#define O_NOFOLLOW_ANY 0x20000000
#endif

typedef struct {
    uint8_t *data;
    size_t len;
    size_t cap;
} bc_blob_t;

extern atomic_int g_should_stop;
extern volatile int g_files_ready_flag;
extern volatile int g_recent_ready_flag;
extern volatile int g_apps_refresh_flag;
extern pid_t g_prev_pid;
extern uint64_t g_launch_gen;
extern BOOL g_cartridge_answer;

extern pthread_mutex_t g_files_mu;
extern dispatch_group_t g_files_group;

void bc_cartridge_event(void);
void bc_cartridge_put(NSString *id, NSString *news, BOOL answer);
int32_t bc_dropin_start(NSString *id, NSString *request);
void bc_dropin_page_stop(void);
NSString *bc_text(const uint8_t *ptr, size_t len);
void bc_dropins_shutdown(void);
void bc_wake_if_deferred_ready(void);
void bc_hide_app_if_panel_hidden(void);
BOOL bc_panel_open(void);
void bc_say(NSString *words);
void bc_failed(uint64_t gen, NSDate *began, NSString *soon, NSString *late);
void bc_guard_only_copy(BOOL tell);
void bc_guard_start(void);
void bc_guard_stop(void);
int bc_blob_reserve(bc_blob_t *b, size_t extra);

void bc_actions_shutdown(void);
BOOL bc_ql_accepts_panel(id panel);
void bc_ql_begin_panel(id panel);
void bc_ql_end_panel(id panel);
void bc_ql_close_if_visible(void);
void bc_ql_handle_resign_active(void);
extern const char *const BC_APP_DIRS[];
int bc_apps_refresh_names(const char *home);
void bc_apps_track_start(void);
void bc_apps_shutdown(void);
void bc_walker_shutdown(void);
void bc_frecency_shutdown(void);

#endif
