#import "localization.h"
#pragma once
#import <Carbon/Carbon.h>
#import "option.h"

// Low 16 bits are a hardware key code, upper 16 are Carbon shortcut flags.
// A plain character is never a valid global shortcut.
#define PrefShortcut @"DictationShortcut.v1"
// A non-keycode sentinel for keyboards which expose only an undifferentiated Alt.
enum { DefaultShortcut = kVK_RightCommand, EitherOption = 0xfffe };
static inline NSArray<NSNumber *> *modifierChoices(void) {
    return @[@(kVK_RightOption),@(kVK_Option),@(kVK_RightControl),@(kVK_Control),
             @(kVK_RightCommand),@(kVK_Command)];
}

static inline NSString *shortcutKeyName(UInt16 key) {
    // Physical ANSI positions are stable even with a Chinese IME active.
    switch (key) {
        case EitherOption: return FQL(@"左右 Option 均可");
        case kVK_Space: return FQL(@"空格");
        case kVK_RightOption: return FQL(@"右 Option ⌥");
        case kVK_Option: return FQL(@"左 Option ⌥");
        case kVK_RightControl: return FQL(@"右 Control ⌃");
        case kVK_Control: return FQL(@"左 Control ⌃");
        case kVK_RightCommand: return FQL(@"右 Command ⌘");
        case kVK_Command: return FQL(@"左 Command ⌘");
        default: break;
    }
    static const char letters[] = {
        [kVK_ANSI_A]='A',[kVK_ANSI_B]='B',[kVK_ANSI_C]='C',[kVK_ANSI_D]='D',
        [kVK_ANSI_E]='E',[kVK_ANSI_F]='F',[kVK_ANSI_G]='G',[kVK_ANSI_H]='H',
        [kVK_ANSI_I]='I',[kVK_ANSI_J]='J',[kVK_ANSI_K]='K',[kVK_ANSI_L]='L',
        [kVK_ANSI_M]='M',[kVK_ANSI_N]='N',[kVK_ANSI_O]='O',[kVK_ANSI_P]='P',
        [kVK_ANSI_Q]='Q',[kVK_ANSI_R]='R',[kVK_ANSI_S]='S',[kVK_ANSI_T]='T',
        [kVK_ANSI_U]='U',[kVK_ANSI_V]='V',[kVK_ANSI_W]='W',[kVK_ANSI_X]='X',
        [kVK_ANSI_Y]='Y',[kVK_ANSI_Z]='Z',[kVK_ANSI_0]='0',[kVK_ANSI_1]='1',
        [kVK_ANSI_2]='2',[kVK_ANSI_3]='3',[kVK_ANSI_4]='4',[kVK_ANSI_5]='5',
        [kVK_ANSI_6]='6',[kVK_ANSI_7]='7',[kVK_ANSI_8]='8',[kVK_ANSI_9]='9'
    };
    return key<sizeof letters && letters[key] ? [NSString stringWithFormat:@"%c",letters[key]] : nil;
}
static inline NSString *shortcutName(UInt32 value) {
    UInt32 mods=value>>16;
    NSString *key=shortcutKeyName((UInt16)value);
    if (!mods) return key;
    return [NSString stringWithFormat:@"%@%@%@%@%@",mods&controlKey?@"⌃":@"",
        mods&optionKey?@"⌥":@"",mods&shiftKey?@"⇧":@"",mods&cmdKey?@"⌘":@"",key];
}
static inline UInt32 shortcutFromKey(UInt16 key, NSEventModifierFlags flags) {
    UInt32 mods=0;
    if (flags & NSEventModifierFlagCommand) mods|=cmdKey;
    if (flags & NSEventModifierFlagControl) mods|=controlKey;
    if (flags & NSEventModifierFlagShift) mods|=shiftKey;
    if (flags & NSEventModifierFlagOption) mods|=optionKey;
    return (mods<<16)|key;
}
static inline NSString *shortcutProblem(UInt32 value) {
    UInt16 key=(UInt16)value;
    UInt32 mods=value>>16;
    if (key==EitherOption) return mods ? FQL(@"请选择单独的 Option 键。") : nil;
    if (!mods && [modifierChoices() containsObject:@(key)]) return nil;
    if (!shortcutKeyName(key) || [modifierChoices() containsObject:@(key)] ||
        !(mods&(cmdKey|optionKey|controlKey)) || (mods&~(cmdKey|optionKey|controlKey|shiftKey)))
        return FQL(@"请用 ⌘、⌥ 或 ⌃ 搭配字母、数字或空格。");
    if ((mods==cmdKey && [@"ACVXZQWHMNOSPFTRUYBL" containsString:shortcutKeyName(key)]) ||
        (mods==(cmdKey|shiftKey) && (key==kVK_ANSI_Z || key==kVK_ANSI_Q || key==kVK_ANSI_T)) ||
        (key==kVK_Space && (mods==cmdKey || mods==controlKey)))
        return FQL(@"这是常用快捷键，请换一个组合。");
    return nil;
}
static inline UInt32 savedShortcut(void) {
    NSInteger raw=[NSUserDefaults.standardUserDefaults integerForKey:PrefShortcut];
    return raw>0 && raw<=UINT32_MAX && !shortcutProblem((UInt32)raw) ? (UInt32)raw : DefaultShortcut;
}
static inline BOOL systemShortcut(UInt32 value) {
    CFArrayRef entries=NULL;
    if (CopySymbolicHotKeys(&entries)!=noErr || !entries) return NO;
    NSArray *list=CFBridgingRelease(entries);
    for (NSDictionary *entry in list) {
        if ([entry[(__bridge NSString *)kHISymbolicHotKeyEnabled] boolValue] &&
            [entry[(__bridge NSString *)kHISymbolicHotKeyCode] unsignedIntValue]==(UInt16)value &&
            [entry[(__bridge NSString *)kHISymbolicHotKeyModifiers] unsignedIntValue]==(value>>16)) return YES;
    }
    return NO;
}

// Side bits are distinct from the shared Command/Option/Control flags.
static inline NSUInteger shortcutSide(UInt16 key) {
    switch (key) {
        case EitherOption: return NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK;
        case kVK_RightOption: return NX_DEVICERALTKEYMASK;
        case kVK_Option: return NX_DEVICELALTKEYMASK;
        case kVK_RightCommand: return NX_DEVICERCMDKEYMASK;
        case kVK_Command: return NX_DEVICELCMDKEYMASK;
        case kVK_RightControl: return NX_DEVICERCTLKEYMASK;
        case kVK_Control: return NX_DEVICELCTLKEYMASK;
        default: return 0;
    }
}
static inline NSUInteger shortcutGroup(UInt16 key) {
    if (key==kVK_Option || key==kVK_RightOption || key==EitherOption) return NSEventModifierFlagOption;
    if (key==kVK_Command || key==kVK_RightCommand) return NSEventModifierFlagCommand;
    return NSEventModifierFlagControl;
}
static inline BOOL modifierDown(UInt16 key, CGEventFlags flags) {
    if (flags & shortcutSide(key)) return YES;
    if (!(flags & shortcutGroup(key))) return NO;
    if (key==EitherOption) return YES;
    // An explicitly reported opposite side takes priority over a generic
    // key state (some keyboard firmware remaps the physical key).
    NSUInteger sides=shortcutGroup(key)==NSEventModifierFlagOption ? (NX_DEVICELALTKEYMASK|NX_DEVICERALTKEYMASK) :
        shortcutGroup(key)==NSEventModifierFlagCommand ? (NX_DEVICELCMDKEYMASK|NX_DEVICERCMDKEYMASK) :
        (NX_DEVICELCTLKEYMASK|NX_DEVICERCTLKEYMASK);
    if (flags & sides) return NO;
    return CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState,key);
}
static inline uint8_t sampleModifier(OptionState *s, UInt16 key, BOOL down, NSUInteger flags, uint32_t count) {
    const NSUInteger modifiers=NSEventModifierFlagOption|NSEventModifierFlagCommand|
        NSEventModifierFlagControl|NSEventModifierFlagShift|NSEventModifierFlagFunction|
        NX_DEVICELALTKEYMASK|NX_DEVICERALTKEYMASK|NX_DEVICELCMDKEYMASK|
        NX_DEVICERCMDKEYMASK|NX_DEVICELCTLKEYMASK|NX_DEVICERCTLKEYMASK;
    BOOL chord=(flags & modifiers & ~(shortcutGroup(key)|shortcutSide(key)))!=0;
    if (key==EitherOption && (flags & shortcutSide(key))==shortcutSide(key)) chord=YES;
    return sampleKey(s,down,chord,count);
}

// Only used during the user's shortcut test. Inspect modifier flags only.
static inline NSString *observedModifiers(CGEventFlags flags) {
    NSMutableArray *names=[NSMutableArray array];
    for (NSNumber *key in modifierChoices()) {
        if (modifierDown(key.unsignedShortValue,flags)) [names addObject:shortcutName(key.unsignedIntValue)];
    }
    if (!names.count && (flags&NSEventModifierFlagOption)) [names addObject:FQL(@"Option（未区分左右）")];
    if (!names.count && (flags&NSEventModifierFlagCommand)) [names addObject:FQL(@"Command（未区分左右）")];
    if (!names.count && (flags&NSEventModifierFlagControl)) [names addObject:FQL(@"Control（未区分左右）")];
    if (flags&NSEventModifierFlagShift) [names addObject:@"Shift ⇧"];
    return [names componentsJoinedByString:@" + "];
}
