// API PRIVADA: o macOS não publica CGVirtualDisplay, mas é a única forma de o Mac
// tratar o Android como monitor (mesma técnica do DeskPad). Pode quebrar em qualquer
// atualização do macOS e não passa na App Store. Plano B: BetterDisplay ou plugue
// HDMI dummy, e o DroidDock só captura (droiddock record --main ou --display <id>).
// Todo uso da API privada fica neste módulo; o resto do app só vê DDVirtualDisplay.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@interface DDVirtualDisplay : NSObject
/// 0 se o macOS recusou criar a tela.
@property (readonly) CGDirectDisplayID displayID;
- (instancetype)initWithName:(NSString *)name width:(NSUInteger)width height:(NSUInteger)height
                 refreshRate:(double)hz hiDPI:(BOOL)hiDPI;
/// Libera a tela. Sem isso o Mac mantém uma tela fantasma até o processo morrer.
- (void)destroy;
@end

NS_ASSUME_NONNULL_END
