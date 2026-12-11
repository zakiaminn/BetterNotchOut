// MediaAdapter: reads macOS Now Playing through MediaRemote and streams it as JSON lines.
//
// Since macOS 15.4, MediaRemote answers only processes Apple entitled, so BetterNotchOut can't
// ask it directly. The system's own /usr/bin/perl is one of the processes it still answers. The
// app starts perl with a three-line script that loads this library and calls
// `bno_media_adapter_run`; from then on everything happens here, in C and Objective-C, and perl
// just hosts the process (docs/adr/0003-now-playing-through-system-perl.md).
//
// Protocol, one JSON object per line:
// - stdout: {"type":"ready"} once, then {"type":"state",...} after every change, and
//   {"type":"error","message":...} before exiting when MediaRemote can't be used.
// - stdin: commands such as "toggle", "next" or "seek 42.5", one per line. Closing stdin (the app
//   quit or crashed) ends the process.

// Foundation provides NSDictionary, NSJSONSerialization and NSNotificationCenter.
#import <Foundation/Foundation.h>
// dlfcn provides dlopen and dlsym, so the private framework is never linked.
#include <dlfcn.h>
// stdio provides stdout, fwrite and getline.
#include <stdio.h>
// stdlib provides exit and free.
#include <stdlib.h>
// string provides strncmp and strlen.
#include <string.h>

// Where MediaRemote lives on every supported macOS.
static const char *kMediaRemotePath = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote";

// MRMediaRemoteGetNowPlayingInfo: the current item's info dictionary, or NULL.
typedef void (*GetInfoFunction)(dispatch_queue_t queue, void (^handler)(CFDictionaryRef info));
// MRMediaRemoteGetNowPlayingApplicationIsPlaying: whether the now-playing app is playing.
typedef void (*GetIsPlayingFunction)(dispatch_queue_t queue, void (^handler)(Boolean playing));
// MRMediaRemoteGetNowPlayingApplicationPID: the now-playing app's process ID, or 0.
typedef void (*GetPIDFunction)(dispatch_queue_t queue, void (^handler)(int pid));
// MRMediaRemoteGetNowPlayingClient: an opaque object describing the now-playing app.
typedef void (*GetClientFunction)(dispatch_queue_t queue, void (^handler)(id client));
// MRNowPlayingClientGetBundleIdentifier and ...GetParentAppBundleIdentifier: strings from a client.
typedef CFStringRef (*ClientStringFunction)(id client);
// MRMediaRemoteRegisterForNowPlayingNotifications: start posting change notifications.
typedef void (*RegisterFunction)(dispatch_queue_t queue);
// MRMediaRemoteSendCommand: a transport command with optional options.
typedef Boolean (*SendCommandFunction)(int command, CFDictionaryRef options);
// MRMediaRemoteSetElapsedTime: seek to a position in seconds.
typedef void (*SetElapsedFunction)(double seconds);

// The resolved functions; NULL until loaded, and the optional ones may stay NULL.
static GetInfoFunction getInfo;
// Whether the app is playing.
static GetIsPlayingFunction getIsPlaying;
// The app's process ID.
static GetPIDFunction getPID;
// The client object (optional).
static GetClientFunction getClient;
// The client's bundle ID (optional).
static ClientStringFunction clientBundleID;
// The client's parent app bundle ID, for web views and helpers (optional).
static ClientStringFunction clientParentBundleID;
// Notification registration.
static RegisterFunction registerForNotifications;
// Commands.
static SendCommandFunction sendCommand;
// Seeking (optional).
static SetElapsedFunction setElapsed;
// The option key that carries a new playback rate (optional).
static CFStringRef *playbackRateKey;

// MediaRemote command numbers, the ones every macOS since 10.12 agrees on.
enum {
    // Play.
    kCommandPlay = 0,
    // Pause.
    kCommandPause = 1,
    // Play or pause.
    kCommandTogglePlayPause = 2,
    // Stop.
    kCommandStop = 3,
    // Next track.
    kCommandNextTrack = 4,
    // Previous track.
    kCommandPreviousTrack = 5,
    // Next shuffle mode.
    kCommandAdvanceShuffleMode = 6,
    // Next repeat mode.
    kCommandAdvanceRepeatMode = 7,
    // Back 15 seconds.
    kCommandSkipBackward = 12,
    // Forward 15 seconds.
    kCommandSkipForward = 13,
    // Change the playback rate; the rate goes in the options (WebKit's MediaRemoteSPI.h order).
    kCommandChangePlaybackRate = 19,
};

// The serial queue every MediaRemote reply arrives on, so state below is touched by one thread.
static dispatch_queue_t replyQueue;
// The artwork identifier last sent, so unchanged artwork isn't sent again.
static NSString *lastArtworkID;
// The line last sent, so identical states aren't sent twice.
static NSData *lastLine;
// Whether a refresh is already scheduled, so a burst of notifications becomes one refresh.
static BOOL refreshPending;

// Writes one JSON object as a line on stdout and flushes it.
static void emit(NSDictionary *object) {
    // Serialize; NSJSONSerialization only fails for non-JSON types, which we never put in.
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    // Nothing to write if serializing failed.
    if (data == nil) return;
    // The line's bytes.
    fwrite(data.bytes, 1, data.length, stdout);
    // The newline ends the message.
    fputc('\n', stdout);
    // Deliver it now rather than when the buffer fills.
    fflush(stdout);
}

// Writes an error message and exits; used only before the run loop starts.
static void fail(NSString *message) {
    // Tell the app why.
    emit(@{@"type" : @"error", @"message" : message});
    // Leave with a non-zero status.
    exit(2);
}

// Looks up a symbol, or NULL.
static void *symbol(void *handle, const char *name) {
    // dlsym returns NULL for missing symbols.
    return dlsym(handle, name);
}

// Opens MediaRemote and resolves every function; exits with an error if a required one is missing.
static void loadMediaRemote(void) {
    // Open the framework.
    void *handle = dlopen(kMediaRemotePath, RTLD_NOW);
    // Without it there's nothing to do.
    if (handle == NULL) fail(@"MediaRemote is missing");
    // Required: the info.
    getInfo = (GetInfoFunction)symbol(handle, "MRMediaRemoteGetNowPlayingInfo");
    // Required: playing or not.
    getIsPlaying = (GetIsPlayingFunction)symbol(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    // Required: the process ID.
    getPID = (GetPIDFunction)symbol(handle, "MRMediaRemoteGetNowPlayingApplicationPID");
    // Required: notifications.
    registerForNotifications = (RegisterFunction)symbol(handle, "MRMediaRemoteRegisterForNowPlayingNotifications");
    // Required: commands.
    sendCommand = (SendCommandFunction)symbol(handle, "MRMediaRemoteSendCommand");
    // Optional: the client object.
    getClient = (GetClientFunction)symbol(handle, "MRMediaRemoteGetNowPlayingClient");
    // Optional: its bundle ID.
    clientBundleID = (ClientStringFunction)symbol(handle, "MRNowPlayingClientGetBundleIdentifier");
    // Optional: its parent's bundle ID.
    clientParentBundleID = (ClientStringFunction)symbol(handle, "MRNowPlayingClientGetParentAppBundleIdentifier");
    // Optional: seeking.
    setElapsed = (SetElapsedFunction)symbol(handle, "MRMediaRemoteSetElapsedTime");
    // Optional: the playback rate's option key.
    playbackRateKey = (CFStringRef *)symbol(handle, "kMRMediaRemoteOptionPlaybackRate");
    // Name the first required function that's missing.
    if (getInfo == NULL) fail(@"MRMediaRemoteGetNowPlayingInfo is missing");
    // Next one.
    if (getIsPlaying == NULL) fail(@"MRMediaRemoteGetNowPlayingApplicationIsPlaying is missing");
    // Next one.
    if (getPID == NULL) fail(@"MRMediaRemoteGetNowPlayingApplicationPID is missing");
    // Next one.
    if (registerForNotifications == NULL) fail(@"MRMediaRemoteRegisterForNowPlayingNotifications is missing");
    // Last one.
    if (sendCommand == NULL) fail(@"MRMediaRemoteSendCommand is missing");
}

// Copies one value from MediaRemote's info dictionary into the outgoing one, converting dates
// to seconds since 1970 and skipping anything that isn't a string, number or date.
static void copyValue(NSDictionary *info, NSString *key, NSMutableDictionary *out, NSString *name) {
    // The value, if present.
    id value = info[key];
    // Strings and numbers go across as they are.
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) {
        // Copy it.
        out[name] = value;
    } else if ([value isKindOfClass:[NSDate class]]) {
        // Dates become Unix time.
        out[name] = @([(NSDate *)value timeIntervalSince1970]);
    }
}

// The artwork's identity: MediaRemote's own identifier, or the data's length and hash.
static NSString *artworkIdentity(NSDictionary *info, NSData *artwork) {
    // Prefer the app's identifier.
    NSString *identifier = info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"];
    // Use it when it's a string.
    if ([identifier isKindOfClass:[NSString class]] && identifier.length > 0) return identifier;
    // No artwork, no identity.
    if (artwork == nil) return nil;
    // Length plus NSData's hash is enough to notice a change.
    return [NSString stringWithFormat:@"%lu-%lu", (unsigned long)artwork.length, (unsigned long)artwork.hash];
}

// Builds and sends one state message from MediaRemote's answers.
static void sendState(CFDictionaryRef rawInfo, BOOL playing, int pid, NSString *bundleID, NSString *parentID) {
    // Bridge the info dictionary (it may be NULL when nothing is playing).
    NSDictionary *info = (__bridge NSDictionary *)rawInfo;
    // The outgoing message.
    NSMutableDictionary *message = [@{@"type" : @"state", @"playing" : @(playing)} mutableCopy];
    // The app's process ID, when there is one.
    if (pid > 0) message[@"pid"] = @(pid);
    // The app's bundle ID, when known.
    if (bundleID.length > 0) message[@"bundleID"] = bundleID;
    // The parent app's bundle ID, when known.
    if (parentID.length > 0) message[@"parentBundleID"] = parentID;
    // The item's fields, when there's an item.
    if (info.count > 0) {
        // The fields.
        NSMutableDictionary *fields = [NSMutableDictionary dictionary];
        // Title.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoTitle", fields, @"title");
        // Artist.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoArtist", fields, @"artist");
        // Album.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoAlbum", fields, @"album");
        // Length in seconds.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoDuration", fields, @"duration");
        // Position in seconds at `timestamp`.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoElapsedTime", fields, @"elapsed");
        // When `elapsed` was true.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoTimestamp", fields, @"timestamp");
        // Playback speed (0 when paused).
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoPlaybackRate", fields, @"rate");
        // Shuffle mode.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoShuffleMode", fields, @"shuffle");
        // Repeat mode.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoRepeatMode", fields, @"repeat");
        // Media type (music, video, podcast...).
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoMediaType", fields, @"mediaType");
        // The item's own identifier.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoContentItemIdentifier", fields, @"contentID");
        // Whether the item is an advertisement.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoIsAdvertisement", fields, @"isAdvertisement");
        // The artwork bytes, if any.
        NSData *artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        // Only real data counts.
        if (![artwork isKindOfClass:[NSData class]]) artwork = nil;
        // Its identity.
        NSString *artworkID = artworkIdentity(info, artwork);
        // Tell the app which artwork this is.
        if (artworkID != nil) fields[@"artworkID"] = artworkID;
        // Its type, for decoding.
        copyValue(info, @"kMRMediaRemoteNowPlayingInfoArtworkMIMEType", fields, @"artworkMIMEType");
        // Attach the fields.
        message[@"info"] = fields;
        // Send the bytes only when the artwork changed.
        if (artwork != nil && ![artworkID isEqualToString:lastArtworkID]) {
            // Base64 keeps the message one line of JSON.
            message[@"artwork"] = [artwork base64EncodedStringWithOptions:0];
        }
        // Remember what the app has now.
        lastArtworkID = artwork != nil ? artworkID : nil;
    } else {
        // Nothing playing: forget the artwork, so the same artwork is sent again next time.
        lastArtworkID = nil;
    }
    // Serialize to compare with the last message.
    NSData *line = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    // Identical to the last message: stay quiet.
    if (line != nil && [line isEqualToData:lastLine]) return;
    // Remember it.
    lastLine = line;
    // Send it.
    emit(message);
}

// Asks MediaRemote for everything and sends one state message when all answers are in.
static void refresh(void) {
    // A new refresh may be scheduled from here on.
    refreshPending = NO;
    // Ask for the info first.
    getInfo(replyQueue, ^(CFDictionaryRef info) {
        // Keep the dictionary alive across the next calls.
        if (info != NULL) CFRetain(info);
        // Then whether it's playing.
        getIsPlaying(replyQueue, ^(Boolean playing) {
            // Then the process ID.
            getPID(replyQueue, ^(int pid) {
                // Then, where supported, the client's bundle IDs.
                if (getClient != NULL && clientBundleID != NULL) {
                    // Ask for the client.
                    getClient(replyQueue, ^(id client) {
                        // Its bundle ID, if any.
                        NSString *bundleID = client != nil ? (__bridge NSString *)clientBundleID(client) : nil;
                        // Its parent's bundle ID, if supported.
                        NSString *parentID = client != nil && clientParentBundleID != NULL
                            ? (__bridge NSString *)clientParentBundleID(client) : nil;
                        // Send the state.
                        sendState(info, playing, pid, bundleID, parentID);
                        // Balance the retain above.
                        if (info != NULL) CFRelease(info);
                    });
                } else {
                    // Send without bundle IDs; the app looks the process up instead.
                    sendState(info, playing, pid, nil, nil);
                    // Balance the retain above.
                    if (info != NULL) CFRelease(info);
                }
            });
        });
    });
}

// Schedules a refresh shortly, so a burst of notifications produces one message.
static void scheduleRefresh(void) {
    // One is already on its way.
    if (refreshPending) return;
    // Mark it.
    refreshPending = YES;
    // 50 ms is enough for the info, playing and app notifications of one change to arrive.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), replyQueue, ^{
        // Ask MediaRemote.
        refresh();
    });
}

// Runs one command line from the app.
static void handleCommand(NSString *line) {
    // Split "seek 42.5" into its words.
    NSArray<NSString *> *words = [line componentsSeparatedByString:@" "];
    // The command name.
    NSString *name = words.firstObject;
    // The simple commands and their numbers.
    NSDictionary<NSString *, NSNumber *> *simple = @{
        @"play" : @(kCommandPlay),
        @"pause" : @(kCommandPause),
        @"toggle" : @(kCommandTogglePlayPause),
        @"stop" : @(kCommandStop),
        @"next" : @(kCommandNextTrack),
        @"previous" : @(kCommandPreviousTrack),
        @"shuffle" : @(kCommandAdvanceShuffleMode),
        @"repeat" : @(kCommandAdvanceRepeatMode),
        @"back15" : @(kCommandSkipBackward),
        @"forward15" : @(kCommandSkipForward),
    };
    // A simple command: send it.
    NSNumber *command = simple[name];
    // Found.
    if (command != nil) {
        // No options needed.
        sendCommand(command.intValue, NULL);
    } else if ([name isEqualToString:@"seek"] && words.count == 2 && setElapsed != NULL) {
        // Seek to the given second.
        setElapsed(words[1].doubleValue);
    } else if ([name isEqualToString:@"rate"] && words.count == 2 && playbackRateKey != NULL) {
        // The new rate, kept between half and double speed.
        double rate = MAX(0.5, MIN(2.0, words[1].doubleValue));
        // The options: just the rate.
        NSDictionary *options = @{(__bridge NSString *)*playbackRateKey : @(rate)};
        // Ask the app to change speed.
        sendCommand(kCommandChangePlaybackRate, (__bridge CFDictionaryRef)options);
    } else if ([name isEqualToString:@"refresh"]) {
        // Forget the last message so the next state is sent even if unchanged.
        lastLine = nil;
        // Ask again.
        scheduleRefresh();
    }
}

// Reads command lines from stdin until it closes, then ends the process.
static void readCommands(void) {
    // A dedicated thread, so a blocking read never stalls the run loop.
    [NSThread detachNewThreadWithBlock:^{
        // getline's buffer, grown as needed.
        char *buffer = NULL;
        // Its capacity.
        size_t capacity = 0;
        // Read until end of file.
        while (getline(&buffer, &capacity, stdin) > 0) {
            // The line without its newline.
            NSString *line = [[NSString stringWithUTF8String:buffer]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            // Skip blank or undecodable lines.
            if (line.length == 0) continue;
            // Run it on the reply queue, where all other state lives.
            dispatch_async(replyQueue, ^{
                // Handle it.
                handleCommand(line);
            });
        }
        // Release the buffer.
        free(buffer);
        // The app is gone: so are we.
        exit(0);
    }];
}

// Watches one MediaRemote notification by name.
static void observe(NSString *name) {
    // Any post schedules a refresh.
    [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:nil
                                                  usingBlock:^(NSNotification *note) {
        // The notification itself carries nothing we need.
        (void)note;
        // Coalesce onto the reply queue.
        dispatch_async(replyQueue, ^{
            // Refresh soon.
            scheduleRefresh();
        });
    }];
}

// The entry point perl calls. Perl passes its interpreter and the calling sub; neither is used,
// and the function never returns.
__attribute__((visibility("default"))) void bno_media_adapter_run(void *interpreter, void *sub) {
    // Silence unused-parameter warnings.
    (void)interpreter;
    // Same for the sub.
    (void)sub;
    // One serial queue for every reply.
    replyQueue = dispatch_queue_create("io.github.zakiaminn.betternotchout.media-adapter", DISPATCH_QUEUE_SERIAL);
    // Resolve the private functions, or exit with the reason.
    loadMediaRemote();
    // Tell the app we're up.
    emit(@{@"type" : @"ready", @"version" : @1});
    // The three changes worth a message.
    observe(@"kMRMediaRemoteNowPlayingInfoDidChangeNotification");
    // Playing or paused.
    observe(@"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification");
    // A different app took over.
    observe(@"kMRMediaRemoteNowPlayingApplicationDidChangeNotification");
    // Ask MediaRemote to post them.
    registerForNotifications(replyQueue);
    // Listen for commands.
    readCommands();
    // Send the current state right away.
    dispatch_async(replyQueue, ^{
        // First message.
        scheduleRefresh();
    });
    // Sleep until notifications arrive; this never returns.
    CFRunLoopRun();
}
