#import <ScreenSaver/ScreenSaver.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import "SaverPreview.h"

static NSString * const TrackNotification = @"local.finch.saver.track";

@interface OverheadSaver : ScreenSaverView <OverheadSaverSnapshot>
@property(copy) NSDictionary *track;
@property(strong) NSImage *artwork;
@property(strong) NSImage *backgroundArt;
@property(strong) NSData *artworkData;
@property(strong) NSNumber *artworkID;
@property(copy) NSArray<NSDictionary *> *lyrics;
@property NSTimeInterval receivedAt;
@property BOOL drewLiveSnapshot;
@property NSInteger clockMinute;
@property(copy) NSString *clockText;
@property(copy) NSString *dateText;
@property(copy) NSString *menuClockText;
@end

static double Number(id value, double fallback) {
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    double number = [value doubleValue];
    return isfinite(number) ? number : fallback;
}

static NSDictionary *TextStyle(NSFont *font, CGFloat opacity, NSTextAlignment alignment) {
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.alignment = alignment;
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    return @{NSFontAttributeName:font,
             NSForegroundColorAttributeName:[NSColor.whiteColor colorWithAlphaComponent:opacity],
             NSParagraphStyleAttributeName:paragraph};
}

static void DrawText(NSString *text, NSRect rect, CGFloat size, NSFontWeight weight,
                     CGFloat opacity, NSTextAlignment alignment) {
    if (!text.length || NSIsEmptyRect(rect)) return;
    [text drawInRect:rect withAttributes:TextStyle([NSFont systemFontOfSize:size weight:weight],opacity,alignment)];
}

static NSBezierPath *RoundedPath(NSRect rect, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
}

static void DrawArtwork(NSImage *image, NSRect area, CGFloat opacity) {
    if (!image || image.size.width <= 0 || image.size.height <= 0) return;
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    CGFloat scale = MAX(NSWidth(area)/image.size.width,NSHeight(area)/image.size.height);
    NSSize size = NSMakeSize(image.size.width*scale,image.size.height*scale);
    NSRect destination = NSMakeRect(NSMidX(area)-size.width/2,NSMidY(area)-size.height/2,size.width,size.height);
    [image drawInRect:destination fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:opacity
       respectFlipped:YES hints:nil];
}

static NSImage *DecodeArtwork(NSData *data, BOOL blurred) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);
    if (!source) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                              (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:blurred ? @320 : @1024,
                              (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    NSImage *result;
    if (blurred) {
        static CIContext *context;
        static dispatch_once_t once;
        dispatch_once(&once,^{context = [CIContext contextWithOptions:nil];});
        CIImage *input = [CIImage imageWithCGImage:image];
        CIImage *soft = [[[input imageByClampingToExtent] imageByApplyingFilter:@"CIGaussianBlur"
                                                           withInputParameters:@{kCIInputRadiusKey:@30}]
                         imageByApplyingFilter:@"CIColorControls" withInputParameters:@{kCIInputSaturationKey:@1.3}];
        CGImageRef sample = [context createCGImage:soft fromRect:input.extent];
        if (sample) {
            result = [[NSImage alloc] initWithCGImage:sample size:NSZeroSize];
            CGImageRelease(sample);
        } else {
            result = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
        }
    } else {
        result = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
    }
    CGImageRelease(image);
    return result;
}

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

static void DrawActiveLine(NSDictionary *row, NSRect rect, CGFloat size, double position, NSTextAlignment alignment) {
    NSArray *words = row[@"words"];
    if (!words.count) {
        DrawText(row[@"text"],rect,size,NSFontWeightBold,1,alignment);
        return;
    }
    NSFont *font = [NSFont systemFontOfSize:size weight:NSFontWeightBold];
    NSMutableAttributedString *line = [NSMutableAttributedString new];
    for (NSArray *word in words) {
        CGFloat opacity = [word[0] doubleValue] <= position ? 1 : .38;
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:word[1]
                                            attributes:TextStyle(font,opacity,alignment)]];
    }
    [line drawInRect:rect];
}

@implementation OverheadSaver
- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)preview {
    if ((self = [super initWithFrame:frame isPreview:preview])) {
        self.animationTimeInterval = .1;
        self.clockMinute = -1;
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(update:) name:TrackNotification
                                                           object:nil suspensionBehavior:NSNotificationSuspensionBehaviorCoalesce];
    }
    return self;
}

- (void)dealloc {
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
}

- (void)useDirectUpdates {
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self name:TrackNotification object:nil];
}

- (void)update:(NSNotification *)notification {
    [self updateWithSnapshot:notification.userInfo];
}

- (void)updateWithSnapshot:(NSDictionary<NSString *, id> *)snapshot {
    for (NSString *key in @[@"title",@"artist",@"line",@"status"]) {
        if (![snapshot[key] isKindOfClass:NSString.class] || [snapshot[key] length] > 2048) return;
    }
    id art = snapshot[@"artwork"];
    if (![art isKindOfClass:NSData.class] || [art length] > 400000) art = nil;
    id artID = [snapshot[@"artworkID"] isKindOfClass:NSNumber.class] ? snapshot[@"artworkID"] : nil;
    // The app sends the cover only now and then; between sends the same artworkID keeps the cover drawn.
    BOOL sameCover = !art && artID && [artID isEqual:self.artworkID];
    self.artworkID = artID;
    if (!sameCover && art != self.artworkData && ![art isEqualToData:self.artworkData]) {
        self.artworkData = art;
        self.artwork = art ? DecodeArtwork(art,NO) : nil;
        self.backgroundArt = art ? DecodeArtwork(art,YES) : nil;
    }
    self.lyrics = SafeLyrics(snapshot[@"lyricContext"]);
    self.track = snapshot;
    self.receivedAt = NSProcessInfo.processInfo.systemUptime;
    self.needsDisplay = YES;
}

- (void)animateOneFrame {
    double age = NSProcessInfo.processInfo.systemUptime-self.receivedAt;
    NSInteger minute = (NSInteger)(NSDate.date.timeIntervalSinceReferenceDate/60);
    if (minute != self.clockMinute || (age < 8 && Number(self.track[@"playing"],0) == 1) ||
        (age >= 8 && self.drewLiveSnapshot)) self.needsDisplay = YES;
}

- (void)updateClock {
    NSDate *now = NSDate.date;
    NSInteger minute = (NSInteger)(now.timeIntervalSinceReferenceDate/60);
    if (minute == self.clockMinute) return;
    self.clockMinute = minute;
    self.clockText = [NSDateFormatter localizedStringFromDate:now dateStyle:NSDateFormatterNoStyle
                                                    timeStyle:NSDateFormatterShortStyle];
    self.dateText = [NSDateFormatter localizedStringFromDate:now dateStyle:NSDateFormatterFullStyle
                                                   timeStyle:NSDateFormatterNoStyle];
    // The menu bar's clock: "Sun Dec 13  2:01 AM".
    static NSDateFormatter *menuDate;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        menuDate = [NSDateFormatter new];
        menuDate.locale = NSLocale.autoupdatingCurrentLocale;
        menuDate.localizedDateFormatFromTemplate = @"EEEMMMd";
    });
    self.menuClockText = [NSString stringWithFormat:@"%@  %@",[menuDate stringFromDate:now],self.clockText];
}

static NSString *Timestamp(double seconds) {
    NSInteger total = (NSInteger)fmax(0,seconds);
    return [NSString stringWithFormat:@"%ld:%02ld",(long)(total/60),(long)(total%60)];
}

/// The expanded lock screen's song card: title, artist, and the timeline, on dark glass.
static void DrawSongCard(NSDictionary *track, NSRect card, CGFloat s, double position, double duration, BOOL clear, BOOL glass) {
    NSBezierPath *outline = RoundedPath(card,18*s);
    if (glass) {
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowOffset = NSMakeSize(0,-8*s);
    shadow.shadowBlurRadius = 24*s;
    shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:.3];
    [shadow set];
    [[NSColor colorWithWhite:.06 alpha:clear ? .55 : .86] setFill];
    [outline fill];
    [NSGraphicsContext restoreGraphicsState];
    [[NSColor.whiteColor colorWithAlphaComponent:.09] setStroke];
    outline.lineWidth = 1;
    [outline stroke];
    }

    CGFloat inset = 18*s, x = NSMinX(card)+inset, width = NSWidth(card)-2*inset, top = NSMaxY(card)-14*s;
    DrawText(track[@"title"],NSMakeRect(x,top-20*s,width,20*s),14*s,NSFontWeightBold,1,NSTextAlignmentCenter);
    DrawText(track[@"artist"],NSMakeRect(x,top-38*s,width,17*s),12*s,NSFontWeightMedium,.7,NSTextAlignmentCenter);
    if (duration <= 0) return;
    CGFloat rowY = NSMinY(card)+18*s;
    NSFont *timeFont = [NSFont monospacedDigitSystemFontOfSize:9.5*s weight:NSFontWeightMedium];
    NSDictionary *left = TextStyle(timeFont,.75,NSTextAlignmentLeft), *right = TextStyle(timeFont,.75,NSTextAlignmentRight);
    CGFloat label = 34*s;
    [Timestamp(position) drawInRect:NSMakeRect(x,rowY-6*s,label,13*s) withAttributes:left];
    [[@"-" stringByAppendingString:Timestamp(duration-position)] drawInRect:NSMakeRect(x+width-label,rowY-6*s,label,13*s)
                                                              withAttributes:right];
    NSRect bar = NSMakeRect(x+label+4*s,rowY-1.5*s,width-2*label-8*s,3*s);
    [[NSColor.whiteColor colorWithAlphaComponent:.22] setFill];
    [RoundedPath(bar,1.5*s) fill];
    double progress = fmin(1,fmax(0,position/duration));
    if (progress > 0) {
        bar.size.width *= progress;
        [[NSColor.whiteColor colorWithAlphaComponent:.85] setFill];
        [RoundedPath(bar,MIN(1.5*s,NSWidth(bar)/2)) fill];
    }
}

/// The lyrics column beside the cover: two lines before the playing one and two after, the
/// playing line bigger and brightest.
static void DrawLyricsColumn(NSArray<NSDictionary *> *rows, NSInteger active, NSRect column, CGFloat s, double position) {
    if (!rows.count) return;
    CGFloat gap = 18*s, small = 24*s, big = 31*s;
    CGFloat total = 0;
    for (NSUInteger i = 0; i < rows.count; i++) total += ((NSInteger)i == active ? big : small)*1.25 + (i ? gap : 0);
    CGFloat y = NSMidY(column)+total/2;
    for (NSUInteger i = 0; i < rows.count; i++) {
        BOOL playing = (NSInteger)i == active;
        CGFloat size = playing ? big : small, height = size*1.25;
        if (i) y -= gap;
        NSRect line = NSMakeRect(NSMinX(column),y-height,NSWidth(column),height);
        if (playing) {
            DrawActiveLine(rows[i],line,size,position,NSTextAlignmentLeft);
        } else {
            NSInteger distance = active >= 0 ? labs((NSInteger)i-active) : 2;
            DrawText(rows[i][@"text"],line,size,NSFontWeightBold,distance == 1 ? .45 : .28,NSTextAlignmentLeft);
        }
        y -= height;
    }
}

- (void)drawRect:(NSRect)rect {
    NSRect bounds = self.bounds;
    if (NSIsEmptyRect(bounds)) return;
    CGFloat width = NSWidth(bounds), height = NSHeight(bounds);
    // Sized like the lock screen in points on a 1470×956 screen, scaled for other sizes.
    CGFloat s = MIN(width/1470,height/956);
    double uptime = NSProcessInfo.processInfo.systemUptime;
    double age = uptime-self.receivedAt;
    NSDictionary *data = age < 8 ? self.track : nil;
    self.drewLiveSnapshot = data != nil;
    BOOL clockOnly = ![data[@"title"] length] || [data[@"layout"] isEqual:@"clock"];
    BOOL fullArtwork = !clockOnly && [data[@"layout"] isEqual:@"fullArtwork"];
    BOOL playing = Number(data[@"playing"],0) == 1;
    // Settings → Listening Display and Screen Saver: Glass Card, Depth Effect, and Background Blur.
    BOOL glass = Number(data[@"glassCard"],1) != 0;
    BOOL depth = Number(data[@"depth"],1) != 0;
    BOOL blur = Number(data[@"blur"],1) != 0;
    BOOL animated = Number(data[@"motion"],0) == 1 && playing;
    double elapsed = playing ? fmin(2.75,fmax(0,age)) : 0;
    double duration = Number(data[@"duration"],0);
    double position = fmin(duration > 0 ? duration : INFINITY,Number(data[@"position"],0)+elapsed);
    double lyricPosition = Number(data[@"lyricPosition"],Number(data[@"position"],0))+elapsed;
    [self updateClock];

    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithRed:.08 green:.13 blue:.17 alpha:1]
                                                        endingColor:[NSColor colorWithRed:.16 green:.09 blue:.15 alpha:1]];
    [gradient drawInRect:bounds angle:29];

    if (clockOnly) {
        // Nothing playing, or the Clock layout: a big clock in the middle.
        CGFloat clockY = height*.5;
        DrawText(self.dateText,NSMakeRect(0,clockY+96*s*1.6,width,25*s*1.6),16*s*1.6,NSFontWeightMedium,.79,NSTextAlignmentCenter);
        [self.clockText drawInRect:NSMakeRect(0,clockY,width,112*s*1.6) withAttributes:
         TextStyle([NSFont monospacedDigitSystemFontOfSize:86*s*1.6 weight:NSFontWeightSemibold],.98,NSTextAlignmentCenter)];
        DrawText(data[@"status"],NSMakeRect(0,clockY-20*s*1.6,width,23*s*1.6),13*s*1.6,NSFontWeightMedium,.70,NSTextAlignmentCenter);
        return;
    }

    // Backdrop: the cover over the whole screen, sharp for Full-Screen Artwork, otherwise blurred
    // into soft song colors, darker toward the bottom like the lock screen.
    if (self.artwork) {
        CGFloat zoom = animated ? .04 + .02*sin(uptime/9) : .03;
        NSRect imageRect = NSInsetRect(bounds,-width*zoom,-height*zoom);
        if (animated) imageRect.origin.x += width*.012*sin(uptime/16);
        BOOL sharp = fullArtwork || !blur || !self.backgroundArt;
        DrawArtwork(sharp ? self.artwork : self.backgroundArt,imageRect,1);
    }
    // With Background Blur off the sharp cover sits behind everything, so it's dimmed more.
    CGFloat dim = !fullArtwork && !blur ? .3 : 0;
    NSGradient *shade = [[NSGradient alloc] initWithColors:@[
        [NSColor.blackColor colorWithAlphaComponent:(fullArtwork ? .55 : .42)+dim],
        [NSColor.blackColor colorWithAlphaComponent:(fullArtwork ? .05 : .2)+dim],
        [NSColor.blackColor colorWithAlphaComponent:(fullArtwork ? .12 : .1)+dim]
    ]];
    [shade drawInRect:bounds angle:90];

    // The expanded lock screen's layout: cover in the middle (lyrics beside it when there are
    // some), the song card under it.
    CGFloat cardHeight = (duration > 0 ? 92 : 64)*s;
    CGFloat shift = fmax(-60,fmin(60,Number(data[@"cardPosition"],0)))*s;
    CGFloat cardY = fmax(10*s,height*.07+shift);
    CGFloat artworkTop = height-fmax(56*s,height*.1);
    CGFloat artworkBottom = cardY+cardHeight+18*s;
    CGFloat side = fmax(0,fmin(width-80*s,artworkTop-artworkBottom));
    NSArray *rows = self.lyrics;
    NSInteger active = ActiveLine(rows,lyricPosition);
    BOOL lyrics = !fullArtwork && rows.count > 0 && width >= 600*s;
    CGFloat column = fmin(500*s,width-side-56*s-80*s);
    CGFloat left = lyrics ? (width-(side+56*s+column))/2 : (width-side)/2;
    if (!fullArtwork && self.artwork && side > 0) {
        NSRect cover = NSMakeRect(left,artworkBottom,side,side);
        CGFloat radius = fmax(12*s,side*.035);
        if (depth) {
        [NSGraphicsContext saveGraphicsState];
        NSShadow *shadow = [NSShadow new];
        shadow.shadowOffset = NSMakeSize(0,-10*s);
        shadow.shadowBlurRadius = 24*s;
        shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:.35];
        [shadow set];
        [NSColor.blackColor setFill];
        [RoundedPath(cover,radius) fill];
        [NSGraphicsContext restoreGraphicsState];
        }
        [NSGraphicsContext saveGraphicsState];
        [RoundedPath(cover,radius) addClip];
        DrawArtwork(self.artwork,cover,1);
        [NSGraphicsContext restoreGraphicsState];
    }
    if (lyrics) DrawLyricsColumn(rows,active,NSMakeRect(left+side+56*s,artworkBottom,column,side),s,lyricPosition);

    NSFont *titleFont = [NSFont systemFontOfSize:14*s weight:NSFontWeightBold];
    CGFloat titleWidth = [data[@"title"] sizeWithAttributes:@{NSFontAttributeName:titleFont}].width;
    CGFloat fitted = fmin(640*s,fmax((fullArtwork ? 340 : 400)*s,ceil(titleWidth)+56*s));
    CGFloat cardWidth = fullArtwork || lyrics || !self.artwork ? fitted : side;
    NSRect card = NSMakeRect((width-cardWidth)/2,cardY,cardWidth,cardHeight);
    DrawSongCard(data,card,s,position,duration,Number(data[@"clearGlass"],0) == 1,glass);

    // A small clock in the top-right corner, like the menu bar's, with the status before it.
    NSString *corner = self.menuClockText ?: self.clockText;
    if ([data[@"status"] length]) corner = [NSString stringWithFormat:@"%@     %@",data[@"status"],corner];
    NSDictionary *style = TextStyle([NSFont monospacedDigitSystemFontOfSize:fmax(11,13*s) weight:NSFontWeightMedium],.92,NSTextAlignmentRight);
    NSMutableDictionary *shadowed = [style mutableCopy];
    NSShadow *glow = [NSShadow new];
    glow.shadowBlurRadius = 6*s;
    glow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:.35];
    shadowed[NSShadowAttributeName] = glow;
    [corner drawInRect:NSMakeRect(0,height-12*s-18*s,width-18*s,18*s) withAttributes:shadowed];
}
@end
