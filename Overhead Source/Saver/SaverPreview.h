#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol OverheadSaverSnapshot
- (void)useDirectUpdates;
- (void)updateWithSnapshot:(NSDictionary<NSString *, id> *)snapshot;
@end

NSView * _Nullable OverheadCreateSaverPreview(NSURL *bundleURL, NSRect frame);
void OverheadUpdateSaverPreview(NSView *view, NSDictionary<NSString *, id> *snapshot);

NS_ASSUME_NONNULL_END
