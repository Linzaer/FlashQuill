// Synthetic events stay in this process. This opt-in check briefly registers two global shortcuts.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
static CGEventFlags fixtureFlags;
#define CGEventSourceFlagsState(source) fixtureFlags
#define CGEventSourceCounterForEventType(source,kind) 0
#define checkPermission allowFixture
#define hudMessage fixtureMessage
#import "host.m"
#undef checkPermission
#undef hudMessage
static int passed;
BOOL allowFixture(BOOL prompt) { return YES; }
void fixtureMessage(NSString *message, double d) { assert([message isEqual:@"快捷键测试通过"]); ++passed; }
uint64_t session_id(void){return 0;}
void session_live(uint64_t n){abort();}
uint8_t session_event(uint8_t e,uint64_t m){assert(e==Query); return Idle;}
bool session_audio(uint64_t uid, const float *samples, size_t n){abort();}
uint8_t session_claim(uint64_t u,bool p,bool s,bool n){abort();}
void session_release(void){}
bool hotword_supported(const char *phrase){return NO;}
static void sendKey(UInt32 key, UInt32 kind) {
    EventHotKeyID ident={'XASR',key};
    EventRef e=NULL;
    assert(CreateEvent(NULL,kEventClassKeyboard,kind,GetCurrentEventTime(),0,&e)==noErr);
    assert(SetEventParameter(e,kEventParamDirectObject,typeEventHotKeyID,sizeof ident,&ident)==noErr);
    assert(SendEventToEventTarget(e,GetApplicationEventTarget())==noErr);
    ReleaseEvent(e);
}
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    UInt32 mods=cmdKey|controlKey|optionKey|shiftKey;
    UInt32 key=(mods<<16)|kVK_ANSI_8, busy=(mods<<16)|kVK_ANSI_9;
    assert(!activateShortcut(key));
    assert(currentKey==key && registeredKey);
    EventHotKeyRef taken;
    EventHotKeyID ident={'TEST',1};
    assert(RegisterEventHotKey((UInt16)busy,mods,ident,GetApplicationEventTarget(),kEventHotKeyExclusive,&taken)==noErr);
    assert(activateShortcut(busy)!=nil && currentKey==key);
    assert(UnregisterEventHotKey(taken)==noErr);
    testTimer=[NSTimer timerWithTimeInterval:5 repeats:NO block:^(NSTimer *t){abort();}];
    sendKey(key,kEventHotKeyPressed);
    assert(testPressed && !passed);
    sendKey(key,kEventHotKeyPressed);
    sendKey(key,kEventHotKeyReleased);
    assert(!testPressed && passed==1 && !hotHeld);
    sendKey(key,kEventHotKeyReleased);
    assert(!activateShortcut(kVK_Control) && !registeredKey);
    assert(RegisterEventHotKey((UInt16)key,mods,ident,GetApplicationEventTarget(),kEventHotKeyExclusive,&taken)==noErr);
    UnregisterEventHotKey(taken);
    puts("PASS Carbon exclusive registration, conflict fallback, press/repeat/release, restore modifier, unregister");
    assert(DefaultShortcut==kVK_RightCommand);
    assert(!activateShortcut(DefaultShortcut));
    Commands *driver=[Commands new];
    [driver testKey:nil];
    fixtureFlags=kCGEventFlagMaskCommand|NX_DEVICELCMDKEYMASK;
    [optionTimer fire];
    assert(!testPressed);
    fixtureFlags=0;
    [optionTimer fire];
    fixtureFlags=kCGEventFlagMaskCommand|NX_DEVICERCMDKEYMASK;
    [optionTimer fire];
    assert(testPressed);
    [optionTimer fire];
    fixtureFlags=0;
    [optionTimer fire];
    assert(!testTimer && passed==2);
    puts("PASS default right Command down/hold/release, ignores left Command");
    assert(!activateShortcut(EitherOption));
    for (NSNumber *side in @[@(NX_DEVICELALTKEYMASK),@(NX_DEVICERALTKEYMASK),@0]) {
        int before=passed;
        [driver testKey:nil];
        assert(testTimer && optionTimer);
        fixtureFlags=NSEventModifierFlagCommand|NX_DEVICERCMDKEYMASK;
        [optionTimer fire];
        assert(!testPressed && [testResult containsString:@"右 Command"]);
        fixtureFlags=0;
        [optionTimer fire];
        fixtureFlags=side.unsignedIntegerValue|NSEventModifierFlagOption;
        [optionTimer fire];
        assert(testPressed);
        [optionTimer fire];
        fixtureFlags=0;
        [optionTimer fire];
        assert(!testTimer && passed==before+1);
    }
    stopOptionTimer();
    puts("PASS shortcut polling and wrong-modifier feedback for left, right and unsided Option");
}}
