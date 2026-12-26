#pragma once
#import <Cocoa/Cocoa.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

typedef NS_ENUM(NSInteger, SettingsPage) { GeneralPage, AudioPage, InputPage, DictionaryPage, AboutPage };
#define PrefLabel @"ShowMenuName"
#define PrefLive @"LiveDrafts"
#define PrefTint @"DimDrafts"
#define PrefPeriod @"KeepPeriod"
#define PrefNumbers @"FormatNumbers"
#define PrefSpaces @"AddLatinSpaces"
#define PrefDevice @"InputDeviceUID"
#define PrefHotwords @"Hotwords.v1"
#ifdef XASR_NATIVE
#define PrefPunctuation @"PunctuationMode"
typedef NS_ENUM(NSInteger, PunctuationMode) { PunctuationCompact, PunctuationFull, PunctuationNone };
NSString *nativeFinalText(NSString *text, NSArray *rules);
NSString *punctuatedText(NSString *text, PunctuationMode mode);
#define PrefTech @"AIProgrammingHotwords"
NSArray<NSString *> *techHotwords(void);
#endif
#define PrefBoost @"HotwordsEnabled"
#define PrefWide @"HotwordsWide"
#define PrefRules @"Corrections.v1"

extern bool hotword_supported(const char *phrase);
NSArray<NSString *> *savedHotwords(void);
NSString *activeHotwords(void);
NSArray *mergedHotwords(NSArray *current, NSString *input, NSInteger index, NSString **error);
void registerPreferences(void);
void fillDevices(NSMenu *menu, id receiver, SEL action);
void chooseDevice(id represented);
NSString *selectedUID(void);
NSString *systemInputUID(void);
BOOL inputAvailable(NSString *uid);
void watchInputs(dispatch_block_t changed);
OSStatus assignInput(AudioQueueRef queue, NSString *uid);
NSString *formatResult(NSString *text, NSArray *rules, BOOL spaces);

@interface XSettings : NSWindowController
- (instancetype)initWithCommands:(id)target dual:(BOOL)dual;
- (void)showPage:(SettingsPage)page;
- (void)updateTrusted:(BOOL)trusted microphone:(AVAuthorizationStatus)status
              testing:(BOOL)testing result:(NSString *)message
               state:(uint8_t)state pending:(BOOL)pending;
- (void)stopMeter;
- (void)refreshDevice;
@end
