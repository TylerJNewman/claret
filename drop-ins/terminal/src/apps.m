#import "apps.h"

#import "rules.h"
#import "run.h"

#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>

typedef struct {
    char name[10];
    char bundle[24];
} terminal_app_t;

static const terminal_app_t TERMINAL_APPS[] = {
    { "Rex", "com.superlogical.rex" },
    { "Ghostty", "com.mitchellh.ghostty" },
    { "Terminal", "com.apple.Terminal" },
};

static OSStatus terminal_send(size_t app, AEEventClass kind, AEEventID id, AESendMode mode, long secs, AEDesc *reply, const char *shape, ...) {
    AppleEvent event = { typeNull, NULL };
    const char *to = TERMINAL_APPS[app].bundle;
    va_list data;
    va_start(data, shape);
    OSStatus bad = vAEBuildAppleEvent(kind, id, typeApplicationBundleID, to, (Size)strlen(to), kAutoGenerateReturnID, kAnyTransactionID, &event, NULL, shape, data);
    va_end(data);
    if (bad == noErr) {
        bad = AESendMessage(&event, reply, mode, secs * 60);
    }
    AEDisposeDesc(&event);
    return bad;
}

static NSAppleEventDescriptor *terminal_every_host(OSType property) {
    AEDesc reply = { typeNull, NULL }, list = { typeNull, NULL };
    if (terminal_send(0, kAECoreSuite, kAEGetData, kAEWaitReply | kAENeverInteract, 2, &reply, "'----':obj{want:type(prop),form:enum(prop),seld:type(@),from:obj{want:type(RxHs),form:enum(indx),seld:abso('all '),from:null()}}", property) == noErr) {
        AEGetParamDesc(&reply, keyDirectObject, typeWildCard, &list);
    }
    AEDisposeDesc(&reply);
    return [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&list];
}

static BOOL terminal_is_open(const terminal_app_t *app) {
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:@(app->bundle)].count > 0;
}

static OSStatus terminal_may(const terminal_app_t *app, BOOL ask) {
    AEDesc to = { typeNull, NULL };
    AECreateDesc(typeApplicationBundleID, app->bundle, (Size)strlen(app->bundle), &to);
    OSStatus may = AEDeterminePermissionToAutomateTarget(&to, typeWildCard, typeWildCard, ask);
    AEDisposeDesc(&to);
    return may;
}

NSArray<NSString *> *terminal_apps(void) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(TERMINAL_APPS) / sizeof(TERMINAL_APPS[0]); i++) {
        BOOL here = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@(TERMINAL_APPS[i].bundle)] != nil;
        if (here && (i < 2 || out.count == 0)) {
            [out addObject:@(TERMINAL_APPS[i].name)];
        }
    }
    return out;
}

NSArray<NSArray<NSString *> *> *terminal_hosts(void) {
    const terminal_app_t *rex = &TERMINAL_APPS[0];
    NSMutableArray<NSArray<NSString *> *> *out = [NSMutableArray array];
    if (!terminal_is_open(rex) || terminal_may(rex, NO) != noErr) {
        return out;
    }
    NSAppleEventDescriptor *ids = terminal_every_host('ID  '), *names = terminal_every_host('pnam');
    for (NSInteger i = 1; i <= ids.numberOfItems && ids.numberOfItems == names.numberOfItems; i++) {
        NSString *id = [ids descriptorAtIndex:i].stringValue, *name = [names descriptorAtIndex:i].stringValue;
        if (id.length > 0 && name.length > 0 && terminal_clean(id) && terminal_clean(name) && ![name containsString:@"/"] && ![@[ @"Local", @"This Mac" ] containsObject:name]) {
            [out addObject:@[ id, name ]];
        }
    }
    return out;
}

static NSString *terminal_line(size_t app, NSString *command) {
    return app == 0 ? [NSString stringWithFormat:@"trap : INT\n%@\nexec \"$SHELL\" -l", command] : app == 1 ? [command stringByAppendingString:@"\n"] : command;
}

static OSStatus terminal_order(size_t app, NSString *host, NSString *command, AEDesc *reply) {
    NSData *what = [terminal_line(app, command) dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    NSData *where = [host.length > 0 ? host : terminal_home() dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    Size a = (Size)what.length, b = (Size)where.length;
    if (app == 0) {
        return terminal_send(app, 'RexS', 'NewS', kAEWaitReply, 30, reply, host.length > 0 ? "RxRn:utxt(@),RxOn:obj{want:type(RxHs),form:enum('ID  '),seld:utxt(@),from:null()}" : "RxRn:utxt(@),RxAt:utxt(@)", a, what.bytes, b, where.bytes);
    }
    if (app == 1) {
        return terminal_send(app, 'Ghst', 'NWin', kAEWaitReply, 30, reply, "GNwS:{GScD:utxt(@),GScI:utxt(@)}", b, where.bytes, a, what.bytes);
    }
    return terminal_send(app, kAECoreSuite, kAEDoScript, kAEWaitReply, 30, reply, "'----':utxt(@)", a, what.bytes);
}

NSString *terminal_open(NSString *app, NSString *host, NSString *command) {
    size_t at = 0, count = sizeof(TERMINAL_APPS) / sizeof(TERMINAL_APPS[0]);
    while (at < count && ![app isEqualToString:@(TERMINAL_APPS[at].name)]) {
        at++;
    }
    if (at == count) {
        return @"That app is not one Claret can open a command in. Nothing was run.";
    }
    if (host.length > 0 && at != 0) {
        return @"A saved host only opens in Rex. Nothing was run.";
    }
    const terminal_app_t *to = &TERMINAL_APPS[at];
    NSURL *url = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@(to->bundle)];
    if (!terminal_is_open(to) && url != nil) {
        dispatch_semaphore_t up = dispatch_semaphore_create(0);
        [[NSWorkspace sharedWorkspace] openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:^(NSRunningApplication *opened, NSError *error) {
            (void)opened;
            (void)error;
            dispatch_semaphore_signal(up);
        }];
        dispatch_semaphore_wait(up, dispatch_time(DISPATCH_TIME_NOW, 20 * (int64_t)NSEC_PER_SEC));
    }
    AEDesc reply = { typeNull, NULL };
    SInt32 refused = 0;
    OSStatus bad = terminal_may(to, YES);
    if (bad != errAEEventNotPermitted) {
        bad = terminal_order(at, host, command, &reply);
    }
    AEGetParamPtr(&reply, keyErrorNumber, typeSInt32, NULL, &refused, sizeof refused, NULL);
    AEDisposeDesc(&reply);
    if (bad == errAEEventNotPermitted) {
        return @"To do that, allow Terminal for Claret (or “run”) under Privacy & Security, Automation.";
    }
    if (bad == errAETimeout || bad == connectionInvalid) {
        return [NSString stringWithFormat:@"%s did not answer. Check it before you try again.", to->name];
    }
    if (bad != noErr || refused != 0) {
        return [NSString stringWithFormat:@"%s did not open that command.", to->name];
    }
    terminal_send(at, kAEMiscStandards, kAEActivate, kAENoReply, 5, &reply, "");
    return nil;
}
