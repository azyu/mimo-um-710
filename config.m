#import "dashboard.h"
#include <err.h>

static BOOL number(id value, double low, double high) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        && [value doubleValue] >= low && [value doubleValue] <= high;
}

static void checkKeys(id section, NSArray *keys, NSString *name) {
    if (![section isKindOfClass:NSDictionary.class]) errx(1, "%s must be an object", name.UTF8String);
    for (NSString *key in section)
        if (![keys containsObject:key]) errx(1, "Unknown %s key: %s", name.UTF8String, key.UTF8String);
}

static NSArray *choices(id value, NSArray *allowed, NSString *name) {
    NSArray *items = [value isKindOfClass:NSArray.class] ? value : @[value];
    if (!items.count || items.count > allowed.count || [NSSet setWithArray:items].count != items.count)
        errx(1, "%s needs a nonempty list of distinct names", name.UTF8String);
    for (id item in items)
        if (![allowed containsObject:item]) errx(1, "Invalid %s. Choose from %s", name.UTF8String,
                                                [allowed componentsJoinedByString:@", "].UTF8String);
    return items;
}

static NSNumber *integer(id value, NSString *name, int low, int high) {
    if (!number(value, low, high) || [value intValue] != [value doubleValue])
        errx(1, "%s must be an integer from %d to %d", name.UTF8String, low, high);
    return value;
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
    checkKeys(input, @[@"layout",@"heights",@"rotate",@"weather",@"news",@"system"], @"config");
    NSDictionary *layout = input[@"layout"] ?: @{}, *weather = input[@"weather"] ?:
        @{@"location":@"서울시 강남구", @"latitude":@37.5172, @"longitude":@127.0473};
    NSDictionary *news = input[@"news"] ?: @{}, *system = input[@"system"] ?: @{};
    checkKeys(layout, @[@"top",@"middle",@"bottom"], @"layout");
    checkKeys(weather, @[@"location",@"latitude",@"longitude"], @"weather");
    checkKeys(news, @[@"category",@"limit",@"refresh",@"rotate"], @"news");
    checkKeys(system, @[@"interval",@"metrics"], @"system");
    if (![weather[@"location"] isKindOfClass:NSString.class] || ![weather[@"location"] length] ||
        !number(weather[@"latitude"], -90, 90) || !number(weather[@"longitude"], -180, 180))
        errx(1, "weather requires location, latitude and longitude");
    NSArray *widgets = @[@"clock-weather",@"agents",@"system",@"news",@"codex"];
    NSArray *metrics = @[@"cpu",@"ram",@"power"];
    NSString *category = news[@"category"] ?: @"top";
    if (![@[@"top",@"nation",@"world",@"business",@"technology",@"science",@"sports"] containsObject:category])
        errx(1, "Invalid news.category");
    return @{
        @"heights":^NSArray *{
            NSArray *heights = input[@"heights"] ?: @[@80,@200,@200];
            if (![heights isKindOfClass:NSArray.class] || heights.count != 3)
                errx(1, "heights must contain three integers that sum to 480");
            int total = 0;
            for (id height in heights) total += [integer(height, @"height", 40, 400) intValue];
            if (total != 480) errx(1, "heights must sum to 480");
            return heights;
        }(),
        @"slots":@[choices(layout[@"top"] ?: @"clock-weather", widgets, @"layout.top"),
                   choices(layout[@"middle"] ?: @"agents", widgets, @"layout.middle"),
                   choices(layout[@"bottom"] ?: @"system", widgets, @"layout.bottom")],
        @"rotate":integer(input[@"rotate"] ?: @20, @"rotate", 1, 86400),
        @"weather":weather, @"category":category,
        @"limit":integer(news[@"limit"] ?: @10, @"news.limit", 1, 100),
        @"refresh":integer(news[@"refresh"] ?: @300, @"news.refresh", 60, 86400),
        @"articleSeconds":integer(news[@"rotate"] ?: @10, @"news.rotate", 1, 86400),
        @"interval":integer(system[@"interval"] ?: @2, @"system.interval", 1, 60),
        @"metrics":choices(system[@"metrics"] ?: metrics, metrics, @"system.metrics")
    };
}
