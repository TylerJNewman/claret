#import "mac/bc_cartridge.h"
#import <EventKit/EventKit.h>

static EKEventStore *g_meeting_store = nil;

static NSString *meeting_field(NSString *text) {
    NSArray<NSString *> *parts = [(text ?: @"") componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet];
    NSString *line = [parts componentsJoinedByString:@" "];
    return line.length > 4000 ? [line substringToIndex:4000] : line;
}

static BOOL meeting_is_mine(EKEvent *e) {
    if (e.allDay || e.status == EKEventStatusCanceled) {
        return NO;
    }
    for (EKParticipant *p in e.attendees) {
        if (p.currentUser && p.participantStatus == EKParticipantStatusDeclined) {
            return NO;
        }
    }
    return YES;
}

static void meeting_read(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSPredicate *day = [g_meeting_store predicateForEventsWithStartDate:[NSDate date] endDate:[NSDate dateWithTimeIntervalSinceNow:86400.0] calendars:nil];
            NSArray<EKEvent *> *events = [[g_meeting_store eventsMatchingPredicate:day] sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)];
            NSMutableString *out = [NSMutableString stringWithString:@"ok\n"];
            NSUInteger n = 0;
            for (EKEvent *e in events) {
                if (n < 12 && meeting_is_mine(e)) {
                    n++;
                    [out appendFormat:@"%lld\t%lld\t%@\t%@\t%@\t%@\t%@\n", (long long)e.startDate.timeIntervalSince1970, (long long)e.endDate.timeIntervalSince1970,
                        meeting_field(e.title), meeting_field(e.calendar.source.title), meeting_field(e.URL.absoluteString), meeting_field(e.location), meeting_field(e.notes)];
                }
            }
            bc_cartridge_news("meeting", out);
        }
    });
}

static int32_t meeting_start(NSString *request) {
    if ([request isEqualToString:@"off"]) {
        g_meeting_store = nil;
        return 0;
    }
    [[NSBundle bundleWithPath:@"/System/Library/Frameworks/EventKit.framework"] load];
    Class store = NSClassFromString(@"EKEventStore");
    if (store == nil) {
        return -1;
    }
    if (g_meeting_store == nil) {
        g_meeting_store = [[store alloc] init];
    }
    EKAuthorizationStatus status = [store authorizationStatusForEntityType:EKEntityTypeEvent];
    if (status == EKAuthorizationStatusFullAccess) {
        meeting_read();
    } else if (status != EKAuthorizationStatusNotDetermined) {
        bc_cartridge_news("meeting", @"no");
    } else if ([request isEqualToString:@"on"] && [[NSBundle mainBundle] objectForInfoDictionaryKey:@"NSCalendarsFullAccessUsageDescription"] != nil) {
        [g_meeting_store requestFullAccessToEventsWithCompletion:^(BOOL granted, NSError *error) {
            (void)error;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (granted) {
                    g_meeting_store = [[store alloc] init];
                    meeting_read();
                } else {
                    bc_cartridge_news("meeting", @"no");
                }
            });
        }];
    } else {
        bc_cartridge_news("meeting", @"ask");
    }
    return 0;
}

__attribute__((constructor)) static void meeting_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "meeting", .start = meeting_start });
}
