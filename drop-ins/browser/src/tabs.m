#import "tabs.h"

#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <unistd.h>

#define BROWSER_WINDOW "obj{want:type(cwin),form:enum('ID  '),seld:utxt(@),from:null()}"

static OSStatus browser_send(pid_t pid, AEEventClass kind, AEEventID id, AEDesc *reply, const char *shape, ...) {
    AppleEvent event = { typeNull, NULL };
    va_list data;
    va_start(data, shape);
    OSStatus bad = vAEBuildAppleEvent(kind, id, typeKernelProcessID, &pid, sizeof pid, kAutoGenerateReturnID, kAnyTransactionID, &event, NULL, shape, data);
    va_end(data);
    if (bad == noErr) {
        bad = AESendMessage(&event, reply, kAEWaitReply | kAENeverInteract, 2 * 60);
    }
    AEDisposeDesc(&event);
    SInt32 refused = 0;
    if (bad == noErr && AEGetParamPtr(reply, keyErrorNumber, typeSInt32, NULL, &refused, sizeof refused, NULL) == noErr) {
        bad = refused;
    }
    return bad;
}

static NSArray<NSString *> *browser_list(AEDesc *reply, OSStatus bad) {
    AEDesc got = { typeNull, NULL };
    if (bad == noErr) {
        bad = AEGetParamDesc(reply, keyDirectObject, typeAEList, &got);
    }
    AEDisposeDesc(reply);
    NSAppleEventDescriptor *list = [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&got];
    NSMutableArray<NSString *> *out = bad == noErr ? [NSMutableArray array] : nil;
    for (NSInteger i = 1; out != nil && i <= list.numberOfItems; i++) {
        [out addObject:[list descriptorAtIndex:i].stringValue ?: @""];
    }
    return out;
}

static NSArray<NSString *> *browser_windows(pid_t pid, OSType property) {
    AEDesc reply = { typeNull, NULL };
    OSStatus bad = browser_send(pid, kAECoreSuite, kAEGetData, &reply, "'----':obj{want:type(prop),form:enum(prop),seld:type(@),from:obj{want:type(cwin),form:enum(indx),seld:abso('all '),from:null()}}", property);
    return browser_list(&reply, bad);
}

static NSArray<NSString *> *browser_in_window(pid_t pid, NSString *window, OSType property) {
    AEDesc reply = { typeNull, NULL };
    NSData *id = [window dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    OSStatus bad = browser_send(pid, kAECoreSuite, kAEGetData, &reply, "'----':obj{want:type(prop),form:enum(prop),seld:type(@),from:obj{want:type(CrTb),form:enum(indx),seld:abso('all '),from:" BROWSER_WINDOW "}}", property, (Size)id.length, id.bytes);
    return browser_list(&reply, bad);
}

static OSStatus browser_set(pid_t pid, NSString *window, OSType property, const char *value, int32_t to) {
    AEDesc reply = { typeNull, NULL };
    NSData *id = [window dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    NSString *shape = [NSString stringWithFormat:@"'----':obj{want:type(prop),form:enum(prop),seld:type(@),from:%s},data:%s", BROWSER_WINDOW, value];
    OSStatus bad = browser_send(pid, kAECoreSuite, kAESetData, &reply, shape.UTF8String, property, (Size)id.length, id.bytes, to);
    AEDisposeDesc(&reply);
    return bad;
}

static BOOL browser_is_front(pid_t pid, NSString *window) {
    AEDesc reply = { typeNull, NULL };
    NSData *id = [window dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    OSStatus bad = browser_send(pid, kAECoreSuite, kAEGetData, &reply, "'----':obj{want:type(prop),form:enum(prop),seld:type(@),from:" BROWSER_WINDOW "}", 'pidx', (Size)id.length, id.bytes);
    return [browser_list(&reply, bad).firstObject isEqualToString:@"1"];
}

browser_access_t browser_access(size_t browser, BOOL ask) {
    const char *bundle = BROWSERS[browser].bundle;
    if ([NSRunningApplication runningApplicationsWithBundleIdentifier:@(bundle)].count == 0) {
        return BROWSER_CLOSED;
    }
    AEDesc to = { typeNull, NULL };
    AECreateDesc(typeApplicationBundleID, bundle, (Size)strlen(bundle), &to);
    OSStatus may = AEDeterminePermissionToAutomateTarget(&to, typeWildCard, typeWildCard, ask);
    AEDisposeDesc(&to);
    return may == noErr ? BROWSER_ALLOWED : may == errAEEventNotPermitted ? BROWSER_REFUSED : may == errAEEventWouldRequireUserConsent ? BROWSER_NOT_ASKED : BROWSER_CLOSED;
}

static void browser_add_tabs(size_t browser, pid_t pid, NSMutableArray<BrowserPage *> *pages) {
    NSArray<NSString *> *windows = nil, *modes = nil;
    BOOL paired = NO;
    for (int turn = 0; turn < 3 && !paired; turn++) {
        windows = browser_windows(pid, 'ID  ');
        modes = windows == nil ? nil : browser_windows(pid, 'mode');
        if (modes == nil) {
            return;
        }
        paired = windows.count == modes.count && [browser_windows(pid, 'ID  ') isEqualToArray:windows];
    }
    for (NSUInteger w = 0; paired && w < windows.count; w++) {
        NSArray<NSString *> *ids = nil, *titles = nil, *urls = nil;
        for (int turn = 0; turn < 2 && [modes[w] isEqualToString:@"normal"]; turn++) {
            ids = browser_in_window(pid, windows[w], 'ID  ');
            titles = ids == nil ? nil : browser_in_window(pid, windows[w], 'pnam');
            urls = titles == nil ? nil : browser_in_window(pid, windows[w], 'URL ');
            if (urls == nil || ([browser_in_window(pid, windows[w], 'ID  ') isEqualToArray:ids] && titles.count == ids.count && urls.count == ids.count)) {
                break;
            }
            urls = nil;
        }
        for (NSUInteger t = 0; t < urls.count; t++) {
            BrowserPage *page = [urls[t] hasPrefix:@"chrome://newtab"] ? nil : browser_page(BROWSER_TAB, browser, titles[t], urls[t]);
            if (page != nil) {
                page->tab = [NSString stringWithFormat:@"%d %@ %@", pid, windows[w], ids[t]];
                [pages addObject:page];
            }
        }
    }
}

NSArray<BrowserPage *> *browser_tabs(size_t browser) {
    NSMutableArray<BrowserPage *> *pages = [NSMutableArray array];
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:@(BROWSERS[browser].bundle)]) {
        browser_add_tabs(browser, app.processIdentifier, pages);
    }
    return pages;
}

NSString *browser_switch(size_t browser, NSString *tab) {
    NSArray<NSString *> *parts = [tab componentsSeparatedByString:@" "];
    pid_t pid = parts.count == 3 ? parts[0].intValue : 0;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSUInteger at = [app.bundleIdentifier isEqualToString:@(BROWSERS[browser].bundle)] ? [browser_in_window(pid, parts[1], 'ID  ') ?: @[] indexOfObject:parts[2]] : NSNotFound;
    if (at == NSNotFound) {
        return @"That tab is not open any more, or it moved to another window.";
    }
    if (browser_set(pid, parts[1], 'acTI', "long(@)", (int32_t)at + 1) != noErr) {
        return [NSString stringWithFormat:@"%s did not switch to that tab.", BROWSERS[browser].name];
    }
    browser_set(pid, parts[1], 'pmnd', "bool(@)", 0);
    for (int turn = 0; turn < 15; turn++) {
        AEDesc reply = { typeNull, NULL };
        browser_set(pid, parts[1], 'pidx', "long(@)", 1);
        browser_send(pid, kAEMiscStandards, kAEActivate, &reply, "");
        AEDisposeDesc(&reply);
        if (browser_is_front(pid, parts[1])) {
            break;
        }
        usleep(100000);
    }
    return nil;
}

NSString *browser_open(size_t browser, NSString *url) {
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@(BROWSERS[browser].bundle)];
    NSURL *page = [NSURL URLWithString:url];
    NSString *failed = [NSString stringWithFormat:@"%s did not open that page.", BROWSERS[browser].name];
    if (app == nil || page == nil) {
        return failed;
    }
    __block BOOL opened = NO;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [NSWorkspace.sharedWorkspace openURLs:@[ page ] withApplicationAtURL:app configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:^(NSRunningApplication *running, NSError *error) {
        (void)running;
        opened = error == nil;
        dispatch_semaphore_signal(done);
    }];
    return dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * (int64_t)NSEC_PER_SEC)) == 0 && opened ? nil : failed;
}
