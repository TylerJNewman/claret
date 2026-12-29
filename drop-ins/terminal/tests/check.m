#import "../src/apps.m"
#import "../src/names.m"
#import "../src/rules.m"
#import "../src/run.m"

#define EACH(name, ...) for (const char **name##_at = __VA_ARGS__, *name = *name##_at; name != NULL; name = *++name##_at)

static int g_failed = 0, g_checked = 0;

static void check_at(BOOL ok, int line, NSString *what) {
    g_checked++;
    if (!ok) {
        g_failed++;
        printf("FAILED line %d: %s\n", line, what.UTF8String);
    }
}
#define CHECK(ok) check_at((ok), __LINE__, @#ok)
#define CHECK_FOR(ok, what) check_at((ok), __LINE__, [@(what) stringByAppendingString:@"  |  " @#ok])

static NSString *const NEWS = @"app\tRex\t/A/Rex.app\napp\tTwo\t/A/Two.app\nhost\th1\tdevbox\ngit\nls\necho\nfind\nopen\nvim\nrm\nsudo\n\n";

static TerminalKnown *known_from(NSString *news) {
    NSMutableSet *installed = [NSMutableSet set], *no_word = [NSMutableSet set];
    NSMutableArray *apps = [NSMutableArray array], *hosts = [NSMutableArray array];
    for (NSString *line in [news componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *p = [line componentsSeparatedByString:@"\t"];
        if (p.count == 3) {
            [p[0] isEqualToString:@"app"] ? [apps addObject:p[1]] : [hosts addObject:@[ p[1], p[2] ]];
        } else if (p[0].length > 0) {
            [installed addObject:p[0]];
            if (p.count == 2) {
                [no_word addObject:p[0]];
            }
        }
    }
    TerminalKnown *known = [TerminalKnown new];
    known.installed = installed;
    known.no_word = no_word;
    known.apps = apps;
    known.hosts = hosts;
    return known;
}

static NSArray<NSDictionary *> *rows_of(NSString *query, NSString *news) {
    return terminal_rows(query, known_from(news));
}

static NSArray<NSDictionary *> *placed(NSString *query, NSString *news, BOOL last) {
    return [rows_of(query, news) filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *row, NSDictionary *more) {
        (void)more;
        return [row[@"place"] isEqual:@"last"] == last;
    }]];
}

static NSArray<NSDictionary *> *first(NSString *query, NSString *news) { return placed(query, news, NO); }
static NSArray<NSDictionary *> *last(NSString *query, NSString *news) { return placed(query, news, YES); }

static NSArray<NSDictionary *> *asked(NSString *command, NSString *news) {
    return terminal_asks(command, known_from(news))[@"rows"];
}

static NSString *said(NSDictionary *row) {
    if (row[@"page"] != nil) {
        return [@"once:\t\t" stringByAppendingString:row[@"page"]];
    }
    if (row[@"run"] != nil) {
        NSArray *parts = [NSJSONSerialization JSONObjectWithData:[row[@"run"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        return [@"run:" stringByAppendingString:[parts componentsJoinedByString:@"\t"]];
    }
    if (row[@"ask"] != nil) {
        return [@"sure:" stringByAppendingString:row[@"ask"][@"text"]];
    }
    return row[@"copy"] != nil ? [@"copy:" stringByAppendingString:row[@"copy"]] : @"nothing";
}

static NSString *target(NSString *query, NSString *news) {
    return said(rows_of(query, news).firstObject);
}

static NSString *names(NSArray<NSDictionary *> *rows) {
    return [[rows valueForKey:@"name"] componentsJoinedByString:@" / "];
}

static BOOL is(NSString *a, NSString *b) { return [a isEqualToString:b]; }
static NSString *with(NSString *shape, const char *text) { return [shape stringByReplacingOccurrencesOfString:@"%" withString:@(text)]; }

static void exactly_installed(void) {
    CHECK(last(@"git status", NEWS).count == 0);
    CHECK(is(names(first(@"git status", NEWS)), @"Run git status"));
    CHECK(is(target(@"git status", NEWS), @"once:\t\tgit status"));
    CHECK(is(said(rows_of(@"git status", NEWS)[0][@"other"]), @"run:Rex\t\tgit status"));
    EACH(q, (const char *[]){ "gti status", "gi", "gitt", "Git status", "GIT", "", " ", "one", "app", "host", "devbox", "notes", "$", "$ ", "$5 + 3", "$62.50 + 18%", NULL }) CHECK_FOR(rows_of(@(q), NEWS).count == 0, q);
}

static void other_meanings_stay_under(void) {
    EACH(q, (const char *[]){ "open", "find", "find invoice", "open notes", NULL }) CHECK_FOR(first(@(q), NEWS).count == 0 && last(@(q), NEWS).count == 1, q);
    EACH(q, (const char *[]){ "ls -la", "ls ~/Desktop", "ls | git", "echo a && ls", "echo a; ls", "echo a > b", NULL }) CHECK_FOR(last(@(q), NEWS).count == 0 && is(first(@(q), NEWS)[0][@"name"], with(@"Run %", q)), q);
}

static void no_ordinary_words_come_first(void) {
    NSString *news = @"app\tRex\t/A/Rex.app\naws\t\nnpm\t\ncargo\nmake\nopen\nsplit\ntee\nfind\nsay\ngit\nzed\t\nterraform\t\n\n";
    EACH(q, (const char *[]){ "aws sso login", "npm run dev", "cargo build", "git status", "terraform plan", "$ make dinner", NULL }) CHECK_FOR(last(@(q), news).count == 0 && first(@(q), news).count > 0, q);
    EACH(q, (const char *[]){ "make dinner", "open house", "split bill", "tee time", "find invoice", "say hello", "cargo pants", "aws", "npm", "git", "zed", "cargo", NULL }) CHECK_FOR(first(@(q), news).count == 0 && last(@(q), news).count == 1, q);
    CHECK(is(target(@"npm run dev", news), @"sure:npm run dev"));
    EACH(q, (const char *[]){ "aw sso login", "AWS sso login", "aws\t", NULL }) CHECK_FOR(first(@(q), @"aws\t\n").count == 0, q);
    CHECK(first(@"aws sso login", @"zed\naws\n\n").count == 0);
}

static void dollar_sign_shows_every_place(void) {
    NSArray *deck = first(@"$ ls x", NEWS);
    CHECK(last(@"$ ls x", NEWS).count == 0);
    CHECK(is(names(deck), @"Run ls x / Open in Rex / Open in Two / Run on devbox"));
    CHECK(is(said(deck[2]), @"run:Two\t\tls x"));
    CHECK(is(said(deck[3]), @"run:Rex\th1\tls x"));
    CHECK(is(target(@"$ not-installed x", NEWS), @"sure:not-installed x"));
    CHECK(is(names(first(@"$ ls", @"ls\n")), @"Run ls"));
    CHECK(first(@"$ ls", @"ls\n")[0][@"other"] == nil);
}

static void passed_on_exactly(void) {
    EACH(c, (const char *[]){ "echo \"it's; $HOME\"", "echo 'a \"b\"' ; ls", "echo ünï 日本語 🩸", "echo a:b:c", "echo a\\ b", NULL }) CHECK_FOR(is(said(asked(@(c), NEWS)[0]), with(@"once:\t\t%", c)), c);
}

static void too_long_is_never_offered(void) {
    NSString *line = [@"$ echo " stringByPaddingToLength:501 withString:@"a" startingAtIndex:0];
    CHECK(rows_of(line, NEWS).count == 0);
    CHECK(rows_of([line substringToIndex:500], NEWS).count > 0);
}

static void hidden_keys_are_never_offered(void) {
    EACH(q, (const char *[]){ "$ echo a\nls", "$ echo a\tb", "ls \x15""x", "ls \x1b""[A", "ls \x7f""x", "ls \xe2""\x80""\xae""x", "ls \xe2""\x81""\xa6""x", "ls a\xe2""\x80""\x8f""b", "ls a\xc2""\xa0""b", "ls a\xc2""\xad""b", "ls a\xe2""\x80""\x8b""b", "ls a\xe2""\x80""\x8d""b", "ls a\xe2""\x80""\x83""b", "ls a\xe3""\x80""\x80""b", "ls a\xd7""\x90", "ls a\xd8""\xa7", "ls a\xef""\xbb""\xbf""b", "ls a\xe2""\xa0""\x80""b", "ls a\xef""\xb8""\x8f", "ls a\xf3""\xa0""\x80""\xa0", "ls a\xf0""\x90""\xa4""\x80", NULL }) CHECK_FOR(rows_of(@(q), NEWS).count == 0, q);
}

static void accents_and_emoji_are_kept(void) {
    EACH(q, (const char *[]){ "é ñ ü", "日本語 한국어 Привет", "🩸 ❤\xef\xb8\x8f", "→ … “x”", NULL }) CHECK_FOR(is(first(with(@"ls %", q), NEWS)[0][@"name"], with(@"Run ls %", q)), q);
    EACH(q, (const char *[]){ "👩\xe2\x80\x8d👧", "❤\xef\xb8\x8f\xe2\x80\x8d🔥", NULL }) CHECK_FOR(rows_of(with(@"ls %", q), NEWS).count == 0, q);
}

static void a_variable_is_part_of_the_line(void) {
    EACH(q, (const char *[]){ "$HOME/bin/x", "${HOME}/bin/x", "$(which ls)", "$_x", "$ls", NULL }) CHECK_FOR(rows_of(@(q), NEWS).count == 0, q);
    CHECK(is(target(@"$ $HOME/bin/x", NEWS), @"sure:$HOME/bin/x"));
}

static void a_host_is_only_used_with_rex(void) {
    CHECK(is(names(first(@"$ ls", @"app\tGhostty\t/A/Ghostty.app\nhost\th1\tdevbox\nls\n\n")), @"Run ls / Open in Ghostty"));
    NSArray *deck = first(@"$ ls", @"app\tGhostty\t/A/Ghostty.app\napp\tRex\t/A/Rex.app\nhost\th1\tdevbox\nls\n\n");
    CHECK(is(said(deck[3]), @"run:Rex\th1\tls"));
}

static void some_need_a_real_terminal(void) {
    EACH(c, (const char *[]){ "vim x", "less a", "ls | less", "sudo ls", "FOO=1 vim", "env vim x", "/usr/bin/vim x", "ssh devbox", "python3", "cd x && vim", NULL }) CHECK_FOR(terminal_needs_window(@(c)), c);
    EACH(c, (const char *[]){ "which vim", "echo top", "python3 x.py", "ls", "git log", "brew install tmux", NULL }) CHECK_FOR(!terminal_needs_window(@(c)), c);
    CHECK(is(target(@"$ vim x", NEWS), @"sure:vim x"));
    CHECK(asked(@"vim x", NEWS).count == 3);
    CHECK(is(said(asked(@"vim x", NEWS)[0]), @"run:Rex\t\tvim x"));
    CHECK(is(said(asked(@"vim x", @"vim\n")[0]), @"once:\t\tvim x"));
}

static void signing_in_never_uses_the_page(void) {
    EACH(c, (const char *[]){ "aws sso login", "aws sso login --profile x", "gh auth login", "gh auth refresh", "gh auth refresh -s repo", "gcloud auth login", "gcloud auth application-default login", "gcloud init", "az login", "npm login", "vercel login", "docker login example.com", "op signin", "x sign-in", "cd x && npm login", "FOO=1 aws sso login", NULL }) {
        CHECK_FOR(terminal_signs_in(@(c)) && terminal_needs_window(@(c)), c);
        CHECK_FOR(is(said(asked(@(c), NEWS)[0]), with(@"run:Rex\t\t%", c)), c);
        for (NSDictionary *row in asked(@(c), NEWS)) {
            CHECK_FOR(row[@"run"] != nil && row[@"other"] == nil, c);
        }
        for (NSArray<NSDictionary *> *got in @[ asked(@(c), @"aws\n"), first(with(@"$ %", c), @"aws\n") ]) {
            CHECK_FOR(got.count == 1 && got[0][@"other"] == nil && is(said(got[0]), with(@"copy:%", c)), c);
        }
    }
    EACH(c, (const char *[]){ "git log", "echo login", "echo sign-in", "grep -r login src", "gh auth status", "gcloud info", "npm run login-page", "npm run x --login", "ls; git log", NULL }) CHECK_FOR(!terminal_signs_in(@(c)) && !terminal_needs_window(@(c)), c);
}

static void a_plain_sign_in_opens_on_one_return(void) {
    NSString *news = @"app\tRex\t/A/Rex.app\nhost\th1\tdevbox\naws\t\ngh\t\ngcloud\t\naz\t\nnpm\t\nvercel\t\n\n";
    NSString *alone = @"aws\t\ngh\t\ngcloud\t\naz\t\nnpm\t\nvercel\t\n\n";
    EACH(c, (const char *[]){ "aws sso login", "gh auth login", "gcloud auth login", "az login", "npm login", "vercel login", NULL }) {
        NSArray<NSDictionary *> *got = first(@(c), news);
        CHECK_FOR(last(@(c), news).count == 0 && got.count == 1 && got[0][@"other"] == nil, c);
        CHECK_FOR(is(said(got[0]), with(@"run:Rex\t\t%", c)), c);
        for (NSDictionary *row in first(with(@"$ %", c), news)) {
            CHECK_FOR([said(row) hasPrefix:@"run:Rex\t"], c);
        }
        CHECK_FOR(first(@(c), alone).count == 1 && first(@(c), alone)[0][@"copy"] != nil, c);
        for (NSString *more in @[ @"% --profile x", @"% x", @"%;", @"% && ls", @"% > x", @"sudo %", @"x %" ]) {
            CHECK_FOR(is(target([@"$ " stringByAppendingString:with(more, c)], news), [@"sure:" stringByAppendingString:with(more, c)]), c);
        }
    }
    EACH(c, (const char *[]){ "npm  login", "gh auth refresh", "gcloud init", "aws login", "npm logout", NULL }) CHECK_FOR(is(target(with(@"$ %", c), news), with(@"sure:%", c)), c);
}

static void only_reading_runs_on_one_return(void) {
    EACH(c, (const char *[]){ "ls", "ls -la ~/Desktop", "pwd", "echo hello", "cat -n a.txt", "tail -f x.log", "head -5 x", "du -hsd1 .", "ps aux", "sort -u x", "sort --reverse x", "grep -rn todo src", "grep --include=a.c -r x .", "git status", "git status -sb", "git log --oneline -5", "git log --since=2.days HEAD~3", "git diff --cached --stat", "git show HEAD~1", "git stash list", "git branch", "git branch -a", "git branch --show-current", "git remote -v", "docker ps -a", "kubectl get pods -n web -o yaml", "npm ls -g --depth=0", "brew info jq", "gh pr list --limit 5", "ls 日本", NULL }) CHECK_FOR(terminal_only_reads(@(c)), c);
    EACH(c, (const char *[]){ "crontab -r", "chmod -R 777 x", "rsync a b", "rsync -a --delete a b", "tar -x", "tar -xf a.tar", "unzip -o a.zip", "curl -o x example.com", "curl example.com", "npx rimraf x", "docker compose down -v", "git push -vf", "git push", "git branch -rD origin/x", "git checkout -b x && git checkout file", "find . -delete", "find . -exec rm x +", "find . -ok rm x +", "find . -fprint x", "find . -name x", "sort -o x x", "sort -uo x x", "sort --output=x x", "sort --outp=x x", "sort -ko x", "git branch -D x", "git branch -d x", "git branch -m x", "git branch x", "git branch --delete x", "git branch -merged", "git -c a.b=c status", "git -C x status", "git --git-dir=x log", "git log --output=x", "git diff --ext-diff", "git diff --no-index a b", "git log --textconv", "git log -- x", "git grep -Oless x", "git remote add a b", "git remote remove a", "git stash", "git stash drop", "git stash list; rm x", "git config a b", "git tag x", "git reflog expire --all", "git fetch", "git", "env ls", "env A=b ls", "xargs ls", "ls | xargs rm", "command ls", "nohup ls", "time ls", "sudo ls", "A=b ls", "A=b", "PATH=x git status", "ls | cat", "ls > x", "ls>x", "ls >> x", "ls 2>&1", "cat < x", "ls; ls", "ls & ls", "ls &", "ls && ls", "ls || ls", "ls\nls", "ls\tx", "echo $(ls)", "echo $HOME", "echo `ls`", "cat <(ls)", "cat =(ls)", "ls *", "ls ?", "ls [a]", "ls {a,b}", "echo \"a\"", "echo 'a'", "echo a\\ b", "echo !!", "ls #x", "(ls)", "ls ^a", "/bin/ls", "./ls", "LS", "Ls", "\\ls", "\xe2""\x84""\xaa""ill 1", "\xc5""\xbf""udo ls", "lsx", "ls-x", "git statusx", "git  status", "git push -f", "git -h", "git STATUS", "rm x", "mv a b", "cp a b", "tee x", "dd", "kill 1", "open x", "python3 x.py", "python3", "npm run x", "npm install", "npm", "brew install x", "brew uninstall x", "brew", "docker ps --x", "docker rm x", "docker exec a ls", "kubectl delete pod x", "kubectl apply x", "kubectl get --raw=x", "terraform destroy", "terraform apply", "gh pr merge 1", "gh pr view --web", "gh api x", "gh", "ls -Z", "ls --x", "ls --", "cat --x", "date 0101", "date -s x", "date +%F", "file -C", "file -m x", "tail --x", "grep -f x y", "grep -z x y", "grep --x", "ps --x", "uname x", "whoami x", "echo -e x", "docker ps -!", "git branch -!", "sh x", "bash", "ssh a", "vim", "", NULL }) CHECK_FOR(!terminal_only_reads(@(c)), c);
}

static void words_that_could_be_anything_ask(void) {
    NSString *news = @"app\tRex\t/A/Rex.app\nsplit\ntee\nmake\nopen\ntime\ngit\nbrew\nbun\ncargo\nsort\ncat\ndate\nhead\necho\nls\nless\n\n";
    EACH(q, (const char *[]){ "split bill", "tee time", "make dinner", "open notes", "time off", "sort bills", "sort bills; pay rent", "cat food", "date", "head east", "brew day", "bun recipe", "cargo pants", "less is more", "sort - by date", "open", "make", "git", "open ~/Desktop", "brew install jq", NULL }) CHECK_FOR(is(target(@(q), news), with(@"sure:%", q)), q);
    EACH(q, (const char *[]){ "git status", "ls", "echo hello", "sort -u x", "sort --unique x", "cat ./x", "cat ~/x", "brew info jq", NULL }) CHECK_FOR(is(target(@(q), news), with(@"once:\t\t%", q)), q);
    CHECK(is(target(@"$ cat food", news), @"once:\t\tcat food"));
    CHECK(is(target(@"$ split bill", news), @"sure:split bill"));
}

static void another_alphabet_in_an_option_asks(void) {
    EACH(c, (const char *[]){ "ls -é", "ls --é", "git log -日本", "grep -🩸 x", NULL }) CHECK_FOR(!terminal_only_reads(@(c)), c);
    CHECK(terminal_only_reads(@"cat ünï"));
}

static void a_question_offers_nothing_else(void) {
    CHECK(last(@"rm x:y", NEWS).count == 1 && last(@"rm x:y", NEWS)[0][@"other"] == nil);
    CHECK(is(said(last(@"rm x:y", NEWS)[0]), @"sure:rm x:y"));
    CHECK(first(@"$ rm x", NEWS).count == 1);
    NSArray<NSDictionary *> *ways = asked(@"rm x:y", NEWS);
    CHECK(is(said(ways[0]), @"once:\t\trm x:y"));
    CHECK(is(said(ways[0][@"other"]), @"run:Rex\t\trm x:y"));
    CHECK(is(ways[0][@"name"], @"Run rm x:y"));
}

static void a_question_has_at_most_four_ways(void) {
    NSString *news = @"app\tRex\t\napp\tGhostty\t\nhost\th1\tone\nhost\th2\ttwo\nhost\th3\tthree\nrm\n";
    CHECK(is(names(asked(@"rm x", news)), @"Run rm x / Open in Ghostty / Run on one / Run on two"));
    CHECK(is(said(asked(@"rm x", news)[0][@"other"]), @"run:Rex\t\trm x"));
    CHECK(is(names(asked(@"vim x", news)), @"Run vim x / Open in Ghostty / Run on one / Run on two"));
}

static void put(NSString *path, NSString *text, int mode) {
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    chmod(path.fileSystemRepresentation, (mode_t)mode);
}

static NSString *ending(NSString *command) {
    __block NSString *shown = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    terminal_run(command, terminal_stops(), ^(NSString *text, BOOL last) {
        if (last) {
            shown = text;
            dispatch_semaphore_signal(done);
        }
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 30 * (int64_t)NSEC_PER_SEC));
    return shown;
}

static void the_mac_side(void) {
    NSString *home = terminal_home(), *tools = [home stringByAppendingPathComponent:@"tools"];
    mkdir(tools.fileSystemRepresentation, 0755);
    put([tools stringByAppendingPathComponent:@"claretsignin"], @"#!/bin/sh\n", 0755);
    put([tools stringByAppendingPathComponent:@"make"], @"#!/bin/sh\n", 0755);
    for (NSString *file in @[ @".zshrc", @".bash_profile" ]) {
        put([home stringByAppendingPathComponent:file], @"export PATH=\"$HOME/tools:$PATH\"\n", 0644);
    }
    terminal_learn();
    CHECK([terminal_names(terminal_folders()) containsObject:@"claretsignin"]);
    NSSet *some = [NSSet setWithArray:@[ @"claretsignin", @"make", @"Rake" ]];
    CHECK([terminal_no_words(some, @"Make\nrake\ndinner\n") isEqualToSet:[NSSet setWithObject:@"claretsignin"]]);
    CHECK(terminal_no_words(some, nil).count == 0);
    CHECK(is(ending(@"echo first; sleep 6; echo late; exit 4"), @"first\nlate\n\nFailed with exit status 4."));
    CHECK(is(ending([@"SHELL=/bin/echo; " stringByAppendingString:terminal_line(0, @"echo why; false # note")]), @"why\n-l\n"));
    CHECK(is(terminal_line(1, @"x"), @"x\n") && is(terminal_line(2, @"x"), @"x"));
}

int main(int argc, char **argv) {
    if (argc == 3 && strcmp(argv[1], "--guard") == 0) {
        return terminal_guard_main(argv[2]);
    }
    @autoreleasepool {
        exactly_installed();
        other_meanings_stay_under();
        no_ordinary_words_come_first();
        dollar_sign_shows_every_place();
        passed_on_exactly();
        too_long_is_never_offered();
        hidden_keys_are_never_offered();
        accents_and_emoji_are_kept();
        a_variable_is_part_of_the_line();
        a_host_is_only_used_with_rex();
        some_need_a_real_terminal();
        signing_in_never_uses_the_page();
        a_plain_sign_in_opens_on_one_return();
        only_reading_runs_on_one_return();
        words_that_could_be_anything_ask();
        another_alphabet_in_an_option_asks();
        a_question_offers_nothing_else();
        a_question_has_at_most_four_ways();
        the_mac_side();
        printf("%d of %d passed\n", g_checked - g_failed, g_checked);
    }
    return g_failed != 0;
}
