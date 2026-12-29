#import "Relay.h"
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
#ifdef __cplusplus
extern "C" {
#endif
void * _Nullable pt_pair_begin(bool sender, const uint8_t *code, uint8_t *msg);
bool pt_pair_finish(void *handle, const uint8_t *peer, uint8_t *key);
void pt_pair_cancel(void *handle);
#ifdef __cplusplus
}
#endif
@interface PTEngine : NSObject
@property(nonatomic,readonly) PTFeed* feed;
+ (BOOL)microphoneBusy;
+ (BOOL)useBuiltInMicForSpeaker:(NSString *)outputUID NS_SWIFT_NAME(useBuiltInMic(for:));
+ (NSArray<NSDictionary<NSString *,NSString *> *> *)devices;
- (NSString * _Nullable)start:(NSString *)uid;
- (void)stop;
- (void)setMacGain:(float)mac bluetoothGain:(float)bluetooth;
- (void)setOffset:(double)ms;
- (double)offset;
- (BOOL)healthy;
- (void)cancel;
- (NSString * _Nullable)measure:(void (^)(int))phase;
- (void)prepareGroup;
- (NSString * _Nullable)groupPass:(int)peers;
- (NSArray<NSNumber *> *)gaps;
- (double)residual;
- (BOOL)hasAudio;
@end
NS_ASSUME_NONNULL_END
