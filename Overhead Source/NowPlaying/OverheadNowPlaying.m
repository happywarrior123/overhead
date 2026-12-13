// Reads and controls macOS's system-wide Now Playing session (the one behind Control Center's
// media widget), so Overhead can follow any player: Apple Music, Spotify, browsers playing
// SoundCloud or YouTube, Podcasts, Tidal, VLC and others.
//
// Since macOS 15.4, MediaRemote only answers Apple-signed processes. This library is therefore
// loaded into /usr/bin/perl by overhead-nowplaying.pl. Overhead talks to it through environment
// variables and reads one JSON object per line from stdout.
//
//   OVERHEAD_NP_MODE=stream  Print the current state, then a new line whenever it changes.
//                            Exits when stdin closes, so it never outlives Overhead.
//   OVERHEAD_NP_MODE=send    Send OVERHEAD_NP_COMMAND (play, pause, toggle, next, previous,
//                            or seek with OVERHEAD_NP_VALUE in seconds), then exit.

#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void (*MRGetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*MRGetPlaying)(dispatch_queue_t, void (^)(BOOL));
typedef void (*MRGetClient)(dispatch_queue_t, void (^)(id));
typedef NSString *(*MRClientString)(id);
typedef void (*MRRegister)(dispatch_queue_t);
typedef BOOL (*MRSend)(int, NSDictionary *);
typedef void (*MRSetElapsed)(double);

static void *mediaRemote;
static MRGetInfo getInfo;
static MRGetPlaying getPlaying;
static MRGetClient getClient;
static MRClientString clientBundle;
static MRClientString clientParentBundle;
static dispatch_queue_t queue;
static NSString *lastPayload;
static NSString *lastArtwork;
static BOOL refreshScheduled;

static BOOL loadMediaRemote(void) {
    mediaRemote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!mediaRemote) return NO;
    getInfo = (MRGetInfo)dlsym(mediaRemote, "MRMediaRemoteGetNowPlayingInfo");
    getPlaying = (MRGetPlaying)dlsym(mediaRemote, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    getClient = (MRGetClient)dlsym(mediaRemote, "MRMediaRemoteGetNowPlayingClient");
    clientBundle = (MRClientString)dlsym(mediaRemote, "MRNowPlayingClientGetBundleIdentifier");
    clientParentBundle = (MRClientString)dlsym(mediaRemote, "MRNowPlayingClientGetParentAppBundleIdentifier");
    return getInfo && getPlaying && getClient && clientBundle;
}

static void writeLine(NSDictionary *object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    if (!data) return;
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static id number(id value) {
    return [value isKindOfClass:NSNumber.class] ? value : @0;
}

static NSString *text(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static void publish(NSString *bundle, NSDictionary *info, BOOL playing) {
    NSMutableDictionary *state = [NSMutableDictionary dictionary];
    state[@"bundle"] = bundle ?: @"";
    state[@"title"] = text(info[@"kMRMediaRemoteNowPlayingInfoTitle"]);
    state[@"artist"] = text(info[@"kMRMediaRemoteNowPlayingInfoArtist"]);
    state[@"album"] = text(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]);
    state[@"duration"] = number(info[@"kMRMediaRemoteNowPlayingInfoDuration"]);
    state[@"elapsed"] = number(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]);
    state[@"rate"] = number(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]);
    id timestamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    state[@"timestamp"] = [timestamp isKindOfClass:NSDate.class] ? @([timestamp timeIntervalSince1970])
                                                                  : @([NSDate date].timeIntervalSince1970);
    state[@"playing"] = @(playing);

    NSData *artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    NSString *artworkID = @"";
    if ([artwork isKindOfClass:NSData.class] && artwork.length > 0) {
        NSString *identifier = text(info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"]);
        artworkID = identifier.length ? identifier
                                      : [NSString stringWithFormat:@"%lu-%lu", (unsigned long)artwork.length, (unsigned long)artwork.hash];
    }
    state[@"artworkID"] = artworkID;

    // Elapsed time and timestamp change on every seek; everything else identifies the state.
    NSData *key = [NSJSONSerialization dataWithJSONObject:state options:NSJSONWritingSortedKeys error:nil];
    NSString *payload = key ? [[NSString alloc] initWithData:key encoding:NSUTF8StringEncoding] : @"";
    BOOL artworkChanged = artworkID.length && ![artworkID isEqualToString:lastArtwork ?: @""];
    if ([payload isEqualToString:lastPayload ?: @""] && !artworkChanged) return;
    lastPayload = payload;
    if (artworkChanged) {
        // Artwork is sent once per image; Overhead keeps it until the identifier changes.
        state[@"artwork"] = [artwork base64EncodedStringWithOptions:0];
        lastArtwork = artworkID;
    }
    writeLine(state);
}

static void refresh(void) {
    getClient(queue, ^(id client) {
        NSString *bundle = @"";
        if (client) {
            NSString *parent = clientParentBundle ? clientParentBundle(client) : nil;
            // Web players report a helper process; the parent is the browser itself.
            bundle = parent.length ? parent : (clientBundle(client) ?: @"");
        }
        getInfo(queue, ^(NSDictionary *info) {
            getPlaying(queue, ^(BOOL playing) {
                publish(bundle, info ?: @{}, playing);
            });
        });
    });
}

static void scheduleRefresh(void) {
    dispatch_async(queue, ^{
        if (refreshScheduled) return;
        refreshScheduled = YES;
        // Coalesce the bursts of notifications MediaRemote sends for a single change.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), queue, ^{
            refreshScheduled = NO;
            refresh();
        });
    });
}

static NSString *notificationName(const char *symbol, NSString *fallback) {
    CFStringRef *name = (CFStringRef *)dlsym(mediaRemote, symbol);
    return name && *name ? (__bridge NSString *)*name : fallback;
}

static void stream(void) {
    queue = dispatch_queue_create("overhead.nowplaying", DISPATCH_QUEUE_SERIAL);
    MRRegister registerForNotifications = (MRRegister)dlsym(mediaRemote, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (registerForNotifications) registerForNotifications(queue);

    NSArray *names = @[
        notificationName("kMRMediaRemoteNowPlayingInfoDidChangeNotification", @"kMRMediaRemoteNowPlayingInfoDidChangeNotification"),
        notificationName("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification", @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"),
        notificationName("kMRMediaRemoteNowPlayingApplicationDidChangeNotification", @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"),
    ];
    for (NSString *name in names) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { scheduleRefresh(); }];
    }

    // Some players skip notifications, so check again every few seconds. Unchanged states
    // aren't printed.
    dispatch_source_t heartbeat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(heartbeat, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), 3 * NSEC_PER_SEC, 500 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(heartbeat, ^{ refresh(); });
    dispatch_resume(heartbeat);

    // Overhead holds our stdin open. When it quits or crashes, stdin closes and we exit.
    dispatch_source_t input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, queue);
    dispatch_source_set_event_handler(input, ^{
        char buffer[256];
        if (read(STDIN_FILENO, buffer, sizeof buffer) <= 0) exit(0);
    });
    dispatch_resume(input);

    dispatch_async(queue, ^{ refresh(); });
    CFRunLoopRun();
}

static void send(void) {
    const char *command = getenv("OVERHEAD_NP_COMMAND") ?: "";
    if (strcmp(command, "seek") == 0) {
        MRSetElapsed setElapsed = (MRSetElapsed)dlsym(mediaRemote, "MRMediaRemoteSetElapsedTime");
        const char *value = getenv("OVERHEAD_NP_VALUE");
        if (!setElapsed || !value) exit(2);
        setElapsed(atof(value));
    } else {
        // MediaRemote command numbers.
        int code = -1;
        if (strcmp(command, "play") == 0) code = 0;
        else if (strcmp(command, "pause") == 0) code = 1;
        else if (strcmp(command, "toggle") == 0) code = 2;
        else if (strcmp(command, "next") == 0) code = 4;
        else if (strcmp(command, "previous") == 0) code = 5;
        MRSend sendCommand = (MRSend)dlsym(mediaRemote, "MRMediaRemoteSendCommand");
        if (code < 0 || !sendCommand) exit(2);
        sendCommand(code, nil);
    }
    // Give MediaRemote a moment to deliver the command before the process ends.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ exit(0); });
    CFRunLoopRun();
}

// Installed as a Perl XSUB. The interpreter arguments are unused and this never returns.
void overhead_nowplaying(void *interpreter, void *cv) {
    @autoreleasepool {
        if (!loadMediaRemote()) {
            writeLine(@{@"error": @"MediaRemote is unavailable"});
            exit(3);
        }
        const char *mode = getenv("OVERHEAD_NP_MODE") ?: "stream";
        if (strcmp(mode, "send") == 0) send();
        else stream();
    }
    exit(0);
}
