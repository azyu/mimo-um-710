#import "dashboard.h"
#include <libusb-1.0/libusb.h>
#include <err.h>
#include <unistd.h>

static void check(int result, int expected, const char *operation) {
    if (result < 0) errx(1, "%s: %s", operation, libusb_error_name(result));
    if (result != expected) errx(1, "%s: got %d, expected %d", operation, result, expected);
}

enum { width = 800, height = 480 };

static void sendBulk(libusb_device_handle *dev, uint8_t *bytes, int size) {
    int sent;
    check(libusb_bulk_transfer(dev, 1, bytes, size, &sent, 2000), 0, "bulk OUT");
    check(sent, size, "bulk length");
}

// DisplayLink standard channel and register layout from Linux DRM udl.
static void enablePanel(libusb_device_handle *dev) {
    uint8_t channel[] = {0x57,0xcd,0xdc,0xa7,0x1c,0x88,0x5e,0x15,
                         0x60,0xfe,0xc6,0x97,0x16,0x3d,0x47,0xf2};
    check(libusb_control_transfer(dev, 0x40, 0x12, 0, 0, channel, 16, 1000), 16, "channel");
    NSMutableData *data = [NSMutableData data];
    void (^reg)(uint8_t, uint8_t) = ^(uint8_t index, uint8_t value) {
        [data appendBytes:(uint8_t[]){0xaf, 0x20, index, value} length:4];
    };
    reg(0xff, 0);
    reg(0, 0);
    for (int i = 0; i < 3; i++) {
        reg(0x20 + i, 0);
        reg(0x26 + i, (width * height * 2) >> (16 - 8 * i));
    }
    // EDID totals 1056 x 505, front porches 40/1, sync widths 128/3.
    int counts[] = {216, 1016, 24, 504, 1055, 1, 129, width, 505, 0, 3, height};
    for (int i = 0; i < 12; i++) {
        uint16_t v = 0xffff;
        if (i == 7 || i == 11) v = counts[i];
        else for (int j = 0; j < counts[i]; j++)
            v = (v << 1) | (((v >> 15) ^ (v >> 4) ^ (v >> 2) ^ (v >> 1)) & 1);
        reg(1 + 2*i, v >> 8);
        reg(2 + 2*i, v);
    }
    int clock = 33000 / 5;
    reg(0x1b, clock);
    reg(0x1c, clock >> 8);
    reg(0x1f, 0);
    reg(0xff, 0xff);
    [data appendBytes:(uint8_t[]){0xaf,0x6a,0,0,0,1,0,0,0} length:9];
    sendBulk(dev, data.mutableBytes, (int)data.length);
}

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

enum { blockPixels = 200, blockBytes = 6 + blockPixels * 2 };

static void sendChanges(NSData *image, NSData *previous, void (^send)(uint8_t *, int)) {
    const uint8_t *pixels = image.bytes, *old = previous.bytes;
    uint8_t batch[32 * blockBytes];
    int size = 0;
    for (int pos = 0; pos < width * height; pos += blockPixels) {
        const uint8_t *pixel = pixels + 4 * pos;
        if (old && !memcmp(pixel, old + 4 * pos, 4 * blockPixels)) continue;
        int addr = 2 * pos;
        uint8_t *out = batch + size;
        memcpy(out, (uint8_t[]){0xaf,0x68,addr >> 16,addr >> 8,addr,blockPixels}, 6);
        out += 6;
        for (int i = 0; i < blockPixels; i++, pixel += 4) {
            uint16_t rgb = ((pixel[0] & 248) << 8) | ((pixel[1] & 252) << 3) | (pixel[2] >> 3);
            *out++ = rgb >> 8;
            *out++ = rgb;
        }
        size += blockBytes;
        if (size == sizeof batch) {
            send(batch, size);
            size = 0;
        }
    }
    if (size) send(batch, size);
}

static void selfTest(void) {
    NSData *blank = render(@"");
    NSMutableData *sent = [NSMutableData data];
    void (^capture)(uint8_t *, int) = ^(uint8_t *bytes, int size) {
        assert(size % blockBytes == 0);
        [sent appendBytes:bytes length:size];
    };
    sendChanges(blank, nil, capture);
    assert(sent.length == width * height / blockPixels * blockBytes);
    const uint8_t *last = (const uint8_t *)sent.bytes + sent.length - blockBytes;
    assert(!memcmp(last, (uint8_t[]){0xaf,0x68,0x0b,0xb6,0x70,200}, 6));
    for (int i = 6; i < blockBytes; i++) assert(last[i] == 0);
    sent.length = 0;
    sendChanges(blank, blank, capture);
    assert(!sent.length);
    NSMutableData *red = [blank mutableCopy];
    ((uint8_t *)red.mutableBytes)[800] = 255;
    sendChanges(red, blank, capture);
    assert(sent.length == blockBytes);
    assert(!memcmp(sent.bytes, (uint8_t[]){0xaf,0x68,0,1,0x90,200,0xf8,0}, 8));
    for (NSString *sample in @[@"Hello", @"안녕하세요"]) {
        sent.length = 0;
        sendChanges(render(sample), blank, capture);
        assert(sent.length > 10 * blockBytes);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--self-test")) {
            selfTest();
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
        check(libusb_init(NULL), 0, "init");
        libusb_device_handle *dev = libusb_open_device_with_vid_pid(NULL, 0x17e9, 0x401a);
        if (!dev) errx(1, "Cannot open MiMo 17e9:401a");
        check(libusb_claim_interface(dev, 0), 0, "claim interface 0");
        struct libusb_config_descriptor *config;
        check(libusb_get_active_config_descriptor(libusb_get_device(dev), &config), 0, "config");
        const struct libusb_interface_descriptor *iface = config->interface[0].altsetting;
        if (iface->bInterfaceNumber != 0 || iface->bInterfaceClass != 255 ||
            !iface->bNumEndpoints || iface->endpoint[0].bEndpointAddress != 1 ||
            iface->endpoint[0].bmAttributes != LIBUSB_TRANSFER_TYPE_BULK)
            errx(1, "Unexpected USB interface");
        libusb_free_config_descriptor(config);
        uint8_t edid[128], reply[2], sum = 0;
        for (int i = 0; i < 128; i++) {
            check(libusb_control_transfer(dev, 0xc0, 2, i << 8, 0xa1, reply, 2, 1000), 2, "EDID");
            sum += edid[i] = reply[1];
        }
        if (sum || memcmp(edid, "\0\xff\xff\xff\xff\xff\xff\0", 8)) errx(1, "Invalid EDID");
        const uint8_t timing[] = {0xe4,0x0c,0x20,0,0x31,0xe0,0x19,0x10,0x28,0x80,0x13,0};
        if (memcmp(edid + 54, timing, sizeof timing)) errx(1, "Unsupported panel timing");
        enablePanel(dev);
        if (dashboard) startDashboard(settings);
        NSData *previous = nil;
        do {
            @autoreleasepool {
                NSData *image = render(dashboard ? nil : text);
                sendChanges(image, previous, ^(uint8_t *bytes, int size) {
                    sendBulk(dev, bytes, size);
                });
                previous = image;
                if (dashboard) {
                    double now = NSDate.date.timeIntervalSince1970;
                    [NSThread sleepForTimeInterval:ceil(now) - now + 0.01];
                }
            }
        } while (dashboard);
        check(libusb_release_interface(dev, 0), 0, "release");
        libusb_close(dev);
        libusb_exit(NULL);
    }
}
