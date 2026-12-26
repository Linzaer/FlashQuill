#import "localization.h"
#pragma once
#import <AppKit/AppKit.h>

// 02A, fitted to the menu bar's point grid. Omit the ivory tile so AppKit
// can tint the entire glyph, including the recording dot, as a template.
static NSImage *flashQuillMenuIcon(BOOL active) {
    static NSImage *icons[2];
    NSImage *icon=icons[active ? 1 : 0];
    if (icon) return icon;
    icon=[NSImage imageWithSize:NSMakeSize(18,18) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        [NSColor.blackColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1,11,3,5) xRadius:1.5 yRadius:1.5] fill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(5,8.5,3,8.5) xRadius:1.5 yRadius:1.5] fill];
        NSBezierPath *wing=[NSBezierPath bezierPath];
        [wing moveToPoint:NSMakePoint(9,15.5)];
        [wing lineToPoint:NSMakePoint(9,9.5)];
        [wing curveToPoint:NSMakePoint(17,1) controlPoint1:NSMakePoint(9,5.2) controlPoint2:NSMakePoint(15,4.4)];
        [wing curveToPoint:NSMakePoint(10.6,12.6) controlPoint1:NSMakePoint(17.2,9.8) controlPoint2:NSMakePoint(12,8.2)];
        [wing curveToPoint:NSMakePoint(15.8,9) controlPoint1:NSMakePoint(12.5,10.8) controlPoint2:NSMakePoint(14.3,11.1)];
        [wing curveToPoint:NSMakePoint(12,14.6) controlPoint1:NSMakePoint(15.5,13.6) controlPoint2:NSMakePoint(12,12.8)];
        [wing lineToPoint:NSMakePoint(12,15.5)];
        [wing curveToPoint:NSMakePoint(9,15.5) controlPoint1:NSMakePoint(12,17.5) controlPoint2:NSMakePoint(9,17.5)];
        [wing fill];
        if (active) [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1,1,5,5)] fill];
        return YES;
    }];
    icon.template=YES;
    icon.accessibilityDescription=active ? FQL(@"FlashQuill 录音中") : @"FlashQuill";
    icons[active ? 1 : 0]=icon;
    return icon;
}
