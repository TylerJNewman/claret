#import "mac/bc_cartridge.h"

static const float QUIT_ANSWER_SECS = 1.0f;

static BOOL quit_is_stuck(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, QUIT_ANSWER_SECS);
    CFTypeRef role = NULL;
    uint64_t began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    AXError err = AXUIElementCopyAttributeValue(app, kAXRoleAttribute, &role);
    double took = (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began) / 1e9;
    if (role != NULL) {
        CFRelease(role);
    }
    CFRelease(app);
    return err == kAXErrorCannotComplete && took >= QUIT_ANSWER_SECS * 0.9;
}

static NSString *quit_list(NSArray<NSRunningApplication *> *apps, const BOOL *stuck) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [apps enumerateObjectsUsingBlock:^(NSRunningApplication *app, NSUInteger i, BOOL *stop) {
        (void)stop;
        [lines addObject:[NSString stringWithFormat:@"%d\t%d\t%@\t%@", app.processIdentifier, stuck != NULL && stuck[i], app.bundleURL.path, app.localizedName]];
    }];
    return [lines componentsJoinedByString:@"\n"];
}

static int32_t quit_look(void) {
    NSMutableArray<NSRunningApplication *> *apps = [NSMutableArray array];
    for (NSRunningApplication *app in [NSWorkspace sharedWorkspace].runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular && app.bundleURL != nil && app.localizedName != nil && app.processIdentifier != getpid() && ![app.bundleIdentifier isEqualToString:@"com.apple.finder"]) {
            [apps addObject:app];
        }
    }
    if (!AXIsProcessTrusted() || apps.count == 0) {
        bc_cartridge_news("quit", quit_list(apps, NULL));
        return 0;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL *stuck = calloc(apps.count, sizeof(BOOL));
        if (stuck == NULL) {
            return;
        }
        bc_cartridge_news("quit", quit_list(apps, stuck));
        dispatch_apply(apps.count, DISPATCH_APPLY_AUTO, ^(size_t i) {
            stuck[i] = quit_is_stuck(apps[i].processIdentifier);
        });
        bc_cartridge_news("quit", quit_list(apps, stuck));
        free(stuck);
    });
    return 0;
}

static int32_t quit_start(NSString *request) {
    if ([request isEqualToString:@"on"]) {
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ (__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES });
        return quit_look();
    }
    if (request.length == 0) {
        return quit_look();
    }
    NSArray<NSString *> *parts = [request componentsSeparatedByString:@" "];
    if (parts.count < 3) {
        return 0;
    }
    NSString *path = [[parts subarrayWithRange:NSMakeRange(2, parts.count - 2)] componentsJoinedByString:@" "];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:parts[1].intValue];
    if (app == nil || ![app.bundleURL.path isEqualToString:path]) {
        return 0;
    }
    BOOL force = [parts[0] isEqualToString:@"force"];
    uint64_t gen = ++g_launch_gen;
    NSString *still = [NSString stringWithFormat:@"%@ is still open.", app.localizedName];
    if (!(force ? [app forceTerminate] : [app terminate])) {
        bc_fail(gen, still);
    } else if (force) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (!app.terminated) {
                bc_fail(gen, still);
            }
        });
    }
    return 0;
}

__attribute__((constructor)) static void quit_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "quit", .start = quit_start });
}
