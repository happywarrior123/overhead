#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol OverheadSaverSnapshot
- (void)useDirectUpdates;
- (void)updateWithSnapshot:(NSDictionary<NSString *, id> *)snapshot;
@optional
/// The screen saver as it looks right now, at the screen's pixel density.
- (nullable NSBitmapImageRep *)snapshotImage;
@end

NSView * _Nullable OverheadCreateSaverPreview(NSURL *bundleURL, NSRect frame);
void OverheadUpdateSaverPreview(NSView *view, NSDictionary<NSString *, id> *snapshot);
NSBitmapImageRep * _Nullable OverheadSaverPreviewImage(NSView *view);

NS_ASSUME_NONNULL_END
