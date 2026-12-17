#import "dashboard.h"

#if __has_include("location.local.h")
#include "location.local.h"
#else
#define LOCATION_NAME @"서울시 강남구"
#define LOCATION_QUERY "latitude=37.5172&longitude=127.0473"
#endif

static NSMutableDictionary *latest;

static id query(NSArray *args) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/env"];
    task.arguments = args;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:NULL]) return nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (task.running) [task terminate];
    });
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus || !data.length) return nil;
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
}

static NSArray *orcaCounts(id result) {
    if (![result isKindOfClass:NSDictionary.class] ||
        ![result[@"agents"] isKindOfClass:NSArray.class] ||
        [result[@"truncated"] boolValue]) return nil;
    int working = 0, waiting = 0, done = 0;
    for (id agent in result[@"agents"]) {
        if (![agent isKindOfClass:NSDictionary.class]) return nil;
        id state = agent[@"state"];
        if ([state isEqual:@"working"]) working++;
        else if ([state isEqual:@"waiting"] || [state isEqual:@"blocked"]) waiting++;
        else if ([state isEqual:@"done"]) done++;
        else return nil;
    }
    return @[@(working), @(waiting), @(done)];
}

static NSArray *agentsFor(NSString *environment) {
    id data = query(@[@"orca", @"agent", @"list", @"--environment", environment, @"--json"]);
    return [data isKindOfClass:NSDictionary.class] ? orcaCounts(data[@"result"]) : nil;
}

static int nextDelay(NSArray *counts, int retry) {
    if (!counts) return MIN(120, MAX(15, retry * 2));
    return [counts[0] intValue] || [counts[1] intValue] ? 15 : 60;
}

static NSDictionary *combinedCounts(NSDictionary *hosts, BOOL partial) {
    int totals[3] = {0};
    BOOL available = NO;
    for (NSDictionary *host in hosts.allValues) {
        NSArray *counts = host[@"counts"];
        if (!counts) {
            partial = YES;
            continue;
        }
        available = YES;
        for (int i = 0; i < 3; i++) totals[i] += [counts[i] intValue];
    }
    return available ? @{@"partial":@(partial), @"counts":@[@(totals[0]), @(totals[1]), @(totals[2])]} : nil;
}

static NSMutableDictionary *orcaHosts;
static BOOL incompleteList = YES;

static void pollHost(NSString *selector, NSMutableDictionary *host, int retry) {
    @synchronized (latest) {
        if (orcaHosts[selector] != host) return;
    }
    NSArray *counts = agentsFor(selector);
    @synchronized (latest) {
        // A removed pairing can be re-added while its previous request is pending.
        if (orcaHosts[selector] != host) return;
        host[@"counts"] = counts;
        latest[@"orca"] = combinedCounts(orcaHosts, incompleteList);
    }
    int delay = nextDelay(counts, retry);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        pollHost(selector, host, counts ? 0 : delay);
    });
}

static void refreshHosts(void) {
    id data = query(@[@"orca", @"environment", @"list", @"--json"]);
    id result = [data isKindOfClass:NSDictionary.class] ? data[@"result"] : nil;
    id list = [result isKindOfClass:NSDictionary.class] ? result[@"environments"] : nil;
    BOOL partial = ![list isKindOfClass:NSArray.class];
    NSMutableSet *selectors = [NSMutableSet setWithObject:@"local"];
    NSMutableSet *seen = [NSMutableSet set];
    for (id env in partial ? nil : list) {
        NSString *selector = [env isKindOfClass:NSDictionary.class] ? env[@"id"] : nil;
        if (![selector isKindOfClass:NSString.class] || !selector.length) {
            partial = YES;
            continue;
        }
        NSString *host = env[@"runtimeId"];
        if (![host isKindOfClass:NSString.class] || !host.length) host = selector;
        if ([seen containsObject:host]) continue;
        [seen addObject:host];
        [selectors addObject:selector];
    }
    @synchronized (latest) {
        incompleteList = partial;
        for (NSString *key in orcaHosts.allKeys)
            if (![selectors containsObject:key]) [orcaHosts removeObjectForKey:key];
        for (NSString *key in selectors) {
            if (orcaHosts[key]) continue;
            NSMutableDictionary *host = [NSMutableDictionary dictionary];
            orcaHosts[key] = host;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                pollHost(key, host, 0);
            });
        }
        latest[@"orca"] = combinedCounts(orcaHosts, partial);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (partial ? 15 : 300) * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ refreshHosts(); });
}

static NSString *condition(int code, BOOL day) {
    switch (code) {
        case 0: return day ? @"sun.max.fill" : @"moon.stars.fill";
        case 1: case 2: return day ? @"cloud.sun.fill" : @"cloud.moon.fill";
        case 3: return @"cloud.fill";
        case 45: case 48: return @"cloud.fog.fill";
        case 51: case 53: case 55: return @"cloud.drizzle.fill";
        case 56: case 57: case 66: case 67: return @"cloud.sleet.fill";
        case 61: case 63: case 65: return @"cloud.rain.fill";
        case 71: case 73: case 75: case 77: case 85: case 86: return @"cloud.snow.fill";
        case 80: case 81: case 82: return @"cloud.heavyrain.fill";
        case 95: case 96: case 99: return @"cloud.bolt.rain.fill";
        default: return nil;
    }
}

static NSDictionary *weather(id current) {
    if (![current isKindOfClass:NSDictionary.class]) return nil;
    for (NSString *key in @[@"temperature_2m", @"relative_humidity_2m", @"weather_code", @"is_day", @"wind_speed_10m"])
        if (![current[key] isKindOfClass:NSNumber.class]) return nil;
    NSNumber *humidity = current[@"relative_humidity_2m"], *wind = current[@"wind_speed_10m"];
    if (humidity.doubleValue < 0 || humidity.doubleValue > 100 || wind.doubleValue < 0) return nil;
    NSString *symbol = condition([current[@"weather_code"] intValue], [current[@"is_day"] boolValue]);
    if (!symbol) return nil;
    return @{@"symbol":symbol, @"temp":[NSString stringWithFormat:@"%.1f°C", [current[@"temperature_2m"] doubleValue]],
             @"humidity":[NSString stringWithFormat:@"%d%%", humidity.intValue],
             @"wind":[NSString stringWithFormat:@"%.1f m/s", wind.doubleValue]};
}

static NSArray *rexList(NSArray *args, NSString *key) {
    id data = query([args arrayByAddingObjectsFromArray:@[@"--json", @"--autostart=false"]]);
    if (![data isKindOfClass:NSDictionary.class]) return nil;
    return [data[key] isKindOfClass:NSArray.class] ? data[key] : nil;
}

static NSArray *rexCounts(void) {
    NSArray *sessions = rexList(@[@"rex", @"ls"], @"sessions");
    if (!sessions) return nil;
    NSUInteger windows = 0, panes = 0;
    for (id session in sessions) {
        if (![session isKindOfClass:NSDictionary.class]) return nil;
        NSString *sid = session[@"session_id"];
        if (![sid isKindOfClass:NSString.class] || !sid.length) return nil;
        NSArray *w = rexList(@[@"rex", @"window", @"ls", @"-s", sid], @"windows");
        NSArray *b = rexList(@[@"rex", @"block", @"ls", @"-s", sid], @"blocks");
        if (!w || !b) return nil;
        windows += w.count;
        panes += b.count;
    }
    return @[@(sessions.count), @(windows), @(panes)];
}

static NSDictionary *limits(id data) {
    if (![data isKindOfClass:NSArray.class]) return nil;
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (id entry in data) {
        if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"provider"] isEqual:@"codex"]) continue;
        NSDictionary *usage = entry[@"usage"];
        if (![usage isKindOfClass:NSDictionary.class]) continue;
        for (NSString *key in @[@"primary", @"secondary"]) {
            NSDictionary *window = usage[key];
            if (![window isKindOfClass:NSDictionary.class]) continue;
            NSNumber *percent = window[@"usedPercent"];
            NSNumber *minutes = window[@"windowMinutes"];
            if (![percent isKindOfClass:NSNumber.class] || percent.doubleValue < 0 ||
                percent.doubleValue > 100 || ![@[@300, @10080] containsObject:minutes]) continue;
            NSMutableDictionary *item = [@{@"used":percent} mutableCopy];
            if ([window[@"resetsAt"] isKindOfClass:NSString.class]) {
                NSDate *date = [[NSISO8601DateFormatter new] dateFromString:window[@"resetsAt"]];
                if (date) item[@"reset"] = date;
            }
            values[minutes] = item;
        }
        break;
    }
    return values;
}

static void poll(NSString *key, int seconds, id (^fetch)(void)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        while (true) {
            @autoreleasepool {
                id value = fetch();
                @synchronized (latest) { latest[key] = value; }
            }
            [NSThread sleepForTimeInterval:seconds];
        }
    });
}

void startDashboard(void) {
    latest = [NSMutableDictionary dictionary];
    NSMutableDictionary *local = [NSMutableDictionary dictionary];
    orcaHosts = [@{@"local":local} mutableCopy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ pollHost(@"local", local, 0); });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ refreshHosts(); });
    poll(@"weather", 600, ^id{
        id data = query(@[@"/usr/bin/curl", @"-q", @"-fsS", @"--max-time", @"10",
            (@"https://api.open-meteo.com/v1/forecast?" LOCATION_QUERY
             "&current=temperature_2m,weather_code,relative_humidity_2m,is_day,wind_speed_10m&wind_speed_unit=ms&timezone=Asia%2FSeoul")]);
        return [data isKindOfClass:NSDictionary.class] ? weather(data[@"current"]) : nil;
    });
    poll(@"rex", 30, ^id{ return rexCounts(); });
    poll(@"codex", 300, ^id{
        return limits(query(@[@"codexbar", @"usage", @"--provider", @"codex", @"--json", @"--no-credits"]));
    });
}

static NSColor *color(unsigned rgb) {
    return [NSColor colorWithDeviceRed:(rgb >> 16)/255.0 green:((rgb >> 8)&255)/255.0
                                 blue:(rgb&255)/255.0 alpha:1];
}

static void bar(int x, int y, int w, int h, unsigned rgb) {
    [color(rgb) setFill];
    NSRectFill(NSMakeRect(x, 480-y-h, w, h));
}

static void label(NSString *s, int x, int y, int size, unsigned rgb) {
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightSemibold];
    NSDictionary *attrs = @{NSFontAttributeName:font, NSForegroundColorAttributeName:color(rgb)};
    [s drawAtPoint:NSMakePoint(x, 480-y-[s sizeWithAttributes:attrs].height) withAttributes:attrs];
}

enum { ink=0xf1f5fc, muted=0x9baec5, line=0x253244, mint=0x55e4b0,
       violet=0xc2a0ff, sky=0x60caff, amber=0xffbd54 };

static void icon(NSString *name, int x, int size, unsigned rgb) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    if (!image) return;
    image = [image imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[color(rgb)]]];
    NSSize s = image.size;
    CGFloat scale = size / MAX(s.width, s.height);
    CGFloat w = s.width * scale, h = s.height * scale;
    [image drawInRect:NSMakeRect(x+(size-w)/2, 480-97-h/2, w, h)];
}

static void drawSeconds(NSInteger seconds) {
    bar(716, 31, 65, 48, 0x090e16);
    label([NSString stringWithFormat:@"%02ld", (long)(seconds % 60)], 720, 34, 36, mint);
}

void drawDashboard(void) {
    static NSDictionary *previous;
    static NSInteger minute = -1;
    NSDictionary *snapshot;
    @synchronized (latest) { snapshot = [latest copy]; }
    NSDate *now = NSDate.date;
    NSInteger seconds = (NSInteger)now.timeIntervalSince1970;
    if (minute == seconds / 60 && [snapshot isEqual:previous]) {
        drawSeconds(seconds);
        return;
    }
    minute = seconds / 60;
    previous = snapshot;
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"ko_KR"];
    fmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Seoul"];
    bar(0, 0, 800, 480, 0x090e16);
    fmt.dateFormat = @"yyyy년 M월 d일 EEEE";
    label([fmt stringFromDate:now], 26, 21, 34, ink);
    fmt.dateFormat = @"HH:mm";
    label([fmt stringFromDate:now], 510, 0, 70, ink);
    drawSeconds(seconds);
    label(LOCATION_NAME, 28, 83, 22, sky);
    NSDictionary *w = snapshot[@"weather"];
    if (w) {
        icon(w[@"symbol"], 217, 38, amber);
        label(w[@"temp"], 266, 81, 26, ink);
        icon(@"drop.fill", 429, 25, sky);
        label(w[@"humidity"], 463, 82, 24, sky);
        icon(@"wind", 623, 32, muted);
        label(w[@"wind"], 665, 82, 24, muted);
    } else label(@"—", 217, 83, 22, muted);
    bar(28, 127, 744, 2, line);
    bar(399, 151, 2, 119, line);
    for (int i = 0; i < 2; i++) {
        int x = i ? 430 : 28;
        unsigned accent = i ? sky : violet;
        NSArray *counts = i ? snapshot[@"rex"] : snapshot[@"orca"][@"counts"];
        NSArray *names = i ? @[@"Sessions", @"Windows", @"Panes"] : @[@"Working", @"Waiting", @"Done"];
        bar(x, 153, 5, 20, accent);
        label(i ? @"REX" : @"ORCA", x+14, 148, 23, accent);
        if (!i && [snapshot[@"orca"][@"partial"] boolValue]) label(@"일부 집계", 125, 152, 16, amber);
        for (int j = 0; j < 3; j++) {
            BOOL attention = !i && j == 1 && [counts[j] intValue] > 0;
            label([counts[j] stringValue] ?: @"—", x+120*j, 181, 42, attention ? amber : ink);
            label(names[j], x+120*j, 239, 19, attention ? amber : muted);
        }
    }
    bar(28, 288, 744, 2, line);
    bar(28, 314, 5, 20, mint);
    label(@"CODEX", 42, 309, 23, mint);
    label(@"USED", 495, 314, 17, muted);
    label(@"RESETS", 606, 314, 17, muted);
    for (int i = 0; i < 2; i++) {
        int y = 355 + 55*i;
        NSDictionary *item = snapshot[@"codex"][i ? @10080 : @300];
        NSNumber *used = item[@"used"];
        unsigned accent = used.doubleValue >= 80 ? amber : mint;
        label(i ? @"7D" : @"5H", 28, y, 24, ink);
        bar(97, y+9, 370, 13, line);
        if (used.doubleValue > 0) bar(97, y+9, MAX(1, lround(3.7*used.doubleValue)), 13, accent);
        label(used ? [NSString stringWithFormat:@"%.0f%%", used.doubleValue] : @"—", 495, y, 24, accent);
        fmt.dateFormat = @"MM/dd  HH:mm";
        label(item[@"reset"] ? [fmt stringFromDate:item[@"reset"]] : @"—", 606, y+3, 21, muted);
    }
}

void testDashboard(void) {
    assert(nextDelay(@[@0,@0,@10], 0) == 60);
    assert(nextDelay(@[@0,@0,@0], 0) == 60);
    assert(nextDelay(@[@1,@0,@0], 120) == 15);
    assert(nextDelay(@[@0,@1,@0], 0) == 15);
    int retry = 0;
    for (NSNumber *expected in @[@15,@30,@60,@120,@120]) {
        retry = nextDelay(nil, retry);
        assert(retry == expected.intValue);
    }
    NSDictionary *hosts = @{@"local":@{@"counts":@[@2,@0,@1]}, @"remote":@{@"counts":@[@0,@2,@6]}, @"offline":@{}};
    NSDictionary *all = combinedCounts(hosts, NO);
    assert([all[@"partial"] boolValue] && [all[@"counts"] isEqual:(@[@2,@2,@7])]);
    assert(!combinedCounts(@{@"offline":@{}}, NO));
    NSDictionary *w = weather(@{@"weather_code":@71, @"temperature_2m":@(-3), @"relative_humidity_2m":@82,
                                @"is_day":@0, @"wind_speed_10m":@2.02});
    assert([w[@"symbol"] isEqual:@"cloud.snow.fill"] && [w[@"wind"] isEqual:@"2.0 m/s"]);
    assert([condition(2, YES) isEqual:@"cloud.sun.fill"] && [condition(2, NO) isEqual:@"cloud.moon.fill"]);
    for (int code = 0; code < 100; code++)
        for (int day = 0; day <= 1; day++) {
            NSString *name = condition(code, day);
            if (name) assert([NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]);
        }
    assert(!weather(@{}));
    NSArray *agents = @[@{@"state":@"blocked"}, @{@"state":@"waiting"}, @{@"state":@"working"}];
    assert([orcaCounts(@{@"agents":agents}) isEqual:(@[@1,@2,@0])]);
    assert(!orcaCounts(nil));
    NSDictionary *window = @{@"usedPercent":@9, @"windowMinutes":@300, @"resetsAt":@"2026-12-17T16:34:32Z"};
    NSDictionary *usage = limits(@[@{@"provider":@"codex", @"usage":@{@"secondary":window}}]);
    assert([usage[@300][@"used"] isEqual:@9] && usage[@300][@"reset"] && !usage[@10080]);
}
