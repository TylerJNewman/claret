#import "mac/bc_cartridge.h"

static NSString *const ASK_STYLE = @"Answer in plain text for a small window. Lead with the answer. Use at most five short sentences unless asked for more. No Markdown, no headings.";
static const int64_t ASK_LIMIT_SECS = 120;

typedef struct {
    __unsafe_unretained NSString *command;
    __unsafe_unretained NSString *name;
    NSArray<NSString *> *(*arguments)(void);
    NSString *(*words)(NSDictionary *event);
} ask_tool_t;

static NSArray<NSString *> *ask_list(NSString *joined) {
    return [joined componentsSeparatedByString:@"|"];
}

static NSString *ask_text(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static NSDictionary *ask_part(NSDictionary *event, NSString *key) {
    id value = event[key];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static NSArray<NSString *> *ask_codex_arguments(void) {
    return ask_list(@"exec|--ephemeral|--ignore-user-config|--skip-git-repo-check|--sandbox|read-only|--disable|shell_tool|--disable|view_image|--disable|apps|--disable|plugins|--disable|hooks|-c|model_reasoning_effort=\"low\"|--json|-");
}

static NSString *ask_codex_words(NSDictionary *event) {
    NSDictionary *item = ask_part(event, @"item");
    return [ask_text(item[@"type"]) isEqualToString:@"agent_message"] ? ask_text(item[@"text"]) : nil;
}

static NSArray<NSString *> *ask_claude_arguments(void) {
    return ask_list(@"-p|--safe-mode|--tools||--strict-mcp-config|--no-session-persistence|--output-format|stream-json|--include-partial-messages|--verbose|--model|sonnet");
}

static NSString *ask_claude_words(NSDictionary *event) {
    return ask_text(ask_part(ask_part(event, @"event"), @"delta")[@"text"]);
}

static const ask_tool_t ASK_TOOLS[] = {
    { @"claude", @"Claude", ask_claude_arguments, ask_claude_words },
    { @"codex", @"Codex", ask_codex_arguments, ask_codex_words },
};

static NSTask *g_ask_task = nil;
static uint64_t g_ask_run = 0;
static BOOL g_ask_late = NO;

static NSArray<NSString *> *ask_folders(void) {
    NSString *home = NSHomeDirectory();
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *f in ask_list(@".local/bin|Library/pnpm/bin|Library/pnpm|.bun/bin|.volta/bin|.npm-global/bin")) {
        [out addObject:[home stringByAppendingPathComponent:f]];
    }
    [out addObjectsFromArray:ask_list(@"/opt/homebrew/bin|/usr/local/bin|/usr/bin|/bin")];
    return out;
}

static NSString *ask_path(NSString *command) {
    for (NSString *folder in ask_folders()) {
        NSString *path = [folder stringByAppendingPathComponent:command];
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

static int32_t ask_look(void) {
    NSMutableString *found = [NSMutableString string];
    for (size_t i = 0; i < sizeof(ASK_TOOLS) / sizeof(ASK_TOOLS[0]); i++) {
        if (ask_path(ASK_TOOLS[i].command) != nil) {
            [found appendFormat:@"%@\t%@\n", ASK_TOOLS[i].command, ASK_TOOLS[i].name];
        }
    }
    bc_cartridge_news("ask", found);
    return 0;
}

static NSDictionary<NSString *, NSString *> *ask_environment(void) {
    NSDictionary<NSString *, NSString *> *mine = [NSProcessInfo processInfo].environment;
    NSMutableDictionary<NSString *, NSString *> *env = [NSMutableDictionary dictionary];
    for (NSString *key in ask_list(@"USER|LOGNAME|TMPDIR|LANG|CODEX_HOME|CLAUDE_CONFIG_DIR")) {
        env[key] = mine[key];
    }
    env[@"HOME"] = NSHomeDirectory();
    env[@"PATH"] = [ask_folders() componentsJoinedByString:@":"];
    return env;
}

static void ask_stop(void) {
    g_ask_run++;
    [g_ask_task terminate];
    g_ask_task = nil;
}

static NSString *ask_ending(NSString *name, BOOL late, BOOL broke, BOOL said) {
    if (late) {
        return [NSString stringWithFormat:said ? @"This answer was cut off. %@ took longer than %lld minutes." : @"%@ took longer than %lld minutes, so Claret stopped it. Try a shorter question.", name, ASK_LIMIT_SECS / 60];
    }
    if (said) {
        return broke ? [NSString stringWithFormat:@"This answer may be incomplete. %@ stopped early.", name] : nil;
    }
    return [NSString stringWithFormat:@"%@ did not answer. Open it in Terminal once to check that it is up to date and you are signed in, then try again.", name];
}

static void ask_finish(uint64_t run, NSString *said, NSString *name, BOOL broke) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (run != g_ask_run) {
            return;
        }
        g_ask_task = nil;
        NSString *ending = ask_ending(name, g_ask_late, broke, said.length > 0);
        g_page_busy = NO;
        bc_page_put(ending == nil ? said : said.length > 0 ? [NSString stringWithFormat:@"%@\n\n%@", said, ending] : ending);
    });
}

static void ask_not_started(uint64_t run, NSString *name) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (run == g_ask_run) {
            bc_page_put([NSString stringWithFormat:@"%@ did not start. Open it in Terminal once to check that it works, then try again.", name]);
        }
    });
}

static int32_t ask_run(const ask_tool_t *tool, NSString *question) {
    ask_stop();
    uint64_t run = g_ask_run;
    NSString *path = ask_path(tool->command);
    NSString *name = tool->name;
    NSString *(*words)(NSDictionary *) = tool->words;
    NSURL *room = [[NSFileManager defaultManager].temporaryDirectory URLByAppendingPathComponent:[@"claret-ask-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    if (path == nil || ![[NSFileManager defaultManager] createDirectoryAtURL:room withIntermediateDirectories:NO attributes:@{ NSFilePosixPermissions: @0700 } error:nil]) {
        ask_not_started(run, name);
        return -1;
    }
    NSTask *task = [[NSTask alloc] init];
    NSPipe *in = [NSPipe pipe], *out = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = tool->arguments();
    task.environment = ask_environment();
    task.currentDirectoryURL = room;
    task.standardInput = in;
    task.standardOutput = out;
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    if (![task launchAndReturnError:nil]) {
        [[NSFileManager defaultManager] removeItemAtURL:room error:nil];
        ask_not_started(run, name);
        return -1;
    }
    g_ask_task = task;
    g_page_busy = YES;
    g_ask_late = NO;
    fcntl(in.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1);
    [in.fileHandleForWriting writeData:[[NSString stringWithFormat:@"%@\n\n%@", ASK_STYLE, question] dataUsingEncoding:NSUTF8StringEncoding] error:nil];
    [in.fileHandleForWriting closeAndReturnError:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ASK_LIMIT_SECS * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (run == g_ask_run && g_ask_task.running) {
            g_ask_late = YES;
            [g_ask_task terminate];
        }
    });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableString *said = [NSMutableString string];
        NSMutableData *held = [NSMutableData data];
        NSData *end = [NSData dataWithBytes:"\n" length:1];
        for (;;) {
            @autoreleasepool {
                NSData *more = out.fileHandleForReading.availableData;
                if (more.length == 0) {
                    break;
                }
                [held appendData:more];
                NSUInteger before = said.length;
                for (NSRange at; (at = [held rangeOfData:end options:0 range:NSMakeRange(0, held.length)]).location != NSNotFound;) {
                    id event = [NSJSONSerialization JSONObjectWithData:[held subdataWithRange:NSMakeRange(0, at.location)] options:0 error:nil];
                    [held replaceBytesInRange:NSMakeRange(0, at.location + 1) withBytes:NULL length:0];
                    NSString *text = [event isKindOfClass:NSDictionary.class] ? words(event) : nil;
                    if (text != nil) {
                        [said appendString:text];
                    }
                }
                if (said.length > before) {
                    NSString *now = [said copy];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (run == g_ask_run) {
                            bc_page_put(now);
                        }
                    });
                }
            }
        }
        [task waitUntilExit];
        [[NSFileManager defaultManager] removeItemAtURL:room error:nil];
        ask_finish(run, said, name, task.terminationReason != NSTaskTerminationReasonExit || task.terminationStatus != 0);
    });
    return 0;
}

static int32_t ask_start(NSString *request) {
    if (request.length == 0 || [request isEqualToString:@"on"]) {
        return ask_look();
    }
    NSRange gap = [request rangeOfString:@" "];
    for (size_t i = 0; gap.location != NSNotFound && i < sizeof(ASK_TOOLS) / sizeof(ASK_TOOLS[0]); i++) {
        if ([[request substringToIndex:gap.location] isEqualToString:ASK_TOOLS[i].command]) {
            return ask_run(&ASK_TOOLS[i], [request substringFromIndex:gap.location + 1]);
        }
    }
    return 0;
}

__attribute__((constructor)) static void ask_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "ask", .start = ask_start, .stop = ask_stop });
}
