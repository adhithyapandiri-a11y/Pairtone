#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// Exactly one consumer drains each feed, on the transport queue.
@interface PTFeed : NSObject
- (void)setSharing:(BOOL)enabled;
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
