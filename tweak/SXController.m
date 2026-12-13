#import "SXController.h"
#import "SXOverlay.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

static NSString *const kDomain = @"com.sirix.tweak";
static const float kVoiceThresholdDB = -38.0f;   // above this counts as speech
static const NSTimeInterval kSilenceEnd = 1.3;   // stop after this much quiet
static const NSTimeInterval kMaxRecord = 15.0;
static const NSTimeInterval kNoSpeechTimeout = 7.0;

static id SXPref(NSString *key, id fallback) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);
    id v = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                       (__bridge CFStringRef)kDomain));
    return v ?: fallback;
}

@interface SXController () <AVAudioPlayerDelegate>
@end

@implementation SXController {
    SXOverlay *_overlay;
    AVAudioRecorder *_recorder;
    AVAudioPlayer *_player;
    id _synth;                 // AVSpeechSynthesizer, iOS 7+ only (kept dynamic for iOS 6)
    NSTimer *_timer;
    NSInteger _gen;            // bumped on every start/cancel so stale callbacks are ignored
    BOOL _active;
    BOOL _listening;
    BOOL _heardVoice;
    NSDate *_startedAt;
    NSDate *_lastVoice;
    NSString *_wavPath;
    NSMutableArray *_history;   // direct mode conversation memory
    NSDate *_historyTime;
}

+ (instancetype)shared {
    static SXController *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [SXController new]; });
    return c;
}

- (instancetype)init {
    if ((self = [super init])) {
        _overlay = [SXOverlay new];
        __weak SXController *wself = self;
        _overlay.onTap = ^{ [wself tapped]; };
        _wavPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"sirix.wav"];
    }
    return self;
}

#pragma mark - Entry points

- (BOOL)activate {
    if (![SXPref(@"enabled", @YES) boolValue]) return NO;
    if (_active) { [self tapped]; return YES; }   // pressing again acts like a tap
    [self start];
    return YES;
}

- (void)tapped {
    if (_listening) [self finishRecording];       // tap while listening = send now
    else [self cancel];                           // tap otherwise = dismiss
}

- (void)cancel {
    _gen++;
    [self teardownAudio];
    [_overlay hide];
    _active = NO;
}

#pragma mark - Recording

- (void)start {
    _gen++;
    _active = YES;
    NSError *err = nil;
    AVAudioSession *s = [AVAudioSession sharedInstance];
    [s setCategory:AVAudioSessionCategoryPlayAndRecord error:&err];
    [s setActive:YES error:nil];

    NSDictionary *settings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @16000.0,
        AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @16,
        AVLinearPCMIsFloatKey: @NO,
        AVLinearPCMIsBigEndianKey: @NO,
    };
    [[NSFileManager defaultManager] removeItemAtPath:_wavPath error:nil];
    _recorder = [[AVAudioRecorder alloc] initWithURL:[NSURL fileURLWithPath:_wavPath]
                                            settings:settings error:&err];
    _recorder.meteringEnabled = YES;
    if (!_recorder || ![_recorder prepareToRecord] || ![_recorder record]) {
        NSLog(@"[Sirix] cannot record: %@", err);
        [self fail:@"Couldn't use the microphone."];
        return;
    }
    _listening = YES;
    _heardVoice = NO;
    _startedAt = [NSDate date];
    _lastVoice = _startedAt;
    [_overlay showWithState:SXStateListening text:@"Ask me anything"];
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self
                                            selector:@selector(tick) userInfo:nil repeats:YES];
}

- (void)tick {
    if (!_listening) return;
    [_recorder updateMeters];
    float db = [_recorder averagePowerForChannel:0];
    [_overlay setLevel:(db + 50.0f) / 50.0f];
    NSDate *now = [NSDate date];
    if (db > kVoiceThresholdDB) { _heardVoice = YES; _lastVoice = now; }
    NSTimeInterval elapsed = [now timeIntervalSinceDate:_startedAt];
    if (_heardVoice && [now timeIntervalSinceDate:_lastVoice] > kSilenceEnd) {
        [self finishRecording];
    } else if (elapsed > kMaxRecord) {
        [self finishRecording];
    } else if (!_heardVoice && elapsed > kNoSpeechTimeout) {
        [self fail:@"I didn't hear anything."];
    }
}

- (void)finishRecording {
    if (!_listening) return;
    _listening = NO;
    [_timer invalidate]; _timer = nil;
    [_recorder stop];
    _recorder = nil;
    NSData *wav = [NSData dataWithContentsOfFile:_wavPath];
    [[NSFileManager defaultManager] removeItemAtPath:_wavPath error:nil];
    if (wav.length < 2000) { [self fail:@"I didn't hear anything."]; return; }
    [_overlay setState:SXStateThinking text:@""];
    [self sendAudio:wav];
}

#pragma mark - Networking helpers

// Runs a request on the main queue, handles the common failures, and hands back the body.
- (void)run:(NSURLRequest *)req label:(NSString *)who then:(void (^)(NSData *data))done {
    NSInteger gen = _gen;
    [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue]
        completionHandler:^(NSURLResponse *resp, NSData *data, NSError *error) {
            if (gen != _gen) return;
            NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]]
                ? [(NSHTTPURLResponse *)resp statusCode] : 0;
            if (error || !data) {
                NSLog(@"[Sirix] %@ network error: %@", who, error);
                [self fail:[NSString stringWithFormat:@"Can't reach %@.", who]]; return;
            }
            if (code == 401) {
                [self fail:[who isEqualToString:@"the relay"] ? @"Relay rejected the token."
                                                               : @"API key rejected."]; return;
            }
            if (code < 200 || code >= 300) {
                NSLog(@"[Sirix] %@ HTTP %ld: %@", who, (long)code,
                      [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]);
                [self fail:[NSString stringWithFormat:@"The assistant had a problem (%ld).", (long)code]];
                return;
            }
            done(data);
        }];
}

- (NSDictionary *)jsonObject:(NSData *)d {
    id j = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [j isKindOfClass:[NSDictionary class]] ? j : nil;
}

- (BOOL)directMode { return [SXPref(@"mode", @"relay") isEqualToString:@"direct"]; }

- (NSString *)trimmedPref:(NSString *)key fallback:(NSString *)fb {
    NSString *v = SXPref(key, fb);
    v = [v isKindOfClass:[NSString class]] ? [v stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] : fb;
    return v.length ? v : fb;
}

#pragma mark - Relay mode

- (NSMutableURLRequest *)requestForPath:(NSString *)path {
    NSString *base = [self trimmedPref:@"relayURL" fallback:@""];
    while ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
    NSURL *url = base.length ? [NSURL URLWithString:[base stringByAppendingString:path]] : nil;
    if (!url) return nil;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                 timeoutInterval:60];
    [r setValue:SXPref(@"token", @"") forHTTPHeaderField:@"X-Sirix-Token"];
    [r setValue:[[UIDevice currentDevice] name] forHTTPHeaderField:@"X-Sirix-Device"];
    return r;
}

- (void)sendAudio:(NSData *)wav {
    if ([self directMode]) { [self directTranscribe:wav]; return; }
    NSMutableURLRequest *req = [self requestForPath:@"/assist"];
    if (!req) { [self fail:@"Set the relay URL in Settings > Sirix."]; return; }
    req.HTTPMethod = @"POST";
    req.HTTPBody = wav;
    [req setValue:@"audio/wav" forHTTPHeaderField:@"Content-Type"];
    [self run:req label:@"the relay" then:^(NSData *data) {
        NSDictionary *j = [self jsonObject:data];
        if (!j) { [self fail:@"The assistant had a problem."]; return; }
        NSString *audioURL = j[@"audio_url"] ?: @"";
        NSString *transcript = j[@"transcript"] ?: @"";
        NSString *reply = j[@"reply"] ?: @"";
        if ([SXPref(@"speak", @YES) boolValue] && audioURL.length) {
            [_overlay setState:SXStateSpeaking text:[self shown:transcript reply:reply]];
            [self run:[NSURLRequest requestWithURL:[NSURL URLWithString:audioURL]]
                label:@"the relay" then:^(NSData *audio) {
                [self deliverTranscript:transcript reply:reply audio:audio];
            }];
        } else {
            [self deliverTranscript:transcript reply:reply audio:nil];
        }
    }];
}

#pragma mark - Direct mode (phone talks to the API itself; needs TLSFix for HTTPS)

- (NSMutableURLRequest *)directRequest:(NSString *)path {
    NSString *base = [self trimmedPref:@"apiBase" fallback:@"https://api.openai.com/v1"];
    while ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
    NSString *key = [self trimmedPref:@"apiKey" fallback:@""];
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:path]];
    if (!url || !key.length) return nil;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                 timeoutInterval:60];
    r.HTTPMethod = @"POST";
    [r setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    return r;
}

- (void)directTranscribe:(NSData *)wav {
    NSMutableURLRequest *req = [self directRequest:@"/audio/transcriptions"];
    if (!req) { [self fail:@"Set the API key in Settings > Sirix."]; return; }
    NSString *boundary = @"----SirixBoundary7MA4YWxkTrZu0gW";
    NSMutableData *body = [NSMutableData data];
    void (^add)(NSString *) = ^(NSString *str) { [body appendData:[str dataUsingEncoding:NSUTF8StringEncoding]]; };
    add([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\n%@\r\n",
         boundary, [self trimmedPref:@"sttModel" fallback:@"whisper-1"]]);
    add([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\n"
         "Content-Type: audio/wav\r\n\r\n", boundary]);
    [body appendData:wav];
    add([NSString stringWithFormat:@"\r\n--%@--\r\n", boundary]);
    [req setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary]
        forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = body;
    [self run:req label:@"the API" then:^(NSData *data) {
        NSString *text = [[self jsonObject:data][@"text"] description] ?: @"";
        text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!text.length) { [self fail:@"I didn't catch that."]; return; }
        [self directChat:text];
    }];
}

- (void)directChat:(NSString *)text {
    NSMutableURLRequest *req = [self directRequest:@"/chat/completions"];
    if (!req) { [self fail:@"Set the API key in Settings > Sirix."]; return; }
    if (!_history || [[NSDate date] timeIntervalSinceDate:_historyTime] > 15 * 60) {
        _history = [NSMutableArray array];
    }
    [_history addObject:@{@"role": @"user", @"content": text}];
    NSString *sys = [self trimmedPref:@"systemPrompt" fallback:
        @"You are a voice assistant running on an old iPhone. Answer in one to three short "
        @"spoken sentences. No markdown, no lists, no emoji."];
    NSMutableArray *msgs = [NSMutableArray arrayWithObject:@{@"role": @"system", @"content": sys}];
    [msgs addObjectsFromArray:_history];
    NSDictionary *payload = @{@"model": [self trimmedPref:@"llmModel" fallback:@"gpt-4o-mini"],
                              @"messages": msgs};
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [self run:req label:@"the API" then:^(NSData *data) {
        NSArray *choices = [self jsonObject:data][@"choices"];
        NSString *reply = nil;
        if ([choices isKindOfClass:[NSArray class]] && choices.count) {
            reply = choices[0][@"message"][@"content"];
        }
        if (![reply isKindOfClass:[NSString class]] || !reply.length) {
            [_history removeLastObject];
            [self fail:@"The assistant had a problem."]; return;
        }
        [_history addObject:@{@"role": @"assistant", @"content": reply}];
        while (_history.count > 12) [_history removeObjectAtIndex:0];
        _historyTime = [NSDate date];
        if ([SXPref(@"speak", @YES) boolValue]) {
            [_overlay setState:SXStateSpeaking text:[self shown:text reply:reply]];
            [self directSpeak:reply transcript:text];
        } else {
            [self deliverTranscript:text reply:reply audio:nil];
        }
    }];
}

- (void)directSpeak:(NSString *)reply transcript:(NSString *)transcript {
    NSMutableURLRequest *req = [self directRequest:@"/audio/speech"];
    if (!req) { [self deliverTranscript:transcript reply:reply audio:nil]; return; }
    NSDictionary *payload = @{@"model": [self trimmedPref:@"ttsModel" fallback:@"tts-1"],
                              @"voice": [self trimmedPref:@"ttsVoice" fallback:@"alloy"],
                              @"input": reply, @"response_format": @"mp3"};
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [self run:req label:@"the API" then:^(NSData *audio) {
        [self deliverTranscript:transcript reply:reply audio:audio];
    }];
}

#pragma mark - Showing and speaking the answer

- (NSString *)shown:(NSString *)transcript reply:(NSString *)reply {
    return transcript.length
        ? [NSString stringWithFormat:@"“%@”\n\n%@", transcript, reply] : reply;
}

- (void)deliverTranscript:(NSString *)transcript reply:(NSString *)reply audio:(NSData *)audio {
    [_overlay setState:SXStateSpeaking text:[self shown:transcript reply:reply]];
    if (audio.length) {
        NSError *pe = nil;
        _player = [[AVAudioPlayer alloc] initWithData:audio error:&pe];
        _player.delegate = self;
        if (_player && [_player play]) return;          // delegate ends the session
        NSLog(@"[Sirix] cannot play reply: %@", pe);
    } else if ([SXPref(@"speak", @YES) boolValue]) {
        [self speakLocally:reply];                      // iOS 7+ only; skipped on iOS 6
    }
    [self finishAfterReading:reply];
}

- (void)speakLocally:(NSString *)text {
    Class synthC = NSClassFromString(@"AVSpeechSynthesizer");
    Class uttC = NSClassFromString(@"AVSpeechUtterance");
    if (!synthC || !uttC || !text.length) return;
    if (!_synth) _synth = [synthC new];
    id u = [uttC performSelector:NSSelectorFromString(@"speechUtteranceWithString:") withObject:text];
    [_synth performSelector:NSSelectorFromString(@"speakUtterance:") withObject:u];
}

#pragma mark - Finishing

- (void)finishAfterReading:(NSString *)text {
    NSTimeInterval t = MIN(12.0, 2.0 + text.length * 0.06);
    NSInteger gen = _gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ if (gen == _gen) [self cancel]; });
}

- (void)fail:(NSString *)message {
    NSLog(@"[Sirix] %@", message);
    _listening = NO;
    [_timer invalidate]; _timer = nil;
    [_recorder stop]; _recorder = nil;
    [_overlay showWithState:SXStateMessage text:message];
    [self finishAfterReading:message];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)ok {
    [self cancel];
}

- (void)teardownAudio {
    _listening = NO;
    [_timer invalidate]; _timer = nil;
    [_recorder stop]; _recorder = nil;
    [_player stop]; _player = nil;
    [_synth performSelector:NSSelectorFromString(@"stopSpeakingAtBoundary:") withObject:nil];
    [[AVAudioSession sharedInstance] setActive:NO error:nil];
}
@end
