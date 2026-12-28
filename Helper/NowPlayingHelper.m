// NowPlayingHelper.m
//
// Since macOS 15.4, MediaRemote only answers "what's playing?" for Apple-signed
// processes. Island works around that by loading this small library into
// /usr/bin/perl (an Apple platform binary) and calling `island_np_stream`,
// which streams the current track to stdout as one JSON object per line.
//
// Commands (play/pause/next/seek) are not restricted, so the app sends those
// itself; this helper only reads.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <unistd.h>

typedef void (*MRGetInfoFn)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetClientFn)(dispatch_queue_t, void (^)(id));
typedef NSString *(*MRClientStringFn)(id);
typedef void (*MRRegisterFn)(dispatch_queue_t);

static MRGetInfoFn getInfo;
static MRGetIsPlayingFn getIsPlaying;
static MRGetClientFn getClient;
static MRClientStringFn clientBundleID;
static MRClientStringFn clientParentBundleID;

static dispatch_queue_t queue;
static dispatch_source_t parentWatch, stdinWatch, pollTimer;
static NSMutableArray *observers;

static BOOL refreshPending = NO;
static BOOL artworkSent = NO;
static uint64_t artworkHash = 0;
static NSString *lastLine = nil;

static uint64_t fnv1a(NSData *data) {
    const uint8_t *bytes = data.bytes;
    uint64_t hash = 1469598103934665603ULL;
    for (NSUInteger i = 0; i < data.length; i++) {
        hash ^= bytes[i];
        hash *= 1099511628211ULL;
    }
    return hash;
}

static void emit(NSDictionary *object) {
    if (![NSJSONSerialization isValidJSONObject:object]) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    if (!json) return;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

// NaN or infinity would make NSJSONSerialization throw and kill the helper.
static NSNumber *number(id value) {
    return [value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]) ? value : @0;
}

static NSString *string(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static void publish(NSDictionary *info, BOOL playing, NSString *bundle, NSString *parent) {
    NSString *title = string(info[@"kMRMediaRemoteNowPlayingInfoTitle"]);
    if (info.count == 0 || title.length == 0) {
        artworkSent = NO;
        artworkHash = 0;
        if (![lastLine isEqualToString:@"empty"]) {
            lastLine = @"empty";
            emit(@{ @"type": @"empty" });
        }
        return;
    }

    NSDate *timestamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    NSMutableDictionary *out = [@{
        @"type": @"info",
        @"title": title,
        @"artist": string(info[@"kMRMediaRemoteNowPlayingInfoArtist"]),
        @"album": string(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]),
        @"duration": number(info[@"kMRMediaRemoteNowPlayingInfoDuration"]),
        @"elapsed": number(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]),
        @"rate": number(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]),
        @"timestamp": @([timestamp isKindOfClass:NSDate.class] ? timestamp.timeIntervalSince1970
                                                              : NSDate.date.timeIntervalSince1970),
        @"playing": @(playing),
    } mutableCopy];
    if (bundle.length) out[@"bundle"] = bundle;
    if (parent.length) out[@"parentBundle"] = parent;

    NSData *artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    BOOL includeArtwork = NO;
    if ([artwork isKindOfClass:NSData.class] && artwork.length > 0) {
        uint64_t hash = fnv1a(artwork);
        out[@"artworkHash"] = [NSString stringWithFormat:@"%016llx", hash];
        includeArtwork = !artworkSent || hash != artworkHash;
        artworkHash = hash;
    } else {
        // The app drops its copy when artwork disappears, so resend it next time.
        artworkSent = NO;
        artworkHash = 0;
    }

    // Skip duplicates (the safety poll re-reads now and then).
    if (![NSJSONSerialization isValidJSONObject:out]) return;
    NSData *keyJSON = [NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:NULL];
    NSString *key = [[NSString alloc] initWithData:keyJSON encoding:NSUTF8StringEncoding];
    if (!includeArtwork && [key isEqualToString:lastLine]) return;
    lastLine = key;

    if (includeArtwork) {
        out[@"artwork"] = [artwork base64EncodedStringWithOptions:0];
        artworkSent = YES;
    }
    emit(out);
}

static void refresh(void) {
    __block NSDictionary *info = nil;
    __block BOOL playing = NO;
    __block NSString *bundle = nil;
    __block NSString *parent = nil;

    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    getInfo(queue, ^(NSDictionary *result) {
        info = result;
        dispatch_group_leave(group);
    });
    if (getIsPlaying) {
        dispatch_group_enter(group);
        getIsPlaying(queue, ^(Boolean result) {
            playing = result;
            dispatch_group_leave(group);
        });
    }
    if (getClient) {
        dispatch_group_enter(group);
        getClient(queue, ^(id client) {
            if (client && clientBundleID) bundle = clientBundleID(client);
            if (client && clientParentBundleID) parent = clientParentBundleID(client);
            dispatch_group_leave(group);
        });
    }
    dispatch_group_notify(group, queue, ^{
        publish(info, playing, bundle, parent);
    });
}

// MediaRemote fires several notifications per change; coalesce them.
static void scheduleRefresh(void) {
    if (refreshPending) return;
    refreshPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), queue, ^{
        refreshPending = NO;
        refresh();
    });
}

__attribute__((visibility("default")))
void island_np_stream(void *interpreter, void *cv) {
    (void)interpreter;
    (void)cv;
    @autoreleasepool {
        void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (!mr) {
            emit(@{ @"type": @"error", @"message": @"MediaRemote.framework could not be loaded" });
            exit(2);
        }
        getInfo = (MRGetInfoFn)dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
        getIsPlaying = (MRGetIsPlayingFn)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        getClient = (MRGetClientFn)dlsym(mr, "MRMediaRemoteGetNowPlayingClient");
        clientBundleID = (MRClientStringFn)dlsym(mr, "MRNowPlayingClientGetBundleIdentifier");
        clientParentBundleID = (MRClientStringFn)dlsym(mr, "MRNowPlayingClientGetParentAppBundleIdentifier");
        MRRegisterFn registerForNotifications = (MRRegisterFn)dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");
        if (!getInfo) {
            emit(@{ @"type": @"error", @"message": @"MRMediaRemoteGetNowPlayingInfo is missing" });
            exit(3);
        }

        queue = dispatch_queue_create("island.nowplaying", DISPATCH_QUEUE_SERIAL);
        if (registerForNotifications) registerForNotifications(queue);

        observers = [NSMutableArray array];
        NSArray *names = @[
            @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
        ];
        for (NSString *name in names) {
            id token = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                (void)note;
                dispatch_async(queue, ^{ scheduleRefresh(); });
            }];
            [observers addObject:token];
        }

        // Quit when Island quits: either the parent process exits or our stdin closes.
        parentWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)getppid(), DISPATCH_PROC_EXIT, queue);
        dispatch_source_set_event_handler(parentWatch, ^{ exit(0); });
        dispatch_resume(parentWatch);

        stdinWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, queue);
        // Any byte on stdin asks for a fresh reading (the app sends one after play/pause);
        // end of file means Island quit.
        dispatch_source_set_event_handler(stdinWatch, ^{
            char buffer[256];
            if (read(STDIN_FILENO, buffer, sizeof buffer) <= 0) exit(0);
            lastLine = nil;
            scheduleRefresh();
        });
        dispatch_resume(stdinWatch);

        // Safety net in case a notification is missed. Notifications do the real work, so this
        // is slow and has generous leeway to let the system coalesce wake-ups.
        pollTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
        dispatch_source_set_timer(pollTimer, dispatch_time(DISPATCH_TIME_NOW, 0), 20 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
        dispatch_source_set_event_handler(pollTimer, ^{ refresh(); });
        dispatch_resume(pollTimer);
    }
    CFRunLoopRun();
}
