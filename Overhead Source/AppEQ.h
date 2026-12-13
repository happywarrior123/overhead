#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface FinchEQ : NSObject
@property(readonly) BOOL active;
@property(readonly) BOOL routeStillAvailable;
@property(readonly) float peak;
+ (NSDictionary<NSNumber *, NSString *> *)sources;
/// Every other process known to Core Audio: "object" (NSNumber), "bundle", "name", "playing" (NSNumber BOOL).
+ (NSArray<NSDictionary<NSString *, id> *> *)audioProcesses;
- (BOOL)startProcess:(NSNumber *)process error:(NSError **)error;
- (void)setBand:(NSInteger)index gain:(float)gain;
- (void)stop;
@end

/// Bands in the live spectrum: log-spaced from 25 Hz to 16 kHz.
extern const NSInteger OverheadSpectrumBands;
extern const float OverheadSpectrumLowHz, OverheadSpectrumHighHz;

@interface OverheadAudioMeter : NSObject
@property(readonly) float peak;
/// The level of each spectrum band (0…1), smoothed for display. Zeros when not running.
- (void)copySpectrum:(float *)values count:(NSInteger)count;
- (BOOL)startWithError:(NSError **)error;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
