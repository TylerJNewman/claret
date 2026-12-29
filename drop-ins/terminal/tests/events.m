#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>

typedef struct {
    OSStatus send, ask, refused;
    BOOL open;
} answers_t;

static answers_t g_answer = { 0 };
static AppleEvent g_sent[4];
static AESendMode g_modes[4];
static long g_waits[4];
static int g_count = 0, g_asked = 0, g_early = 0, g_opened = 0, g_failed = 0;
static NSArray<NSString *> *g_ids = nil, *g_names = nil;

static void check(BOOL ok, NSString *what) {
    printf("%s: %s\n", ok ? "ok" : "FAILED", what.UTF8String);
    g_failed += !ok;
}

static OSStatus check_send(const AppleEvent *event, AppleEvent *reply, AESendMode mode, long ticks) {
    if (g_count < 4) {
        AEDuplicateDesc(event, &g_sent[g_count]);
        g_modes[g_count] = mode;
        g_waits[g_count++] = ticks;
    }
    DescType kind = 0;
    AEGetAttributePtr(event, keyEventIDAttr, typeType, NULL, &kind, sizeof kind, NULL);
    if (kind == kAEActivate || g_answer.send != noErr) {
        return g_answer.send;
    }
    NSAppleEventDescriptor *said = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:kAEAnswer targetDescriptor:nil returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    if (g_answer.refused != noErr) {
        [said setParamDescriptor:[NSAppleEventDescriptor descriptorWithInt32:g_answer.refused] forKeyword:keyErrorNumber];
    } else if (kind == kAEGetData) {
        NSAppleEventDescriptor *list = [NSAppleEventDescriptor listDescriptor];
        AEDesc from = { typeNull, NULL };
        DescType property = 0;
        AEGetParamDesc(event, keyDirectObject, typeAERecord, &from);
        AEGetKeyPtr(&from, keyAEKeyData, typeType, NULL, &property, sizeof property, NULL);
        AEDisposeDesc(&from);
        for (NSString *each in property == pID ? g_ids : g_names) {
            [list insertDescriptor:[NSAppleEventDescriptor descriptorWithString:each] atIndex:0];
        }
        [said setParamDescriptor:list forKeyword:keyDirectObject];
    }
    return AEDuplicateDesc(said.aeDesc, reply);
}

static OSStatus check_ask(const AEAddressDesc *to, AEEventClass kind, AEEventID id, Boolean ask) {
    (void)to, (void)kind, (void)id;
    g_asked += ask;
    g_early += ask && g_count == 0;
    return g_answer.ask;
}

static OSStatus check_build(AEEventClass kind, AEEventID id, DescType type, const void *to, Size size, SInt16 back, SInt32 turn, AppleEvent *out, AEBuildError *error, const char *shape, va_list data) {
    AEBuildError wrong = { 0 };
    OSStatus bad = vAEBuildAppleEvent(kind, id, type, to, size, back, turn, out, &wrong, shape, data);
    if (bad != noErr) {
        check(NO, [NSString stringWithFormat:@"building “%s” gives %d, syntax error %u at %u", shape, (int)bad, (unsigned)wrong.fError, (unsigned)wrong.fErrorPos]);
    }
    if (error != NULL) {
        *error = wrong;
    }
    return bad;
}

@interface NSRunningApplication (Check)
+ (NSArray *)check_running:(NSString *)bundle;
@end
@implementation NSRunningApplication (Check)
+ (NSArray *)check_running:(NSString *)bundle { return g_answer.open ? @[ bundle ] : @[]; }
@end
@interface NSWorkspace (Check)
- (NSURL *)check_place:(NSString *)bundle;
- (void)check_open:(NSURL *)url configuration:(NSWorkspaceOpenConfiguration *)how completionHandler:(void (^)(NSRunningApplication *app, NSError *error))done;
@end
@implementation NSWorkspace (Check)
- (NSURL *)check_place:(NSString *)bundle { return [NSURL fileURLWithPath:[@"/nowhere/" stringByAppendingString:bundle]]; }
- (void)check_open:(NSURL *)url configuration:(NSWorkspaceOpenConfiguration *)how completionHandler:(void (^)(NSRunningApplication *, NSError *))done {
    (void)url, (void)how;
    g_opened++;
    g_answer.open = YES;
    done(nil, nil);
}
@end

#define AESendMessage check_send
#define AEDeterminePermissionToAutomateTarget check_ask
#define vAEBuildAppleEvent check_build
#define runningApplicationsWithBundleIdentifier check_running
#define URLForApplicationWithBundleIdentifier check_place
#define openApplicationAtURL check_open
#include "../src/apps.m"
#undef AESendMessage
#undef AEDeterminePermissionToAutomateTarget
#undef vAEBuildAppleEvent
#undef runningApplicationsWithBundleIdentifier
#undef URLForApplicationWithBundleIdentifier
#undef openApplicationAtURL

NSString *terminal_home(void) { return @"/Users/zoë/a “b” 🩸"; }
BOOL terminal_clean(NSString *text) { return ![text containsString:@"\n"]; }

static void reset(answers_t answer) {
    while (g_count > 0) {
        AEDisposeDesc(&g_sent[--g_count]);
    }
    g_asked = g_early = g_opened = 0;
    g_answer = answer;
}

static NSAppleEventDescriptor *sent(int at) {
    AEDesc copy = { typeNull, NULL };
    AEDuplicateDesc(&g_sent[at], &copy);
    return [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&copy];
}

static BOOL text_is(NSAppleEventDescriptor *got, NSString *want) {
    return got.descriptorType == typeUnicodeText && [got.data isEqualToData:[want dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
}

static BOOL goes_to(int at, NSString *bundle, AEEventClass kind, AEEventID id, NSInteger parts) {
    NSAppleEventDescriptor *event = sent(at), *to = [event attributeDescriptorForKeyword:keyAddressAttr];
    return event.eventClass == kind && event.eventID == id && event.numberOfItems == parts && to.descriptorType == typeApplicationBundleID && [to.data isEqualToData:[bundle dataUsingEncoding:NSUTF8StringEncoding]];
}

static NSAppleEventDescriptor *object(DescType kind, NSAppleEventDescriptor *in, DescType form, NSAppleEventDescriptor *key) {
    AEDesc out = { typeNull, NULL }, from, by;
    AEDuplicateDesc(in.aeDesc, &from);
    AEDuplicateDesc(key.aeDesc, &by);
    CreateObjSpecifier(kind, &from, form, &by, true, &out);
    return [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&out];
}

static BOOL same(NSAppleEventDescriptor *a, NSAppleEventDescriptor *b) {
    if (a == nil || b == nil || a.descriptorType != b.descriptorType || a.numberOfItems != b.numberOfItems) {
        return NO;
    }
    if (a.descriptorType != typeObjectSpecifier && !a.isRecordDescriptor) {
        return [a.data ?: [NSData data] isEqualToData:b.data ?: [NSData data]];
    }
    AEKeyword keys[] = { keyAEDesiredClass, keyAEContainer, keyAEKeyForm, keyAEKeyData };
    for (int i = 0; i < 4; i++) {
        AEDesc x = { typeNull, NULL }, y = { typeNull, NULL };
        OSStatus bad = AEGetKeyDesc(a.aeDesc, keys[i], typeWildCard, &x), too = AEGetKeyDesc(b.aeDesc, keys[i], typeWildCard, &y);
        NSAppleEventDescriptor *p = [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&x], *q = [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&y];
        if (bad != noErr || too != noErr || !same(p, q)) {
            return NO;
        }
    }
    return YES;
}

static void show(int at) {
    Handle words = NULL;
    _Pragma("clang diagnostic push") _Pragma("clang diagnostic ignored \"-Wdeprecated-declarations\"")
    if (AEPrintDescToHandle(&g_sent[at], &words) == noErr) {
        printf("  %s\n", *words);
        DisposeHandle(words);
    }
    _Pragma("clang diagnostic pop")
}

static const char *REX = "com.superlogical.rex", *GHOSTTY = "com.mitchellh.ghostty", *TERMINAL = "com.apple.Terminal";
static const answers_t FINE = { .open = YES };

static void the_events(void) {
    NSMutableArray<NSString *> *commands = [@[ @"ls -la", @"echo é ü 日本 🩸 👩‍👩‍👧", @"echo \"a\" 'b' `c` “d” «e»", @"echo @ @@ %@ %s %n %d 100%", @"a\\b {c:[1,2]} 'TEXT'(@) $HOME; x | y && z" ] mutableCopy];
    [commands addObject:[@"echo " stringByPaddingToLength:500 withString:@"x" startingAtIndex:0]];
    [commands addObject:[@"echo " stringByAppendingString:[@"" stringByPaddingToLength:246 withString:@"🩸" startingAtIndex:0]]];
    BOOL here = YES, there = YES, ghostty = YES, terminal = YES, front = YES;
    for (NSString *command in commands) {
        NSString *kept = [NSString stringWithFormat:@"trap : INT\n%@\nexec \"$SHELL\" -l", command];
        reset(FINE);
        BOOL said = terminal_open(@"Rex", @"", command) == nil && g_count == 2;
        NSAppleEventDescriptor *event = said ? sent(0) : nil;
        here &= said && goes_to(0, @(REX), 'RexS', 'NewS', 2) && text_is([event paramDescriptorForKeyword:'RxRn'], kept) && text_is([event paramDescriptorForKeyword:'RxAt'], terminal_home());
        front &= said && goes_to(1, @(REX), kAEMiscStandards, kAEActivate, 0) && g_modes[1] == kAENoReply;
        for (NSString *id in @[ @"h1", @"a@b \"c\" %s é 🩸" ]) {
            reset(FINE);
            said = terminal_open(@"Rex", id, command) == nil && g_count == 2;
            event = said ? sent(0) : nil;
            NSAppleEventDescriptor *host = object('RxHs', NSAppleEventDescriptor.nullDescriptor, formUniqueID, [NSAppleEventDescriptor descriptorWithDescriptorType:typeUnicodeText data:[id dataUsingEncoding:NSUTF16LittleEndianStringEncoding]]);
            there &= said && goes_to(0, @(REX), 'RexS', 'NewS', 2) && text_is([event paramDescriptorForKeyword:'RxRn'], kept) && same([event paramDescriptorForKeyword:'RxOn'], host);
        }
        reset(FINE);
        said = terminal_open(@"Ghostty", @"", command) == nil && g_count == 2;
        event = said ? sent(0) : nil;
        NSAppleEventDescriptor *how = [event paramDescriptorForKeyword:'GNwS'];
        ghostty &= said && goes_to(0, @(GHOSTTY), 'Ghst', 'NWin', 1) && how.isRecordDescriptor && how.numberOfItems == 2 && text_is([how descriptorForKeyword:'GScI'], [command stringByAppendingString:@"\n"]) && text_is([how descriptorForKeyword:'GScD'], terminal_home());
        front &= said && goes_to(1, @(GHOSTTY), kAEMiscStandards, kAEActivate, 0);
        reset(FINE);
        said = terminal_open(@"Terminal", @"", command) == nil && g_count == 2;
        event = said ? sent(0) : nil;
        terminal &= said && goes_to(0, @(TERMINAL), kAECoreSuite, kAEDoScript, 1) && text_is([event paramDescriptorForKeyword:keyDirectObject], command);
        front &= said && goes_to(1, @(TERMINAL), kAEMiscStandards, kAEActivate, 0);
    }
    check(here, @"Rex gets the exact command, its shell afterwards, and the home folder");
    check(there, @"a saved host in Rex gets the exact command, and is named by its id");
    check(ghostty, @"Ghostty gets the exact command and one Return, and the home folder");
    check(terminal, @"Terminal gets the exact command");
    check(front, @"and then each comes to the front, without waiting");
    for (NSString *app in @[ @"Rex", @"Ghostty", @"Terminal" ]) {
        reset(FINE);
        terminal_open(app, @"", @"ls");
        show(0);
    }
    reset(FINE);
    terminal_open(@"Rex", @"h1", @"ls");
    show(0);
    show(1);

    reset(FINE);
    g_ids = @[ @"h1", @"h2" ];
    g_names = @[ @"devbox", @"b“ü”🩸" ];
    NSArray *hosts = terminal_hosts();
    BOOL ask = g_count == 2 && g_asked == 0;
    for (int i = 0; ask && i < 2; i++) {
        OSType property = i == 0 ? pID : pName, all = kAEAll;
        NSAppleEventDescriptor *every = object('RxHs', NSAppleEventDescriptor.nullDescriptor, formAbsolutePosition, [NSAppleEventDescriptor descriptorWithDescriptorType:typeAbsoluteOrdinal bytes:&all length:sizeof all]);
        NSAppleEventDescriptor *want = object(cProperty, every, formPropertyID, [NSAppleEventDescriptor descriptorWithTypeCode:property]);
        ask = goes_to(i, @(REX), kAECoreSuite, kAEGetData, 1) && same([sent(i) paramDescriptorForKeyword:keyDirectObject], want) && (g_modes[i] & kAENeverInteract) != 0;
    }
    check(ask, @"Rex is asked for the id and the name of every host, and never asked for permission by that");
    check([hosts isEqual:@[ @[ @"h1", @"devbox" ], @[ @"h2", @"b“ü”🩸" ] ]], @"its answer becomes the list of hosts");
    show(0);
    reset((answers_t){ .open = YES, .ask = errAEEventWouldRequireUserConsent });
    check(terminal_hosts().count == 0 && g_count == 0 && g_asked == 0, @"without permission, Rex is asked for nothing");
}

static void the_answers(void) {
    struct {
        answers_t answer;
        const char *says, *what;
        int sent;
    } all[] = {
        { { .open = YES }, NULL, "a command that opened", 2 },
        { { .open = NO }, NULL, "an app that was not open", 2 },
        { { .open = YES, .refused = errAEEventFailed }, "Rex did not open that command.", "a refusal by the app", 1 },
        { { .open = YES, .send = procNotFound }, "Rex did not open that command.", "an app that is gone", 1 },
        { { .open = YES, .send = errAEEventNotPermitted }, "allow Terminal for Claret", "no permission when it is sent", 1 },
        { { .open = YES, .ask = errAEEventNotPermitted }, "allow Terminal for Claret", "no permission when asked, and then nothing is sent", 0 },
        { { .open = YES, .send = errAETimeout }, "Check it before you try again.", "no answer in time", 1 },
        { { .open = YES, .send = connectionInvalid }, "Check it before you try again.", "an app that quit before it answered", 1 },
    };
    for (size_t i = 0; i < sizeof all / sizeof all[0]; i++) {
        reset(all[i].answer);
        NSString *said = terminal_open(@"Rex", @"", @"ls");
        BOOL right = all[i].says == NULL ? said == nil : [said containsString:@(all[i].says)] && said.length <= 200;
        check(right && g_count == all[i].sent && g_opened == !all[i].answer.open, [NSString stringWithFormat:@"%s: %@", all[i].what, said ?: @"nothing is said"]);
        check(g_asked == 1 && g_early == 1, @"  macOS's question comes before the command, so waiting for it is not a timeout");
    }
    reset(FINE);
    terminal_open(@"Rex", @"", @"ls");
    check(g_waits[0] == 30 * 60 && (g_modes[0] & kAEWaitReply) == kAEWaitReply, @"the app then has 30 seconds to answer");
}

static void the_dictionaries(void) {
    struct {
        const char *app, *path;
    } all[] = {
        { REX, "//class[@code='RxHs']/property[@code='ID  ']" },
        { REX, "//class[@code='RxHs']/property[@code='pnam']" },
        { REX, "//class-extension[@extends='application']/element[@type='host']" },
        { REX, "//command[@code='RexSNewS']/parameter[@code='RxRn'][@type='text']" },
        { REX, "//command[@code='RexSNewS']/parameter[@code='RxAt']/type[@type='text']" },
        { REX, "//command[@code='RexSNewS']/parameter[@code='RxOn']/type[@type='host']" },
        { GHOSTTY, "//command[@code='GhstNWin']/parameter[@code='GNwS'][@type='surface configuration']" },
        { GHOSTTY, "//record-type[@name='surface configuration']/property[@code='GScD'][@type='text']" },
        { GHOSTTY, "//record-type[@name='surface configuration']/property[@code='GScI'][@type='text']" },
        { TERMINAL, "//command[@code='coredosc']/direct-parameter[@type='text']" },
    };
    for (size_t i = 0; i < sizeof all / sizeof all[0]; i++) {
        NSBundle *app = [NSBundle bundleWithURL:[NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@(all[i].app)] ?: [NSURL fileURLWithPath:@"/nowhere"]];
        NSURL *file = [app URLForResource:[app objectForInfoDictionaryKey:@"OSAScriptingDefinition"] withExtension:nil];
        if (file == nil) {
            printf("skipped, not installed: %s has %s\n", all[i].app, all[i].path);
            continue;
        }
        NSXMLDocument *words = [[NSXMLDocument alloc] initWithContentsOfURL:file options:NSXMLNodeLoadExternalEntitiesNever error:NULL];
        check([words nodesForXPath:@(all[i].path) error:NULL].count > 0, [NSString stringWithFormat:@"%s %@ has %s", all[i].app, [app objectForInfoDictionaryKey:@"CFBundleShortVersionString"], all[i].path]);
    }
}

int main(void) {
    @autoreleasepool {
        the_events();
        the_answers();
        the_dictionaries();
    }
    printf("%d failed\n", g_failed);
    return g_failed != 0;
}
