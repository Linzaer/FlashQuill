#pragma once
#import <AppKit/AppKit.h>

// FlashQuill 01 · 雾白. Resolve colours at draw time, including when the
// system appearance changes with the settings window already open.
static NSColor *mistColor(unsigned light, unsigned dark) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        NSAppearanceName match=[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]];
        unsigned rgb=[match isEqual:NSAppearanceNameDarkAqua] ? dark : light;
        return [NSColor colorWithSRGBRed:(rgb>>16)/255. green:((rgb>>8)&255)/255. blue:(rgb&255)/255. alpha:1];
    }];
}
static NSColor *paper(void) { return mistColor(0xFFFFFF,0x1C1D1D); }
static NSColor *sidebar(void) { return mistColor(0xF4F4F3,0x242525); }
static NSColor *surface(void) { return mistColor(0xFFFFFF,0x262727); }
static NSColor *hairline(void) { return mistColor(0xE6E6E4,0x3B3C3C); }
static NSColor *ink(void) { return mistColor(0x212222,0xF4F4F3); }
static NSColor *muted(void) { return mistColor(0x6B6D6D,0xB4B6B6); }
static NSColor *accent(void) { return mistColor(0x2A2B2B,0xF0F0EF); }
static NSColor *selection(void) { return mistColor(0xEAEAE8,0x404242); }

// Draw just the closed control. The popup menu itself stays native.
@interface MistPopup : NSPopUpButton @end
@implementation MistPopup
- (void)drawRect:(NSRect)dirty {
    NSRect area=NSInsetRect(self.bounds,4,3.5);
    NSBezierPath *shape=[NSBezierPath bezierPathWithRoundedRect:area xRadius:9 yRadius:9];
    [(self.highlighted?selection():surface()) setFill]; [shape fill];
    [hairline() setStroke]; [shape stroke];
    NSColor *color=self.enabled ? ink() : muted();
    NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
    style.lineBreakMode=NSLineBreakByTruncatingTail;
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName:color,NSParagraphStyleAttributeName:style};
    CGFloat h=[self.title sizeWithAttributes:attrs].height;
    [self.title drawInRect:NSMakeRect(NSMinX(area)+13,round(NSMidY(area)-h/2),NSWidth(area)-43,ceil(h))
            withAttributes:attrs];
    NSImage *arrow=[NSImage imageWithSystemSymbolName:self.pullsDown?@"chevron.down":@"chevron.up.chevron.down"
                           accessibilityDescription:nil];
    arrow=[arrow imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[color]]];
    [arrow drawInRect:NSMakeRect(NSMaxX(area)-23,round(NSMidY(area)-6),12,12)
             fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
@end

@interface MistRow : NSTableRowView @end
@implementation MistRow
- (NSBackgroundStyle)interiorBackgroundStyle { return NSBackgroundStyleNormal; }
- (void)drawSelectionInRect:(NSRect)dirtyRect {
    [selection() setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,1,1) xRadius:7 yRadius:7] fill];
}
@end

// Keep the standard on/off cell's target, keyboard and accessibility behavior.
// NSSwitch has no per-control tint. Only the track and thumb need custom drawing.
@interface MistSwitch : NSButton @end
@implementation MistSwitch
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        [self setButtonType:NSButtonTypeSwitch];
        self.title=@"";
        self.bordered=NO;
    }
    return self;
}
- (void)drawRect:(NSRect)dirty {
    BOOL on=self.state==NSControlStateValueOn;
    NSRect track=NSMakeRect(NSWidth(self.bounds)-35,round((NSHeight(self.bounds)-21)/2),35,21);
    NSColor *fill=on?accent():mistColor(0xBCBEBE,0x555858);
    CGFloat opacity=self.enabled?(self.highlighted?.8:1):.4;
    [[fill colorWithAlphaComponent:opacity] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:track xRadius:10.5 yRadius:10.5] fill];
    NSRect thumb=NSMakeRect(track.origin.x+(on?16:2),track.origin.y+2,17,17);
    [[(on?paper():NSColor.whiteColor) colorWithAlphaComponent:opacity] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:thumb] fill];
}
@end

@interface MistButton : NSButton
@property BOOL primary, approved;
@end
@implementation MistButton
- (void)drawRect:(NSRect)dirty {
    if (!self.bordered) { [super drawRect:dirty]; return; }
    NSRect area=NSInsetRect(self.bounds,4,3.5);
    NSColor *text=self.primary ? paper() : accent();
    if (!self.approved) {
        NSBezierPath *shape=[NSBezierPath bezierPathWithRoundedRect:area xRadius:9 yRadius:9];
        NSColor *base=self.primary ? accent() : surface();
        [[base colorWithAlphaComponent:self.enabled?(self.highlighted?.78:1):.42] setFill];
        [shape fill];
        if (!self.primary) {
            [(self.highlighted?muted():hairline()) setStroke];
            [shape stroke];
        }
        if (!self.enabled) text=[text colorWithAlphaComponent:.6];
    }
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:self.approved?12:13 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName:text};
    NSString *title=self.approved ? [@"✓  " stringByAppendingString:self.title] : self.title;
    NSSize size=[title sizeWithAttributes:attrs];
    CGFloat x=self.approved ? NSMaxX(area)-size.width-1 : NSMidX(area)-size.width/2;
    [title drawAtPoint:NSMakePoint(round(x),round(NSMidY(area)-size.height/2)) withAttributes:attrs];
}
@end
