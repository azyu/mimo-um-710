#import "panel.h"
#include <libusb-1.0/libusb.h>

enum { width = 800, height = 480 };

static BOOL fail(NSError **error, int code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"MIMOPanel" code:code
                                      userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

static BOOL check(int result, int expected, const char *operation, NSError **error) {
    if (result == expected) return YES;
    if (result < 0) return fail(error, result,
        [NSString stringWithFormat:@"%s: %s", operation, libusb_error_name(result)]);
    return fail(error, LIBUSB_ERROR_IO,
        [NSString stringWithFormat:@"%s: got %d, expected %d", operation, result, expected]);
}

static BOOL sendBulk(libusb_device_handle *dev, uint8_t *bytes, int size, NSError **error) {
    int sent;
    return check(libusb_bulk_transfer(dev, 1, bytes, size, &sent, 2000), 0, "bulk OUT", error)
        && check(sent, size, "bulk length", error);
}

static BOOL validatePanel(libusb_device_handle *dev, NSError **error) {
    struct libusb_config_descriptor *config;
    if (!check(libusb_get_active_config_descriptor(libusb_get_device(dev), &config), 0, "config", error))
        return NO;
    const struct libusb_interface_descriptor *iface = config->bNumInterfaces && config->interface[0].num_altsetting
        ? config->interface[0].altsetting : NULL;
    BOOL valid = iface && iface->bInterfaceNumber == 0 && iface->bInterfaceClass == 255 &&
        iface->bNumEndpoints && iface->endpoint[0].bEndpointAddress == 1 &&
        iface->endpoint[0].bmAttributes == LIBUSB_TRANSFER_TYPE_BULK;
    libusb_free_config_descriptor(config);
    if (!valid) return fail(error, LIBUSB_ERROR_NOT_SUPPORTED, @"Unexpected USB interface");

    uint8_t edid[128], reply[2], sum = 0;
    for (int i = 0; i < 128; i++) {
        if (!check(libusb_control_transfer(dev, 0xc0, 2, i << 8, 0xa1, reply, 2, 1000), 2, "EDID", error))
            return NO;
        sum += edid[i] = reply[1];
    }
    if (sum || memcmp(edid, "\0\xff\xff\xff\xff\xff\xff\0", 8))
        return fail(error, LIBUSB_ERROR_NOT_SUPPORTED, @"Invalid EDID");
    const uint8_t timing[] = {0xe4,0x0c,0x20,0,0x31,0xe0,0x19,0x10,0x28,0x80,0x13,0};
    if (memcmp(edid + 54, timing, sizeof timing))
        return fail(error, LIBUSB_ERROR_NOT_SUPPORTED, @"Unsupported panel timing");
    return YES;
}

// DisplayLink standard channel and register layout from Linux DRM udl.
static BOOL enablePanel(libusb_device_handle *dev, NSError **error) {
    uint8_t channel[] = {0x57,0xcd,0xdc,0xa7,0x1c,0x88,0x5e,0x15,
                         0x60,0xfe,0xc6,0x97,0x16,0x3d,0x47,0xf2};
    if (!check(libusb_control_transfer(dev, 0x40, 0x12, 0, 0, channel, 16, 1000), 16, "channel", error))
        return NO;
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
    return sendBulk(dev, data.mutableBytes, (int)data.length, error);
}

enum { blockPixels = 200, blockBytes = 6 + blockPixels * 2 };

static BOOL sendChanges(NSData *image, NSData *previous, BOOL (NS_NOESCAPE ^send)(uint8_t *, int)) {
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
            if (!send(batch, size)) return NO;
            size = 0;
        }
    }
    return !size || send(batch, size);
}

@implementation MIMOPanel {
    libusb_context *_context;
    libusb_device_handle *_device;
    NSData *_previous;
}

- (BOOL)openWithError:(NSError **)error {
    if (_device) return YES;
    if (!check(libusb_init(&_context), 0, "init", error)) return NO;
    libusb_device_handle *dev = libusb_open_device_with_vid_pid(_context, 0x17e9, 0x401a);
    if (!dev) {
        [self close];
        return fail(error, LIBUSB_ERROR_NO_DEVICE, @"Cannot open MiMo 17e9:401a");
    }
    if (!check(libusb_claim_interface(dev, 0), 0, "claim interface 0", error)) {
        libusb_close(dev);
        [self close];
        return NO;
    }
    _device = dev;
    if (validatePanel(dev, error) && enablePanel(dev, error)) return YES;
    [self close];
    return NO;
}

- (BOOL)sendFrame:(NSData *)rgba error:(NSError **)error {
    if (rgba.length != width * height * 4)
        return fail(error, LIBUSB_ERROR_INVALID_PARAM, @"Expected an 800 × 480 RGBA frame");
    if (!_device) return fail(error, LIBUSB_ERROR_NO_DEVICE, @"MiMo is not connected");
    if ([_previous isEqualToData:rgba]) {
        // A static frame produces no transfers, so a disconnect would otherwise go unnoticed.
        libusb_device **devices;
        ssize_t count = libusb_get_device_list(_context, &devices);
        BOOL connected = NO;
        if (count >= 0) {
            for (ssize_t i = 0; i < count; i++)
                if (devices[i] == libusb_get_device(_device)) { connected = YES; break; }
            libusb_free_device_list(devices, 1);
        }
        if (connected) return YES;
        [self close];
        return check(count < 0 ? (int)count : LIBUSB_ERROR_NO_DEVICE, 0, "device list", error);
    }
    __block NSError *transferError;
    if (!sendChanges(rgba, _previous, ^BOOL(uint8_t *bytes, int size) {
        return sendBulk(self->_device, bytes, size, &transferError);
    })) {
        if (error) *error = transferError;
        [self close];
        return NO;
    }
    _previous = [rgba copy];
    return YES;
}

- (BOOL)closeWithError:(NSError **)error {
    int result = 0;
    if (_device) {
        result = libusb_release_interface(_device, 0);
        libusb_close(_device);
        _device = NULL;
    }
    if (_context) {
        libusb_exit(_context);
        _context = NULL;
    }
    _previous = nil;
    return check(result, 0, "release", error);
}

- (void)close {
    [self closeWithError:NULL];
}

- (void)dealloc {
    [self close];
}
@end

void testPanel(NSData *blank, NSArray<NSData *> *samples) {
    NSMutableData *sent = [NSMutableData data];
    BOOL (^capture)(uint8_t *, int) = ^BOOL(uint8_t *bytes, int size) {
        assert(size % blockBytes == 0 && size <= 32 * blockBytes);
        [sent appendBytes:bytes length:size];
        return YES;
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
    for (NSData *sample in samples) {
        sent.length = 0;
        sendChanges(sample, blank, capture);
        assert(sent.length > 10 * blockBytes);
    }
    __block int attempts = 0;
    BOOL ok = sendChanges(blank, nil, ^BOOL(uint8_t *bytes, int size) {
        assert(bytes && size == 32 * blockBytes);
        attempts++;
        return NO;
    });
    assert(!ok && attempts == 1);
    MIMOPanel *panel = [MIMOPanel new];
    NSError *error = nil;
    assert(![panel sendFrame:NSData.data error:&error] && error.code == LIBUSB_ERROR_INVALID_PARAM);
    assert(![panel sendFrame:blank error:&error] && error.code == LIBUSB_ERROR_NO_DEVICE);
    [panel close];
    [panel close];
}
