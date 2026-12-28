#import "Relay.h"
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface PTEngine : NSObject
@property(nonatomic,readonly) PTFeed* feed;
+ (BOOL)microphoneBusy;
+ (NSArray<NSDictionary<NSString *,NSString *> *> *)devices;
- (NSString * _Nullable)start:(NSString *)uid;
- (void)stop;
- (void)setMacGain:(float)mac bluetoothGain:(float)bluetooth;
- (void)setOffset:(double)ms;
- (double)offset;
- (BOOL)healthy;
- (void)cancel;
- (NSString * _Nullable)measure:(void (^)(int))phase;
- (double)residual;
- (BOOL)hasAudio;
@end
NS_ASSUME_NONNULL_END
