#pragma once
#import "bridge.h"
#import <IOKit/hidsystem/IOLLEvent.h>

typedef struct {
    BOOL down, blocked;
    uint32_t otherKeys;
} OptionState;

static BOOL optionCombo(NSUInteger flags) {
    return (flags & (NSEventModifierFlagShift | NSEventModifierFlagControl |
        NSEventModifierFlagCommand | NSEventModifierFlagFunction | NX_DEVICELALTKEYMASK)) != 0;
}

// The counter identifies a chord without reading which character was typed.
// A modifier already held when arming the shortcut must be released first.
static uint8_t sampleKey(OptionState *s, BOOL down, BOOL chord, uint32_t count) {
    if (s->blocked) {
        if (!down) *s = (OptionState){0};
        return Query;
    }
    if (!s->down) {
        if (!down) return Query;
        *s = (OptionState){YES, chord, count};
        return s->blocked ? Query : Down;
    }
    if (chord || count != s->otherKeys) {
        *s = (OptionState){.blocked=down};
        return Chord;
    }
    if (down) return Query;
    *s = (OptionState){0};
    return Up;
}

static inline uint8_t sampleOption(OptionState *s, BOOL down, NSUInteger flags, uint32_t count) {
    return sampleKey(s,down,optionCombo(flags),count);
}
