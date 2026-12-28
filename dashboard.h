#import <AppKit/AppKit.h>

NSDictionary * _Nonnull loadConfig(NSString * _Nullable path);
NSDictionary<NSString *, id> * _Nullable parseDashboardConfig(NSDictionary<NSString *, id> * _Nonnull input,
                                                            NSError * _Nullable * _Nullable error);
NSArray<NSString *> * _Nonnull systemMetricNames(void);
NSArray<NSNumber *> * _Nonnull metricSamples(NSArray<NSDictionary<NSString *, NSNumber *> *> * _Nonnull history,
                                           NSString * _Nonnull name);
void startDashboard(NSDictionary * _Nonnull config);
void stopDashboard(void);
NSDictionary<NSString *, id> * _Nonnull dashboardSnapshot(void);
void drawDashboard(void);
void testDashboard(void);
