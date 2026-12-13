#import "SaverPreview.h"
#import <ScreenSaver/ScreenSaver.h>

NSView *OverheadCreateSaverPreview(NSURL *bundleURL, NSRect frame) {
    Class saverClass = [NSBundle bundleWithURL:bundleURL].principalClass;
    if (![saverClass isSubclassOfClass:ScreenSaverView.class] ||
        ![saverClass conformsToProtocol:@protocol(OverheadSaverSnapshot)]) return nil;

    ScreenSaverView<OverheadSaverSnapshot> *view = [[saverClass alloc] initWithFrame:frame isPreview:YES];
    [view useDirectUpdates];
    return view;
}

void OverheadUpdateSaverPreview(NSView *view, NSDictionary<NSString *, id> *snapshot) {
    if (![view conformsToProtocol:@protocol(OverheadSaverSnapshot)]) return;
    [(id<OverheadSaverSnapshot>)view updateWithSnapshot:snapshot];
}
