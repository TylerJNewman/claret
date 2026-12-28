#import "cartridges/quit/heartbeat.h"
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/sysctl.h>

static const double QUIT_WAIT_SECS = 3.0;
static const double QUIT_OFFER_SECS = 120.0;

static const useconds_t QUIT_LOOK_USECS = 400000;
static const double QUIT_LATE_SECS = 1.5;

typedef struct {
    pid_t pid;
    pid_t owner;
    uint64_t ran;
    uint64_t disk;
    uint64_t memory;
} quit_use_t;

static NSMutableDictionary<NSNumber *, NSDate *> *g_quit_asked = nil;
static NSString *g_quit_mac = @"";
static NSDictionary<NSNumber *, NSString *> *g_quit_uses = nil;
static NSDictionary<NSNumber *, NSNumber *> *g_quit_sizes = nil;
static BOOL g_quit_looking = NO;
static NSString *g_quit_waited = nil;

static BOOL quit_stayed(NSRunningApplication *app) {
    NSDate *asked = g_quit_asked[@(app.processIdentifier)];
    double ago = asked == nil ? 0.0 : -asked.timeIntervalSinceNow;
    return ago >= QUIT_WAIT_SECS && ago < QUIT_OFFER_SECS;
}

static BOOL quit_in_background(NSRunningApplication *app) {
    return app.activationPolicy != NSApplicationActivationPolicyRegular;
}

static BOOL quit_can_list(NSRunningApplication *app) {
    NSString *path = app.bundleURL.path, *id = app.bundleIdentifier;
    if (path == nil || app.localizedName == nil || app.processIdentifier == getpid() || [id isEqualToString:@"com.apple.finder"]) {
        return NO;
    }
    if (!quit_in_background(app)) {
        return YES;
    }
    return [path hasSuffix:@".app"] && ![path containsString:@".app/"] && ![path hasPrefix:@"/System/"] && id != nil && ![id hasPrefix:@"com.apple."];
}

static NSString *quit_name(NSRunningApplication *app) {
    NSMutableCharacterSet *odd = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
    [odd formUnionWithCharacterSet:NSCharacterSet.controlCharacterSet];
    return [[app.localizedName stringByTrimmingCharactersInSet:odd] stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
}

static NSString *quit_opened(NSRunningApplication *app) {
    struct kinfo_proc info = {0};
    size_t size = sizeof info;
    int ask[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, app.processIdentifier};
    if (sysctl(ask, 4, &info, &size, NULL, 0) != 0 || size == 0) {
        return @"";
    }
    NSDate *at = [NSDate dateWithTimeIntervalSince1970:info.kp_proc.p_starttime.tv_sec];
    BOOL today = [[NSCalendar currentCalendar] isDateInToday:at];
    return [NSDateFormatter localizedStringFromDate:at dateStyle:today ? NSDateFormatterNoStyle : NSDateFormatterMediumStyle timeStyle:NSDateFormatterMediumStyle];
}

static quit_use_t *quit_uses(int *count) {
    static pid_t (*owner_of)(pid_t) = NULL;
    static mach_timebase_info_data_t tick;
    if (tick.denom == 0) {
        owner_of = dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid");
        mach_timebase_info(&tick);
    }
    int room = proc_listallpids(NULL, 0) + 64, used = 0;
    pid_t *pids = calloc((size_t)room, sizeof *pids);
    quit_use_t *uses = calloc((size_t)room, sizeof *uses);
    int found = pids != NULL && uses != NULL ? proc_listallpids(pids, room * (int)sizeof *pids) : 0;
    for (int i = 0; i < found; i++) {
        struct rusage_info_v2 info;
        if (proc_pid_rusage(pids[i], RUSAGE_INFO_V2, (rusage_info_t *)&info) == 0) {
            pid_t owner = owner_of != NULL ? owner_of(pids[i]) : 0;
            uses[used++] = (quit_use_t){ pids[i], owner > 0 ? owner : pids[i], (info.ri_user_time + info.ri_system_time) * tick.numer / tick.denom, info.ri_diskio_bytesread + info.ri_diskio_byteswritten, info.ri_phys_footprint };
        }
    }
    free(pids);
    *count = used;
    return uses;
}

static BOOL quit_frozen(pid_t pid) {
    OSStatus (*serial_of)(pid_t, ProcessSerialNumber *) = dlsym(RTLD_DEFAULT, "GetProcessForPID");
    int (*here)(void) = dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
    bool (*unresponsive)(int, const ProcessSerialNumber *) = dlsym(RTLD_DEFAULT, "CGSEventIsAppUnresponsive");
    ProcessSerialNumber serial;
    return serial_of != NULL && here != NULL && unresponsive != NULL && serial_of(pid, &serial) == noErr && unresponsive(here(), &serial);
}

static void quit_ticks(host_cpu_load_info_t load) {
    mach_msg_type_number_t size = HOST_CPU_LOAD_INFO_COUNT;
    host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)load, &size);
}

static int32_t quit_look(void) {
    NSMutableArray<NSRunningApplication *> *apps = [NSMutableArray array];
    NSCountedSet<NSString *> *names = [NSCountedSet set];
    for (NSRunningApplication *app in [NSWorkspace sharedWorkspace].runningApplications) {
        if (quit_can_list(app)) {
            [apps addObject:app];
            [names addObject:quit_name(app)];
        }
    }
    [apps sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSRunningApplication *a, NSRunningApplication *b) {
        return [g_quit_sizes[@(b.processIdentifier)] ?: @0 compare:g_quit_sizes[@(a.processIdentifier)] ?: @0];
    }];
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObject:g_quit_mac];
    for (NSRunningApplication *app in apps) {
        NSString *name = quit_name(app);
        [lines addObject:[NSString stringWithFormat:@"%d\t%d\t%d\t%@\t%@\t%@\t%@", app.processIdentifier, quit_stayed(app), quit_in_background(app), [names countForObject:name] > 1 ? quit_opened(app) : @"", app.bundleURL.path, name, g_quit_uses[@(app.processIdentifier)] ?: @"0\t0\t0\t0\t"]];
    }
    NSString *news = [lines componentsJoinedByString:@"\n"];
    if (g_quit_waited != nil) {
        bc_cartridge_answer("quit", news);
    } else {
        bc_cartridge_news("quit", news);
    }
    return 0;
}

static void quit_show(NSString *mac, NSDictionary<NSNumber *, NSString *> *uses, NSDictionary<NSNumber *, NSNumber *> *sizes) {
    g_quit_mac = mac;
    g_quit_uses = uses;
    g_quit_sizes = sizes;
    quit_look();
    g_quit_waited = nil;
}

static void quit_measure(NSString *asked) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(QUIT_LATE_SECS * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (g_quit_waited == asked) {
            quit_show([asked stringByAppendingString:@"\t1\t100\t0"], nil, nil);
        }
    });
    if (g_quit_looking) {
        return;
    }
    g_quit_looking = YES;
    NSArray<NSRunningApplication *> *apps = [NSWorkspace sharedWorkspace].runningApplications;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        int had = 0, have = 0;
        host_cpu_load_info_data_t rest = {0}, busy = {0};
        uint64_t took = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        quit_ticks(&rest);
        quit_use_t *before = quit_uses(&had);
        usleep(QUIT_LOOK_USECS);
        quit_use_t *after = quit_uses(&have);
        took = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - took;
        quit_ticks(&busy);
        for (int i = 0; i < have; i++) {
            quit_use_t was = after[i];
            for (int k = 0; k < had; k++) {
                if (before[k].pid == was.pid) {
                    was = before[k];
                }
            }
            after[i].ran -= MIN(was.ran, after[i].ran);
            after[i].disk -= MIN(was.disk, after[i].disk);
        }
        uint32_t all = 0;
        for (int i = 0; i < CPU_STATE_MAX; i++) {
            all += busy.cpu_ticks[i] - rest.cpu_ticks[i];
        }
        uint32_t idle = (busy.cpu_ticks[CPU_STATE_IDLE] - rest.cpu_ticks[CPU_STATE_IDLE]) * 100 / MAX(all, 1u);
        int32_t pressure = 1;
        size_t size = sizeof pressure;
        sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, NULL, 0);
        double load = 0.0;
        getloadavg(&load, 1);
        NSProcessInfo *mac = NSProcessInfo.processInfo;
        NSMutableDictionary<NSNumber *, NSString *> *uses = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSNumber *, NSNumber *> *sizes = [NSMutableDictionary dictionary];
        for (NSRunningApplication *app in apps) {
            if (!quit_can_list(app)) {
                continue;
            }
            pid_t pid = app.processIdentifier;
            quit_use_t sum = {0};
            for (int i = 0; i < have; i++) {
                if (after[i].owner == pid) {
                    sum.ran += after[i].ran;
                    sum.disk += after[i].disk;
                    sum.memory += after[i].memory;
                }
            }
            sizes[@(pid)] = @(sum.memory);
            uses[@(pid)] = [NSString stringWithFormat:@"%d\t%llu\t%llu\t%d\t%@ of memory", !quit_in_background(app) && quit_frozen(pid), sum.ran * 100 / took, sum.disk * 1000 / took, pressure > 1 && sum.memory > mac.physicalMemory / 6, [NSByteCountFormatter stringFromByteCount:(long long)sum.memory countStyle:NSByteCountFormatterCountStyleMemory]];
        }
        free(before);
        free(after);
        NSString *look = [NSString stringWithFormat:@"%@\t%lu\t%u\t%.0f", asked, mac.activeProcessorCount, 100 - idle, load * 100.0 / (double)mac.activeProcessorCount];
        dispatch_async(dispatch_get_main_queue(), ^{
            g_quit_looking = NO;
            quit_show(look, uses, sizes);
        });
    });
}

@interface QuitWatch : NSObject
@end

@implementation QuitWatch
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)path, (void)object, (void)change, (void)context;
    dispatch_async(dispatch_get_main_queue(), ^{
        quit_look();
    });
}
@end

static void quit_watch(BOOL on) {
    static QuitWatch *watching = nil;
    if (on == (watching != nil)) {
        return;
    }
    if (on) {
        watching = [QuitWatch new];
        [[NSWorkspace sharedWorkspace] addObserver:watching forKeyPath:@"runningApplications" options:0 context:NULL];
    } else {
        [[NSWorkspace sharedWorkspace] removeObserver:watching forKeyPath:@"runningApplications"];
        watching = nil;
    }
}

static void quit_ask(NSRunningApplication *app) {
    if (g_quit_asked == nil) {
        g_quit_asked = [NSMutableDictionary dictionary];
    }
    NSNumber *pid = @(app.processIdentifier);
    NSDate *asked = [NSDate date];
    g_quit_asked[pid] = asked;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((QUIT_WAIT_SECS + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        quit_look();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(QUIT_OFFER_SECS * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (g_quit_asked[pid] == asked) {
            [g_quit_asked removeObjectForKey:pid];
            quit_look();
        }
    });
}

static int32_t quit_start(NSString *request) {
    if ([request isEqualToString:@"off"]) {
        quit_watch(NO);
        heartbeat_stop();
        return 0;
    }
    if (request.length == 0 || [request isEqualToString:@"on"]) {
        heartbeat_stop();
        quit_watch(YES);
        return quit_look();
    }
    NSArray<NSString *> *parts = [request componentsSeparatedByString:@" "];
    g_quit_waited = [parts[0] isEqualToString:@"look"] ? parts[1] : nil;
    if (g_quit_waited != nil) {
        quit_measure(g_quit_waited);
        return 0;
    }
    if (parts.count < 3) {
        return 0;
    }
    NSString *path = [[parts subarrayWithRange:NSMakeRange(2, parts.count - 2)] componentsJoinedByString:@" "];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:parts[1].intValue];
    if (app == nil || ![app.bundleURL.path isEqualToString:path]) {
        return 0;
    }
    BOOL force = [parts[0] isEqualToString:@"force"];
    uint64_t gen = bc_begin();
    NSString *still = [NSString stringWithFormat:@"%@ is still open.", quit_name(app)];
    if (!force) {
        quit_ask(app);
    }
    heartbeat_start(app.processIdentifier, quit_name(app), QUIT_WAIT_SECS, !force);
    if (!(force ? [app forceTerminate] : [app terminate])) {
        heartbeat_stop();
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
