#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import "SaverPreview.h"

// The screen saver is drawn with Core Animation layers: the GPU moves the backdrop, the cover and
// the lyrics, so motion stays smooth at the display's frame rate. A light timer (30 per second)
// only updates the timeline, the word highlight and the clock.

static NSString * const TrackNotification = @"local.finch.saver.track";
/// Asks Overhead to send the cover now (a screen saver that just started has none yet).
static NSString * const CoverRequest = @"local.finch.saver.needCover";

static double Number(id value, double fallback) {
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    double number = [value doubleValue];
    return isfinite(number) ? number : fallback;
}

static NSString *Timestamp(double seconds) {
    NSInteger total = (NSInteger)fmax(0,seconds);
    return [NSString stringWithFormat:@"%ld:%02ld",(long)(total/60),(long)(total%60)];
}

static CGColorRef White(CGFloat alpha) {return [NSColor colorWithWhite:1 alpha:alpha].CGColor;}
static CGColorRef Black(CGFloat alpha) {return [NSColor colorWithWhite:0 alpha:alpha].CGColor;}

static NSAttributedString *Styled(NSString *text, NSFont *font, CGFloat alpha, NSTextAlignment alignment, BOOL wraps) {
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.alignment = alignment;
    // Truncation is the text layer's job (truncationMode); a truncating line break here makes
    // Core Animation draw nothing at all for text that's too long.
    paragraph.lineBreakMode = NSLineBreakByWordWrapping;
    return [[NSAttributedString alloc] initWithString:text ?: @"" attributes:@{
        NSFontAttributeName:font,
        NSForegroundColorAttributeName:[NSColor colorWithWhite:1 alpha:alpha],
        NSParagraphStyleAttributeName:paragraph}];
}

/// Shortens text that doesn't fit on one line, ending it with "…" (Core Animation draws nothing
/// at all for a line that's too long).
static NSString *Fitted(NSString *text, NSFont *font, CGFloat width) {
    if (!text.length || width <= 0) return text ?: @"";
    NSDictionary *attributes = @{NSFontAttributeName:font};
    if ([text sizeWithAttributes:attributes].width <= width) return text;
    NSUInteger low = 0, high = text.length;
    while (low < high) {
        NSUInteger middle = (low+high+1)/2;
        NSRange range = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,middle)];
        NSString *candidate = [[[text substringWithRange:range]
                                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] stringByAppendingString:@"…"];
        if ([candidate sizeWithAttributes:attributes].width <= width) low = middle; else high = middle-1;
    }
    NSRange range = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,low)];
    return [[[text substringWithRange:range] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
            stringByAppendingString:@"…"];
}

static void SetText(CATextLayer *layer, NSString *text, NSFont *font, CGFloat alpha, NSTextAlignment alignment) {
    NSAttributedString *styled = Styled(Fitted(text,font,CGRectGetWidth(layer.bounds)-2),font,alpha,alignment,NO);
    // Core Animation lines text up by alignmentMode, not by the paragraph style.
    CATextLayerAlignmentMode mode = alignment == NSTextAlignmentCenter ? kCAAlignmentCenter :
        alignment == NSTextAlignmentRight ? kCAAlignmentRight : kCAAlignmentLeft;
    if (![layer.alignmentMode isEqual:mode]) layer.alignmentMode = mode;
    if (![layer.string isEqual:styled]) layer.string = styled;
}

static void SetRoundedShadowPath(CALayer *layer, CGSize size, CGFloat radius) {
    CGPathRef path = CGPathCreateWithRoundedRect(CGRectMake(0,0,size.width,size.height),radius,radius,NULL);
    layer.shadowPath = path;
    CGPathRelease(path);
}

static CATextLayer *TextLayer(void) {
    CATextLayer *layer = [CATextLayer layer];
    layer.truncationMode = kCATruncationEnd;
    layer.wrapped = NO;
    return layer;
}

#pragma mark Images

static CGImageRef CreateThumbnail(NSData *data, NSInteger side) CF_RETURNS_RETAINED {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);
    if (!source) return NULL;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                              (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@(side),
                              (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
    CFRelease(source);
    return image;
}

/// A cover's width over its height. Not every cover is square: shows and videos have wide stills,
/// tall posters and title banners.
static CGFloat CoverRatio(id cover) {
    CGImageRef image = (__bridge CGImageRef)cover;
    if (!image || !CGImageGetWidth(image) || !CGImageGetHeight(image)) return 1;
    CGFloat ratio = (CGFloat)CGImageGetWidth(image)/CGImageGetHeight(image);
    return fabs(ratio-1) < .05 ? 1 : ratio;
}

static CIContext *SharedContext(void) {
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once,^{context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates:@NO}];});
    return context;
}

/// The cover blurred into soft song colors, a little richer, for the backdrop.
static CGImageRef CreateBlurred(NSData *data) CF_RETURNS_RETAINED {
    CGImageRef small = CreateThumbnail(data,360);
    if (!small) return NULL;
    CIImage *input = [CIImage imageWithCGImage:small];
    CGFloat sigma = MAX(8,MAX(input.extent.size.width,input.extent.size.height)*.075);
    CIImage *soft = [[[input imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:sigma]
                     imageByApplyingFilter:@"CIColorControls" withInputParameters:@{kCIInputSaturationKey:@1.4,
                                                                                     kCIInputBrightnessKey:@-.03}];
    CGImageRef result = [SharedContext() createCGImage:soft fromRect:input.extent];
    CGImageRelease(small);
    return result;
}

/// Fine grain over the backdrop, so the big soft gradients don't show bands. Half the dots
/// lighten and half darken, by a hair, so the picture's overall brightness stays the same.
static CGImageRef CreateGrain(size_t width, size_t height) CF_RETURNS_RETAINED {
    if (!width || !height) return NULL;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL,width,height,8,width*4,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    uint8_t *pixels = CGBitmapContextGetData(context);
    uint32_t seed = 0x9E3779B9;
    for (size_t i = 0; i < width*height; i++) {
        seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
        uint8_t alpha = (uint8_t)(seed % 6);
        uint8_t value = (seed >> 8) & 1 ? alpha : 0;
        pixels[i*4] = pixels[i*4+1] = pixels[i*4+2] = value;
        pixels[i*4+3] = alpha;
    }
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return image;
}

#pragma mark Lyrics

static NSArray<NSDictionary *> *SafeLyrics(id value) {
    if (![value isKindOfClass:NSArray.class] || [value count] > 5) return @[];
    NSMutableArray *rows = [NSMutableArray array];
    for (id entry in value) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        id text = entry[@"text"];
        double offset = Number(entry[@"offset"],3);
        if (![text isKindOfClass:NSString.class] || [text length] > 512 || offset < -2 || offset > 2) continue;
        NSMutableDictionary *row = [@{@"text":text,@"offset":@((NSInteger)offset)} mutableCopy];
        double time = Number(entry[@"at"],-1);
        if (time >= 0) row[@"at"] = @(time);
        id words = entry[@"words"];
        if ([words isKindOfClass:NSArray.class] && [words count] <= 30) {
            NSMutableArray *valid = [NSMutableArray array];
            NSUInteger total = 0;
            for (id word in words) {
                if (![word isKindOfClass:NSArray.class] || [word count] != 2) continue;
                id fragment = word[1];
                if (Number(word[0],-1) < 0 || ![fragment isKindOfClass:NSString.class] || [fragment length] > 512) continue;
                total += [fragment length];
                if (total > 512) break;
                [valid addObject:word];
            }
            if (valid.count == [words count]) row[@"words"] = valid;
        }
        [rows addObject:row];
    }
    return rows;
}

static NSInteger ActiveLine(NSArray<NSDictionary *> *rows, double position) {
    NSInteger active = -1;
    double latest = -1;
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSDictionary *row = rows[i];
        double time = Number(row[@"at"],-1);
        if (time >= 0 && time >= latest && time <= position) {
            latest = time;
            active = i;
        } else if (time < 0 && Number(row[@"offset"],3) == 0 && latest < 0) {
            active = i;
        }
    }
    return active;
}

static NSString *RowKey(NSDictionary *row) {
    return [NSString stringWithFormat:@"%.3f|%@",Number(row[@"at"],-1),row[@"text"]];
}

/// The playing line, each word fading from dim to bright as it's sung.
static NSAttributedString *HighlightedLine(NSDictionary *row, NSFont *font, double position, NSString **signature) {
    NSArray *words = row[@"words"];
    if (!words.count) {
        *signature = @"all";
        return Styled(row[@"text"],font,1,NSTextAlignmentLeft,YES);
    }
    NSMutableAttributedString *line = [NSMutableAttributedString new];
    NSMutableString *levels = [NSMutableString string];
    for (NSArray *word in words) {
        double lit = fmin(1,fmax(0,(position-[word[0] doubleValue]+.04)/.22));
        int step = (int)round(lit*10);
        [levels appendFormat:@"%d,",step];
        [line appendAttributedString:Styled(word[1],font,.36+.64*step/10.0,NSTextAlignmentLeft,YES)];
    }
    *signature = levels;
    return line;
}

#pragma mark - The screen saver

@interface OverheadSaver : ScreenSaverView <OverheadSaverSnapshot>
@property(copy) NSDictionary *track;
@property(strong) NSData *artworkData;
@property(strong) NSNumber *artworkID;
@property(strong) id cover;      // CGImage: the sharp cover
@property(strong) id blurred;    // CGImage: soft song colors
@property(strong) id grainImage; // CGImage
@property CGSize grainSize;
@property(copy) NSArray<NSDictionary *> *lyrics;
@property NSTimeInterval receivedAt, lastCoverRequest;
@property double basePosition, baseTime, lyricLead;
@property BOOL playing;
@property NSInteger shownSecond, clockMinute;
@property(copy) NSString *mode, *sceneSignature, *rowSignature, *wordSignature;
@property(strong) NSTimer *ticker;
@property BOOL directUpdates;
@property CGFloat laidOutScale, panSlack;
@property BOOL panSideways;
@property(copy) NSString *shownStatus;

@property(strong) CALayer *ambient, *backdrop, *sharpArt, *blurA, *blurB, *grain, *media, *coverShadow, *coverLayer,
                          *lyricsLayer, *card, *bar, *fill, *clockGroup;
@property(strong) CAGradientLayer *shade;
@property(strong) NSArray<CAGradientLayer *> *blobs;
@property(strong) CATextLayer *title, *artist, *elapsed, *remaining, *corner, *date, *time, *status;
@property(strong) NSMutableDictionary<NSString *, CATextLayer *> *rowLayers;
@end

@implementation OverheadSaver

- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)preview {
    if ((self = [super initWithFrame:frame isPreview:preview])) {
        self.animationTimeInterval = 1/30.0;
        self.clockMinute = -1;
        self.shownSecond = -1;
        self.rowLayers = [NSMutableDictionary dictionary];
        [self buildLayers];
        NSDistributedNotificationCenter *center = NSDistributedNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(update:) name:TrackNotification object:nil
         suspensionBehavior:NSNotificationSuspensionBehaviorCoalesce];
        // macOS sometimes keeps a stopped screen saver alive; don't keep ticking behind the desktop.
        [center addObserver:self selector:@selector(screenSaverStopped) name:@"com.apple.screensaver.didstop" object:nil];
        [center addObserver:self selector:@selector(resumeTicking) name:@"com.apple.screensaver.didstart" object:nil];
        [self layoutSceneAnimated:NO];
    }
    return self;
}

- (void)dealloc {
    [self.ticker invalidate];
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
}

- (void)useDirectUpdates {
    // Overhead's own preview window: it sends snapshots itself and keeps running whatever macOS's
    // screen saver does.
    self.directUpdates = YES;
    NSDistributedNotificationCenter *center = NSDistributedNotificationCenter.defaultCenter;
    for (NSString *name in @[TrackNotification,@"com.apple.screensaver.didstop",@"com.apple.screensaver.didstart"]) {
        [center removeObserver:self name:name object:nil];
    }
}

- (void)screenSaverStopped {
    if (!self.directUpdates) [self pauseTicking];
}

#pragma mark Layers

- (void)buildLayers {
    CALayer *root = [CALayer layer];
    root.backgroundColor = [NSColor colorWithRed:.035 green:.04 blue:.06 alpha:1].CGColor;
    root.masksToBounds = YES;
    self.layer = root;
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;

    // With nothing playing: slow, soft color fields.
    self.ambient = [CALayer layer];
    NSArray *colors = @[[NSColor colorWithRed:.10 green:.30 blue:.40 alpha:1],
                        [NSColor colorWithRed:.36 green:.12 blue:.38 alpha:1],
                        [NSColor colorWithRed:.15 green:.17 blue:.46 alpha:1]];
    NSMutableArray *blobs = [NSMutableArray array];
    for (NSColor *color in colors) {
        CAGradientLayer *blob = [CAGradientLayer layer];
        blob.type = kCAGradientLayerRadial;
        blob.colors = @[(__bridge id)[color colorWithAlphaComponent:.85].CGColor,(__bridge id)[color colorWithAlphaComponent:0].CGColor];
        blob.startPoint = CGPointMake(.5,.5);
        blob.endPoint = CGPointMake(1,1);
        [self.ambient addSublayer:blob];
        [blobs addObject:blob];
    }
    self.blobs = blobs;

    // With a song: its cover, blurred into slowly turning color fields, or sharp and full screen.
    self.backdrop = [CALayer layer];
    self.backdrop.masksToBounds = YES;
    self.blurA = [CALayer layer];
    self.blurB = [CALayer layer];
    self.sharpArt = [CALayer layer];
    for (CALayer *layer in @[self.blurA,self.blurB,self.sharpArt]) {
        layer.contentsGravity = kCAGravityResizeAspectFill;
        layer.masksToBounds = YES;
        [self.backdrop addSublayer:layer];
    }
    self.sharpArt.minificationFilter = kCAFilterTrilinear;

    self.shade = [CAGradientLayer layer];
    self.grain = [CALayer layer];
    self.grain.magnificationFilter = kCAFilterNearest;

    self.media = [CALayer layer];
    self.coverShadow = [CALayer layer];
    self.coverShadow.shadowColor = Black(1);
    self.coverLayer = [CALayer layer];
    self.coverLayer.contentsGravity = kCAGravityResizeAspectFill;
    self.coverLayer.masksToBounds = YES;
    self.coverLayer.minificationFilter = kCAFilterTrilinear;
    self.coverLayer.borderColor = White(.08);
    self.lyricsLayer = [CALayer layer];

    self.card = [CALayer layer];
    self.title = TextLayer();
    self.artist = TextLayer();
    self.elapsed = TextLayer();
    self.remaining = TextLayer();
    self.bar = [CALayer layer];
    self.fill = [CALayer layer];
    self.bar.backgroundColor = White(.22);
    self.fill.backgroundColor = White(.9);
    self.fill.anchorPoint = CGPointZero;
    for (CALayer *layer in @[self.title,self.artist,self.elapsed,self.remaining,self.bar]) [self.card addSublayer:layer];
    [self.bar addSublayer:self.fill];
    for (CALayer *layer in @[self.coverShadow,self.coverLayer,self.lyricsLayer,self.card]) [self.media addSublayer:layer];

    self.corner = TextLayer();
    self.corner.shadowColor = Black(1);
    self.corner.shadowOpacity = .4;
    self.corner.shadowOffset = CGSizeZero;

    self.clockGroup = [CALayer layer];
    self.date = TextLayer();
    self.time = TextLayer();
    self.status = TextLayer();
    for (CATextLayer *layer in @[self.date,self.time,self.status]) {
        layer.shadowColor = Black(1);
        layer.shadowOpacity = .25;
        layer.shadowOffset = CGSizeZero;
        [self.clockGroup addSublayer:layer];
    }

    for (CALayer *layer in @[self.ambient,self.backdrop,self.shade,self.grain,self.media,self.corner,self.clockGroup]) {
        [root addSublayer:layer];
    }
    [self applyScale];
}

- (CGFloat)backingScale {
    CGFloat scale = self.window.backingScaleFactor;
    if (scale <= 0) scale = NSScreen.mainScreen.backingScaleFactor;
    return scale > 0 ? scale : 2;
}

static void ApplyScale(CALayer *layer, CGFloat scale) {
    layer.contentsScale = scale;
    for (CALayer *sublayer in layer.sublayers) ApplyScale(sublayer,scale);
}

- (void)applyScale {ApplyScale(self.layer,self.backingScale);}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self applyScale];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self applyScale];
    if (self.window) [self resumeTicking]; else [self pauseTicking];
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self layoutSceneAnimated:NO];
}

- (void)drawRect:(NSRect)rect {}

#pragma mark Ticking

- (void)startAnimation {
    [super startAnimation];
    [self resumeTicking];
}

- (void)stopAnimation {
    [super stopAnimation];
    [self pauseTicking];
}

- (void)animateOneFrame {}

- (void)resumeTicking {
    if (self.ticker) return;
    __weak OverheadSaver *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:1/30.0 repeats:YES block:^(NSTimer *t) {[weakSelf tick];}];
    timer.tolerance = .004;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    self.ticker = timer;
    [self tick];
}

- (void)pauseTicking {
    [self.ticker invalidate];
    self.ticker = nil;
}

#pragma mark Updates

- (void)update:(NSNotification *)notification {
    [self updateWithSnapshot:notification.userInfo];
}

- (void)updateWithSnapshot:(NSDictionary<NSString *, id> *)snapshot {
    for (NSString *key in @[@"title",@"artist",@"line",@"status"]) {
        if (![snapshot[key] isKindOfClass:NSString.class] || [snapshot[key] length] > 2048) return;
    }
    double now = NSProcessInfo.processInfo.systemUptime;
    id art = snapshot[@"artwork"];
    if (![art isKindOfClass:NSData.class] || [art length] > 1200000) art = nil;
    id artID = [snapshot[@"artworkID"] isKindOfClass:NSNumber.class] ? snapshot[@"artworkID"] : nil;
    BOOL changedCover = NO;
    if (art) {
        if (![art isEqualToData:self.artworkData]) {
            self.artworkData = art;
            CGImageRef sharp = CreateThumbnail(art,1600), soft = CreateBlurred(art);
            self.cover = sharp ? (__bridge_transfer id)sharp : nil;
            self.blurred = soft ? (__bridge_transfer id)soft : nil;
            changedCover = YES;
        }
        self.artworkID = artID;
    } else if (!artID || ![artID isEqual:self.artworkID]) {
        // A new song whose cover hasn't come yet (or no cover): drop the old one and ask for it.
        if (self.cover) changedCover = YES;
        self.artworkData = nil;
        self.cover = nil;
        self.blurred = nil;
        self.artworkID = nil;
        if (artID && now-self.lastCoverRequest > 1) {
            self.lastCoverRequest = now;
            [NSDistributedNotificationCenter.defaultCenter postNotificationName:CoverRequest object:nil userInfo:nil
                                                                 deliverImmediately:YES];
        }
    }

    // The playback clock: small differences between snapshots are eased in, so the timeline and the
    // lyrics never jump back and forth by a fraction of a second.
    double position = Number(snapshot[@"position"],0);
    BOOL playing = Number(snapshot[@"playing"],0) == 1;
    double predicted = [self positionAt:now];
    BOOL sameSong = [snapshot[@"title"] isEqual:self.track[@"title"]] && playing == self.playing;
    self.basePosition = sameSong && playing && fabs(position-predicted) < .6 ? predicted+(position-predicted)*.3 : position;
    self.baseTime = now;
    self.playing = playing;
    self.lyricLead = Number(snapshot[@"lyricPosition"],position)-position;
    self.lyrics = SafeLyrics(snapshot[@"lyricContext"]);
    self.track = snapshot;
    self.receivedAt = now;

    [self layoutSceneAnimated:YES coverChanged:changedCover];
    [self tick];
}

- (double)positionAt:(double)now {
    if (!self.track) return 0;
    double elapsed = self.playing ? fmin(3,fmax(0,now-self.baseTime)) : 0;
    double duration = Number(self.track[@"duration"],0);
    double position = self.basePosition+elapsed;
    return duration > 0 ? fmin(duration,position) : position;
}

/// What's playing, or nil when Overhead stopped sending (it quit, or sharing is off).
- (NSDictionary *)liveTrack {
    return self.track && NSProcessInfo.processInfo.systemUptime-self.receivedAt < 8 ? self.track : nil;
}

- (NSString *)modeFor:(NSDictionary *)data {
    if (![data[@"title"] length] || [data[@"layout"] isEqual:@"clock"]) return @"clock";
    return [data[@"layout"] isEqual:@"fullArtwork"] ? @"full" : @"cover";
}

#pragma mark Layout

- (void)layoutSceneAnimated:(BOOL)animated {[self layoutSceneAnimated:animated coverChanged:NO];}

- (void)layoutSceneAnimated:(BOOL)animated coverChanged:(BOOL)coverChanged {
    CGRect bounds = self.bounds;
    CGFloat width = CGRectGetWidth(bounds), height = CGRectGetHeight(bounds);
    if (width < 1 || height < 1) return;
    // Sized like the lock screen in points on a 1470×956 screen, scaled for other sizes.
    CGFloat s = MIN(width/1470,height/956);
    NSDictionary *data = self.liveTrack;
    NSString *mode = [self modeFor:data];
    // A tall poster or a slim banner would lose most of its picture filling the screen, so it's
    // shown whole over its own colors instead, as on the lock screen.
    CGFloat ratio = CoverRatio(self.cover);
    BOOL clock = [mode isEqual:@"clock"], fullLayout = [mode isEqual:@"full"];
    BOOL full = fullLayout && ratio >= .9 && ratio <= 2.2;
    BOOL glass = Number(data[@"glassCard"],1) != 0, clear = Number(data[@"clearGlass"],0) == 1;
    BOOL depth = Number(data[@"depth"],1) != 0, blur = Number(data[@"blur"],1) != 0;
    BOOL motion = Number(data[@"motion"],1) == 1 && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    double duration = Number(data[@"duration"],0);
    BOOL hasCover = self.cover != nil;
    BOOL lyrics = !clock && !fullLayout && self.lyrics.count > 0 && width >= 600*s;
    BOOL modeChanged = self.mode && ![mode isEqual:self.mode];
    self.mode = mode;

    [CATransaction begin];
    [CATransaction setDisableActions:!animated];
    [CATransaction setAnimationDuration:modeChanged || coverChanged ? 1.0 : .7];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithControlPoints:.25 :.1 :.2 :1]];

    for (CALayer *layer in @[self.ambient,self.backdrop,self.shade,self.grain,self.media,self.clockGroup]) {
        [CATransaction setDisableActions:YES];
        layer.frame = bounds;
        [CATransaction setDisableActions:!animated];
    }

    // Backdrop.
    BOOL sharp = full || !blur || !self.blurred;
    self.ambient.opacity = clock || !hasCover ? 1 : 0;
    self.backdrop.opacity = !clock && hasCover ? 1 : 0;
    self.sharpArt.opacity = sharp ? 1 : 0;
    self.blurA.opacity = sharp ? 0 : 1;
    self.blurB.opacity = sharp ? 0 : .6;
    if (coverChanged || !self.sharpArt.contents) {
        self.sharpArt.contents = self.cover;
        self.blurA.contents = self.blurred;
        self.blurB.contents = self.blurred;
        self.coverLayer.contents = self.cover;
    }
    CGFloat diagonal = hypot(width,height);
    [CATransaction setDisableActions:YES];
    self.blurA.bounds = CGRectMake(0,0,diagonal*1.2,diagonal*1.2);
    self.blurA.position = CGPointMake(width/2,height/2);
    self.blurB.bounds = CGRectMake(0,0,diagonal*1.55,diagonal*1.55);
    self.blurB.position = CGPointMake(width*.62,height*.4);
    self.blurB.transform = CATransform3DMakeScale(-1,1,1);
    // Fills the screen at the cover's own shape, so nothing is cropped that could pan into view.
    CGFloat artWidth = MAX(width,height*ratio)*(motion ? 1.06 : 1), artHeight = artWidth/ratio;
    self.sharpArt.bounds = CGRectMake(0,0,artWidth,artHeight);
    self.sharpArt.position = CGPointMake(width/2,height/2);
    for (NSUInteger i = 0; i < self.blobs.count; i++) {
        CGFloat side = diagonal*(i == 1 ? .9 : .8);
        self.blobs[i].bounds = CGRectMake(0,0,side,side);
        CGPoint centers[] = {{.22,.72},{.78,.3},{.5,.95}};
        self.blobs[i].position = CGPointMake(width*centers[i].x,height*centers[i].y);
    }
    [CATransaction setDisableActions:!animated];
    CGFloat slackX = (artWidth-width)/2, slackY = (artHeight-height)/2;
    [self setMotion:motion slack:MAX(slackX,slackY) sideways:slackX > slackY width:width height:height];

    // Darker toward the bottom (and the top, for the corner clock), like the lock screen. With
    // Background Blur off the sharp cover sits behind everything, so it's dimmed more.
    CGFloat dim = !full && sharp ? .32 : 0;
    self.shade.colors = @[(__bridge id)Black((full ? .62 : .46)+dim),(__bridge id)Black((full ? .04 : .18)+dim),
                          (__bridge id)Black((full ? .22 : .14)+dim)];
    self.shade.locations = @[@0,@.45,@1];
    self.shade.opacity = clock ? 0 : 1;
    [self updateGrainForSize:bounds.size];

    // The expanded lock screen's layout: cover in the middle (lyrics beside it when there are
    // some), the song card under it.
    CGFloat cardHeight = (duration > 0 ? 92 : 64)*s;
    CGFloat shift = fmax(-60,fmin(60,Number(data[@"cardPosition"],0)))*s;
    CGFloat cardY = fmax(10*s,height*.07+shift);
    CGFloat artworkTop = height-fmax(56*s,height*.1);
    CGFloat artworkBottom = cardY+cardHeight+18*s;
    CGFloat side = fmax(0,fmin(width-80*s,artworkTop-artworkBottom));
    // Covers that aren't square take about as much area as a square one, within the room there is
    // (beside lyrics, leaving them a readable column).
    CGFloat coverWidth = side, coverHeight = side;
    if (ratio != 1) {
        CGFloat most = lyrics ? fmax(side,width-64*s-80*s-480*s) : width-80*s;
        coverWidth = fmin(side*sqrt(ratio),fmin(most,side*ratio));
        coverHeight = coverWidth/ratio;
    }
    CGFloat column = fmin(520*s,width-coverWidth-64*s-80*s);
    CGFloat left = lyrics ? (width-(coverWidth+64*s+column))/2 : (width-coverWidth)/2;
    CGRect cover = CGRectMake(left,artworkBottom+(side-coverHeight)/2,coverWidth,coverHeight);
    CGFloat radius = fmax(12*s,side*.035)*(side > 0 ? fmin(1,fmin(coverWidth,coverHeight)/side) : 1);
    self.media.opacity = clock ? 0 : 1;
    self.coverLayer.frame = cover;
    self.coverLayer.cornerRadius = radius;
    self.coverLayer.borderWidth = 1;
    self.coverLayer.opacity = !full && hasCover ? 1 : 0;
    self.coverShadow.frame = cover;
    SetRoundedShadowPath(self.coverShadow,cover.size,radius);
    self.coverShadow.shadowOpacity = !full && hasCover ? (depth ? .5 : .3) : 0;
    self.coverShadow.shadowRadius = (depth ? 44 : 26)*s;
    self.coverShadow.shadowOffset = CGSizeMake(0,-(depth ? 22 : 12)*s);
    self.lyricsLayer.frame = CGRectMake(left+coverWidth+64*s,artworkBottom,fmax(0,column),side);
    self.lyricsLayer.opacity = lyrics ? 1 : 0;

    // The song card.
    NSFont *titleFont = [NSFont systemFontOfSize:15*s weight:NSFontWeightBold];
    CGFloat titleWidth = [data[@"title"] ?: @"" sizeWithAttributes:@{NSFontAttributeName:titleFont}].width;
    CGFloat fitted = fmin(640*s,fmax((full ? 360 : 420)*s,ceil(titleWidth)+64*s));
    CGFloat cardWidth = full || lyrics || !hasCover ? fitted : fmax(side,360*s);
    self.card.frame = CGRectMake((width-cardWidth)/2,cardY,cardWidth,cardHeight);
    self.card.cornerRadius = 20*s;
    self.card.backgroundColor = glass ? [NSColor colorWithWhite:.07 alpha:clear ? .45 : .8].CGColor : NULL;
    self.card.borderWidth = glass ? 1 : 0;
    self.card.borderColor = White(.1);
    self.card.shadowOpacity = glass ? .35 : 0;
    self.card.shadowRadius = 26*s;
    self.card.shadowOffset = CGSizeMake(0,-10*s);
    SetRoundedShadowPath(self.card,CGSizeMake(cardWidth,cardHeight),20*s);
    CGFloat inset = 20*s, innerWidth = cardWidth-2*inset, top = cardHeight-15*s;
    self.title.frame = CGRectMake(inset,top-21*s,innerWidth,21*s);
    self.artist.frame = CGRectMake(inset,top-40*s,innerWidth,18*s);
    SetText(self.title,data[@"title"],titleFont,1,NSTextAlignmentCenter);
    SetText(self.artist,data[@"artist"],[NSFont systemFontOfSize:12.5*s weight:NSFontWeightMedium],.68,NSTextAlignmentCenter);
    CGFloat label = 38*s, rowY = 19*s;
    self.elapsed.frame = CGRectMake(inset,rowY-7*s,label,14*s);
    self.remaining.frame = CGRectMake(inset+innerWidth-label,rowY-7*s,label,14*s);
    self.bar.frame = CGRectMake(inset+label+6*s,rowY-2*s,fmax(0,innerWidth-2*label-12*s),4*s);
    self.bar.cornerRadius = 2*s;
    self.fill.cornerRadius = 2*s;
    for (CALayer *layer in @[self.elapsed,self.remaining,self.bar]) layer.opacity = duration > 0 ? 1 : 0;

    // The corner clock, like the menu bar's, with the status before it.
    self.corner.frame = CGRectMake(0,height-30*s,width-20*s,18*s);
    self.corner.shadowRadius = 6*s;
    self.corner.opacity = clock ? 0 : 1;

    // Nothing playing, or the Clock layout: a big clock, with the date above it.
    CGFloat timeSize = 132*s, timeHeight = timeSize*1.2;
    CGFloat timeY = height*.5-timeHeight*.45;
    self.time.frame = CGRectMake(0,timeY,width,timeHeight);
    self.date.frame = CGRectMake(0,timeY+timeHeight-4*s,width,32*s);
    self.status.frame = CGRectMake(0,timeY-20*s,width,26*s);
    for (CATextLayer *layer in @[self.date,self.time,self.status]) layer.shadowRadius = 12*s;
    self.clockGroup.opacity = clock ? 1 : 0;

    [CATransaction commit];
    if (s != self.laidOutScale) {
        // Text sizes follow the screen size: set them again.
        self.laidOutScale = s;
        self.clockMinute = -1;
        self.shownSecond = -1;
        self.rowSignature = nil;
        self.wordSignature = nil;
    }
    [self applyScale];
}

/// Slow motion behind everything: the color fields turn and drift, the full-screen cover pans
/// across so every part of it shows in time. Off with Animate Artwork off or Reduce Motion on.
- (void)setMotion:(BOOL)motion slack:(CGFloat)slack sideways:(BOOL)sideways width:(CGFloat)width height:(CGFloat)height {
    NSArray *layers = @[self.blurA,self.blurB,self.sharpArt,self.blobs[0],self.blobs[1],self.blobs[2],self.clockGroup];
    if (!motion) {
        for (CALayer *layer in layers) [layer removeAllAnimations];
        return;
    }
    CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    void (^add)(CALayer *, NSString *, NSString *, id, id, double, BOOL) =
        ^(CALayer *layer, NSString *key, NSString *path, id from, id to, double seconds, BOOL reverses) {
        if ([layer animationForKey:key]) return;
        CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:path];
        animation.fromValue = from;
        animation.toValue = to;
        animation.duration = seconds;
        animation.autoreverses = reverses;
        animation.repeatCount = HUGE_VALF;
        animation.additive = YES;
        if (reverses) animation.timingFunction = ease;
        [layer addAnimation:animation forKey:key];
    };
    add(self.blurA,@"turn",@"transform.rotation.z",@0,@(2*M_PI),150,NO);
    add(self.blurA,@"breathe",@"transform.scale",@0,@.12,23,YES);
    add(self.blurB,@"turn",@"transform.rotation.z",@0,@(-2*M_PI),110,NO);
    add(self.blurB,@"drift",@"position",[NSValue valueWithPoint:NSMakePoint(-width*.08,height*.06)],
        [NSValue valueWithPoint:NSMakePoint(width*.1,-height*.08)],31,YES);
    // Pan the full-screen cover from its top edge to its bottom edge and back (side to side for a
    // cover wider than the screen).
    if (fabs(slack-self.panSlack) > .5 || sideways != self.panSideways) [self.sharpArt removeAnimationForKey:@"pan"];
    self.panSlack = slack;
    self.panSideways = sideways;
    add(self.sharpArt,@"pan",sideways ? @"position.x" : @"position.y",@(-slack),@(slack),48,YES);
    add(self.sharpArt,@"zoom",@"transform.scale",@0,@.05,37,YES);
    for (NSUInteger i = 0; i < self.blobs.count; i++) {
        CGFloat dx = width*(i == 1 ? -.16 : .14), dy = height*(i == 2 ? -.2 : .16);
        add(self.blobs[i],@"drift",@"position",[NSValue valueWithPoint:NSZeroPoint],
            [NSValue valueWithPoint:NSMakePoint(dx,dy)],27+i*9,YES);
    }
    // The big clock moves a few points over a minute so nothing stays in one spot for hours.
    add(self.clockGroup,@"drift",@"position",[NSValue valueWithPoint:NSZeroPoint],
        [NSValue valueWithPoint:NSMakePoint(width*.012,-height*.018)],61,YES);
}

- (void)updateGrainForSize:(CGSize)size {
    size_t width = (size_t)ceil(size.width), height = (size_t)ceil(size.height);
    if (!self.grainImage || self.grainSize.width != width || self.grainSize.height != height) {
        CGImageRef image = CreateGrain(width,height);
        self.grainImage = image ? (__bridge_transfer id)image : nil;
        self.grainSize = CGSizeMake(width,height);
    }
    self.grain.contents = self.grainImage;
}

#pragma mark Per frame

- (void)tick {
    double now = NSProcessInfo.processInfo.systemUptime;
    NSDictionary *data = self.liveTrack;
    if (![[self modeFor:data] isEqual:self.mode]) [self layoutSceneAnimated:YES];
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    if (width < 1 || height < 1) return;
    CGFloat s = MIN(width/1470,height/956);

    [CATransaction begin];
    NSDate *date = NSDate.date;
    NSInteger minute = (NSInteger)(date.timeIntervalSinceReferenceDate/60);
    NSString *status = data[@"status"] ?: @"";
    if (minute != self.clockMinute || ![status isEqual:self.shownStatus]) {
        self.shownStatus = status;
        self.clockMinute = minute;
        [CATransaction setAnimationDuration:.6];
        NSString *clockText = [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterNoStyle
                                                             timeStyle:NSDateFormatterShortStyle];
        NSString *dateText = [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterFullStyle
                                                            timeStyle:NSDateFormatterNoStyle];
        SetText(self.time,clockText,[NSFont monospacedDigitSystemFontOfSize:132*s weight:NSFontWeightSemibold],.97,NSTextAlignmentCenter);
        SetText(self.date,dateText,[NSFont systemFontOfSize:22*s weight:NSFontWeightMedium],.8,NSTextAlignmentCenter);
        SetText(self.status,data[@"status"],[NSFont systemFontOfSize:17*s weight:NSFontWeightMedium],.7,NSTextAlignmentCenter);
        // The menu bar's clock: "Sun Dec 13  2:01 AM", with the status before it.
        static NSDateFormatter *menuDate;
        static dispatch_once_t once;
        dispatch_once(&once,^{
            menuDate = [NSDateFormatter new];
            menuDate.locale = NSLocale.autoupdatingCurrentLocale;
            menuDate.localizedDateFormatFromTemplate = @"EEEMMMd";
        });
        NSString *corner = [NSString stringWithFormat:@"%@  %@",[menuDate stringFromDate:date],clockText];
        if ([data[@"status"] length]) corner = [NSString stringWithFormat:@"%@     %@",data[@"status"],corner];
        SetText(self.corner,corner,[NSFont monospacedDigitSystemFontOfSize:fmax(11,13*s) weight:NSFontWeightMedium],.92,
                NSTextAlignmentRight);
    }
    [CATransaction setDisableActions:YES];
    double duration = Number(data[@"duration"],0);
    double position = [self positionAt:now];
    if (data && duration > 0) {
        NSInteger second = (NSInteger)position;
        if (second != self.shownSecond) {
            self.shownSecond = second;
            NSFont *font = [NSFont monospacedDigitSystemFontOfSize:10*s weight:NSFontWeightMedium];
            SetText(self.elapsed,Timestamp(position),font,.72,NSTextAlignmentLeft);
            SetText(self.remaining,[@"-" stringByAppendingString:Timestamp(duration-position)],font,.72,NSTextAlignmentRight);
        }
        CGRect bar = self.bar.bounds;
        self.fill.frame = CGRectMake(0,0,CGRectGetWidth(bar)*fmin(1,fmax(0,position/duration)),CGRectGetHeight(bar));
    }
    [CATransaction commit];
    if (data) [self updateLyricsAt:position+self.lyricLead scale:s];
}

/// The lyrics beside the cover: the playing line bright and full size in the middle of the
/// column, the lines around it smaller and dimmer. When the line changes they all glide up.
- (void)updateLyricsAt:(double)position scale:(CGFloat)s {
    NSArray<NSDictionary *> *rows = self.lyricsLayer.opacity > 0 ? self.lyrics : @[];
    NSInteger active = ActiveLine(rows,position);
    NSMutableString *signature = [NSMutableString stringWithFormat:@"%ld|%.1f|%.1f|",(long)active,NSWidth(self.lyricsLayer.bounds),
                                  NSHeight(self.lyricsLayer.bounds)];
    for (NSDictionary *row in rows) [signature appendFormat:@"%@\n",RowKey(row)];
    CGFloat big = 32*s, small = .74, gap = 20*s, column = CGRectGetWidth(self.lyricsLayer.bounds);
    NSFont *font = [NSFont systemFontOfSize:big weight:NSFontWeightBold];

    if (![signature isEqual:self.rowSignature]) {
        BOOL animated = self.rowSignature != nil;
        self.rowSignature = signature;
        self.wordSignature = nil;
        NSInteger anchor = active;
        if (anchor < 0) {
            for (NSUInteger i = 0; i < rows.count; i++) if (Number(rows[i][@"offset"],3) == 0) anchor = i;
        }
        if (anchor < 0) anchor = rows.count/2;
        // Heights: each line wraps to at most two lines at the full size.
        NSMutableArray<NSNumber *> *heights = [NSMutableArray array];
        for (NSDictionary *row in rows) {
            CGFloat lineHeight = ceil(big*1.22);
            CGRect measured = [Styled(row[@"text"],font,1,NSTextAlignmentLeft,YES)
                               boundingRectWithSize:NSMakeSize(column,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin];
            [heights addObject:@(fmin(lineHeight*2,fmax(lineHeight,ceil(measured.size.height))))];
        }
        NSMutableArray<NSNumber *> *centers = [NSMutableArray arrayWithCapacity:rows.count];
        for (NSUInteger i = 0; i < rows.count; i++) [centers addObject:@0];
        CGFloat middle = CGRectGetHeight(self.lyricsLayer.bounds)*.54;
        CGFloat edge = 0;
        if (rows.count) {
        centers[anchor] = @(middle);
        edge = middle+heights[anchor].doubleValue*(anchor == active ? 1 : small)/2;
        for (NSInteger i = anchor-1; i >= 0; i--) {
            CGFloat visual = heights[i].doubleValue*small;
            centers[i] = @(edge+gap+visual/2);
            edge += gap+visual;
        }
        edge = middle-heights[anchor].doubleValue*(anchor == active ? 1 : small)/2;
        for (NSUInteger i = anchor+1; i < rows.count; i++) {
            CGFloat visual = heights[i].doubleValue*small;
            centers[i] = @(edge-gap-visual/2);
            edge -= gap+visual;
        }
        }

        NSMutableDictionary<NSString *, CATextLayer *> *kept = [NSMutableDictionary dictionary];
        [CATransaction begin];
        [CATransaction setAnimationDuration:animated ? .75 : 0];
        [CATransaction setDisableActions:!animated];
        [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithControlPoints:.22 :1 :.36 :1]];
        CGFloat scale = self.backingScale;
        for (NSUInteger i = 0; i < rows.count; i++) {
            NSString *key = RowKey(rows[i]);
            BOOL playing = (NSInteger)i == active;
            NSInteger distance = active >= 0 ? labs((NSInteger)i-active) : 2;
            CGPoint target = CGPointMake(0,centers[i].doubleValue);
            CATextLayer *layer = self.rowLayers[key];
            BOOL entering = layer == nil;
            if (entering) {
                layer = [CATextLayer layer];
                layer.wrapped = YES;
                layer.truncationMode = kCATruncationEnd;
                layer.anchorPoint = CGPointMake(0,.5);
                layer.contentsScale = scale;
                layer.minificationFilter = kCAFilterTrilinear;
                [self.lyricsLayer addSublayer:layer];
            }
            kept[key] = layer;
            [CATransaction setDisableActions:entering || !animated];
            layer.bounds = CGRectMake(0,0,column,heights[i].doubleValue);
            layer.position = target;
            layer.transform = playing ? CATransform3DIdentity : CATransform3DMakeScale(small,small,1);
            float opacity = playing ? 1 : distance == 1 ? .46 : .24;
            layer.opacity = opacity;
            if (!playing || entering) layer.string = Styled(rows[i][@"text"],font,playing ? .36 : 1,NSTextAlignmentLeft,YES);
            [CATransaction setDisableActions:!animated];
            if (entering && animated) {
                // New lines rise in from below (or come down from above) and fade in.
                CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
                fade.fromValue = @0;
                CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position.y"];
                slide.fromValue = @(target.y-((NSInteger)i > anchor ? 40 : -40)*s);
                for (CABasicAnimation *animation in @[fade,slide]) {
                    animation.duration = .75;
                    animation.timingFunction = [CAMediaTimingFunction functionWithControlPoints:.22 :1 :.36 :1];
                    [layer addAnimation:animation forKey:animation.keyPath];
                }
            }
        }
        // Lines that left the window fade out as they move on.
        NSMutableArray<CALayer *> *leaving = [NSMutableArray array];
        for (NSString *key in self.rowLayers) {
            if (kept[key]) continue;
            CATextLayer *layer = self.rowLayers[key];
            BOOL above = layer.position.y > CGRectGetHeight(self.lyricsLayer.bounds)*.54;
            layer.opacity = 0;
            layer.position = CGPointMake(0,layer.position.y+(above ? 40 : -40)*s);
            [leaving addObject:layer];
        }
        if (animated) {
            [CATransaction setCompletionBlock:^{for (CALayer *layer in leaving) [layer removeFromSuperlayer];}];
        } else {
            for (CALayer *layer in leaving) [layer removeFromSuperlayer];
        }
        [CATransaction commit];
        self.rowLayers = kept;
    }

    // The playing line's words light up as they're sung.
    if (active >= 0 && active < (NSInteger)rows.count) {
        NSString *words;
        NSAttributedString *line = HighlightedLine(rows[active],font,position,&words);
        NSString *key = [RowKey(rows[active]) stringByAppendingString:words];
        if (![key isEqual:self.wordSignature]) {
            self.wordSignature = key;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.rowLayers[RowKey(rows[active])].string = line;
            [CATransaction commit];
        }
    }
}

#pragma mark Snapshot (tests and website pictures)

- (NSBitmapImageRep *)snapshotImage {
    CGFloat scale = self.backingScale;
    NSInteger width = (NSInteger)round(NSWidth(self.bounds)*scale), height = (NSInteger)round(NSHeight(self.bounds)*scale);
    if (width < 1 || height < 1) return nil;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
                                                                bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                               colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    CGContextRef cg = context.CGContext;
    CGContextScaleCTM(cg,scale,scale);
    [CATransaction flush];
    [self.layer renderInContext:cg];
    CGContextFlush(cg);
    return rep;
}
@end
