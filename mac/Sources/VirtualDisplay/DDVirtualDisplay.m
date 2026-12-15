// API PRIVADA (CoreGraphics). Declarações tiradas do DeskPad (CGVirtualDisplayPrivate.h).
// Ver o motivo em include/DDVirtualDisplay.h.
#import "DDVirtualDisplay.h"

@class CGVirtualDisplay;

@interface CGVirtualDisplayDescriptor : NSObject
@property (retain, nonatomic) NSString *name;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int serialNum;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int vendorID;
@property (copy, nonatomic) void (^terminationHandler)(id, CGVirtualDisplay *);
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(CGFloat)hz;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (retain, nonatomic) NSArray<CGVirtualDisplayMode *> *modes;
@property (nonatomic) unsigned int hiDPI;
@end

@interface CGVirtualDisplay : NSObject
@property (readonly, nonatomic) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

@implementation DDVirtualDisplay {
    CGVirtualDisplay *_display;
}

- (instancetype)initWithName:(NSString *)name width:(NSUInteger)width height:(NSUInteger)height
                 refreshRate:(double)hz hiDPI:(BOOL)hiDPI {
    if (!(self = [super init])) return nil;

    CGVirtualDisplayDescriptor *d = [CGVirtualDisplayDescriptor new];
    [d setDispatchQueue:dispatch_get_main_queue()];
    d.name = name;
    d.maxPixelsWide = (unsigned int)width;
    d.maxPixelsHigh = (unsigned int)height;
    // ponytail: ~406 ppi fixo (Redmi Note 8/12); o macOS só usa para o tamanho físico exibido.
    d.sizeInMillimeters = CGSizeMake(width / 16.0, height / 16.0);
    d.vendorID = 0x4444; // fictícios
    d.productID = 0x0D0C;
    d.serialNum = 0x0001;

    _display = [[CGVirtualDisplay alloc] initWithDescriptor:d];
    if (!_display) return self;

    CGVirtualDisplaySettings *s = [CGVirtualDisplaySettings new];
    s.hiDPI = hiDPI ? 1 : 0;
    NSMutableArray *modes = [NSMutableArray arrayWithObject:
        [[CGVirtualDisplayMode alloc] initWithWidth:width height:height refreshRate:hz]];
    // Com HiDPI, o modo de metade do tamanho vira "parece WxH/2" desenhado com todos os pixels.
    if (hiDPI) [modes addObject:[[CGVirtualDisplayMode alloc] initWithWidth:width / 2 height:height / 2 refreshRate:hz]];
    s.modes = modes;
    if (![_display applySettings:s]) _display = nil;
    return self;
}

- (CGDirectDisplayID)displayID { return _display ? _display.displayID : 0; }

- (void)destroy { _display = nil; }

@end
