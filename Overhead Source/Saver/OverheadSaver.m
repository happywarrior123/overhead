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
        CIImage *soft = [[input imageByClampingToExtent] imageByApplyingFilter:@"CIGaussianBlur"
                                                          withInputParameters:@{kCIInputRadiusKey:@16}];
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

static void DrawCreditCard(NSDictionary *track, NSDictionary *line, NSRect card, CGFloat scale,
                           double progress, double lyricPosition) {
    if (![track[@"title"] length]) return;
    if (Number(track[@"glassCard"],1) != 0) {
        BOOL clear = Number(track[@"clearGlass"],0) == 1;
        NSBezierPath *outline = RoundedPath(card,18*scale);
        NSGradient *glass = [[NSGradient alloc] initWithStartingColor:[NSColor.whiteColor colorWithAlphaComponent:clear ? .08 : .16]
                                                       endingColor:[NSColor.blackColor colorWithAlphaComponent:clear ? .19 : .48]];
        [glass drawInBezierPath:outline angle:-90];
        [[NSColor.whiteColor colorWithAlphaComponent:clear ? .12 : .22] setStroke];
        [outline setLineWidth:1];
        [outline stroke];
    }
    CGFloat padding = 20*scale;
    CGFloat width = NSWidth(card)-2*padding;
    CGFloat x = NSMinX(card)+padding;
    CGFloat top = NSMaxY(card)-10*scale;
    DrawText(track[@"title"],NSMakeRect(x,top-27*scale,width,27*scale),19*scale,NSFontWeightSemibold,.96,NSTextAlignmentLeft);
    DrawText(track[@"artist"],NSMakeRect(x,top-47*scale,width,20*scale),13*scale,NSFontWeightMedium,.65,NSTextAlignmentLeft);
    if (line) DrawActiveLine(line,NSMakeRect(x,NSMinY(card)+24*scale,width,24*scale),15*scale,lyricPosition,NSTextAlignmentLeft);
    if (progress >= 0) {
        NSRect bar = NSMakeRect(x,NSMinY(card)+13*scale,width,3*scale);
        [[NSColor.whiteColor colorWithAlphaComponent:.22] setFill];
        [RoundedPath(bar,2*scale) fill];
        if (progress > 0) {
            bar.size.width *= progress;
            [[NSColor.whiteColor colorWithAlphaComponent:.8] setFill];
            [RoundedPath(bar,MIN(2*scale,bar.size.width/2)) fill];
        }
    }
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
}

- (void)drawRect:(NSRect)rect {
    NSRect bounds = self.bounds;
    if (NSIsEmptyRect(bounds)) return;
    CGFloat width = NSWidth(bounds), height = NSHeight(bounds), scale = MIN(width/900,height/540);
    double uptime = NSProcessInfo.processInfo.systemUptime;
    double age = uptime-self.receivedAt;
    NSDictionary *data = age < 8 ? self.track : nil;
    self.drewLiveSnapshot = data != nil;
    BOOL clockOnly = ![data[@"title"] length] || [data[@"layout"] isEqual:@"clock"];
    BOOL fullArtwork = !clockOnly && [data[@"layout"] isEqual:@"fullArtwork"];
    BOOL depth = Number(data[@"depth"],0) == 1;
    BOOL blur = Number(data[@"blur"],1) != 0;
    BOOL playing = Number(data[@"playing"],0) == 1;
    BOOL animated = Number(data[@"motion"],0) == 1 && playing;
    double elapsed = playing ? fmin(2.75,fmax(0,age)) : 0;
    double position = Number(data[@"position"],0)+elapsed;
    double lyricPosition = Number(data[@"lyricPosition"],Number(data[@"position"],0))+elapsed;
    double duration = Number(data[@"duration"],0);
    double progress = duration > 0 ? fmin(1,fmax(0,position/duration)) : -1;

    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithRed:.08 green:.13 blue:.17 alpha:1]
                                                        endingColor:[NSColor colorWithRed:.16 green:.09 blue:.15 alpha:1]];
    [gradient drawInRect:bounds angle:29];
    if (!clockOnly && self.artwork) {
        CGFloat zoom = animated ? .055 + .025*sin(uptime/9) : .04;
        NSRect imageRect = NSInsetRect(bounds,-width*zoom,-height*zoom);
        if (animated) imageRect.origin.x += width*.018*sin(uptime/16);
        DrawArtwork(fullArtwork || !blur ? self.artwork : self.backgroundArt,imageRect,fullArtwork ? .87 : (blur ? .59 : .43));
        NSGradient *shade = [[NSGradient alloc] initWithColors:@[
            [NSColor.blackColor colorWithAlphaComponent:.78],
            [NSColor.blackColor colorWithAlphaComponent:.34],
            [NSColor.blackColor colorWithAlphaComponent:.50]
        ]];
        [shade drawInRect:bounds angle:90];
    }

    [self updateClock];
    CGFloat clockY = height*(clockOnly ? .50 : .76);
    DrawText(self.dateText,NSMakeRect(0,clockY+96*scale,width,25*scale),16*scale,NSFontWeightMedium,.79,NSTextAlignmentCenter);
    [self.clockText drawInRect:NSMakeRect(0,clockY,width,112*scale) withAttributes:
     TextStyle([NSFont monospacedDigitSystemFontOfSize:86*scale weight:NSFontWeightSemibold],.98,NSTextAlignmentCenter)];
    DrawText(data[@"status"],NSMakeRect(0,clockY-20*scale,width,23*scale),13*scale,NSFontWeightMedium,.70,NSTextAlignmentCenter);
    if (clockOnly) return;

    NSArray *rows = self.lyrics;
    NSInteger active = ActiveLine(rows,lyricPosition);
    NSDictionary *current = active >= 0 ? rows[active] : ([data[@"line"] length] ? @{@"text":data[@"line"]} : nil);
    BOOL split = !fullArtwork && self.artwork && rows.count && width/height > 1.28 && width >= 600;
    BOOL showLine = !split && current != nil;
    CGFloat cardHeight = (showLine ? 106 : 69)*scale;
    CGFloat shift = fmax(-60,fmin(60,Number(data[@"cardPosition"],0))) * scale;
    CGFloat cardY = fmax(8*scale,height*.052 + shift);
    CGFloat artworkY = fmax(height*.215,cardY+cardHeight+10*scale);
    CGFloat artworkSide = MIN(MIN(height*.46,width*(split ? .30 : .45)),fmax(0,height*.70-artworkY));
    CGFloat artworkX = split ? width*.12 : NSMidX(bounds)-artworkSide/2;
    if (!fullArtwork && self.artwork && artworkSide > 0) {
        NSRect cover = NSMakeRect(artworkX,artworkY,artworkSide,artworkSide);
        if (depth) {
            [NSGraphicsContext saveGraphicsState];
            NSShadow *shadow = [NSShadow new];
            shadow.shadowOffset = NSMakeSize(0,-12*scale);
            shadow.shadowBlurRadius = 26*scale;
            shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:.76];
            [shadow set];
            [NSColor.blackColor setFill];
            [RoundedPath(cover,18*scale) fill];
            [NSGraphicsContext restoreGraphicsState];
        }
        [NSGraphicsContext saveGraphicsState];
        [RoundedPath(cover,18*scale) addClip];
        DrawArtwork(self.artwork,cover,1);
        [NSGraphicsContext restoreGraphicsState];
    }

    if (split) {
        CGFloat stride = 46*scale;
        CGFloat firstY = height*.455 + (rows.count-1)*stride/2;
        for (NSUInteger i = 0; i < rows.count; i++) {
            NSRect line = NSMakeRect(width*.50,firstY-i*stride-stride/2,width*.41,stride);
            if ((NSInteger)i == active) {
                DrawActiveLine(rows[i],line,26*scale,lyricPosition,NSTextAlignmentLeft);
            } else {
                CGFloat opacity = active >= 0 && labs((NSInteger)i-active) == 1 ? .53 : .34;
                DrawText(rows[i][@"text"],line,20*scale,NSFontWeightSemibold,opacity,NSTextAlignmentLeft);
            }
        }
    }

    CGFloat cardWidth = split ? artworkSide : MIN(width*.78,490*scale);
    CGFloat cardX = split ? artworkX : NSMidX(bounds)-cardWidth/2;
    NSRect card = NSMakeRect(cardX,cardY,cardWidth,cardHeight);
    DrawCreditCard(data,showLine ? current : nil,card,scale,progress,lyricPosition);
}
@end
