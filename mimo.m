#import "dashboard.h"
#import "panel.h"
#include <err.h>
#include <unistd.h>

enum { width = 800, height = 480 };

static NSData *render(NSString *text) {
    static NSBitmapImageRep *dashboardImage;
    NSBitmapImageRep *image = text ? nil : dashboardImage;
    if (!image) image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:width*4 bitsPerPixel:32];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:image];
    if (!ctx) errx(1, "Cannot create bitmap");
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = ctx;
    if (!text) {
        dashboardImage = image;
        drawDashboard();
    } else {
        [NSColor.blackColor setFill];
        NSRectFill(NSMakeRect(0, 0, width, height));
        [text drawInRect:NSMakeRect(28, 28, width-56, height-56) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:42],
            NSForegroundColorAttributeName: NSColor.whiteColor
        }];
    }
    [NSGraphicsContext restoreGraphicsState];
    return [NSData dataWithBytes:image.bitmapData length:width*height*4];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--self-test")) {
            testPanel(render(@""), @[render(@"Hello"), render(@"안녕하세요")]);
            testDashboard();
            return 0;
        }
        BOOL dashboard = argc >= 2 && !strcmp(argv[1], "dashboard");
        BOOL custom = dashboard && argc == 4 && !strcmp(argv[2], "--config");
        if ((argc > 2 && !custom) || (argc == 1 && isatty(0)))
            errx(1, "Usage: mimo dashboard [--config FILE] or mimo 'text' or command | mimo");
        NSString *text = argc >= 2 ? [NSString stringWithUTF8String:argv[1]] :
            [[NSString alloc] initWithData:NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
                                  encoding:NSUTF8StringEncoding];
        if (!text) errx(1, "Expected UTF-8");
        NSString *path = custom ? [NSString stringWithUTF8String:argv[3]] : nil;
        if (custom && !path.length) errx(1, "Expected a UTF-8 config path");
        NSDictionary *settings = dashboard ? loadConfig(path) : nil;
        MIMOPanel *panel = [MIMOPanel new];
        NSError *error = nil;
        if (![panel openWithError:&error]) errx(1, "%s", error.localizedDescription.UTF8String);
        if (dashboard) startDashboard(settings);
        do {
            @autoreleasepool {
                if (![panel sendFrame:render(dashboard ? nil : text) error:&error])
                    errx(1, "%s", error.localizedDescription.UTF8String);
                if (dashboard) {
                    NSDate *next = [NSDate dateWithTimeIntervalSince1970:ceil(NSDate.date.timeIntervalSince1970) + 0.01];
                    // NSRunningApplication refreshes on the main run loop. A loop with no sources returns early.
                    [NSRunLoop.mainRunLoop runUntilDate:next];
                    [NSThread sleepUntilDate:next];
                }
            }
        } while (dashboard);
        if (![panel closeWithError:&error]) errx(1, "%s", error.localizedDescription.UTF8String);
    }
}
