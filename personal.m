#import "personal.h"
#import <AppKit/AppKit.h>
#import <EventKit/EventKit.h>
#import <ScriptingBridge/ScriptingBridge.h>

// ScriptingBridge supplies the implementations from Music's scripting dictionary.
@interface MusicArtwork : SBObject
@property (readonly) id rawData;
@end

@interface MusicTrack : SBObject
@property (readonly) NSString *name, *artist, *album;
@property (readonly) double duration;
- (SBElementArray<MusicArtwork *> *)artworks;
@end

@interface MusicApplication : SBApplication
@property (readonly) OSType playerState;
@property (readonly) double playerPosition;
@property (readonly) MusicTrack *currentTrack;
@end

MIMOCalendarMonth calendarMonth(NSDate *date) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Seoul"];
    NSDateComponents *today = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                                         fromDate:date];
    NSDate *first = nil;
    [calendar rangeOfUnit:NSCalendarUnitMonth startDate:&first interval:NULL forDate:date];
    NSInteger weekday = [calendar component:NSCalendarUnitWeekday fromDate:first];
    NSRange days = [calendar rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:date];
    return (MIMOCalendarMonth){today.year, today.month, today.day, weekday - 1, (NSInteger)days.length};
}

static double musicSeconds(double value) {
    return isfinite(value) && value > 0 && value <= INT_MAX ? value : 0;
}

double musicPosition(NSDictionary<NSString *, id> *song, NSDate *date) {
    double position = musicSeconds([song[@"position"] doubleValue]);
    double duration = musicSeconds([song[@"duration"] doubleValue]);
    if ([song[@"state"] isEqual:@"playing"] && song[@"updated"])
        position += MAX(0, [date timeIntervalSinceDate:song[@"updated"]]);
    return duration ? MIN(position, duration) : position;
}

static double titleOffset(double elapsed, double distance) {
    // Move at most 20 pixels per dashboard tick and hold each end for two frames.
    double steps = ceil(distance / 20);
    double cycle = 2 * (steps + 1);
    double tick = fmod(floor(MAX(0, elapsed)), cycle);
    return round(distance * MAX(0, MIN(tick - 1, cycle - tick)) / steps);
}

double musicTitleOffset(NSDictionary<NSString *, id> *song, NSDate *date, double overflow) {
    NSDate *start = song[@"titleStart"];
    if (overflow <= 0 || !start || ![song[@"state"] isEqual:@"playing"] ||
        NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return -1;
    return titleOffset([date timeIntervalSinceDate:start], ceil(overflow));
}

NSString *musicTime(double seconds) {
    int value = (int)musicSeconds(seconds);
    return [NSString stringWithFormat:@"%d:%02d", value / 60, value % 60];
}

static NSString *playbackState(OSType state, BOOL denied) {
    if (denied) return @"denied";
    switch (state) {
        case 'kPSP': case 'kPSF': case 'kPSR': return @"playing";
        case 'kPSp': return @"paused";
        case 'kPSS': return @"stopped";
        default: return @"unavailable";
    }
}

static NSImage *artworkImage(id raw) {
    // Music can return a deferred Scripting Bridge reference for raw data.
    if ([raw respondsToSelector:@selector(get)]) raw = [raw get];
    if ([raw isKindOfClass:NSAppleEventDescriptor.class]) raw = [raw data];
    return [raw isKindOfClass:NSData.class] ? [[NSImage alloc] initWithData:raw] : nil;
}

static NSDictionary *songDetails(NSString *state, NSArray *track, double position, double duration,
                                 NSImage *artwork, NSDate *titleStart) {
    NSString *title = [[track[0] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
                       componentsJoinedByString:@" "];
    NSMutableDictionary *song = [@{@"state":state, @"title":title, @"artist":track[1], @"album":track[2],
                                   @"position":@(musicSeconds(position)), @"duration":@(musicSeconds(duration))} mutableCopy];
    if ([state isEqual:@"playing"]) {
        song[@"updated"] = NSDate.date;
        song[@"titleStart"] = titleStart;
    }
    song[@"artwork"] = artwork;
    return song;
}

static NSDictionary *calendarEntry(NSDate *now, NSDate *start, NSDate *end, NSString *title, BOOL allDay,
                                   EKEventStatus status) {
    if (!start || [end compare:now] != NSOrderedDescending || status == EKEventStatusCanceled) return nil;
    if (allDay) {
        // EventKit returns floating dates in the default zone. Keep the same calendar day in Seoul.
        NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        NSDateComponents *day = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                                           fromDate:start];
        calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Seoul"];
        start = [calendar dateFromComponents:day];
    }
    return @{@"title":title.length ? title : @"제목 없음", @"start":start, @"allDay":@(allDay)};
}

@interface PersonalSources () <SBApplicationDelegate>
@property (atomic, copy) NSString *accessRequest;
@end

@implementation PersonalSources {
    EKEventStore *store;
    BOOL musicDenied;
    NSArray *coverTrack;
    NSImage *cover;
    NSDate *coverAttempt;
    NSDate *titleStart;
}

- (id)eventDidFail:(const AppleEvent *)event withError:(NSError *)error {
    if (error.code == errAEEventNotPermitted || [error.userInfo[@"ErrorNumber"] intValue] == errAEEventNotPermitted)
        musicDenied = YES;
    return nil;
}

- (NSDictionary *)nowPlaying {
    // Address the running process so polling never launches Music.
    pid_t pid = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.Music"].firstObject.processIdentifier;
    MusicApplication *music = pid > 0 ? (MusicApplication *)[[SBApplication alloc] initWithProcessIdentifier:pid] : nil;
    music.delegate = self;
    music.timeout = 2 * 60; // Apple event timeouts use ticks, 60 per second.
    musicDenied = NO;
    OSType playerState = pid > 0 ? music.playerState : 'kPSS';
    NSString *state = playbackState(playerState, musicDenied);
    NSDictionary *song = nil;
    if ([state isEqual:@"playing"] || [state isEqual:@"paused"]) {
        MusicTrack *track = music.currentTrack;
        NSString *name = track.name;
        if (name.length) {
            NSArray *identity = @[name, track.artist ?: @"", track.album ?: @""];
            BOOL changed = ![identity isEqual:coverTrack];
            if (changed || (!cover && coverAttempt.timeIntervalSinceNow < -30)) {
                coverTrack = identity;
                coverAttempt = NSDate.date;
                cover = artworkImage(track.artworks.firstObject.rawData);
            }
            if ([state isEqual:@"paused"]) titleStart = nil;
            else if (changed || !titleStart) titleStart = NSDate.date;
            song = songDetails(state, identity, music.playerPosition, track.duration, cover, titleStart);
        } else state = @"unavailable";
    }
    music.delegate = nil;
    if (song && !musicDenied) return song;
    coverTrack = nil;
    cover = nil;
    return @{@"state":musicDenied ? @"denied" : state};
}

- (NSDictionary *)calendar {
    EKAuthorizationStatus status = [EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent];
    if (status == EKAuthorizationStatusNotDetermined || status == EKAuthorizationStatusWriteOnly) {
        if (!self.accessRequest) {
            self.accessRequest = @"loading";
            store = [EKEventStore new];
            __weak PersonalSources *source = self;
            [store requestFullAccessToEventsWithCompletion:^(BOOL granted, NSError *error) {
                source.accessRequest = granted ? nil : error ? @"unavailable" : @"denied";
            }];
        }
        return @{@"state":self.accessRequest ?: @"loading", @"events":@[]};
    }
    if (status != EKAuthorizationStatusFullAccess) {
        store = nil;
        return @{@"state":@"denied", @"events":@[]};
    }
    if (!store) store = [EKEventStore new];
    NSDate *now = NSDate.date, *end = [now dateByAddingTimeInterval:7 * 86400];
    NSPredicate *range = [store predicateForEventsWithStartDate:now endDate:end calendars:nil];
    NSArray *events = [store eventsMatchingPredicate:range];
    if (!events) return @{@"state":@"unavailable", @"events":@[]};
    NSMutableArray *entries = [NSMutableArray array];
    for (EKEvent *event in [events sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)]) {
        NSDictionary *item = calendarEntry(now, event.startDate, event.endDate, event.title, event.allDay, event.status);
        if (item) [entries addObject:item];
        if (entries.count == 3) break;
    }
    return @{@"state":@"ready", @"events":entries};
}
@end

@interface TestArtworkReference : NSObject
@property (strong, getter=get) NSAppleEventDescriptor *value;
@end
@implementation TestArtworkReference
@end

void testPersonalSources(void) {
    NSDate *now = [NSDate dateWithTimeIntervalSince1970:1709218799];
    NSDate *later = [now dateByAddingTimeInterval:1];
    MIMOCalendarMonth month = calendarMonth(now);
    assert(month.year == 2024 && month.month == 2 && month.leadingDays == 4 && month.day == 29 && month.days == 29);
    month = calendarMonth(later);
    assert(month.month == 3 && month.day == 1 && month.leadingDays == 5 && month.days == 31);
    assert(!calendarEntry(later, now, later, @"Ended", NO, EKEventStatusConfirmed));
    assert(!calendarEntry(now, now, later, @"Canceled", NO, EKEventStatusCanceled));
    NSCalendar *local = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDate *midnight = [local dateWithEra:1 year:2027 month:1 day:1 hour:0 minute:0 second:0 nanosecond:0];
    NSDate *end = [midnight dateByAddingTimeInterval:86400];
    NSDictionary *entry = calendarEntry(midnight, midnight, end, @"", YES, EKEventStatusConfirmed);
    assert([entry[@"title"] isEqual:@"제목 없음"] && [entry[@"allDay"] boolValue]);
    month = calendarMonth(entry[@"start"]);
    assert(month.year == 2027 && month.month == 1 && month.day == 1);
    assert([calendarEntry(midnight, midnight, end, @"Timed", NO, EKEventStatusConfirmed)[@"start"] isEqual:midnight]);
    assert([playbackState('kPSP', YES) isEqual:@"denied"] && [playbackState('kPSS', NO) isEqual:@"stopped"]);
    NSData *image = [NSImage imageNamed:NSImageNameStatusAvailable].TIFFRepresentation;
    TestArtworkReference *reference = [TestArtworkReference new];
    reference.value = [NSAppleEventDescriptor descriptorWithDescriptorType:typeData data:image];
    assert(artworkImage(image).isValid && artworkImage(reference.value).isValid);
    assert(artworkImage(reference).isValid);
    assert(!artworkImage(nil) && !artworkImage(NSData.data));
    NSMutableDictionary *song = [songDetails(playbackState('kPSP', NO), @[@"Title\nLive", @"Artist", @""],
                                             59, 61, nil, now) mutableCopy];
    assert([song[@"title"] isEqual:@"Title Live"] && [song[@"artist"] isEqual:@"Artist"] && !song[@"artwork"]);
    assert(musicTitleOffset(song, later, 0) < 0);
    assert(titleOffset(1, 48) == 0 && titleOffset(2, 48) == 16 && titleOffset(2.9, 48) == 16);
    assert(titleOffset(4, 48) == 48 && titleOffset(5, 48) == 48);
    assert(titleOffset(6, 48) == 32 && titleOffset(8, 48) == 0);
    song[@"updated"] = now;
    assert([musicTime(musicPosition(song, later)) isEqual:@"1:00"]);
    assert(musicPosition(song, [now dateByAddingTimeInterval:4]) == 61);
    song[@"state"] = playbackState('kPSp', NO);
    assert(musicTitleOffset(song, later, 48) < 0);
    assert(musicPosition(song, later) == 59 && [musicTime(NAN) isEqual:@"0:00"]);
}
