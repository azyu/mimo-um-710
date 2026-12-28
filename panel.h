#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MIMOPanel : NSObject
- (BOOL)openWithError:(NSError **)error NS_SWIFT_NAME(open());
- (BOOL)sendFrame:(NSData *)rgba error:(NSError **)error NS_SWIFT_NAME(sendFrame(_:));
- (void)close;
- (BOOL)closeWithError:(NSError **)error NS_SWIFT_UNAVAILABLE("Use close()");
@end

void testPanel(NSData *blank, NSArray<NSData *> *samples);

NS_ASSUME_NONNULL_END
