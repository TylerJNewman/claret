#import "rules.h"

static const NSUInteger TERMINAL_LONGEST = 500;
static const NSUInteger TERMINAL_WAYS = 4;

@implementation TerminalKnown
@end

typedef struct {
    const char *names, *letters, *options;
} terminal_reads_t;

static const terminal_reads_t TERMINAL_READS[] = {
    { "ls", "1AaBCcdFfGgHhiklmnOopqRrSsTtuvWwx", "color" },
    { "pwd", "LP", "" },
    { "whoami", "!", "" },
    { "echo", "n", "" },
    { "date", "!u", "" },
    { "cat", "benstuv", "" },
    { "head", "cnq", "" },
    { "tail", "cFfnqr", "" },
    { "wc", "clmw", "" },
    { "du", "acdghkmsx", "" },
    { "df", "ghHiklm", "" },
    { "which", "as", "" },
    { "file", "bhiL", "" },
    { "ps", "AaCcefjlMmopruwx", "" },
    { "uptime", "!", "" },
    { "uname", "!amnprsv", "" },
    { "id", "Ggnpru", "" },
    { "sort", "bdfghkMnrstuV", "ignore-case numeric-sort reverse unique" },
    { "grep", "ABCcEeFGHhIiLlmnoqRrsvwx", "color count exclude exclude-dir ignore-case include line-number recursive" },
    { "git status", "bsuv", "branch ignored long porcelain short show-stash" },
    { "git log,git show,git diff,git stash list", "binpsuw", "abbrev-commit all author branches cached date decorate follow format graph grep max-count merges name-only name-status no-merges numstat oneline patch pretty reverse shortstat since staged stat until" },
    { "git blame", "eLw", "" },
    { "git branch", "!arv", "all remotes show-current" },
    { "git remote", "!v", "" },
    { "docker ps,docker images", "aflnqs", "all filter format no-trunc quiet" },
    { "kubectl get", "Anolw", "all-namespaces namespace output selector show-labels watch" },
    { "npm ls,npm list,npm outdated", "g", "depth global" },
    { "brew list,brew info", "1", "cask formula versions" },
    { "gh pr list,gh pr view,gh pr status,gh pr checks,gh issue list,gh issue view,gh run list,gh run view", "AaclLRs", "author comments label limit repo state" },
};

static NSArray<NSString *> *terminal_split(NSString *text, char at) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    const char *from = text.UTF8String;
    for (const char *end = from;; end++) {
        if (*end == at || *end == '\0') {
            [out addObject:[[NSString alloc] initWithBytes:from length:(NSUInteger)(end - from) encoding:NSUTF8StringEncoding] ?: @""];
            from = end + 1;
        }
        if (*end == '\0') {
            return out;
        }
    }
}

static BOOL terminal_has(NSString *text, const char *part) {
    return strstr(text.UTF8String, part) != NULL;
}

static BOOL terminal_starts(NSString *text, const char *part) {
    return strncmp(text.UTF8String, part, strlen(part)) == 0;
}

static BOOL terminal_is(NSString *text, const char *other) {
    return strcmp(text.UTF8String, other) == 0;
}

static BOOL terminal_one_of(NSString *word, const char *list) {
    return word.length > 0 && terminal_has([NSString stringWithFormat:@" %s ", list], [NSString stringWithFormat:@" %@ ", word].UTF8String);
}

static BOOL terminal_plain(char c) {
    return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static NSArray<NSString *> *terminal_words(NSString *command) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    const char *from = command.UTF8String;
    for (const char *at = from;; at++) {
        BOOL starts = *at != '\0' && strchr("\n&(;`|", *at) != NULL;
        BOOL ends = (unsigned char)*at <= ' ' || strchr("\"$')<>\\{}", *at) != NULL;
        if (starts || ends) {
            if (at > from) {
                [out addObject:[[NSString alloc] initWithBytes:from length:(NSUInteger)(at - from) encoding:NSUTF8StringEncoding] ?: @""];
            }
            if (starts) {
                [out addObject:@""];
            }
            from = at + 1;
        }
        if (*at == '\0') {
            return out;
        }
    }
}

static BOOL terminal_known_word(NSString *word, const terminal_reads_t *reads) {
    if (terminal_starts(word, "--")) {
        return terminal_one_of(terminal_split([word substringFromIndex:2], '=')[0], reads->options);
    }
    if (!terminal_starts(word, "-") || terminal_is(word, "-")) {
        return word.length == 0 || reads->letters[0] != '!';
    }
    for (const char *c = word.UTF8String + 1; *c != '\0'; c++) {
        if (!(*c >= '0' && *c <= '9') && strchr(reads->letters, *c) == NULL) {
            return NO;
        }
    }
    return YES;
}

static BOOL terminal_only_reads(NSString *command) {
    for (const char *c = command.UTF8String; *c != '\0'; c++) {
        if ((unsigned char)*c < 128 && !terminal_plain(*c) && strchr(" -_./,:=@%+~", *c) == NULL) {
            return NO;
        }
    }
    for (size_t i = 0; i < sizeof(TERMINAL_READS) / sizeof(TERMINAL_READS[0]); i++) {
        for (NSString *name in terminal_split(@(TERMINAL_READS[i].names), ',')) {
            if (!terminal_is(command, name.UTF8String) && !terminal_starts(command, [name stringByAppendingString:@" "].UTF8String)) {
                continue;
            }
            for (NSString *word in terminal_split([command substringFromIndex:name.length], ' ')) {
                if (!terminal_known_word(word, &TERMINAL_READS[i])) {
                    return NO;
                }
            }
            return YES;
        }
    }
    return NO;
}

static BOOL terminal_signs_in(NSString *command) {
    if (terminal_only_reads(command)) {
        return NO;
    }
    NSArray<NSString *> *words = terminal_words(command);
    for (NSUInteger i = 1; i < words.count; i++) {
        if (words[i - 1].length > 0 && terminal_one_of(words[i], "login signin sign-in")) {
            return YES;
        }
    }
    NSString *line = [NSString stringWithFormat:@" %@ ", [words componentsJoinedByString:@" "]];
    return terminal_has(line, " gh auth refresh ") || terminal_has(line, " gcloud init ");
}

static BOOL terminal_only_signs_in(NSString *command) {
    return [@[ @"aws sso login", @"gh auth login", @"gcloud auth login", @"az login", @"npm login", @"vercel login" ] containsObject:command];
}

static BOOL terminal_needs_window(NSString *command) {
    if (terminal_signs_in(command)) {
        return YES;
    }
    NSArray<NSString *> *words = terminal_words(command);
    BOOL leads = YES;
    for (NSString *word in words) {
        NSString *leaf = terminal_split(word, '/').lastObject;
        if (word.length == 0) {
            leads = YES;
        } else if (leads && !terminal_has(word, "=") && !terminal_one_of(leaf, "env command exec nohup time nice")) {
            if (terminal_one_of(leaf, "vim nvim vi view emacs nano pico less more top htop btop ssh mosh sftp ftp telnet sudo doas su login passwd tmux screen zellij fzf lazygit")) {
                return YES;
            }
            if (words.count == 1 && terminal_one_of(leaf, "sh bash zsh fish python python3 node irb psql mysql sqlite3 claude codex")) {
                return YES;
            }
            leads = NO;
        }
    }
    return NO;
}

static BOOL terminal_clearly(NSString *command) {
    NSString *line = [command stringByReplacingOccurrencesOfString:@" - " withString:@" " options:NSLiteralSearch range:NSMakeRange(0, command.length)];
    static const char *const marks[] = { " -", " /", " ~/", " ./", " ../", "&&", "|", ";", ">", "$(" };
    for (size_t i = 0; i < sizeof(marks) / sizeof(marks[0]); i++) {
        if (terminal_has(line, marks[i])) {
            return YES;
        }
    }
    return NO;
}

static BOOL terminal_well_known(NSString *word) {
    return terminal_one_of(word, "git gh npm docker kubectl brew ls pwd whoami echo du df ps wc uname uptime");
}

static BOOL terminal_comes_first(NSArray<NSString *> *words, TerminalKnown *known) {
    if (words.count < 2) {
        return NO;
    }
    return terminal_well_known(words[0]) || [known.no_word containsObject:words[0]] || (terminal_is(words[0], "cargo") && terminal_one_of(words[1], "add bench build check clean clippy doc fmt init install new publish run search test tree update"));
}

static BOOL terminal_reads_like_one(NSArray<NSString *> *words) {
    if (terminal_well_known(words[0])) {
        return YES;
    }
    for (NSUInteger i = 1; i < words.count; i++) {
        NSString *word = words[i];
        if (terminal_starts(word, "/") || terminal_starts(word, "~/") || terminal_starts(word, "./") || terminal_starts(word, "../") || (word.length > 1 && terminal_starts(word, "-"))) {
            return YES;
        }
    }
    return NO;
}

static BOOL terminal_hides(NSString *text) {
    static const uint32_t ranges[][2] = {
        { 0, 0x1F }, { 0x7F, 0xA0 }, { 0xAD, 0xAD }, { 0x34F, 0x34F }, { 0x590, 0x8FF }, { 0x115F, 0x1160 }, { 0x1680, 0x1680 }, { 0x17B4, 0x17B5 }, { 0x180B, 0x180F }, { 0x2000, 0x200F }, { 0x2028, 0x202F }, { 0x205F, 0x206F },
        { 0x2800, 0x2800 }, { 0x3000, 0x3000 }, { 0x3164, 0x3164 }, { 0xFB1D, 0xFE0E }, { 0xFE70, 0xFEFF }, { 0xFFA0, 0xFFA0 }, { 0xFFF0, 0xFFFB }, { 0x10800, 0x10FFF }, { 0x1E800, 0x1EFFF }, { 0xE0000, 0x10FFFF },
    };
    NSData *letters = [text dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    const uint32_t *all = letters.bytes;
    uint32_t before = 0;
    for (NSUInteger i = 0; i < letters.length / 4; i++) {
        BOOL pictured = before >= 0x1F000 || (before >= 0x2000 && before < 0x3000);
        if (all[i] == 0xFE0F && !pictured) {
            return YES;
        }
        for (size_t r = 0; r < sizeof(ranges) / sizeof(ranges[0]); r++) {
            if (all[i] >= ranges[r][0] && all[i] <= ranges[r][1]) {
                return YES;
            }
        }
        before = all[i];
    }
    return letters.length == 0 || !terminal_clean(text);
}

BOOL terminal_clean(NSString *text) {
    NSMutableCharacterSet *bad = [NSCharacterSet.controlCharacterSet mutableCopy];
    [bad addCharactersInString:@"\u2028\u2029"];
    return [text componentsSeparatedByCharactersInSet:bad].count == 1;
}

static NSDictionary *terminal_opens(NSString *app, NSArray<NSString *> *host, NSString *command) {
    NSData *said = [NSJSONSerialization dataWithJSONObject:@[ app, host.firstObject ?: @"", command ] options:NSJSONWritingWithoutEscapingSlashes error:NULL];
    return @{ @"run": [[NSString alloc] initWithData:said encoding:NSUTF8StringEncoding] };
}

static NSMutableDictionary *terminal_away(NSString *name, NSString *app, NSArray<NSString *> *host, NSString *command) {
    NSMutableDictionary *row = [terminal_opens(app, host, command) mutableCopy];
    row[@"name"] = name;
    row[@"detail"] = host == nil ? [@"In a new window in " stringByAppendingString:app] : [@"On another computer, in " stringByAppendingString:app];
    row[@"icon"] = host == nil ? @"macwindow" : @"network";
    return row;
}

static NSMutableArray<NSMutableDictionary *> *terminal_ways(NSString *command, TerminalKnown *known, BOOL every) {
    NSMutableArray<NSMutableDictionary *> *out = [NSMutableArray array];
    NSString *run = [@"Run " stringByAppendingString:command];
    if (known.apps.count == 0 && terminal_signs_in(command)) {
        [out addObject:[@{ @"name": [command stringByAppendingString:@" needs a terminal window"], @"detail": @"Claret found no terminal app to open it in", @"icon": @"terminal", @"copy": command } mutableCopy]];
        return out;
    }
    BOOL away = known.apps.count > 0 && terminal_needs_window(command);
    if (!away) {
        [out addObject:[@{ @"name": run, @"detail": @"In your home folder", @"icon": @"terminal", @"page": command } mutableCopy]];
    }
    for (NSString *app in known.apps) {
        NSMutableDictionary *row = terminal_away(away ? run : [@"Open in " stringByAppendingString:app], app, nil, command);
        if (!away && out[0][@"other"] == nil && out[0][@"page"] != nil) {
            out[0][@"detail"] = [@"In your home folder  ·  ⌘Return for " stringByAppendingString:app];
            out[0][@"other"] = terminal_opens(app, nil, command);
        }
        away = NO;
        if (every || out.count == 0) {
            [out addObject:row];
        }
    }
    for (NSArray<NSString *> *host in every && [known.apps containsObject:@"Rex"] ? known.hosts : nil) {
        [out addObject:terminal_away([@"Run on " stringByAppendingString:host[1]], @"Rex", host, command)];
    }
    return out;
}

static NSDictionary *terminal_asks(NSString *command, TerminalKnown *known) {
    NSMutableArray<NSMutableDictionary *> *ways = terminal_ways(command, known, YES);
    if (ways.count > TERMINAL_WAYS && ways[0][@"other"] != nil) {
        [ways removeObjectAtIndex:1];
    }
    if (ways.count > TERMINAL_WAYS) {
        [ways removeObjectsInRange:NSMakeRange(TERMINAL_WAYS, ways.count - TERMINAL_WAYS)];
    }
    return @{ @"text": command, @"rows": ways };
}

static NSString *terminal_trim(NSString *text) {
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n"]];
}

NSArray<NSDictionary *> *terminal_rows(NSString *query, TerminalKnown *known) {
    NSString *text = terminal_trim(query);
    if (text.length == 0 || [query lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > TERMINAL_LONGEST || terminal_hides(text)) {
        return @[];
    }
    char next = text.length > 1 ? text.UTF8String[1] : ' ';
    BOOL forced = terminal_starts(text, "$") && !terminal_plain(next) && next != '_' && next != '{' && next != '(';
    NSString *command = forced ? terminal_trim([text substringFromIndex:1]) : text;
    NSArray<NSString *> *words = terminal_split(command, ' ');
    if (command.length == 0 || (!forced && ![known.installed containsObject:words[0]])) {
        return @[];
    }
    BOOL clear = forced || terminal_clearly(command);
    BOOL stuck = known.apps.count == 0 && terminal_signs_in(command);
    NSMutableArray<NSMutableDictionary *> *rows = nil;
    if (!stuck && !terminal_only_signs_in(command) && (!terminal_only_reads(command) || !(forced || terminal_reads_like_one(words)))) {
        rows = [@[ [@{ @"name": [@"Run " stringByAppendingString:command], @"detail": @"Asks before it runs", @"icon": @"terminal", @"ask": terminal_asks(command, known) } mutableCopy] ] mutableCopy];
    } else {
        rows = terminal_ways(command, known, clear);
    }
    if (!clear && !terminal_comes_first(words, known)) {
        for (NSMutableDictionary *row in rows) {
            row[@"place"] = @"last";
        }
    }
    return rows;
}
