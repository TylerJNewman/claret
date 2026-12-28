#import "mac/bc_internal.h"

#ifndef BC_LATE_SECONDS
#define BC_LATE_SECONDS 5.0
#endif

static void bc_command_failed(uint64_t gen, NSDate *began, NSString *script) {
    BOOL late = -began.timeIntervalSinceNow >= BC_LATE_SECONDS;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != g_launch_gen || bc_quitting()) {
            return;
        }
        BOOL say = late || bc_panel_open();
        NSString *words = [script containsString:@"System Events"] ? @"To do that, allow Claret under Privacy & Security, Automation."
            : say ? @"A command you started in Claret did not work."
                  : @"That command did not work.";
        if (say) {
            bc_say(words);
        } else {
            bc_fail(gen, words);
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
                    bc_command_failed(gen, began, script);
                }
            }
        });
    }
    return 0;
}
