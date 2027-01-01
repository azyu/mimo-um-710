#import "dashboard.h"
#import "personal.h"

static NSDictionary *settings;
static NSTimeInterval started;

@interface DashboardCollectors : NSObject
@end

@implementation DashboardCollectors {
    NSMutableDictionary *latest, *orcaHosts;
    NSMutableSet<NSTask *> *tasks;
    NSMutableSet<dispatch_source_t> *timers;
    BOOL incompleteList;
    NSDate *forecastDate;
}

static void expireForecast(NSMutableDictionary *values, NSDate *sampled, NSDate *now) {
    // KST is UTC+9. Relative labels can roll over before the first response after sleep.
    NSInteger sampledHour = (NSInteger)sampled.timeIntervalSince1970 / 3600 + 9;
    NSInteger currentHour = (NSInteger)now.timeIntervalSince1970 / 3600 + 9;
    if (currentHour != sampledHour) values[@"hourly"] = nil;
    if (currentHour / 24 != sampledHour / 24) values[@"daily"] = nil;
}

- (NSDictionary *)snapshot {
    @synchronized (self) {
        if (forecastDate) expireForecast(latest, forecastDate, NSDate.date);
        return [latest copy];
    }
}

- (void)stop {
    @synchronized (self) {
        for (dispatch_source_t timer in timers) dispatch_source_cancel(timer);
        for (NSTask *task in tasks) [task terminate];
        timers = nil;
        tasks = nil;
    }
}

- (void)after:(int)seconds run:(dispatch_block_t)work {
    @synchronized (self) {
        if (!timers) return;
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
        [timers addObject:timer];
        dispatch_source_set_timer(timer, dispatch_walltime(NULL, seconds * NSEC_PER_SEC),
                                  DISPATCH_TIME_FOREVER, 0);
        dispatch_source_set_event_handler(timer, ^{
            @synchronized (self) {
                dispatch_source_cancel(timer);
                [self->timers removeObject:timer];
                if (!self->timers) return;
            }
            @autoreleasepool { work(); }
        });
        dispatch_resume(timer);
    }
}

- (NSTask *)launch:(NSArray *)args {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/env"];
    task.arguments = args;
    task.standardOutput = [NSPipe pipe];
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    @synchronized (self) {
        if (!tasks || ![task launchAndReturnError:NULL]) return nil;
        [tasks addObject:task];
    }
    return task;
}

- (void)finish:(NSTask *)task {
    [task waitUntilExit];
    @synchronized (self) { [tasks removeObject:task]; }
}

- (NSData *)output:(NSArray *)args {
    NSTask *task = [self launch:args];
    if (!task) return nil;
    __weak NSTask *pending = task;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [pending terminate]; });
    NSPipe *pipe = task.standardOutput;
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [self finish:task];
    if (task.terminationStatus || !data.length) return nil;
    return data;
}

- (id)query:(NSArray *)args {
    NSData *data = [self output:args];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}

static NSArray *orcaCounts(id result) {
    if (![result isKindOfClass:NSDictionary.class] ||
        ![result[@"agents"] isKindOfClass:NSArray.class] ||
        (result[@"truncated"] && ![result[@"truncated"] isEqual:@NO])) return nil;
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

- (void)pollHost:(NSString *)selector host:(NSMutableDictionary *)host retry:(int)retry {
    @synchronized (self) {
        if (orcaHosts[selector] != host) return;
    }
    id data = [self query:@[@"orca", @"agent", @"list", @"--environment", selector, @"--json"]];
    NSArray *counts = [data isKindOfClass:NSDictionary.class] ? orcaCounts(data[@"result"]) : nil;
    @synchronized (self) {
        // A removed pairing can be re-added while its previous request is pending.
        if (orcaHosts[selector] != host) return;
        host[@"counts"] = counts;
        latest[@"orca"] = combinedCounts(orcaHosts, incompleteList);
    }
    int delay = nextDelay(counts, retry);
    [self after:delay run:^{ [self pollHost:selector host:host retry:counts ? 0 : delay]; }];
}

- (void)refreshHosts {
    id data = [self query:@[@"orca", @"environment", @"list", @"--json"]];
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
    @synchronized (self) {
        incompleteList = partial;
        for (NSString *key in orcaHosts.allKeys)
            if (![selectors containsObject:key]) [orcaHosts removeObjectForKey:key];
        for (NSString *key in selectors) {
            if (orcaHosts[key]) continue;
            NSMutableDictionary *host = [NSMutableDictionary dictionary];
            orcaHosts[key] = host;
            [self after:0 run:^{ [self pollHost:key host:host retry:0]; }];
        }
        latest[@"orca"] = combinedCounts(orcaHosts, partial);
    }
    [self after:partial ? 15 : 300 run:^{ [self refreshHosts]; }];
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

static BOOL finiteNumber(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        && isfinite([value doubleValue]);
}

static NSString *weatherSymbol(NSNumber *code, NSNumber *day) {
    if (!code || code.doubleValue != code.intValue || !day || (day.doubleValue != 0 && day.doubleValue != 1)) return nil;
    return condition(code.intValue, day.boolValue);
}

static NSDictionary *weather(id current) {
    if (![current isKindOfClass:NSDictionary.class]) return nil;
    for (NSString *key in @[@"temperature_2m", @"relative_humidity_2m", @"weather_code", @"is_day", @"wind_speed_10m"])
        if (!finiteNumber(current[key])) return nil;
    NSNumber *humidity = current[@"relative_humidity_2m"], *wind = current[@"wind_speed_10m"];
    if (humidity.doubleValue < 0 || humidity.doubleValue > 100 || wind.doubleValue < 0) return nil;
    NSString *symbol = weatherSymbol(current[@"weather_code"], current[@"is_day"]);
    if (!symbol) return nil;
    return @{@"symbol":symbol, @"temp":[NSString stringWithFormat:@"%.1f°C", [current[@"temperature_2m"] doubleValue]],
             @"humidity":[NSString stringWithFormat:@"%d%%", humidity.intValue],
             @"wind":[NSString stringWithFormat:@"%.1f m/s", wind.doubleValue]};
}

static NSDateFormatter *localTime(void);

static NSNumber *forecastNumber(id values, NSUInteger index) {
    if (![values isKindOfClass:NSArray.class] || index >= [values count]) return nil;
    return finiteNumber(values[index]) ? values[index] : nil;
}

static NSString *degrees(NSNumber *value) {
    return value && fabs(value.doubleValue) < 150 ? [NSString stringWithFormat:@"%ld°", lround(value.doubleValue)] : @"—";
}

static NSArray *forecast(id series, BOOL daily, NSDate *now) {
    if (![series isKindOfClass:NSDictionary.class] || ![series[@"time"] isKindOfClass:NSArray.class]) return nil;
    NSArray *times = series[@"time"];
    NSDateFormatter *key = localTime(), *label = localTime();
    key.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    key.dateFormat = daily ? @"yyyy-MM-dd" : @"yyyy-MM-dd'T'HH':00'";
    label.dateFormat = daily ? @"E" : @"H시";
    NSMutableArray *rows = [NSMutableArray array];
    BOOL found = NO;
    for (int i = 0; i < (daily ? 7 : 6); i++) {
        NSDate *date = [now dateByAddingTimeInterval:daily ? i * 86400 : (i + 1) * 3600];
        NSUInteger index = [times indexOfObject:[key stringFromDate:date]];
        if (index != NSNotFound) found = YES;
        NSNumber *rain = forecastNumber(series[daily ? @"precipitation_probability_max" : @"precipitation_probability"], index);
        NSNumber *day = daily ? @1 : forecastNumber(series[@"is_day"], index);
        NSMutableDictionary *row = [NSMutableDictionary dictionary];
        row[@"label"] = daily && !i ? @"오늘" : [label stringFromDate:date];
        row[@"symbol"] = weatherSymbol(forecastNumber(series[@"weather_code"], index), day);
        row[@"rain"] = rain && rain.doubleValue >= 0 && rain.doubleValue <= 100
            ? [NSString stringWithFormat:@"%.0f%%", rain.doubleValue] : @"—";
        if (daily) {
            row[@"low"] = degrees(forecastNumber(series[@"temperature_2m_min"], index));
            row[@"high"] = degrees(forecastNumber(series[@"temperature_2m_max"], index));
        } else row[@"temp"] = degrees(forecastNumber(series[@"temperature_2m"], index));
        [rows addObject:row];
    }
    return found ? rows : nil;
}

static NSString *weatherURL(NSSet *enabled, NSDictionary *location) {
    BOOL clock = [enabled containsObject:@"clock-weather"], daily = [enabled containsObject:@"weather-daily"];
    BOOL weekly = [enabled containsObject:@"weather-weekly"];
    if (!clock && !daily && !weekly) return nil;
    NSMutableString *url = [NSMutableString stringWithFormat:
        @"https://api.open-meteo.com/v1/forecast?latitude=%.6f&longitude=%.6f&timezone=Asia%%2FSeoul",
        [location[@"latitude"] doubleValue], [location[@"longitude"] doubleValue]];
    if (clock || daily)
        [url appendString:@"&current=temperature_2m,weather_code,relative_humidity_2m,is_day,wind_speed_10m&wind_speed_unit=ms"];
    if (daily) [url appendString:@"&hourly=temperature_2m,weather_code,is_day,precipitation_probability"];
    if (daily || weekly)
        [url appendFormat:@"&daily=temperature_2m_min,temperature_2m_max,weather_code,precipitation_probability_max&forecast_days=%d",
                          weekly ? 7 : 2];
    return url;
}

- (void)pollWeather:(NSString *)url {
    id data = [self query:@[@"/usr/bin/curl", @"-q", @"-fsS", @"--max-time", @"10", url]];
    if (![data isKindOfClass:NSDictionary.class]) data = nil;
    NSDate *now = NSDate.date;
    NSArray *hours = forecast(data[@"hourly"], NO, now), *days = forecast(data[@"daily"], YES, now);
    @synchronized (self) {
        forecastDate = now;
        latest[@"weather"] = weather(data[@"current"]);
        latest[@"hourly"] = hours;
        latest[@"daily"] = days;
    }
    int nextHour = 3600 - (NSInteger)now.timeIntervalSince1970 % 3600;
    [self after:MIN(600, nextHour) run:^{ [self pollWeather:url]; }];
}

- (NSArray *)rexList:(NSArray *)args key:(NSString *)key {
    id data = [self query:[args arrayByAddingObjectsFromArray:@[@"--json", @"--autostart=false"]]];
    if (![data isKindOfClass:NSDictionary.class]) return nil;
    return [data[key] isKindOfClass:NSArray.class] ? data[key] : nil;
}

- (NSArray *)rexCounts {
    NSArray *sessions = [self rexList:@[@"rex", @"ls"] key:@"sessions"];
    if (!sessions) return nil;
    NSUInteger windows = 0, panes = 0;
    for (id session in sessions) {
        if (![session isKindOfClass:NSDictionary.class]) return nil;
        NSString *sid = session[@"session_id"];
        if (![sid isKindOfClass:NSString.class] || !sid.length) return nil;
        NSArray *w = [self rexList:@[@"rex", @"window", @"ls", @"-s", sid] key:@"windows"];
        NSArray *b = [self rexList:@[@"rex", @"block", @"ls", @"-s", sid] key:@"blocks"];
        if (!w || !b) return nil;
        windows += w.count;
        panes += b.count;
    }
    return @[@(sessions.count), @(windows), @(panes)];
}

enum { sampleCount = 30 };

static BOOL metricNumber(id value, double maximum) {
    return finiteNumber(value) && [value doubleValue] >= 0 && [value doubleValue] <= maximum;
}

static NSDictionary<NSString *, NSNumber *> *metrics(id data) {
    if (![data isKindOfClass:NSDictionary.class]) return @{};
    NSMutableDictionary *sample = [NSMutableDictionary dictionary];
    id cpu = data[@"cpu_usage_pct"], gpu = data[@"gpu_scaled_ratio"], power = data[@"sys_power"];
    if (metricNumber(cpu, 1)) sample[@"cpu"] = @(100 * [cpu doubleValue]);
    if (metricNumber(gpu, 1)) sample[@"gpu"] = @(100 * [gpu doubleValue]);
    if (metricNumber(power, INFINITY)) sample[@"power"] = power;
    NSDictionary *memory = data[@"memory"], *temperature = data[@"temp"];
    if ([memory isKindOfClass:NSDictionary.class]) {
        id used = memory[@"ram_usage"], total = memory[@"ram_total"];
        if (metricNumber(total, INFINITY) && [total doubleValue] > 0) {
            sample[@"ram_total"] = @([total doubleValue] / 1073741824);
            if (metricNumber(used, [total doubleValue])) sample[@"ram"] = @([used doubleValue] / 1073741824);
        }
    }
    if ([temperature isKindOfClass:NSDictionary.class] && metricNumber(temperature[@"cpu_temp_avg"], INFINITY))
        sample[@"temp"] = temperature[@"cpu_temp_avg"];
    return [sample copy];
}

- (void)streamMetrics:(int)interval {
    NSTask *task = [self launch:@[@"macmon", @"pipe", @"-i", @(interval * 1000).stringValue]];
    if (!task) return;
    NSPipe *output = task.standardOutput;
    int fd = dup(output.fileHandleForReading.fileDescriptor);
    FILE *pipe = fd < 0 ? NULL : fdopen(fd, "r");
    if (!pipe) {
        if (fd >= 0) close(fd);
        [task terminate];
        [self finish:task];
        return;
    }
    NSMutableArray *history = [NSMutableArray array];
    char *line = NULL;
    size_t capacity = 0;
    ssize_t length;
    while ((length = getline(&line, &capacity, pipe)) > 0) {
        @autoreleasepool {
            NSData *json = [NSData dataWithBytes:line length:length];
            NSDictionary *sample = metrics([NSJSONSerialization JSONObjectWithData:json options:0 error:NULL]);
            if (history.count == sampleCount) [history removeObjectAtIndex:0];
            [history addObject:sample];
            @synchronized (self) { latest[@"metrics"] = [history copy]; }
        }
    }
    free(line);
    fclose(pipe);
    [self finish:task];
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

static NSArray *articles(NSData *data, NSUInteger limit) {
    if (!data || [data rangeOfData:[@"<!DOCTYPE" dataUsingEncoding:NSUTF8StringEncoding]
                           options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) return nil;
    NSXMLDocument *xml = [[NSXMLDocument alloc] initWithData:data options:NSXMLNodeLoadExternalEntitiesNever error:NULL];
    NSXMLElement *root = xml.rootElement;
    BOOL atom = [root.localName isEqual:@"feed"] && [root.URI isEqual:@"http://www.w3.org/2005/Atom"];
    NSXMLElement *channel = atom ? root : [root elementsForName:@"channel"].firstObject;
    NSMutableArray *items = [NSMutableArray array];
    for (NSXMLElement *item in [channel elementsForName:atom ? @"entry" : @"item"]) {
        NSString *title = [[item elementsForName:@"title"].firstObject.stringValue
                           stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *source = atom ? @"" : [item elementsForName:@"source"].firstObject.stringValue ?: @"";
        NSString *suffix = [@" - " stringByAppendingString:source];
        if (source.length && [title hasSuffix:suffix]) title = [title substringToIndex:title.length-suffix.length];
        if (!title.length) continue;
        [items addObject:@{@"title":title, @"source":source}];
        if (items.count == limit) break;
    }
    return items.count ? items : nil;
}

- (void)poll:(NSString *)key every:(int)seconds fetch:(id (^)(void))fetch {
    id value = fetch();
    @synchronized (self) { latest[key] = value; }
    [self after:seconds run:^{ [self poll:key every:seconds fetch:fetch]; }];
}

- (void)start:(NSDictionary *)config {
    tasks = [NSMutableSet set];
    timers = [NSMutableSet set];
    latest = [NSMutableDictionary dictionary];
    NSMutableSet *enabled = [NSMutableSet set];
    for (NSArray *slot in config[@"slots"]) [enabled addObjectsFromArray:slot];
    if ([enabled containsObject:@"agents"]) {
        NSMutableDictionary *local = [NSMutableDictionary dictionary];
        orcaHosts = [@{@"local":local} mutableCopy];
        incompleteList = YES;
        [self after:0 run:^{ [self pollHost:@"local" host:local retry:0]; }];
        [self after:0 run:^{ [self refreshHosts]; }];
        [self after:0 run:^{ [self poll:@"rex" every:30 fetch:^id{ return [self rexCounts]; }]; }];
    }
    NSString *forecastURL = weatherURL(enabled, config[@"weather"]);
    if (forecastURL) [self after:0 run:^{ [self pollWeather:forecastURL]; }];
    PersonalSources *personal = [PersonalSources new];
    if ([enabled containsObject:@"now-playing"])
        [self after:0 run:^{ [self poll:@"now-playing" every:2 fetch:^id{ return [personal nowPlaying]; }]; }];
    if ([enabled containsObject:@"calendar"] && [config[@"showEvents"] boolValue])
        [self after:0 run:^{ [self poll:@"calendar" every:15 fetch:^id{ return [personal calendar]; }]; }];
    for (NSString *feed in @[@"news", @"geeknews"]) {
        if (![enabled containsObject:feed]) continue;
        NSString *url = @"https://news.hada.io/rss/news";
        if ([feed isEqual:@"news"]) {
            NSString *category = config[@"category"];
            NSString *topic = [category isEqual:@"top"] ? @"" : [@"/headlines/section/topic/" stringByAppendingString:category.uppercaseString];
            url = [NSString stringWithFormat:@"https://news.google.com/rss%@?hl=ko&gl=KR&ceid=KR:ko", topic];
        }
        __block NSArray *cached;
        [self after:0 run:^{
            [self poll:feed every:[config[@"refresh"] intValue] fetch:^id{
                NSData *data = [self output:@[@"/usr/bin/curl", @"-q", @"-fsSL", @"--proto", @"=https",
                    @"--max-filesize", @"4194304", @"--max-time", @"15", url]];
                cached = articles(data, [config[@"limit"] unsignedIntegerValue]) ?: cached;
                return cached ?: @[];
            }];
        }];
    }
    if ([enabled containsObject:@"codex"]) {
        [self after:0 run:^{
            [self poll:@"codex" every:300 fetch:^id{
                return limits([self query:@[@"codexbar", @"usage", @"--provider", @"codex", @"--json", @"--no-credits"]]);
            }];
        }];
    }
    if ([enabled containsObject:@"system"]) {
        [self after:0 run:^{
            [self poll:@"metrics" every:30 fetch:^id{
                [self streamMetrics:[config[@"interval"] intValue]];
                return nil;
            }];
        }];
    }
}
@end

static DashboardCollectors *collectors;

void stopDashboard(void) {
    @synchronized (DashboardCollectors.class) {
        [collectors stop];
        collectors = nil;
    }
}

void startDashboard(NSDictionary *config) {
    @synchronized (DashboardCollectors.class) {
        [collectors stop];
        settings = config;
        started = NSProcessInfo.processInfo.systemUptime;
        collectors = [DashboardCollectors new];
        [collectors start:config];
    }
}

NSDictionary<NSString *, id> *dashboardSnapshot(void) {
    @synchronized (DashboardCollectors.class) { return [collectors snapshot] ?: @{}; }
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
       violet=0xc2a0ff, sky=0x60caff, amber=0xffbd54, rose=0xff8eac };

static void icon(NSString *name, int x, int size, unsigned rgb, int centerY) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    if (!image) return;
    image = [image imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[color(rgb)]]];
    NSSize s = image.size;
    CGFloat scale = size / MAX(s.width, s.height);
    CGFloat w = s.width * scale, h = s.height * scale;
    [image drawInRect:NSMakeRect(x+(size-w)/2, 480-centerY-h/2, w, h)];
}

static void drawSeconds(NSInteger seconds) {
    bar(716, 31, 65, 48, 0x090e16);
    label([NSString stringWithFormat:@"%02ld", (long)(seconds % 60)], 720, 34, 36, mint);
}

static NSDateFormatter *localTime(void) {
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"ko_KR"];
    fmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Seoul"];
    return fmt;
}

static void drawClock(NSDictionary *snapshot, NSDate *now, NSInteger seconds, BOOL compact) {
    NSDateFormatter *fmt = localTime();
    fmt.dateFormat = @"yyyy년 M월 d일 EEEE";
    label([fmt stringFromDate:now], compact ? 28 : 26, compact ? 2 : 21, compact ? 26 : 34, ink);
    fmt.dateFormat = @"HH:mm";
    label([fmt stringFromDate:now], compact ? 520 : 510, 0, compact ? 62 : 70, ink);
    drawSeconds(seconds);
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [settings[@"weather"][@"location"] drawInRect:NSMakeRect(28, 480-(compact ? 73 : 115), compact ? 120 : 182, 28)
        withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:compact ? 17 : 22 weight:NSFontWeightSemibold],
                         NSForegroundColorAttributeName:color(sky), NSParagraphStyleAttributeName:style}];
    NSDictionary *w = snapshot[@"weather"];
    if (w) {
        int center = compact ? 61 : 97;
        icon(w[@"symbol"], compact ? 156 : 217, compact ? 24 : 38, amber, center);
        label(w[@"temp"], compact ? 184 : 266, compact ? 49 : 81, compact ? 18 : 26, ink);
        icon(@"drop.fill", compact ? 274 : 429, compact ? 16 : 25, sky, center);
        label(w[@"humidity"], compact ? 295 : 463, compact ? 49 : 82, compact ? 17 : 24, sky);
        icon(@"wind", compact ? 366 : 623, compact ? 20 : 32, muted, center);
        label(w[@"wind"], compact ? 392 : 665, compact ? 49 : 82, compact ? 17 : 24, muted);
    } else label(@"—", compact ? 156 : 217, compact ? 49 : 83, compact ? 17 : 22, muted);
}

static void centered(NSString *text, int centerX, int centerY, int width, int size, unsigned rgb) {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightSemibold];
    CGFloat height = ceil(font.ascender - font.descender + font.leading);
    [text drawInRect:NSMakeRect(centerX-width/2, 480-centerY-height/2, width, height)
      withAttributes:@{NSParagraphStyleAttributeName:style, NSFontAttributeName:font, NSForegroundColorAttributeName:color(rgb)}];
}

static NSString *temperatureRange(NSDictionary *day) {
    return day ? [NSString stringWithFormat:@"%@ / %@", day[@"low"], day[@"high"]] : @"—";
}

static void drawForecast(NSDictionary *snapshot, BOOL weekly, int top, int height) {
    NSArray *entries = snapshot[weekly ? @"daily" : @"hourly"];
    NSDictionary *today = [snapshot[@"daily"] firstObject], *current = snapshot[@"weather"];
    int center = top + height/2;
    int rows = height >= 114 ? 4 : height >= 66 ? 3 : 2;
    int lineHeight = MIN(40, (height-6)/rows), first = center - (rows-1)*lineHeight/2;
    int size = MIN(19, lineHeight*0.78);
    if (!weekly) {
        centered(rows == 2 ? @"현재" : settings[@"weather"][@"location"], 100, first, 160, size, sky);
        if (current) icon(current[@"symbol"], 29, size+2, amber, first+lineHeight);
        centered(current[@"temp"] ?: @"—", 108, first+lineHeight, 112, size+2, ink);
        if (rows >= 3) centered(temperatureRange(today), 100, first+2*lineHeight, 162, size, muted);
        if (rows == 4) centered([@"강수 " stringByAppendingString:today[@"rain"] ?: @"—"], 100, first+3*lineHeight, 162, size, sky);
        bar(183, first-lineHeight/3, 2, rows*lineHeight-lineHeight/3, line);
    }
    if (!entries.count) {
        centered(weekly ? @"주간 날씨  —" : @"시간별 날씨  —", weekly ? 400 : 488, center, 512, size, muted);
        return;
    }
    int stride = weekly ? 108 : 98;
    for (NSUInteger i = 0; i < entries.count; i++) {
        NSDictionary *item = entries[i];
        int x = (weekly ? 76 : 246) + (int)i*stride;
        centered(item[@"label"], x-(rows == 4 ? 0 : 12), first, stride-24, size, weekly && !i ? mint : muted);
        if (item[@"symbol"]) {
            int iconSize = rows == 4 ? lineHeight-6 : size+2;
            icon(item[@"symbol"], rows == 4 ? x-iconSize/2 : x+13, iconSize, amber, rows == 4 ? first+lineHeight : first);
        }
        int y = first + (rows == 4 ? 2 : 1)*lineHeight;
        centered(weekly ? temperatureRange(item) : item[@"temp"], x, y, stride-2, weekly ? MIN(16, size) : size, ink);
        if (rows >= 3) centered(item[@"rain"], x, y+lineHeight, stride-4, size, sky);
    }
}

static void drawMusic(NSDictionary *song, NSDate *now, int top, int height) {
    int center = top + height/2, size = MIN(160, height-10);
    NSString *state = song[@"state"];
    if (!song[@"title"]) {
        NSString *message = [state isEqual:@"denied"] ? @"음악 앱 자동화 권한이 필요합니다" :
            [state isEqual:@"unavailable"] ? @"곡 정보를 불러올 수 없습니다" :
            song ? @"재생 중인 음악이 없습니다" : @"음악을 확인하는 중…";
        icon(@"music.note", 175, MIN(34, size), rose, center);
        centered(message, 425, center, 418, MIN(24, size), muted);
        return;
    }
    NSImage *art = song[@"artwork"];
    if (art) [art drawInRect:NSMakeRect(28, 480-center-size/2, size, size)];
    else icon(@"music.note", 28+size/6, size*2/3, rose, center);
    BOOL compact = height < 74;
    int x = size+46, step = MIN(44, (height-6)/3), y = center-(compact ? 3 : step);
    int titleX = x+30, titleWidth = (compact ? 608 : 772) - titleX;
    icon([state isEqual:@"paused"] ? @"pause.fill" : @"play.fill", x, MIN(21, size), rose, y);
    NSString *title = song[@"title"], *artist = song[@"artist"];
    int titleSize = compact ? 20 : MIN(31, step*0.8);
    NSDictionary *attrs = @{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:titleSize weight:NSFontWeightSemibold],
                            NSForegroundColorAttributeName:color(ink)};
    NSSize text = [title sizeWithAttributes:attrs];
    if (compact && artist.length && text.width > titleWidth) {
        int artistWidth = titleWidth/3;
        centered(artist, 608-artistWidth/2, y, artistWidth, 17, muted);
        titleWidth -= artistWidth + 12;
    } else if (compact && artist.length && text.width + [@"  ·  …" sizeWithAttributes:attrs].width <= titleWidth) {
        title = [title stringByAppendingFormat:@"  ·  %@", artist];
    }
    double offset = musicTitleOffset(song, now, text.width-titleWidth);
    if (offset >= 0) {
        [NSGraphicsContext saveGraphicsState];
        int lineHeight = compact ? height-10 : step;
        NSRectClip(NSMakeRect(titleX, 480-y-lineHeight/2, titleWidth, lineHeight));
        [title drawAtPoint:NSMakePoint(titleX-offset, 480-y-text.height/2) withAttributes:attrs];
        [NSGraphicsContext restoreGraphicsState];
    } else centered(title, titleX+titleWidth/2, y, titleWidth, titleSize, ink);
    double duration = [song[@"duration"] doubleValue], position = musicPosition(song, now);
    NSString *time = musicTime(position);
    if (duration > 0) time = [time stringByAppendingFormat:@" / %@", musicTime(duration)];
    int right = 772, baseline = top+height-6;
    if (compact) centered(time, 693, y, 166, 17, muted);
    else {
        if ([song[@"album"] length])
            artist = artist.length ? [artist stringByAppendingFormat:@"  ·  %@", song[@"album"]] : song[@"album"];
        centered(artist, (x+772)/2, center, 772-x, MIN(22, step*0.74), muted);
        baseline = center+step;
        right = 590;
        centered(time, duration > 0 ? 686 : (x+772)/2, baseline, 172, MIN(19, step*0.74), ink);
    }
    if (duration > 0) {
        int thickness = compact ? 3 : 6;
        bar(x, baseline-thickness/2, right-x, thickness, line);
        bar(x, baseline-thickness/2, lround((right-x)*position/duration), thickness, [state isEqual:@"paused"] ? 0xffffff : rose);
    }
}

static void drawCalendar(NSDictionary *calendar, NSDate *now, int top, int height) {
    int center = top+height/2;
    BOOL grid = height >= 126, show = [settings[@"showEvents"] boolValue];
    if (grid) {
        MIMOCalendarMonth month = calendarMonth(now);
        int rows = 1 + (int)(month.leadingDays+month.days+6)/7;
        int step = MIN(44, (height-8)/rows), first = center-(rows-1)*step/2;
        NSArray *names = @[@"일",@"월",@"화",@"수",@"목",@"금",@"토"];
        for (int i = 0; i < 7; i++)
            centered(names[i], 50+50*i, first, 46, MIN(18, step*0.74), i == 0 ? rose : i == 6 ? sky : muted);
        for (int day = 1; day <= month.days; day++) {
            int index = (int)month.leadingDays+day-1, x = 50+50*(index%7), y = first+step*(1+index/7);
            if (day == month.day) bar(x-17, y-step/2, 34, step, mint);
            centered(@(day).stringValue, x, y, 40, MIN(24, step*0.75), day == month.day ? 0x090e16 : ink);
        }
        bar(399, top+12, 2, height-24, line);
    }
    NSDateFormatter *fmt = localTime();
    fmt.dateFormat = @"yyyy년 M월 d일 EEEE";
    NSArray *events = calendar[@"events"];
    int count = grid ? MAX(1, MIN((int)events.count, 3)) : 1;
    int step = MIN(48, (height-12)/(count+1)), y = center-(grid && show ? count*step/2 : 0);
    centered([fmt stringFromDate:now], grid ? 592 : show ? 164 : 400, y, grid ? 364 : show ? 294 : 740,
             grid && show ? MIN(25, step*0.72) : MIN(show ? 24 : 29, height*0.55), mint);
    if (!show) return;
    int x = grid ? 592 : 545, width = grid ? 364 : 446;
    if (!events.count) {
        NSString *state = calendar[@"state"];
        NSString *message = [state isEqual:@"ready"] ? @"예정된 일정이 없습니다" :
            [state isEqual:@"denied"] ? @"캘린더 접근 권한이 필요합니다" :
            [state isEqual:@"unavailable"] ? @"일정을 불러올 수 없습니다" : @"일정을 확인하는 중…";
        centered(message, x, grid ? y+step : y, width, 19, muted);
        return;
    }
    for (int i = 0; i < count; i++) {
        NSDictionary *item = events[i];
        fmt.dateFormat = [item[@"allDay"] boolValue] ? @"M/d 종일" : @"M/d HH:mm";
        if (grid) y += step;
        centered([fmt stringFromDate:item[@"start"]], x-width/2+57, y, 114, 17, sky);
        centered(item[@"title"], x+61, y, width-122, 19, ink);
    }
}

static void drawAgents(NSDictionary *snapshot) {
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
}

NSArray<NSNumber *> *metricSamples(NSArray<NSDictionary<NSString *, NSNumber *> *> *history, NSString *name) {
    NSUInteger first = history.count;
    while (first && metricNumber(history[first-1][name], INFINITY)) first--;
    NSMutableArray *samples = [NSMutableArray arrayWithCapacity:history.count-first];
    for (NSUInteger i = first; i < history.count; i++) [samples addObject:history[i][name]];
    return [samples copy];
}

static NSPoint sampleRange(NSArray<NSNumber *> *samples) {
    double low = samples.firstObject.doubleValue, high = low;
    for (NSNumber *sample in samples) {
        double value = sample.doubleValue;
        low = MIN(low, value);
        high = MAX(high, value);
    }
    return NSMakePoint(low, high);
}

static void drawSystem(NSDictionary *snapshot) {
    NSArray *history = snapshot[@"metrics"];
    NSDictionary *current = history.lastObject;
    unsigned colors[] = {mint, violet, sky, amber, rose};
    NSArray *names = settings[@"metrics"];
    int stride = 768 / (int)names.count;
    for (NSUInteger column = 0; column < names.count; column++) {
        NSString *name = names[column];
        NSUInteger i = [systemMetricNames() indexOfObject:name];
        NSArray<NSNumber *> *samples = metricSamples(history ?: @[], name);
        int x = 28 + stride*column;
        if (column) bar(x-13, 304, 2, 163, line);
        bar(x, 305, 5, 20, colors[i]);
        NSString *title = [name isEqual:@"power"] && names.count <= 3 ? @"SYSTEM POWER" : name.uppercaseString;
        label(title, x+14, 301, 20, colors[i]);
        if (!samples.count) {
            label(@"—", x, 330, 39, ink);
            continue;
        }
        NSString *format = @[@"%.0f%%", @"%.0f%%", @"%.1f GiB", @"%.1f W", @"%.1f°C"][i];
        label([NSString stringWithFormat:format, samples.lastObject.doubleValue], x, 328, names.count >= 4 ? 24 : 38, ink);
        double ceiling = i == 2 ? [current[@"ram_total"] doubleValue] : i == 4 ? 120 : 100;
        NSPoint range = sampleRange(samples);
        if (i == 3) ceiling = MAX(25, ceil(range.y / 5) * 5);
        int baseline = 40;
        bar(x, 480-baseline, stride-24, 1, line);
        NSBezierPath *trace = [NSBezierPath bezierPath];
        CGFloat step = (stride-24.0)/(sampleCount-1);
        CGFloat left = x + (sampleCount-samples.count)*step;
        NSPoint point = NSZeroPoint;
        for (NSNumber *sample in samples) {
            point = NSMakePoint(left + trace.elementCount*step, baseline + 55*MIN(sample.doubleValue/ceiling, 1));
            if (trace.empty) [trace moveToPoint:point];
            else [trace lineToPoint:point];
        }
        [color(colors[i]) set];
        trace.lineWidth = 2.5;
        trace.lineJoinStyle = NSLineJoinStyleRound;
        [trace stroke];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(point.x-3, point.y-3, 6, 6)] fill];
        [trace lineToPoint:NSMakePoint(point.x, baseline)];
        [trace lineToPoint:NSMakePoint(left, baseline)];
        [trace closePath];
        [[color(colors[i]) colorWithAlphaComponent:0.15] setFill];
        [trace fill];
        BOOL compact = names.count >= 4;
        label([@"↓  " stringByAppendingFormat:format, range.x], x, compact ? 443 : 448, compact ? 12 : 16, muted);
        label([@"↑  " stringByAppendingFormat:format, range.y], compact ? x : x + stride/2,
              compact ? 460 : 448, compact ? 12 : 16, colors[i]);
    }
}

static void drawCodex(NSDictionary *snapshot) {
    NSDateFormatter *fmt = localTime();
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

static void drawNews(NSArray *items, NSUInteger page) {
    if (!items.count) {
        label(items ? @"뉴스를 불러올 수 없습니다" : @"뉴스를 불러오는 중…", 28, 195, 24, muted);
        return;
    }
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    NSDictionary *headline = @{NSFontAttributeName:[NSFont systemFontOfSize:24 weight:NSFontWeightSemibold],
                               NSForegroundColorAttributeName:color(ink), NSParagraphStyleAttributeName:style};
    NSDictionary *publisher = @{NSFontAttributeName:[NSFont systemFontOfSize:18 weight:NSFontWeightMedium],
                                NSForegroundColorAttributeName:color(mint), NSParagraphStyleAttributeName:style};
    NSUInteger rows = MIN(5UL, items.count);
    for (NSUInteger row = 0; row < rows; row++) {
        NSDictionary *item = items[(page * rows + row) % items.count];
        style.lineBreakMode = [item[@"source"] length] ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail;
        NSMutableAttributedString *line = [[NSMutableAttributedString alloc] initWithString:item[@"title"] attributes:headline];
        if ([item[@"source"] length]) {
            NSString *source = [NSString stringWithFormat:@" [%@]", item[@"source"]];
            [line appendAttributedString:[[NSAttributedString alloc] initWithString:source attributes:publisher]];
        }
        int y = 193 - 18*(int)(rows-1) + 36*(int)row;
        [line drawInRect:NSMakeRect(28, 480-y-34, 744, 34)];
    }
}

static NSString *widgetAt(NSArray *slot, NSUInteger elapsed, NSUInteger rotate) {
    return slot[(elapsed / rotate) % slot.count];
}

void drawDashboard(void) {
    static NSDictionary *previous;
    static NSInteger minute = -1;
    static NSUInteger lastElapsed, newsSeconds[2];
    static BOOL newsVisible[2];
    NSArray *feeds = @[@"news", @"geeknews"];
    NSDictionary *snapshot = dashboardSnapshot();
    NSDate *now = NSDate.date;
    NSInteger seconds = (NSInteger)now.timeIntervalSince1970;
    NSUInteger elapsed = NSProcessInfo.processInfo.systemUptime - started;
    NSUInteger rotate = [settings[@"rotate"] unsignedIntegerValue];
    NSUInteger articleSeconds = [settings[@"articleSeconds"] unsignedIntegerValue];
    BOOL redraw = minute != seconds/60 || ![snapshot isEqual:previous] ||
                  elapsed/rotate != lastElapsed/rotate;
    for (NSUInteger i = 0; i < feeds.count; i++) {
        NSUInteger oldPage = newsSeconds[i] / articleSeconds;
        if (newsVisible[i] && [previous[feeds[i]] count]) newsSeconds[i] += elapsed - lastElapsed;
        redraw |= newsSeconds[i] / articleSeconds != oldPage;
        newsVisible[i] = NO;
    }
    previous = snapshot;
    lastElapsed = elapsed;
    minute = seconds/60;
    if (redraw) {
        bar(0, 0, 800, 480, 0x090e16);
        NSArray *heights = settings[@"heights"];
        int first = [heights[0] intValue], second = first + [heights[1] intValue];
        bar(28, first, 744, 2, line);
        bar(28, second, 744, 2, line);
    }
    int tops[] = {0,0,0}, heights[] = {[settings[@"heights"][0] intValue],
        [settings[@"heights"][1] intValue], [settings[@"heights"][2] intValue]};
    tops[1] = heights[0];
    tops[2] = tops[1] + heights[1];
    for (int i = 0; i < 3; i++) {
        NSString *widget = widgetAt(settings[@"slots"][i], elapsed, rotate);
        NSUInteger feed = [feeds indexOfObject:widget];
        BOOL clock = [widget isEqual:@"clock-weather"], news = feed != NSNotFound;
        BOOL music = [widget isEqual:@"now-playing"], calendar = [widget isEqual:@"calendar"];
        if (news) newsVisible[feed] = YES;
        if (!redraw && !clock && !(music && [snapshot[widget][@"state"] isEqual:@"playing"])) continue;
        BOOL middle = news || [widget isEqual:@"agents"];
        BOOL compactClock = clock && heights[i] <= 100;
        int center = compactClock ? heights[i]/2 : clock ? 64 : middle ? 209 : 385;
        CGFloat scale = compactClock ? 1 : MIN(1, heights[i] / (clock ? 127.0 : news ? 182.0 : middle ? 140.0 : 176.0));
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(NSMakeRect(0, 480-tops[i]-heights[i], 800, heights[i]));
        if (music || calendar || [widget isEqual:@"weather-daily"] || [widget isEqual:@"weather-weekly"]) {
            if (music) {
                if (!redraw) bar(0, tops[i]+2, 800, heights[i]-2, 0x090e16);
                drawMusic(snapshot[widget], now, tops[i], heights[i]);
            } else if (calendar) drawCalendar(snapshot[widget], now, tops[i], heights[i]);
            else drawForecast(snapshot, [widget isEqual:@"weather-weekly"], tops[i], heights[i]);
            [NSGraphicsContext restoreGraphicsState];
            continue;
        }
        CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
        CGContextTranslateCTM(ctx, 0, 480-tops[i]-heights[i]/2 - scale*(480-center));
        CGContextScaleCTM(ctx, 1, scale);
        if (!redraw) drawSeconds(seconds);
        else if (clock) drawClock(snapshot, now, seconds, heights[i] <= 100);
        else if (news) drawNews(snapshot[widget], newsSeconds[feed] / articleSeconds);
        else if (middle) drawAgents(snapshot);
        else if ([widget isEqual:@"system"]) drawSystem(snapshot);
        else drawCodex(snapshot);
        [NSGraphicsContext restoreGraphicsState];
    }
}

void testDashboard(void) {
    testPersonalSources();
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:800 pixelsHigh:480
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:3200 bitsPerPixel:32];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    NSDate *now = NSDate.date;
    NSString *longText = @"0123456789 0123456789 0123456789 0123456789 0123456789 0123456789";
    BOOL (^musicMoves)(NSString *, NSString *) = ^BOOL(NSString *title, NSString *state) {
        NSDictionary *song = @{@"state":state, @"titleStart":now, @"title":title, @"artist":longText};
        bar(0, 0, 800, 40, 0x090e16);
        drawMusic(song, now, 0, 40);
        NSData *before = [NSData dataWithBytes:bitmap.bitmapData length:3200 * 40];
        bar(0, 0, 800, 40, 0x090e16);
        drawMusic(song, [now dateByAddingTimeInterval:4], 0, 40);
        return memcmp(before.bytes, bitmap.bitmapData, before.length) != 0;
    };
    assert(!musicMoves(@"Short", @"playing") && !musicMoves(longText, @"paused"));
    assert(musicMoves(longText, @"playing") == !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion);
    drawMusic(@{@"state":@"paused", @"title":@"Short", @"position":@30, @"duration":@60}, now, 0, 40);
    const uint8_t *progress = bitmap.bitmapData + 34 * bitmap.bytesPerRow + 120 * 4;
    assert(progress[0] == 255 && progress[1] == 255 && progress[2] == 255);
    bar(0, 180, 800, 60, 0x090e16);
    drawNews(@[@{@"title":@"속보", @"source":@"서울신문"}], 0);
    BOOL inlineSource = NO;
    for (int y = 193; y < 227; y++) for (int x = 28; x < 200; x++) {
        const uint8_t *pixel = bitmap.bitmapData + y * bitmap.bytesPerRow + x * 4;
        if (pixel[0] < 130 && pixel[1] > 180) inlineSource = YES;
    }
    assert(inlineSource);
    [NSGraphicsContext restoreGraphicsState];
    NSDictionary *empty = @{@"slots":@[]};
    startDashboard(empty);
    DashboardCollectors *previous = collectors;
    [previous poll:@"rex" every:30 fetch:^id{ return @[@1, @2, @3]; }];
    NSDictionary *snapshot = dashboardSnapshot();
    assert([snapshot[@"rex"] isEqual:(@[@1, @2, @3])]);
    [previous poll:@"rex" every:30 fetch:^id{
        startDashboard(empty);
        return @[@4, @5, @6];
    }];
    assert(dashboardSnapshot().count == 0 && [snapshot[@"rex"] isEqual:(@[@1, @2, @3])]);
    assert(![previous launch:@[@"/usr/bin/true"]]);
    stopDashboard();
    stopDashboard();
    assert(dashboardSnapshot() && dashboardSnapshot().count == 0);
    NSArray *slot = @[@"agents", @"news"];
    assert([widgetAt(slot, 19, 20) isEqual:@"agents"]);
    assert([widgetAt(slot, 20, 20) isEqual:@"news"]);
    assert([widgetAt(slot, 40, 20) isEqual:@"agents"]);
    NSString *rss = @"<rss><channel><item><title>A &amp; B - Test</title><source>Test</source>"
        "</item><item><title>C</title></item></channel></rss>";
    NSArray *feed = articles([rss dataUsingEncoding:NSUTF8StringEncoding], 1);
    assert(feed.count == 1 && [feed[0][@"title"] isEqual:@"A & B"] && [feed[0][@"source"] isEqual:@"Test"]);
    NSString *atom = @"<feed xmlns='http://www.w3.org/2005/Atom'><title>GeekNews</title>"
        "<entry><title> </title></entry><entry><title> A &amp; B - 기술 </title><source>Site</source>"
        "<author><name>Author</name></author><content>Body</content></entry><entry><title>Next</title></entry></feed>";
    NSArray *geek = articles([atom dataUsingEncoding:NSUTF8StringEncoding], 1);
    assert(geek.count == 1 && [geek[0][@"title"] isEqual:@"A & B - 기술"] && ![geek[0][@"source"] length]);
    assert(!articles(nil, 10));
    NSDictionary *window = @{@"usedPercent":@9, @"windowMinutes":@300};
    NSDictionary *usage = limits(@[@{@"provider":@"codex", @"usage":@{@"secondary":window}}]);
    assert([usage[@300][@"used"] isEqual:@9] && !usage[@10080]);
    NSPoint range = sampleRange(@[@23.5,@20.5,@22]);
    assert(range.x == 20.5 && range.y == 23.5);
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
    assert(!weatherURL([NSSet setWithObject:@"news"], @{}));
    NSString *url = weatherURL([NSSet setWithObject:@"weather-daily"], @{});
    assert([url containsString:@"&hourly="] && [url containsString:@"&daily="] && [url containsString:@"&current="]);
    url = weatherURL([NSSet setWithObject:@"weather-weekly"], @{});
    assert([url containsString:@"&forecast_days=7"] && ![url containsString:@"&hourly="]);
    NSDate *night = [NSDate dateWithTimeIntervalSince1970:1704119400]; // Jan 1, 23:30 KST
    NSArray *hours = forecast(@{@"time":@[@"2024-01-01T23:00",@"2024-01-02T00:00",@"2024-01-02T01:00"],
        @"temperature_2m":@[@9,@(-2.3),@YES], @"weather_code":@[@3,@0], @"is_day":@[@0,@0],
        @"precipitation_probability":@[@100,@0,@101]}, NO, night);
    assert(hours.count == 6 && [hours[0][@"label"] isEqual:@"0시"] && [hours[0][@"temp"] isEqual:@"-2°"]);
    assert([hours[0][@"symbol"] isEqual:@"moon.stars.fill"] && [hours[0][@"rain"] isEqual:@"0%"]);
    assert([hours[1][@"temp"] isEqual:@"—"] && [hours[1][@"rain"] isEqual:@"—"] && !hours[1][@"symbol"]);
    NSArray *days = forecast(@{@"time":@[@"2024-01-02"], @"temperature_2m_min":@[@(-5)], @"temperature_2m_max":@[@4],
        @"weather_code":@[@71], @"precipitation_probability_max":@[@90]}, YES, night);
    assert(days.count == 7 && [days[0][@"label"] isEqual:@"오늘"] && [days[0][@"high"] isEqual:@"—"]);
    assert([days[1][@"label"] isEqual:@"화"] && [days[1][@"low"] isEqual:@"-5°"] && [days[1][@"high"] isEqual:@"4°"]);
    assert([days[1][@"symbol"] isEqual:@"cloud.snow.fill"] && [days[1][@"rain"] isEqual:@"90%"]);
    assert(!forecast(NSNull.null, NO, night) && !forecast(@{@"time":@[@42]}, YES, night));
    NSMutableDictionary *cached = [@{@"hourly":hours, @"daily":days} mutableCopy];
    expireForecast(cached, night, [night dateByAddingTimeInterval:1799]);
    assert(cached[@"hourly"] && cached[@"daily"]);
    expireForecast(cached, night, [night dateByAddingTimeInterval:1800]);
    assert(!cached[@"hourly"] && !cached[@"daily"]);
    [cached addEntriesFromDictionary:@{@"hourly":hours, @"daily":days}];
    expireForecast(cached, [night dateByAddingTimeInterval:-1801], night);
    assert(!cached[@"hourly"] && cached[@"daily"]);
    NSArray *agents = @[@{@"state":@"blocked"}, @{@"state":@"waiting"}, @{@"state":@"working"}];
    assert([orcaCounts(@{@"agents":agents}) isEqual:(@[@1,@2,@0])]);
    assert(orcaCounts(@{@"agents":agents, @"truncated":@NO}));
    assert(!orcaCounts(@{@"agents":agents, @"truncated":NSNull.null}));
    assert(!orcaCounts(@{@"agents":agents, @"truncated":@YES}));
    assert(!orcaCounts(nil));
    NSDictionary *memory = @{@"ram_usage":@2147483648, @"ram_total":@8589934592};
    NSDictionary *sample = metrics(@{@"cpu_usage_pct":@0.25, @"memory":memory, @"sys_power":@18.5,
                                      @"gpu_scaled_ratio":@0.5, @"temp":@{@"cpu_temp_avg":@62.5}});
    assert([sample isEqual:(@{@"cpu":@25,@"ram":@2,@"ram_total":@8,@"power":@18.5,@"gpu":@50,@"temp":@62.5})]);
    assert([metrics(@{@"gpu_scaled_ratio":@0})[@"gpu"] isEqual:@0]);
    assert(!metrics(@{@"cpu_usage_pct":@2})[@"cpu"]);
    assert([metrics(@{@"memory":memory})[@"ram"] isEqual:@2]);
    for (id bad in @[NSNull.null, @YES, @"12", @(-1), @(NAN), @(INFINITY)]) {
        NSDictionary *partial = metrics(@{@"cpu_usage_pct":@0.25, @"memory":memory, @"sys_power":bad,
                                          @"gpu_scaled_ratio":bad, @"temp":@{@"cpu_temp_avg":bad}});
        assert([partial[@"cpu"] isEqual:@25] && [partial[@"ram"] isEqual:@2]);
        assert(!partial[@"gpu"] && !partial[@"temp"] && !partial[@"power"]);
        assert(!metrics(@{@"cpu_usage_pct":bad})[@"cpu"]);
        assert(!metrics(@{@"memory":@{@"ram_usage":bad,@"ram_total":@8589934592}})[@"ram"]);
        assert(!metrics(@{@"memory":@{@"ram_usage":@0,@"ram_total":bad}})[@"ram"]);
    }
    assert(metrics(NSNull.null).count == 0 && metrics(nil).count == 0);
    assert(!metrics(@{@"memory":NSNull.null,@"temp":@[]})[@"temp"]);
    assert(!metrics(@{@"gpu_scaled_ratio":@1.1})[@"gpu"]);
    assert(!metrics(@{@"memory":@{@"ram_usage":@2,@"ram_total":@1}})[@"ram"]);
    assert(!metrics(@{@"memory":@{@"ram_usage":@0,@"ram_total":@0}})[@"ram"]);
    NSArray *history = @[sample, @{@"cpu":@30}, @{@"cpu":@35,@"gpu":@0}, @{@"cpu":@40,@"gpu":@10}];
    assert([metricSamples(history, @"gpu") isEqual:(@[@0,@10])]);
    assert([metricSamples(history, @"cpu") isEqual:(@[@25,@30,@35,@40])]);
    assert(metricSamples(history, @"temp").count == 0 && metricSamples(@[], @"cpu").count == 0);
    assert(metricSamples(@[sample, @{}], @"cpu").count == 0);
    range = sampleRange(metricSamples(history, @"gpu"));
    assert(range.x == 0 && range.y == 10);
    assert([parseDashboardConfig(@{}, NULL)[@"metrics"] isEqual:(@[@"cpu",@"ram",@"power"])]);
    assert([parseDashboardConfig(@{@"system":@{@"metrics":systemMetricNames()}}, NULL)[@"metrics"] isEqual:systemMetricNames()]);
    assert(!parseDashboardConfig(@{@"system":@{@"metrics":@[@"gpu",@"gpu"]}}, NULL));
    assert(!parseDashboardConfig(@{@"system":@{@"metrics":@[@"temperature"]}}, NULL));
}
