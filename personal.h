#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PersonalSources : NSObject
- (NSDictionary *)nowPlaying;
- (NSDictionary *)calendar;
@end

typedef struct {
    NSInteger year, month, day, leadingDays, days;
} MIMOCalendarMonth;

MIMOCalendarMonth calendarMonth(NSDate *date);
double musicPosition(NSDictionary<NSString *, id> *song, NSDate *date);
// A negative offset selects a static title.
double musicTitleOffset(NSDictionary<NSString *, id> *song, NSDate *date, double overflow);
NSString *musicTime(double seconds);
void testPersonalSources(void);

NS_ASSUME_NONNULL_END
