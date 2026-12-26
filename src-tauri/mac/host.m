#import "localization.h"
#import "bridge.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import "option.h"
#import <Carbon/Carbon.h>
#import <sys/resource.h>
#import <libproc.h>
#import <stdatomic.h>

#import "settings.h"
#ifdef XASR_NATIVE
#import "flashquill.h"
#import "shortcut.h"
static BOOL compactReplay;
static UInt32 currentKey=DefaultShortcut;
static EventHotKeyRef registeredKey;
static BOOL hotHeld;
static CGEventFlags lastTestFlags;
#endif
#import <ServiceManagement/ServiceManagement.h>
static XSettings *settings;
#ifndef XASR_NATIVE
static NSMenuItem *devices;
#endif
static BOOL showDraft, tintDraft;
#ifndef XASR_NATIVE
static BOOL addSpaces;
#endif
static NSArray *sessionRules;
#ifdef XASR_NATIVE
#import "technical_terms.h"
static NSArray *sessionPersonal;
#endif
static void showSettings(SettingsPage page);
static NSTimer *optionTimer, *testTimer;
static OptionState optionState;
static BOOL testPressed;
static NSString *testResult;
static NSString *displayName(void) {
#ifdef XASR_NATIVE
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"FlashQuill";
#else
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"XASR Input";
#endif
}
static BOOL twoPassPrototype(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqual:@"local.xasr.input.twopass"];
}
static void monitor(void);
static void refreshControls(void);
void mac_show_controls(void);
static NSStatusItem *item;
static NSMenu *statusMenu;
static NSMenuItem *toggle, *cancelItem, *retry, *discard, *sessionSeparator;
static NSString *pending;
static NSTimer *watchdog;
static NSTimeInterval started, lastFrame;
static BOOL locked, asleep, inactive;
static dispatch_queue_t deviceQueue, captureQueue;
static AudioQueueRef input; // deviceQueue only
static _Atomic uint64_t capturing;
static _Atomic uint64_t levelSequence, draftSequence;
static NSArray<NSString *> *fixtures;
static unsigned int roundIndex;
static double testStart;

static double now(void) { return NSProcessInfo.processInfo.systemUptime; }
static uint8_t state(void) { return session_event(Query,0); }
static BOOL recording(void) { return state() == Held || state() == Latched; }

void pendingChanged(NSString *value) {
    pending = value;
    retry.hidden = discard.hidden = !value;
    sessionSeparator.hidden = toggle.hidden && cancelItem.hidden && !value;
    refreshControls();
}

// Called synchronously during Begin. Rust copies the UTF-8 string before
// returning; neither fixtures nor normal recording read the other one's list.
static BOOL hotwordCheck;
#ifndef XASR_NATIVE
static BOOL wideCheck;
#endif
const char *mac_hotwords(void) {
    static NSString *snapshot;
    if (fixtures) {
#ifdef XASR_NATIVE
        if ([NSProcessInfo.processInfo.arguments containsObject:@"--check-tech"]) {
            snapshot=[techHotwords() componentsJoinedByString:@"\n"];
            if (!snapshot.length) exit(15);
            return snapshot.UTF8String;
        }
#endif
        if (!hotwordCheck) return "";
        NSString *error=nil;
        NSArray *words=mergedHotwords(@[],@"X-ASR\nX-ASR",-1,&error);
        if (words.count!=1 || hotword_supported("渥太华")) exit(15);
        snapshot=[words componentsJoinedByString:@"\n"];
    } else {
        snapshot=activeHotwords();
#ifdef XASR_NATIVE
        // savedHotwords rejects control characters. Use a tab to frame
        // the count without modifying the literal words or preferences.
        NSUInteger personal=snapshot.length ? savedHotwords().count : 0;
        if (personal) snapshot=[NSString stringWithFormat:@"%lu\t%@",(unsigned long)personal,snapshot];
#endif
    }
    return snapshot.UTF8String ?: "";
}

bool mac_wide_search(void) {
#ifdef XASR_NATIVE
    // The offline engine disables biasing itself when no phrases are active.
    return true;
#else
    return fixtures ? wideCheck : [NSUserDefaults.standardUserDefaults boolForKey:PrefWide];
#endif
}

bool mac_keep_period(void) {
#ifdef XASR_NATIVE
    return true;
#else
    return !fixtures && [NSUserDefaults.standardUserDefaults boolForKey:PrefPeriod];
#endif
}

bool mac_format_numbers(void) {
#ifdef XASR_NATIVE
    return true;
#else
    return [NSUserDefaults.standardUserDefaults boolForKey:PrefNumbers];
#endif
}

bool mac_live_drafts(void) {
    return showDraft;
}

static void updateMenu(void) {
#ifdef XASR_NATIVE
    toggle.hidden = !recording();
#else
    toggle.title = recording() ? FQL(@"结束录音") : FQL(@"开始录音");
#endif
    toggle.enabled = state() != Finishing && !testTimer && !pending;
#ifndef XASR_NATIVE
    devices.enabled = state()==Idle;
#endif
    cancelItem.hidden = state() == Idle;
    sessionSeparator.hidden = toggle.hidden && cancelItem.hidden && !pending;
#ifdef XASR_NATIVE
    item.button.image = flashQuillMenuIcon(recording());
    item.button.title = @"";
    item.button.imagePosition = NSImageOnly;
    [item.button setAccessibilityValue:recording() ? FQL(@"录音中") : FQL(@"待机")];
#else
    NSString *symbol = recording() ? @"record.circle.fill" : @"waveform";
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:displayName()];
    image.template = YES;
    item.button.image = image;
    BOOL name=[NSUserDefaults.standardUserDefaults boolForKey:PrefLabel];
    item.button.title = recording() ? FQL(@" 录音中") : (!image ? @"XASR" : name ? @" XASR" : @"");
    item.button.imagePosition = !image ? NSNoImage : (recording() || name) ? NSImageLeading : NSImageOnly;
#endif
    toggle.image=[NSImage imageWithSystemSymbolName:recording()?@"stop.circle":@"record.circle" accessibilityDescription:nil];
    item.button.toolTip = displayName();
    [item.button setAccessibilityLabel:displayName()];
    refreshControls();
}

static void fail(uint64_t uid, NSString *reason) {
    if (session_id() != uid || state() == Idle) return;
    handleAction(Cancel);
    hudMessage(reason, 2.5);
}

static void closeDevice(void) {
    if (input) {
        AudioQueueStop(input,true);
        AudioQueueDispose(input,true);
        input = NULL;
    }
}

// Called from Rust just before queuing Finish. Pending callbacks cannot enqueue
// audio after Finish, and a partial frame never races the worker's final flush.
void mac_seal_audio(void) {
    if (atomic_exchange(&capturing, 0)) dispatch_sync(captureQueue, ^{});
}

static void stopAudio(void) {
    [watchdog invalidate];
    watchdog = nil;
    atomic_store(&capturing, 0);
    dispatch_async(deviceQueue, ^{ closeDevice(); });
}

#import "capture.h"

static BOOL authorized(void) {
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (status == AVAuthorizationStatusAuthorized) return YES;
    if (status == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL ok){
            dispatch_async(dispatch_get_main_queue(), ^{
                monitor();
                refreshControls();
                if (!locked && !asleep && !inactive && state()==Idle)
                    hudMessage(ok ? FQL(@"麦克风已就绪，可以开始录音") : FQL(@"请在系统设置中允许麦克风"), 3);
            });
        }];
    } else hudMessage(FQL(@"请在系统设置中允许麦克风"), 3);
    return NO;
}

void handleAction(uint8_t action) {
    if (testTimer && (action == Down || action == MenuAction)) return;
    uint8_t before = state();
    if (before == Idle && (action == Down || action == MenuAction)) {
        if (locked || asleep || inactive) return;
#ifdef XASR_NATIVE
        if (action == Down &&
            ([NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.xasr.input.p0"].count ||
             [NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.xasr.input.twopass"].count)) {
            hudMessage(FQL(@"请先退出旧版听写应用，再用快捷键听写"), 3);
            return;
        }
#else
        // Both bundles use right Option. Avoid editing the same range twice.
        if (action == Down && twoPassPrototype() &&
            [NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.xasr.input.p0"].count) {
            hudMessage(FQL(@"请先退出 XASR Input，再用右 Option 试用双模型版"), 3);
            return;
        }
#endif
        if (pending) { hudMessage(FQL(@"请先从菜单重试复制或丢弃上次结果"), 3); return; }
        [settings stopMeter];
        if (!authorized()) return;
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
#ifndef XASR_NATIVE
        showDraft=[defaults boolForKey:PrefLive];
        addSpaces=[defaults boolForKey:PrefSpaces];
#endif
        tintDraft=[defaults boolForKey:PrefTint];
        sessionRules=[defaults arrayForKey:PrefRules];
#ifdef XASR_NATIVE
        sessionPersonal=([defaults boolForKey:PrefBoost] && [defaults boolForKey:PrefTech])
            ? savedHotwords() : nil;
#endif
    }
    uint8_t next = session_event(action, now()*1000);
    if (before == next) return;
    if (next==Idle || next==Overloaded) {
        stopAudio();
        hudHide();
        BOOL restored = YES;
        if (locked || asleep || inactive) targetClear();
        else restored = targetCancel();
        if (!restored) hudMessage(FQL(@"已停止，原输入框中可能保留部分文字"), 2);
        if (next==Overloaded) hudMessage(FQL(@"识别队列已满，请重试"), 2);
    } else if (before==Held && next==Latched) {
        if (showDraft) targetLive(session_id());
    } else if (next==Finishing) {
        targetFinishing();
        stopAudio();
        hudHide();
        uint64_t uid = session_id();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
            if (state()==Finishing && session_id()==uid) hudMessage(FQL(@"正在识别…"), 0);
        });
    } else if (before==Idle) {
        hudStart();
        startAudio(session_id());
        targetStart();
        if (next==Latched && showDraft) targetLive(session_id());
    }
    updateMenu();
}

static NSTimer *accessWatch;

static void finishKeyTest(NSString *message) {
    [testTimer invalidate];
    testTimer = nil;
    testPressed = NO;
    testResult = message;
    refreshControls();
    if (message) hudMessage(message, 3);
}

static void optionAction(uint8_t action) {
    if (action == Query) return;
    if (testTimer) {
        if (action == Down) testPressed = YES;
        if (action == Chord) testPressed = NO;
        if (action == Up && testPressed) finishKeyTest(FQL(@"快捷键测试通过"));
        return;
    }
    handleAction(action);
}

#ifdef XASR_NATIVE
static OSStatus onHotKey(EventHandlerCallRef next, EventRef event, void *ctx) {
    EventHotKeyID ident;
    if (GetEventParameter(event,kEventParamDirectObject,typeEventHotKeyID,NULL,sizeof ident,NULL,&ident)!=noErr ||
        ident.signature!='XASR' || ident.id!=currentKey) return eventNotHandledErr;
    BOOL down=GetEventKind(event)==kEventHotKeyPressed;
    if (hotHeld==down) return noErr;
    if (down) {
        if (locked || asleep || inactive || settings.window.attachedSheet) return noErr;
        if (!recording() && (!checkPermission(NO) || (!testTimer && (NSApp.active || IsSecureEventInputEnabled()))))
            return noErr;
    }
    if (down && state()==Latched) targetStopShortcut();
    hotHeld=down;
    optionAction(down ? Down : Up);
    return noErr;
}
static NSString *activateShortcut(UInt32 value) {
    NSString *problem=shortcutProblem(value);
    if (problem || value==currentKey) return problem;
    EventHotKeyRef replacement=NULL;
    if (value>>16) {
        static EventHandlerRef handler;
        EventTypeSpec events[]={{kEventClassKeyboard,kEventHotKeyPressed},{kEventClassKeyboard,kEventHotKeyReleased}};
        if (!handler && InstallApplicationEventHandler(onHotKey,2,events,NULL,&handler)!=noErr)
            return FQL(@"无法启用组合键，请选择单键。");
        EventHotKeyID ident={'XASR',value};
        if (systemShortcut(value) || RegisterEventHotKey((UInt16)value,value>>16,ident,
                GetApplicationEventTarget(),kEventHotKeyExclusive,&replacement)!=noErr)
            return FQL(@"组合键已被占用，请换一个。");
    }
    if (registeredKey) UnregisterEventHotKey(registeredKey);
    registeredKey=replacement;
    currentKey=value;
    hotHeld=NO;
    return nil;
}
static BOOL triggerDown(CGEventFlags flags) {
    return !(currentKey>>16) && modifierDown((UInt16)currentKey,flags);
}
#else
static BOOL triggerDown(CGEventFlags flags) {
    if (flags & NX_DEVICERALTKEYMASK) return YES;
    // Some keyboards supply the generic Option flag without the side bit.
    return (flags & kCGEventFlagMaskAlternate) && !(flags & NX_DEVICELALTKEYMASK) &&
        CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, 61);
}

#endif
static void stopOptionTimer(void) {
#ifdef XASR_NATIVE
    hotHeld=NO;
#endif
    [optionTimer invalidate];
    optionTimer = nil;
    optionState = (OptionState){0};
    testPressed = NO;
}

// Poll only the modifier state, a chord counter and (during dictation) Esc.
// No global keyboard monitor and no per-destination permission requests.
static void monitor(void) {
    if (locked || asleep || inactive || (!recording() && !checkPermission(NO))) {
        stopOptionTimer();
        return;
    }
    if (optionTimer) return;
    CGEventSourceStateID source = kCGEventSourceStateCombinedSessionState;
    optionState = (OptionState){.blocked=triggerDown(CGEventSourceFlagsState(source))};
    optionTimer = [NSTimer timerWithTimeInterval:0.012 repeats:YES block:^(NSTimer *timer){
        CGEventFlags flags = CGEventSourceFlagsState(source);
#ifdef XASR_NATIVE
        if (testTimer && flags!=lastTestFlags) {
            lastTestFlags=flags;
            NSString *observed=observedModifiers(flags);
            if (observed.length) {
                testResult=[NSString stringWithFormat:FQL(@"收到 %@，当前设置为 %@"),observed,shortcutName(currentKey)];
                refreshControls();
            }
        }
#endif
        BOOL down = triggerDown(flags);
        if (recording() && CGEventSourceKeyState(source,kVK_Escape)) {
            optionState = (OptionState){.blocked=down};
            handleAction(Cancel);
            return;
        }
        if (!down && !optionState.down && !optionState.blocked) return;
        uint32_t count = CGEventSourceCounterForEventType(source,kCGEventKeyDown);
#ifdef XASR_NATIVE
        uint8_t action=sampleModifier(&optionState,(UInt16)currentKey,down,flags,count);
#else
        uint8_t action = sampleOption(&optionState,down,flags,count);
#endif
        if (action == Down && !recording()) {
            if (!checkPermission(NO)) { stopOptionTimer(); refreshControls(); return; }
            if (!testTimer && (NSApp.active || IsSecureEventInputEnabled())) {
                optionState = (OptionState){.blocked=YES};
                return;
            }
        }
        optionAction(action);
    }];
    [NSRunLoop.mainRunLoop addTimer:optionTimer forMode:NSRunLoopCommonModes];
}

// The system permission sheet is asynchronous. Recheck silently so that
// a user can return straight to their editor after granting access.
static void watchAccess(void) {
    [accessWatch invalidate];
    NSTimeInterval end=now()+90;
    accessWatch=[NSTimer scheduledTimerWithTimeInterval:0.75 repeats:YES block:^(NSTimer *timer) {
        if (!checkPermission(NO) && now()<end) return;
        [timer invalidate];
        accessWatch=nil;
        monitor();
        refreshControls();
    }];
}

@interface Commands : NSObject <NSMenuDelegate, NSWindowDelegate> @end
@implementation Commands
#ifdef XASR_NATIVE
- (UInt32)currentShortcut { return currentKey; }
- (NSString *)applyShortcut:(UInt32)value {
    if (state()!=Idle || testTimer) return FQL(@"请先结束听写或快捷键测试。");
    NSString *problem=activateShortcut(value);
    if (problem) return problem;
    [NSUserDefaults.standardUserDefaults setInteger:value forKey:PrefShortcut];
    testResult=nil;
    stopOptionTimer();
    monitor();
    refreshControls();
    return nil;
}
#endif
- (void)openControls:(id)sender { showSettings(GeneralPage); }
- (void)dictionary:(id)sender { showSettings(DictionaryPage); }
- (void)about:(id)sender { showSettings(AboutPage); }
- (void)menuNameChanged:(id)sender { updateMenu(); }
- (void)showStatusMenu:(NSButton *)sender {
    if (!item) return;
    if (!item.visible) item.visible=YES;
    NSStatusBarButton *anchor=item.button;
    NSWindow *window=anchor.window;
    if (window.visible && window.screen && NSIntersectsRect(window.frame,window.screen.frame)) {
        [anchor performClick:nil];
    } else {
        // On a crowded display the same commands remain available here.
        [statusMenu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,NSMaxY(sender.bounds)) inView:sender];
    }
}
- (void)refreshSettings:(id)sender { refreshControls(); }
#ifndef XASR_NATIVE
- (void)selectDevice:(NSMenuItem *)sender {
    if (state()!=Idle) return;
    [settings stopMeter];
    chooseDevice(sender.representedObject);
    [settings refreshDevice];
    refreshControls();
}
#endif
- (void)windowWillMiniaturize:(NSNotification *)note { [settings stopMeter]; refreshControls(); }
- (void)windowWillClose:(NSNotification *)note {
    if (note.object!=settings.window) return;
    if (testTimer) finishKeyTest(nil);
    [settings stopMeter];
    settings=nil;
}
- (void)windowDidResignKey:(NSNotification *)note { [settings stopMeter]; refreshControls(); }
- (void)windowDidBecomeKey:(NSNotification *)note { monitor(); refreshControls(); }
- (void)microphone:(id)sender {
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (status == AVAuthorizationStatusNotDetermined) { authorized(); return; }
    if (status != AVAuthorizationStatusAuthorized)
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]];
    refreshControls();
}
- (void)recordHere:(id)sender {
    if (pending) { copyPending(pending); return; }
    if (recording()) { handleAction(Stop); return; }
    if (state() != Idle) return;
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        [self microphone:sender];
        return;
    }
    handleAction(MenuAction);
    if (recording()) targetChanged(); // This window always records to the clipboard.
}
- (void)secondary:(id)sender {
    if (pending) { [self discard:sender]; return; }
    if (state() != Idle) { handleAction(Cancel); return; }
    [settings.window performClose:nil];
}
- (void)menuWillOpen:(NSMenu *)menu {
    monitor(); updateMenu();
#ifndef XASR_NATIVE
    fillDevices(devices.submenu,self,@selector(selectDevice:));
#endif
}
#ifdef XASR_NATIVE
- (void)stopRecording:(id)sender { if (recording()) handleAction(Stop); }
#else
- (void)toggle:(id)sender { dispatch_async(dispatch_get_main_queue(), ^{ handleAction(MenuAction); }); }
#endif
- (void)cancel:(id)sender { handleAction(Cancel); }
- (void)retry:(id)sender { copyPending(pending); }
- (void)discard:(id)sender { pendingChanged(nil); hudHide(); }
- (void)testKey:(id)sender {
    if (testTimer) { finishKeyTest(FQL(@"已结束快捷键测试")); return; }
    if (state()!=Idle || !checkPermission(NO)) return;
    [settings stopMeter];
    testPressed=NO;
    testResult=nil;
#ifdef XASR_NATIVE
    lastTestFlags=0;
#endif
    testTimer=[NSTimer scheduledTimerWithTimeInterval:20 repeats:NO block:^(NSTimer *timer){
        finishKeyTest(testResult ?: FQL(@"未收到快捷键，请在下拉菜单中录制实际按键"));
    }];
    monitor();
    refreshControls();
}
- (void)authorize:(id)sender {
    if (state()!=Idle || testTimer) return;
    if (!checkPermission(NO) && !checkPermission(YES)) {
        watchAccess();
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
        hudMessage([NSString stringWithFormat:FQL(@"请为 %@ 允许控制整台 Mac 和所有 App"),displayName()], 4);
    }
    monitor();
    refreshControls();
}
- (void)exitApp:(id)sender { handleAction(Cancel); [NSApp terminate:nil]; }
@end
static Commands *commands;
static NSMenuItem *add(NSString *title, SEL sel) {
    NSMenuItem *entry = [statusMenu addItemWithTitle:title action:sel keyEquivalent:@""];
    entry.target = commands;
    return entry;
}

static void suspend(void) {
    [settings stopMeter];
    stopOptionTimer();
    if (testTimer) finishKeyTest(nil);
    [accessWatch invalidate]; accessWatch=nil;
    handleAction(Cancel);
    pendingChanged(nil);
    hudHide();
    session_release();
}
static void observe(NSNotificationCenter *center, NSString *name, void (^fn)(void)) {
    [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note){ fn(); }];
}

static void report(const char *stage) {
    struct rusage_info_v4 u = {0};
    if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&u)) exit(9);
    printf("%s rss=%llu phys=%llu peak_phys=%llu\n",stage,u.ri_resident_size,u.ri_phys_footprint,u.ri_lifetime_max_phys_footprint);
    fflush(stdout);
}

static unsigned previews, revisions, liveCommits;
static NSString *lastDraft;
static NSUInteger maxRevision;
static double previousDraft;
static NSMutableArray<NSNumber *> *intervals;

static void testEdit(NSString *text) {
    NSUInteger removed = checkRevision(lastDraft ?: @"", text);
    if (removed) ++revisions;
    maxRevision = MAX(removed,maxRevision);
}
static BOOL liveTest;
static double firstDraft, testStop;

void mac_partial(uint64_t uid, const char *s, size_t committed) {
    uint64_t sequence = atomic_fetch_add(&draftSequence,1)+1;
    @autoreleasepool {
        NSString *text = [NSString stringWithUTF8String:s];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (sequence != atomic_load(&draftSequence) || uid != session_id() || state()!=Latched || locked || asleep || inactive) return;
            if (fixtures) {
                if (!liveTest || committed>text.length) exit(10);
                if (text.length && committed==text.length) ++liveCommits;
                if ([text isEqual:lastDraft]) return;
                testEdit(text);
                double t = now();
                if (!previews) firstDraft = t-testStart;
                else [intervals addObject:@((t-previousDraft)*1000)];
                previousDraft = t;
                ++previews;
                lastDraft = text;
                return;
            }
            targetPreview(text,tintDraft ? committed : text.length);
        });
    }
}

static void testRound(void) {
    testStart = now();
    session_event(Down, 100);
    uint64_t uid = session_id();
    NSData *fixture = [NSData dataWithContentsOfFile:fixtures[roundIndex]];
    if (!fixture.length || fixture.length%4) exit(2);
    if (liveTest) {
        intervals = [NSMutableArray new];
        hudTestStart();
        session_event(Up, 180);
        if (showDraft) session_live(uid);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            const float *samples = fixture.bytes;
            size_t frames = fixture.length/sizeof(float);
            double streamStart = now();
            for (size_t i=0; i<frames; i+=320) {
                double delay = streamStart + MIN(i+320,frames)/16000.0 - now();
                if (delay > 0) usleep((useconds_t)(delay*1000000));
                if (!session_audio(uid,samples+i,MIN(320,frames-i))) exit(3);
                if (i%640 == 0) {
                    double power = 0;
                    for (size_t j=i; j<MIN(i+320,frames); j++) power += samples[j]*samples[j];
                    double level = sqrt(power/MIN(320,frames-i));
                    dispatch_async(dispatch_get_main_queue(), ^{
                        hudUpdate(level,i/16000.0,YES);
                    });
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{ testStop = now(); session_event(Down, 5000); });
        });
        return;
    }
    const float *x = fixture.bytes;
    size_t n = fixture.length/4;
    for (size_t i=0; i<n; i+=1600)
        if (!session_audio(uid, x+i, MIN(1600,n-i))) exit(3);
    session_event(Up, 1500);
}

void mac_result(uint64_t uid, const char *s, bool failed) {
    @autoreleasepool {
        NSString *raw = [NSString stringWithUTF8String:s];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (uid != session_id() || state() == Idle || locked || asleep || inactive) return;
            NSString *text=raw;
#ifdef XASR_NATIVE
            if (!failed && !fixtures) {
                if (sessionPersonal) text=technicalText(text,sessionPersonal,sessionRules);
                text=nativeFinalText(text,sessionRules);
            } else if (!failed && compactReplay) {
                text=punctuatedText(text,PunctuationCompact);
            }
#else
            if (!failed && !fixtures) text=formatResult(text,sessionRules,addSpaces);
#endif
            if (fixtures) { @autoreleasepool {
                if (failed) exit(4);
                if ([NSProcessInfo.processInfo.arguments containsObject:@"--check-itn"]) {
                    NSString *expected=mac_format_numbers() ? @"35.6%" : @"百分之三十五点六";
                    if (![text containsString:expected]) exit(16);
                    printf("number_format=%d matched=1\n",mac_format_numbers());
                }
#ifdef XASR_NATIVE
                if ([NSProcessInfo.processInfo.arguments containsObject:@"--check-tech"])
                    printf("tech_terms=%lu codex=%d wide=%d\n",(unsigned long)techHotwords().count,
                           [text containsString:@"Codex"],mac_wide_search());
#endif
                if (hotwordCheck) printf("literal_xasr=%d\n",[text containsString:@"X-ASR"]);
                if (liveTest) testEdit(text);
                double verified = now();
                if (!checkDelivery(uid, text, roundIndex%2==0)) exit(4);
                if (liveTest && showDraft) {
                    if (previews < 2) exit(11);
                    [intervals sortUsingSelector:@selector(compare:)];
                    printf("gap_ms=%.2f gap95_ms=%.2f revisions=%u max_tail_utf16=%lu ",
                        intervals[intervals.count/2].doubleValue,
                        intervals[intervals.count*95/100].doubleValue, revisions, (unsigned long)maxRevision);
                    printf("live_commits=%u ",liveCommits);
                    printf("partials=%u first_ms=%.2f stop_to_editor_ms=%.2f final_matches_last=%d\n",
                        previews, firstDraft*1000,(verified-testStop)*1000,[lastDraft isEqual:text]);
                } else if (liveTest) {
                    if (previews || !text.length) exit(11);
                    printf("partials=0 stop_to_editor_ms=%.2f\n",(verified-testStop)*1000);
                }
                printf("round=%u elapsed_ms=%.2f length=%lu ", roundIndex+1, (now()-testStart)*1000,(unsigned long)text.length);
                report(roundIndex%2==0 ? "editor" : "private_board");
                ++roundIndex;
                if (roundIndex==2) session_release();
                if (roundIndex<fixtures.count) { testRound(); return; }
                BOOL waitForIdle = fixtures.count > 4;
                if (!waitForIdle) session_release();
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (waitForIdle ? 62 : 1)*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    report("released"); exit(0);
                });
                return;
            }}
            if (failed) { fail(uid, FQL(@"识别失败，请检查本地模型")); return; }
            deliver(uid,text);
            updateMenu();
        });
    }
}

void mac_start(const char *test) {
    registerPreferences();
    deviceQueue = dispatch_queue_create("xasr.device", DISPATCH_QUEUE_SERIAL);
    captureQueue = dispatch_queue_create("xasr.audio", DISPATCH_QUEUE_SERIAL);
    commands = [Commands new];
    statusMenu = [NSMenu new];
    statusMenu.autoenablesItems = NO;
#ifdef XASR_NATIVE
    toggle = add(FQL(@"结束录音"), @selector(stopRecording:));
#else
    toggle = add(FQL(@"开始录音"), @selector(toggle:));
#endif
    cancelItem = add(FQL(@"取消录音"), @selector(cancel:));
    retry = add(FQL(@"重试复制"), @selector(retry:));
    discard = add(FQL(@"丢弃上次结果"), @selector(discard:));
    sessionSeparator=NSMenuItem.separatorItem;
    [statusMenu addItem:sessionSeparator];
    pendingChanged(nil);
#ifdef XASR_NATIVE
    NSMenuItem *preferences=add(FQL(@"设置"),@selector(openControls:));
#else
    devices=add(FQL(@"麦克风"),NULL);
    devices.image=[NSImage imageWithSystemSymbolName:@"mic" accessibilityDescription:nil];
    devices.submenu=[NSMenu new];
    devices.submenu.autoenablesItems=NO;
    add(FQL(@"我的词典"),@selector(dictionary:)).image=[NSImage imageWithSystemSymbolName:@"book" accessibilityDescription:nil];
    NSMenuItem *preferences=add(FQL(@"设置…"),@selector(openControls:));
#endif
    preferences.image=[NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    preferences.keyEquivalent=@",";
    [statusMenu addItem:NSMenuItem.separatorItem];
#ifdef XASR_NATIVE
    NSMenuItem *quit=add(FQL(@"退出"), @selector(exitApp:));
#else
    add([FQL(@"关于 ") stringByAppendingString:displayName()],@selector(about:));
    NSMenuItem *quit=add([FQL(@"退出 ") stringByAppendingString:displayName()], @selector(exitApp:));
#endif
    quit.keyEquivalent=@"q";
    updateMenu();
    if (*test) {
        // AppKit persists visibility across launches, even for unnamed items.
        // A fixture must only exercise the detached menu, never the system bar.
        if (item) exit(14);
#ifdef XASR_NATIVE
        // Historical replay compares lengths with the old compact output.
        if (![NSProcessInfo.processInfo.arguments containsObject:@"--use-settings"])
            compactReplay=YES;
#else
        wideCheck=[NSProcessInfo.processInfo.arguments containsObject:@"--wide"];
#endif
        hotwordCheck=[NSProcessInfo.processInfo.arguments containsObject:@"--check-xasr"];
        OptionState keys={0};
        if (sampleOption(&keys,NO,NX_DEVICELALTKEYMASK,0) != Query ||
            sampleOption(&keys,YES,NX_DEVICERALTKEYMASK,0) != Down ||
            sampleOption(&keys,NO,0,1) != Chord ||
            sampleOption(&keys,YES,NX_DEVICERALTKEYMASK,1) != Down ||
            sampleOption(&keys,NO,0,1) != Up) exit(5);
        NSString *path = [NSString stringWithUTF8String:test];
        BOOL directory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory]) exit(2);
        if (directory) {
            NSMutableArray *paths = [NSMutableArray array];
            NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:nil];
            for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
                if ([name.pathExtension isEqual:@"f32"] &&
                    ([name hasPrefix:@"en-"] || [name hasPrefix:@"mix-"] || [name hasPrefix:@"zh-"]))
                    [paths addObject:[path stringByAppendingPathComponent:name]];
            }
            if (!paths.count) exit(2);
            fixtures = paths;
        } else {
            liveTest = [NSProcessInfo.processInfo.arguments containsObject:@"--tap"];
#ifndef XASR_NATIVE
            showDraft = liveTest && (![NSProcessInfo.processInfo.arguments containsObject:@"--use-settings"]
                || [NSUserDefaults.standardUserDefaults boolForKey:PrefLive]);
#endif
            fixtures = liveTest ? @[path] : @[path, path, path, path];
        }
        if (liveTest) {
#ifdef XASR_NATIVE
            NSMutableArray *visible=[NSMutableArray array];
            for (NSMenuItem *entry in statusMenu.itemArray)
                if (!entry.hidden) [visible addObject:entry.isSeparatorItem ? @"-" : entry.title];
            if (![visible isEqual:@[FQL(@"设置"),@"-",FQL(@"退出")]] ||
                ![[statusMenu itemWithTitle:FQL(@"退出")].keyEquivalent isEqual:@"q"]) exit(12);
            NSArray *required=@[FQL(@"设置"),FQL(@"退出")];
#else
            NSArray *required=@[FQL(@"开始录音"),FQL(@"麦克风"),FQL(@"我的词典"),FQL(@"设置…")];
#endif
            for (NSString *name in required) {
                NSMenuItem *entry=[statusMenu itemWithTitle:name];
                if (!entry || entry.hidden || !entry.enabled ||
                    (!entry.submenu && ![entry.target respondsToSelector:entry.action])) exit(12);
            }
            if (![preferences.keyEquivalent isEqual:@","]) exit(13);
            mac_show_controls();
        }
#ifndef XASR_NATIVE
        printf("mic_authorized=%d accessibility=%d\n",
            [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized,
            checkPermission(NO));
#endif
        report("idle");
        testRound();
        return;
    }
#ifdef XASR_NATIVE
    if (activateShortcut(savedShortcut()))
        testResult=[NSString stringWithFormat:FQL(@"原组合键不可用，暂用%@。请重新选择快捷键。"),shortcutName(DefaultShortcut)];
#endif
    watchInputs(^{ inputsChanged(); });
    statusMenu.delegate = commands;
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    // Old builds shared the implicit Item-0 with offscreen replay. Give the
    // live menu a stable identity so it never inherits that hidden state.
    item.autosaveName = @"XASRMain";
    item.menu = statusMenu;
    updateMenu();
    item.visible = YES;
    observe(NSNotificationCenter.defaultCenter, NSApplicationDidBecomeActiveNotification, ^{
        monitor();
        refreshControls();
    });
    // Accessory apps need an edit menu for standard text field shortcuts.
    NSMenu *main=[NSMenu new];
    NSMenu *app=[NSMenu new];
    [main addItemWithTitle:displayName() action:NULL keyEquivalent:@""].submenu=app;
    [app addItemWithTitle:preferences.title action:@selector(openControls:) keyEquivalent:@","].target=commands;
    [app addItemWithTitle:FQL(@"关闭窗口") action:@selector(performClose:) keyEquivalent:@"w"];
    [app addItemWithTitle:quit.title action:@selector(exitApp:) keyEquivalent:@"q"].target=commands;
    NSMenu *edit=[NSMenu new];
    [main addItemWithTitle:FQL(@"编辑") action:NULL keyEquivalent:@""].submenu=edit;
    [edit addItemWithTitle:FQL(@"撤销") action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:FQL(@"重做") action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItemWithTitle:FQL(@"剪切") action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:FQL(@"复制") action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:FQL(@"粘贴") action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:FQL(@"全选") action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu=main;
    BOOL silent=NO;
    if (@available(macOS 13.0,*)) silent=SMAppService.mainAppService.status==SMAppServiceStatusEnabled;
#ifdef XASR_NATIVE
    // A terminal replay can be attributed to the launching process by macOS.
    // Report only on an explicit LaunchServices update launch, never in replay.
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--report-startup-access"]) {
        BOOL mic=[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]==AVAuthorizationStatusAuthorized;
        BOOL ax=checkPermission(NO);
        printf("pid=%d mic_authorized=%d accessibility=%d\n",getpid(),mic,ax);
        fflush(stdout);
        silent=mic && ax;
        // If the user grants access directly in System Settings after an
        // update, re-arm the shortcut without requiring another launch.
        if (!ax) watchAccess();
    }
#endif
    if (!silent) dispatch_async(dispatch_get_main_queue(), ^{ mac_show_controls(); });
    monitor();
    prepareBrowser(NSWorkspace.sharedWorkspace.frontmostApplication);
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e){
        if (e.keyCode==kVK_Escape && recording()) { handleAction(Cancel); return nil; }
        return e;
    }];
    NSNotificationCenter *wc = NSWorkspace.sharedWorkspace.notificationCenter;
    [wc addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            NSRunningApplication *active = note.userInfo[NSWorkspaceApplicationKey];
            targetActivated(active.processIdentifier);
            if (!locked && !asleep && !inactive && active.finishedLaunching) prepareBrowser(active);
            if (state()==Held) handleAction(Stop);
            monitor();
            if (settings.window.visible) refreshControls();
        }];
    [wc addObserverForName:NSWorkspaceDidLaunchApplicationNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (!locked && !asleep && !inactive) prepareBrowser(note.userInfo[NSWorkspaceApplicationKey]);
        }];
    observe(wc, NSWorkspaceWillSleepNotification, ^{ asleep = YES; suspend(); });
    observe(wc, NSWorkspaceSessionDidResignActiveNotification, ^{ inactive = YES; suspend(); });
    observe(wc, NSWorkspaceSessionDidBecomeActiveNotification, ^{ inactive = NO; monitor(); });
    observe(wc, NSWorkspaceDidWakeNotification, ^{ asleep = NO; monitor(); });
    NSDistributedNotificationCenter *dc = NSDistributedNotificationCenter.defaultCenter;
    observe(dc, @"com.apple.screenIsLocked", ^{ locked = YES; suspend(); });
    observe(dc, @"com.apple.screenIsUnlocked", ^{ locked = NO; monitor(); });
}

static void refreshControls(void) {
    if (!settings) return;
    [settings updateTrusted:checkPermission(NO)
                 microphone:[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]
                    testing:testTimer!=nil result:testResult
                     state:state() pending:pending!=nil];
}

static void showSettings(SettingsPage page) {
    if (!commands || (fixtures && !liveTest)) return;
    if (!settings) settings=[[XSettings alloc] initWithCommands:commands dual:twoPassPrototype()];
    [settings showPage:page];
    if (fixtures) return;
    monitor();
    [NSApp unhide:nil];
    [NSApp activateIgnoringOtherApps:YES];
    if (settings.window.miniaturized) [settings.window deminiaturize:nil];
    [settings.window makeKeyAndOrderFront:nil];
    [settings.window orderFrontRegardless];
    // Finder reopen must leave any active dictionary editor in charge of the keyboard.
    [settings.window.attachedSheet makeKeyWindow];
}

// Finder's reopen event also works when the menu bar runs out of space.
void mac_show_controls(void) { showSettings(GeneralPage); }
