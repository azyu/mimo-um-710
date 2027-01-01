#import "dashboard.h"
#include <err.h>

NSArray<NSString *> *systemMetricNames(void) {
    return @[@"cpu",@"gpu",@"ram",@"power",@"temp"];
}

static BOOL number(id value, double low, double high) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        && [value doubleValue] >= low && [value doubleValue] <= high;
}

static id invalid(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"MIMOConfig" code:1
                                      userInfo:@{NSLocalizedDescriptionKey:message}];
    return nil;
}

static NSString *keyError(id section, NSArray *keys, NSString *name) {
    if (![section isKindOfClass:NSDictionary.class]) return [name stringByAppendingString:@" must be an object"];
    for (NSString *key in section)
        if (![keys containsObject:key]) return [NSString stringWithFormat:@"Unknown %@ key: %@", name, key];
    return nil;
}

static NSArray *choices(id value, NSArray *allowed, NSString *name, NSError **error) {
    NSArray *items = [value isKindOfClass:NSArray.class] ? value : @[value];
    if (!items.count || items.count > allowed.count || [NSSet setWithArray:items].count != items.count)
        return invalid(error, [name stringByAppendingString:@" needs a nonempty list of distinct names"]);
    for (id item in items)
        if (![allowed containsObject:item])
            return invalid(error, [NSString stringWithFormat:@"Invalid %@. Choose from %@", name,
                                   [allowed componentsJoinedByString:@", "]]);
    return items;
}

static BOOL integer(id value, int low, int high) {
    return number(value, low, high) && [value intValue] == [value doubleValue];
}

NSDictionary *loadConfig(NSString *path) {
    NSDictionary *input = @{};
    if (path || [NSFileManager.defaultManager fileExistsAtPath:@"config.json"]) {
        path = path ?: @"config.json";
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
        input = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
        if (!input) errx(1, "%s: %s", path.UTF8String, error.localizedDescription.UTF8String);
    }
    NSError *error = nil;
    NSDictionary *config = parseDashboardConfig(input, &error);
    if (!config) errx(1, "%s", error.localizedDescription.UTF8String);
    return config;
}

NSDictionary *parseDashboardConfig(NSDictionary *input, NSError **error) {
    NSString *problem = keyError(input, @[@"layout",@"heights",@"rotate",@"weather",@"news",@"system",@"calendar"], @"config");
    if (problem) return invalid(error, problem);
    NSDictionary *layout = input[@"layout"] ?: @{}, *weather = input[@"weather"] ?:
        @{@"location":@"서울시 강남구", @"latitude":@37.5172, @"longitude":@127.0473};
    NSDictionary *news = input[@"news"] ?: @{}, *system = input[@"system"] ?: @{};
    NSDictionary *calendar = input[@"calendar"] ?: @{};
    problem = keyError(layout, @[@"top",@"middle",@"bottom"], @"layout") ?:
        keyError(weather, @[@"location",@"latitude",@"longitude"], @"weather") ?:
        keyError(news, @[@"category",@"limit",@"refresh",@"rotate"], @"news") ?:
        keyError(system, @[@"interval",@"metrics"], @"system") ?:
        keyError(calendar, @[@"showEvents"], @"calendar");
    if (problem) return invalid(error, problem);
    if (![weather[@"location"] isKindOfClass:NSString.class] || ![weather[@"location"] length] ||
        !number(weather[@"latitude"], -90, 90) || !number(weather[@"longitude"], -180, 180))
        return invalid(error, @"weather requires location, latitude and longitude");
    NSNumber *showEvents = calendar[@"showEvents"] ?: @NO;
    if (![showEvents isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)showEvents) != CFBooleanGetTypeID())
        return invalid(error, @"calendar.showEvents must be a boolean");
    NSArray *widgets = @[@"clock-weather",@"agents",@"system",@"news",@"geeknews",@"codex",
                         @"now-playing",@"weather-daily",@"weather-weekly",@"calendar"];
    NSString *category = news[@"category"] ?: @"top";
    if (![@[@"top",@"nation",@"world",@"business",@"technology",@"science",@"sports"] containsObject:category])
        return invalid(error, @"Invalid news.category");
    NSArray *heights = input[@"heights"] ?: @[@80,@200,@200];
    if (![heights isKindOfClass:NSArray.class] || heights.count != 3)
        return invalid(error, @"heights must contain three integers that sum to 480");
    int total = 0;
    for (id height in heights) {
        if (!integer(height, 40, 400)) return invalid(error, @"height must be an integer from 40 to 400");
        total += [height intValue];
    }
    if (total != 480) return invalid(error, @"heights must sum to 480");
    NSMutableArray *slots = [NSMutableArray array];
    NSDictionary *defaults = @{@"top":@"clock-weather", @"middle":@"agents", @"bottom":@"system"};
    for (NSString *key in @[@"top",@"middle",@"bottom"]) {
        NSArray *slot = choices(layout[key] ?: defaults[key], widgets,
                                [@"layout." stringByAppendingString:key], error);
        if (!slot) return nil;
        [slots addObject:slot];
    }
    NSArray *selected = choices(system[@"metrics"] ?: @[@"cpu",@"ram",@"power"],
                                systemMetricNames(), @"system.metrics", error);
    if (!selected) return nil;
    NSNumber *rotate = input[@"rotate"] ?: @20, *limit = news[@"limit"] ?: @10;
    NSNumber *refresh = news[@"refresh"] ?: @300, *articleSeconds = news[@"rotate"] ?: @10;
    NSNumber *interval = system[@"interval"] ?: @2;
    if (!integer(rotate, 1, 86400)) return invalid(error, @"rotate must be an integer from 1 to 86400");
    if (!integer(limit, 1, 100)) return invalid(error, @"news.limit must be an integer from 1 to 100");
    if (!integer(refresh, 60, 86400)) return invalid(error, @"news.refresh must be an integer from 60 to 86400");
    if (!integer(articleSeconds, 1, 86400)) return invalid(error, @"news.rotate must be an integer from 1 to 86400");
    if (!integer(interval, 1, 60)) return invalid(error, @"system.interval must be an integer from 1 to 60");
    return @{@"heights":heights, @"slots":slots, @"rotate":rotate, @"weather":weather,
             @"category":category, @"limit":limit, @"refresh":refresh, @"articleSeconds":articleSeconds,
             @"interval":interval, @"metrics":selected, @"showEvents":showEvents};
}
