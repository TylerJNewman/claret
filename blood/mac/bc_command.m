#import "mac/bc_internal.h"

#ifndef BC_LATE_SECONDS
#define BC_LATE_SECONDS 5.0
#endif

void bc_failed(uint64_t gen, NSDate *began, NSString *soon, NSString *late) {
    BOOL slow = -began.timeIntervalSinceNow >= BC_LATE_SECONDS;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != g_launch_gen || bc_quitting()) {
            return;
        }
        if (slow || bc_panel_open()) {
            bc_say(late);
        } else {
            bc_fail(gen, soon);
        }
    });
}

int32_t bc_ui_run_shell_cmd(const uint8_t *cmd_ptr, size_t cmd_len) {
    if (cmd_ptr == NULL || cmd_len == 0) {
        return -1;
    }
    @autoreleasepool {
        NSString *script = [[NSString alloc] initWithBytes:cmd_ptr length:cmd_len encoding:NSUTF8StringEncoding];
        if (script == nil || script.length == 0) {
            return -2;
        }
        uint64_t gen = ++g_launch_gen;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                NSTask *task = [[NSTask alloc] init];
                task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
                task.arguments = @[@"-c", script];
                NSFileHandle *devNull = [NSFileHandle fileHandleWithNullDevice];
                task.standardInput = devNull;
                task.standardOutput = devNull;
                task.standardError = devNull;
                NSDate *began = [NSDate date];
                BOOL started = [task launchAndReturnError:NULL];
                if (started) {
                    [task waitUntilExit];
                }
                if (!started || task.terminationStatus != 0) {
                    NSString *allow = [script containsString:@"System Events"] ? @"To do that, allow Claret under Privacy & Security, Automation." : nil;
                    bc_failed(gen, began, allow ?: @"That command did not work.", allow ?: @"A command you started in Claret did not work.");
                }
            }
        });
    }
    return 0;
}
