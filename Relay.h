#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// Exactly one consumer drains each feed, on the transport queue.
@interface PTFeed : NSObject
- (void)setInternet:(BOOL)enabled;
- (void)setSharing:(BOOL)enabled;
- (void)prepareRoom;
#ifdef PAIRTONE_TEST
- (void)injectTone:(double)time;
- (NSInteger)queuedGuests;
- (void)renderTestMix:(double)time;
#endif
- (void)clearGuest:(NSInteger)slot;
- (BOOL)mixGuest:(NSData *)data slot:(NSInteger)slot shift:(double)shift;

- (void)setSilent:(BOOL)silent;
- (NSData * _Nullable)take:(uint8_t *)target;
@end

@interface PTOutput : NSObject
- (NSString * _Nullable)openSpeaker;
- (void)closeSpeaker;
- (BOOL)enqueue:(NSData *)block shift:(double)seconds;
- (void)setGain:(float)gain;
- (BOOL)running;
@end
NS_ASSUME_NONNULL_END
