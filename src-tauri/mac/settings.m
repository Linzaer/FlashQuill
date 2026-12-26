#import "localization.h"
#import "settings.h"
#import "mist.h"
#ifdef XASR_NATIVE
#import "shortcut.h"
#import "dictionary_backup.h"
#endif
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "bridge.h"
#import <AVFoundation/AVFoundation.h>
#import <ServiceManagement/ServiceManagement.h>

static const CGFloat pageWidth=508;
static NSUserDefaults *prefs(void) { return NSUserDefaults.standardUserDefaults; }
static NSFont *font(CGFloat size, CGFloat weight) { return [NSFont systemFontOfSize:size weight:weight]; }
static NSImage *symbol(NSString *name, CGFloat size) {
    return [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
@interface Canvas : NSView
@property BOOL card, hero, background, side;
@end
@implementation Canvas
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)rect {
    if (self.background || self.side) {
        [(self.side?sidebar():paper()) setFill]; NSRectFill(NSIntersectionRect(rect,self.bounds));
    }
    if (!self.card) return;
    NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,.5,.5) xRadius:14 yRadius:14];
    if (self.hero) {
        [mistColor(0xF3F3F2,0x2E3030) setFill]; [path fill];
        NSColor *waveInk=accent();
        const CGFloat bars[]={5,8,13,20,12,7,15,31,49,33,21,40,62,44,27,18,32,23,14,8,16,10,6};
        for (int i=0;i<23;i++) {
            CGFloat h=bars[i];
            [[waveInk colorWithAlphaComponent:1-abs(i-11)*.063] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(341+6.25*i,64-h/2,3.25,h) xRadius:1.625 yRadius:1.625] fill];
        }
    } else {
        [surface() setFill]; [path fill];
        [hairline() setStroke]; [path stroke];
    }
}
@end

@interface NavigationButton : NSButton
@property BOOL current;
@end
@implementation NavigationButton
- (void)drawRect:(NSRect)dirty {
    if (self.current || self.highlighted) {
        [(self.current ? accent() : selection()) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:9 yRadius:9] fill];
    }
    NSColor *color=self.current?paper():mistColor(0x494B4B,0xDBDDDD);
    NSImage *icon=[self.image imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[color]]];
    NSSize size=icon.size;
    NSRect r=NSMakeRect(round(23-size.width/2),round(19-size.height/2),size.width,size.height);
    [icon drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
            fraction:1 respectFlipped:YES hints:nil];
    NSDictionary *attrs=@{NSFontAttributeName:font(14,self.current?NSFontWeightSemibold:NSFontWeightRegular),
                          NSForegroundColorAttributeName:color};
    [self.title drawAtPoint:NSMakePoint(43,round((38-[self.title sizeWithAttributes:attrs].height)/2))
             withAttributes:attrs];
}
@end

static NSTextField *label(NSView *parent, NSString *value, NSRect r, CGFloat size, CGFloat weight) {
    NSTextField *v=[NSTextField labelWithString:value];
    v.frame=r; v.font=font(size,weight);
    v.lineBreakMode=NSLineBreakByTruncatingTail;
    v.textColor=size<=12.5 ? muted() : ink();
    [parent addSubview:v];
    return v;
}
static MistButton *button(NSView *parent, NSString *name, NSRect r, id target, SEL sel) {
    MistButton *b=[[MistButton alloc] initWithFrame:r];
    b.title=name; b.target=target; b.action=sel;
    b.bezelStyle=NSBezelStyleRounded; b.frame=r;
    [parent addSubview:b]; return b;
}
static Canvas *card(NSView *parent, CGFloat top, CGFloat h) {
    Canvas *v=[[Canvas alloc] initWithFrame:NSMakeRect(0,top,pageWidth,h)];
    v.card=YES; [parent addSubview:v]; return v;
}
static void divider(NSView *parent, CGFloat y) {
    NSBox *line=[[NSBox alloc] initWithFrame:NSMakeRect(18,y,pageWidth-36,1)];
    line.boxType=NSBoxSeparator; [parent addSubview:line];
}
static NSTextField *row(NSView *parent, CGFloat top, NSString *name, NSString *detail) {
    if (top) divider(parent,top);
    label(parent,name,NSMakeRect(18,top+12,308,21),14,NSFontWeightMedium);
    return label(parent,detail,NSMakeRect(18,top+34,370,20),12,NSFontWeightRegular);
}
#ifdef XASR_NATIVE
// Optical size for the 38 pt sidebar tile. Keep the two gaps 2 pt wide,
// and render directly on the display grid instead of resampling an ICNS.
static NSImage *sidebarLogo(void) {
    return [NSImage imageWithSize:NSMakeSize(44,44) flipped:YES drawingHandler:^BOOL(NSRect bounds) {
        NSBezierPath *tile=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds,3,3) xRadius:9 yRadius:9];
        [NSGraphicsContext saveGraphicsState];
        NSShadow *shadow=[NSShadow new];
        shadow.shadowColor=[NSColor colorWithWhite:0 alpha:.16];
        shadow.shadowOffset=NSMakeSize(0,-1);
        shadow.shadowBlurRadius=1.5;
        [shadow set];
        [NSColor.whiteColor setFill]; [tile fill];
        [NSGraphicsContext restoreGraphicsState];
        [[NSColor colorWithSRGBRed:42/255. green:43/255. blue:43/255. alpha:1] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(9,25,4,8) xRadius:2 yRadius:2] fill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(15,21,4,14) xRadius:2 yRadius:2] fill];
        NSBezierPath *wing=[NSBezierPath bezierPath];
        [wing moveToPoint:NSMakePoint(21,33)];
        [wing lineToPoint:NSMakePoint(21,23)];
        [wing curveToPoint:NSMakePoint(36,8) controlPoint1:NSMakePoint(21,16) controlPoint2:NSMakePoint(32,15)];
        [wing curveToPoint:NSMakePoint(23,28) controlPoint1:NSMakePoint(36,21) controlPoint2:NSMakePoint(26,20)];
        [wing curveToPoint:NSMakePoint(34,22) controlPoint1:NSMakePoint(27,24.5) controlPoint2:NSMakePoint(31,26.5)];
        [wing curveToPoint:NSMakePoint(25,31) controlPoint1:NSMakePoint(33.5,29) controlPoint2:NSMakePoint(25,28)];
        [wing lineToPoint:NSMakePoint(25,33)];
        [wing curveToPoint:NSMakePoint(21,33) controlPoint1:NSMakePoint(25,35.67) controlPoint2:NSMakePoint(21,35.67)];
        [wing fill];
        return YES;
    }];
}
#endif
static NSImageView *logo(NSView *parent, NSRect rect) {
    NSImage *image=NSApp.applicationIconImage;
#ifdef XASR_NATIVE
    BOOL small=rect.size.width==38;
    if (small) image=sidebarLogo();
    CGFloat pad=small ? 3 : round(rect.size.width*.12);
    rect=NSInsetRect(rect,-pad,-pad);
#endif
    NSImageView *iv=[NSImageView imageViewWithImage:image];
#ifdef XASR_NATIVE
    iv.identifier=@"FlashQuillIcon";
    [iv setAccessibilityLabel:FQL(@"FlashQuill 闪羽")];
#endif
    iv.frame=rect; iv.imageScaling=NSImageScaleProportionallyUpOrDown;
    [parent addSubview:iv]; return iv;
}

@protocol SettingsActions <NSObject>
#ifdef XASR_NATIVE
- (UInt32)currentShortcut;
- (NSString *)applyShortcut:(UInt32)value;
#endif
- (void)refreshSettings:(id)sender;
- (void)menuNameChanged:(id)sender;
- (void)microphone:(id)sender;
@end

@interface XSettings () <NSTableViewDataSource,NSTableViewDelegate, NSMenuDelegate>
@end
@implementation XSettings {
    __weak id commands;
    Canvas *body;
    NSMutableArray<NavigationButton *> *nav;
    SettingsPage current;
    BOOL isDual, active, keyTesting;
    MistButton *mic, *access, *test, *record, *cancel, *meterButton, *edit, *remove;
    MistSwitch *login, *tint;
#ifdef XASR_NATIVE
    MistSwitch *tech;
    NSPopUpButton *shortcut;
#else
    NSPopUpButton *mode;
#endif
    NSTextField *micStatus, *accessStatus, *shortcutHint, *loginInfo, *audioHint, *preview, *countLabel, *dictionaryHint;
    Canvas *empty;
    NSArray *entries;
    NSIndexSet *supported;
    BOOL rulesPage;
    NSPopUpButton *device;
    NSLevelIndicator *meter;
    NSTimer *meterClock;
    AudioQueueRef testQueue;
    NSTableView *table;
    __weak NSTextView *wordInput;
    __weak NSTextField *wordMessage;
}
- (instancetype)initWithCommands:(id)target dual:(BOOL)dual {
    NSWindow *win=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,774,526)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskFullSizeContentView|NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    if (!(self=[super initWithWindow:win])) return nil;
    commands=target; isDual=dual;
#ifdef XASR_NATIVE
    NSString *brand=@"FlashQuill";
#else
    NSString *brand=@"XASR";
#endif
    win.title=[brand stringByAppendingString:FQL(@" 设置")]; win.titleVisibility=NSWindowTitleHidden;
    win.titlebarAppearsTransparent=YES; win.releasedWhenClosed=NO;
    win.movableByWindowBackground=YES;
    win.collectionBehavior=NSWindowCollectionBehaviorMoveToActiveSpace;
    win.backgroundColor=paper();
    win.delegate=target;
    Canvas *root=[[Canvas alloc] initWithFrame:NSMakeRect(0,0,774,526)];
    root.background=YES;
    win.contentView=root;
    Canvas *side=[[Canvas alloc] initWithFrame:NSMakeRect(0,0,198,526)];
    side.side=YES; [root addSubview:side];
    NSRect badge=NSMakeRect(17,45,38,38);
    logo(side,badge);
    NSString *localName=nil;
#ifdef XASR_NATIVE
    localName=FQL(@"闪羽");
#endif
    CGFloat brandX=NSMaxX(badge)+9, brandY=NSMidY(badge);
    NSTextField *wordmark=label(side,brand,NSZeroRect,localName.length ? 17 : 18,NSFontWeightSemibold);
    [wordmark sizeToFit];
    [wordmark setFrameOrigin:NSMakePoint(brandX,round(brandY-(localName.length ? 10 : 0)-NSHeight(wordmark.frame)/2))];
    if (localName.length) {
        NSTextField *subtitle=label(side,localName,NSZeroRect,13,NSFontWeightMedium);
        subtitle.textColor=muted();
        [subtitle sizeToFit];
        [subtitle setFrameOrigin:NSMakePoint(brandX,round(brandY+11-NSHeight(subtitle.frame)/2))];
    }
    NSArray *titles=@[FQL(@"通用"),FQL(@"音频"),FQL(@"输入"),FQL(@"我的词典"),FQL(@"关于")];
    NSArray *icons=@[@"gearshape",@"mic",@"text.cursor",@"book",@"info.circle"];
    nav=[NSMutableArray array];
    NSInteger rowIndex=0;
    for (NSInteger i=0;i<5;i++) {
        NavigationButton *b=[[NavigationButton alloc] initWithFrame:NSMakeRect(13,106+43*rowIndex,172,38)];
        b.bordered=NO; b.title=titles[i]; b.image=symbol(icons[i],15);
        b.imagePosition=NSImageLeading; b.imageScaling=NSImageScaleNone;
        b.alignment=NSTextAlignmentLeft; b.tag=i; b.target=self; b.action=@selector(navigate:);
        b.contentTintColor=NSColor.labelColor;
        [b setAccessibilityLabel:titles[i]];
        [nav addObject:b];
#ifdef XASR_NATIVE
        if (i!=GeneralPage && i!=DictionaryPage && i!=AboutPage) continue;
#endif
        [side addSubview:b];
        rowIndex++;
    }
    NSBox *edge=[[NSBox alloc] initWithFrame:NSMakeRect(198,0,1,526)];
    edge.boxType=NSBoxSeparator; [root addSubview:edge];
    body=[[Canvas alloc] initWithFrame:NSMakeRect(232,0,pageWidth,526)];
    [root addSubview:body]; [win center];
    return self;
}
- (void)navigate:(NSButton *)sender { [self showPage:sender.tag]; }
- (void)showPage:(SettingsPage)page {
    if (self.window.attachedSheet) return;
#ifdef XASR_NATIVE
    if (page==InputPage) page=GeneralPage;
#endif
    [self stopMeter];
    current=page;
    for (NavigationButton *b in nav) {
        BOOL on=b.tag==page;
        b.current=on;
        [b setAccessibilityValue:@(on)];
        b.needsDisplay=YES;
    }
    body.subviews=@[];
    mic=access=test=record=cancel=meterButton=edit=remove=nil;
    login=tint=nil;
#ifdef XASR_NATIVE
    tech=nil; shortcut=nil;
#else
    mode=nil;
#endif
    micStatus=accessStatus=shortcutHint=loginInfo=audioHint=preview=countLabel=dictionaryHint=nil;
    empty=nil; entries=nil; supported=nil;
    device=nil; meter=nil; table=nil;
    label(body,nav[page].accessibilityLabel,NSMakeRect(0,30,pageWidth,34),22,NSFontWeightSemibold);
    switch (page) {
        case GeneralPage: [self generalPage]; break;
        case AudioPage: [self audioPage]; break;
#ifndef XASR_NATIVE
        case InputPage: [self inputPage]; break;
#else
        case InputPage: break; // Redirected to General above.
#endif
        case DictionaryPage: [self dictionaryPage]; break;
        case AboutPage: [self aboutPage]; break;
    }
    [self.window recalculateKeyViewLoop];
    [commands refreshSettings:nil];
}
- (MistSwitch *)addSwitch:(NSView *)panel top:(CGFloat)y key:(NSString *)key title:(NSString *)name {
    MistSwitch *s=[[MistSwitch alloc] initWithFrame:NSMakeRect(444,y+17,46,28)];
    s.identifier=key; s.target=self; s.action=@selector(change:);
    s.state=[prefs() boolForKey:key]; [s setAccessibilityLabel:name];
    [panel addSubview:s]; return s;
}
#ifdef XASR_NATIVE
- (void)loadShortcuts {
    [shortcut removeAllItems];
    UInt32 selected=[commands currentShortcut];
    NSMutableArray *choices=[modifierChoices() mutableCopy];
    [choices insertObject:@(EitherOption) atIndex:2];
    if (selected>>16) [choices addObject:@(selected)];
    for (NSNumber *value in choices) {
        NSString *name=shortcutName(value.unsignedIntValue);
        [shortcut addItemWithTitle:value.unsignedIntValue==DefaultShortcut ? [name stringByAppendingString:FQL(@"（默认）")] : name];
        shortcut.lastItem.representedObject=value;
    }
    [shortcut.menu addItem:NSMenuItem.separatorItem];
    [shortcut addItemWithTitle:FQL(@"录制快捷键…")];
    [shortcut selectItemAtIndex:[shortcut indexOfItemWithRepresentedObject:@(selected)]];
}
- (void)saveShortcut:(UInt32)value {
    NSString *error=[commands applyShortcut:value];
    [self loadShortcuts];
    if (error) {
        NSAlert *warning=[NSAlert new];
        warning.messageText=error;
        warning.informativeText=FQL(@"原来的快捷键仍然有效。");
        [warning beginSheetModalForWindow:self.window completionHandler:nil];
    }
}
- (void)changeShortcut:(NSPopUpButton *)sender {
    NSNumber *value=sender.selectedItem.representedObject;
    if (value) { [self saveShortcut:value.unsignedIntValue]; return; }
    [self loadShortcuts];
    NSAlert *sheet=[NSAlert new];
    sheet.messageText=FQL(@"自定义听写快捷键");
    sheet.informativeText=FQL(@"单独按一下 Option、Command 或 Control，或搭配字母、数字、空格录制组合键。外接键盘按实际键位录制即可。");
    NSButton *save=[sheet addButtonWithTitle:FQL(@"保存")];
    save.bezelColor=accent();
    save.enabled=NO;
    [sheet addButtonWithTitle:FQL(@"取消")];
    NSTextField *display=[NSTextField labelWithString:FQL(@"请按下听写快捷键")];
    display.frame=NSMakeRect(0,0,340,36);
    display.alignment=NSTextAlignmentCenter;
    display.font=font(15,NSFontWeightMedium);
    sheet.accessoryView=display;
    __block UInt32 candidate=0;
    __block BOOL combining=NO;
    id listener=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown|NSEventMaskFlagsChanged handler:^NSEvent *(NSEvent *e){
        if ((e.window!=sheet.window && !sheet.window.keyWindow) || e.keyCode==kVK_Escape || e.keyCode==kVK_Return) return e;
        if (e.type==NSEventTypeFlagsChanged) {
            // A lone modifier produces flagsChanged, never keyDown. Don't
            // replace a captured combination as its modifiers are released.
            NSUInteger flags=e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagControl|
                NSEventModifierFlagOption|NSEventModifierFlagShift|NSEventModifierFlagFunction);
            if (!flags) { combining=NO; return e; }
            if (combining) return e;
            BOOL single=[modifierChoices() containsObject:@(e.keyCode)] && flags==shortcutGroup(e.keyCode);
            combining=!single;
            candidate=single ? e.keyCode : 0;
            save.enabled=single;
            display.stringValue=single ? shortcutName(candidate) : FQL(@"继续按字母、数字或空格");
            return e;
        }
        if (e.isARepeat) return nil;
        combining=YES;
        candidate=shortcutFromKey(e.keyCode,e.modifierFlags);
        NSString *error=shortcutProblem(candidate);
        if (!error && systemShortcut(candidate)) error=FQL(@"系统正在使用这个组合，请换一个。");
        save.enabled=!error;
        display.stringValue=error ?: shortcutName(candidate);
        return nil;
    }];
    [sheet beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result){
        [NSEvent removeMonitor:listener];
        if (result==NSAlertFirstButtonReturn && save.enabled) [self saveShortcut:candidate];
    }];
}
#endif
- (void)generalPage {
    Canvas *hero=card(body,82,134); hero.hero=YES;
#ifdef XASR_NATIVE
    // A crowded menu bar can hide the status item, including pending results.
    NSButton *more=button(body,@"",NSMakeRect(468,32,40,34),commands,@selector(showStatusMenu:));
    more.image=symbol(@"ellipsis.circle",17);
    more.bordered=NO; more.contentTintColor=muted();
    more.toolTip=FQL(@"打开 FlashQuill 菜单");
    [more setAccessibilityLabel:more.toolTip];
    shortcut=[[MistPopup alloc] initWithFrame:NSMakeRect(14,12,203,36) pullsDown:NO];
    shortcut.identifier=PrefShortcut;
    shortcut.target=self; shortcut.action=@selector(changeShortcut:);
    [shortcut setAccessibilityLabel:FQL(@"听写快捷键")];
    [hero addSubview:shortcut]; [self loadShortcuts];
    test=button(hero,FQL(@"测试快捷键"),NSMakeRect(219,12,109,36),commands,@selector(testKey:));
    test.toolTip=FQL(@"只检查快捷键，不会录音");
#else
    NSButton *menu=button(body,FQL(@"显示菜单"),NSMakeRect(389,30,124,36),commands,@selector(showStatusMenu:));
    menu.image=symbol(@"menubar.rectangle",13);
    menu.imagePosition=NSImageLeading;
    menu.toolTip=FQL(@"打开菜单栏中的 XASR 菜单");
    label(hero,FQL(@"右 Option  ⌥"),NSMakeRect(20,15,145,27),19,NSFontWeightSemibold);
    test=button(hero,FQL(@"测试右 ⌥"),NSMakeRect(163,11,112,36),commands,@selector(testKey:));
    test.toolTip=FQL(@"只检查右 Option，不会录音");
#endif
    label(hero,FQL(@"按住说话，松开填入"),NSMakeRect(20,52,305,22),14,NSFontWeightMedium);
    label(hero,FQL(@"轻按一次持续听写，再按一次结束"),NSMakeRect(20,75,310,22),12.5,NSFontWeightRegular);
    shortcutHint=label(hero,@"",NSMakeRect(20,101,465,20),12,NSFontWeightRegular);
    shortcutHint.identifier=@"ShortcutHint";

    Canvas *permissions=card(body,231,126);
    micStatus=row(permissions,0,FQL(@"麦克风"),@"");
    mic=button(permissions,@"",NSMakeRect(371,14,124,36),commands,@selector(microphone:));
    mic.identifier=@"MicrophoneAccess";
    accessStatus=row(permissions,63,FQL(@"辅助功能 · 跨应用填入"),@"");
    access=button(permissions,@"",NSMakeRect(371,77,124,36),commands,@selector(authorize:));
    access.identifier=@"CrossAppAccess";
    access.toolTip=FQL(@"全局控制可访问所有 App 的数据和键盘输入。仅在信任此版本时开启。");
    Canvas *app=card(body,372,126);
    loginInfo=row(app,0,FQL(@"登录时启动"),FQL(@"登录 Mac 后在菜单栏待机"));
    login=[self addSwitch:app top:0 key:@"LaunchAtLogin" title:FQL(@"登录时启动")];
    login.action=@selector(changeLogin:);
#ifdef XASR_NATIVE
    row(app,63,FQL(@"输入设备"),FQL(@"仅对闪羽生效"));
    [self addDevice:app top:63];
#else
    row(app,63,FQL(@"菜单栏显示名称"),FQL(@"在声波图标旁显示 XASR"));
    [self addSwitch:app top:63 key:PrefLabel title:FQL(@"菜单栏显示名称")];
#endif
}
- (void)refreshLogin {
    if (!login) return;
    if (@available(macOS 13.0,*)) {
        SMAppServiceStatus status=SMAppService.mainAppService.status;
        login.state=status==SMAppServiceStatusEnabled;
        loginInfo.stringValue=status==SMAppServiceStatusRequiresApproval ? FQL(@"需要在系统设置的登录项中允许") : FQL(@"登录 Mac 后在菜单栏待机");
    } else { login.enabled=NO; loginInfo.stringValue=FQL(@"需要 macOS 13 或更新版本"); }
}
- (void)changeLogin:(MistSwitch *)sender {
    if (@available(macOS 13.0,*)) {
        NSError *error=nil;
        SMAppService *service=SMAppService.mainAppService;
        if (service.status!=SMAppServiceStatusRequiresApproval) {
            if (sender.state) [service registerAndReturnError:&error];
            else [service unregisterAndReturnError:&error];
        }
        [self refreshLogin];
        if (error) [[NSAlert alertWithError:error] beginSheetModalForWindow:self.window completionHandler:nil];
        else if (service.status==SMAppServiceStatusRequiresApproval) [SMAppService openSystemSettingsLoginItems];
    }
}
- (void)addDevice:(Canvas *)source top:(CGFloat)y {
    device=[[MistPopup alloc] initWithFrame:NSMakeRect(195,y+14,300,36) pullsDown:NO];
    device.identifier=PrefDevice;
    device.target=self; device.action=@selector(deviceChanged:);
    device.menu.delegate=self; device.autoenablesItems=NO;
    [device setAccessibilityLabel:FQL(@"输入设备")]; [source addSubview:device]; [self refreshDevice];
}
- (void)audioPage {
    Canvas *source=card(body,82,126);
    row(source,0,FQL(@"输入设备"),FQL(@"仅对 XASR 生效"));
    [self addDevice:source top:0];
    micStatus=row(source,63,FQL(@"麦克风权限"),@"");
    mic=button(source,@"",NSMakeRect(371,77,124,36),commands,@selector(microphone:));
    Canvas *level=card(body,225,112);
    row(level,0,FQL(@"输入音量"),FQL(@"只检测音量，15 秒后自动停止"));
    meterButton=button(level,FQL(@"测试音量"),NSMakeRect(371,14,124,36),self,@selector(testLevel:));
    meter=[[NSLevelIndicator alloc] initWithFrame:NSMakeRect(20,73,468,15)];
    meter.levelIndicatorStyle=NSLevelIndicatorStyleDiscreteCapacity;
    meter.minValue=0; meter.maxValue=36; meter.warningValue=30; meter.criticalValue=35;
    meter.fillColor=accent(); meter.editable=NO;
    [meter setAccessibilityLabel:FQL(@"实时音量")]; [level addSubview:meter];
    Canvas *trial=card(body,354,130);
    label(trial,FQL(@"试说一句"),NSMakeRect(18,14,300,21),14,NSFontWeightMedium);
    audioHint=label(trial,@"",NSMakeRect(18,39,475,22),12.5,NSFontWeightRegular);
    cancel=button(trial,FQL(@"取消"),NSMakeRect(239,74,110,36),commands,@selector(secondary:));
    record=button(trial,FQL(@"开始录音"),NSMakeRect(351,74,144,36),commands,@selector(recordHere:));
    record.primary=YES;
}
- (void)refreshDevice {
    if (!device) return;
    fillDevices(device.menu,nil,NULL);
    [device selectItemAtIndex:[device indexOfItemWithRepresentedObject:selectedUID()]];
    [self fitDevice];
}
- (void)fitDevice {
    NSRect r=device.frame;
    r.size.width=MIN(300,MAX(125,ceil([device.title sizeWithAttributes:@{NSFontAttributeName:font(13,NSFontWeightMedium)}].width)+60));
    r.origin.x=495-r.size.width;
    device.frame=r;
}
- (void)menuNeedsUpdate:(NSMenu *)menu { if (menu==device.menu) [self refreshDevice]; }
- (void)deviceChanged:(NSPopUpButton *)sender {
    chooseDevice(sender.selectedItem.representedObject);
    [self fitDevice];
}
- (void)stopMeter {
    [meterClock invalidate]; meterClock=nil;
    if (testQueue) {
        AudioQueueStop(testQueue,true); AudioQueueDispose(testQueue,true); testQueue=NULL;
    }
    meter.doubleValue=0;
    meterButton.title=FQL(@"测试音量");
}
static void recycle(void *data, AudioQueueRef queue, AudioQueueBufferRef buffer,
    const AudioTimeStamp *stamp, UInt32 count, const AudioStreamPacketDescription *packets) {
    AudioQueueEnqueueBuffer(queue,buffer,0,NULL);
}
- (void)testLevel:(id)sender {
    if (testQueue) { [self stopMeter]; [commands refreshSettings:nil]; return; }
    if (active || keyTesting) return;
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]!=AVAuthorizationStatusAuthorized) {
        [commands microphone:sender]; return;
    }
    AudioStreamBasicDescription format={.mSampleRate=16000,.mFormatID=kAudioFormatLinearPCM,
        .mFormatFlags=kAudioFormatFlagsNativeFloatPacked,.mBytesPerPacket=4,.mFramesPerPacket=1,
        .mBytesPerFrame=4,.mChannelsPerFrame=1,.mBitsPerChannel=32};
    OSStatus err=AudioQueueNewInput(&format,recycle,NULL,NULL,NULL,0,&testQueue);
    if (!err) err=assignInput(testQueue,selectedUID());
    UInt32 enabled=1;
    if (!err) err=AudioQueueSetProperty(testQueue,kAudioQueueProperty_EnableLevelMetering,&enabled,sizeof enabled);
    for(int i=0;i<3&&!err;i++) {
        AudioQueueBufferRef buf=NULL;
        err=AudioQueueAllocateBuffer(testQueue,1280,&buf);
        if (!err) err=AudioQueueEnqueueBuffer(testQueue,buf,0,NULL);
    }
    if (!err) err=AudioQueueStart(testQueue,NULL);
    if (err) {
        [self stopMeter]; hudMessage(FQL(@"无法测试，请检查输入设备"),2); return;
    }
    meterButton.title=FQL(@"停止测试"); [commands refreshSettings:nil];
    __weak XSettings *weak=self;
    double until=NSProcessInfo.processInfo.systemUptime+15;
    meterClock=[NSTimer scheduledTimerWithTimeInterval:.04 repeats:YES block:^(NSTimer *timer){
        XSettings *s=weak;
        if (!s) { [timer invalidate]; return; }
        AudioQueueLevelMeterState value={0}; UInt32 size=sizeof value;
        if (!s.window.visible || NSProcessInfo.processInfo.systemUptime>=until ||
            AudioQueueGetProperty(s->testQueue,kAudioQueueProperty_CurrentLevelMeterDB,&value,&size)) {
            [s stopMeter]; [s->commands refreshSettings:nil]; return;
        }
        s->meter.doubleValue=fmax(0,fmin(36,(value.mAveragePower+60)*.6));
    }];
}
#ifndef XASR_NATIVE
- (void)inputPage {
    Canvas *stream=card(body,82,126);
    row(stream,0,FQL(@"实时流式输入"),isDual ? FQL(@"开启后边说边写。关闭后仅加载离线模型，结束时一次填入。")
                                     : FQL(@"轻按右 Option 后边说边写。关闭后在结束时一次填入。"));
    [self addSwitch:stream top:0 key:PrefLive title:FQL(@"实时流式输入")];
    row(stream,63,FQL(@"灰色草稿"),FQL(@"区分临时文字和已校正的文字"));
    tint=[self addSwitch:stream top:63 key:PrefTint title:FQL(@"灰色草稿")];
    Canvas *text=card(body,221,189);
    row(text,0,FQL(@"保留末尾句号"),FQL(@"保留模型识别出的句号，问号和感叹号始终保留"));
    [self addSwitch:text top:0 key:PrefPeriod title:FQL(@"保留末尾句号")];
    CGFloat offset=63;
    row(text,offset,FQL(@"中英文之间加空格"),FQL(@"定稿时分隔相连的汉字和英文字母"));
    [self addSwitch:text top:offset key:PrefSpaces title:FQL(@"中英文之间加空格")];
    row(text,offset+63,FQL(@"数字格式化"),FQL(@"定稿时自动转换日期、时间、金额、百分比和版本号等"));
    [self addSwitch:text top:offset+63 key:PrefNumbers title:FQL(@"数字格式化")];
    CGFloat y=offset+362;
    Canvas *example=card(body,y,56);
    label(example,FQL(@"定稿示例"),NSMakeRect(18,18,78,21),13,NSFontWeightMedium);
    preview=label(example,@"",NSMakeRect(104,15,388,26),15,NSFontWeightMedium);
    label(body,FQL(@"更改从下一次听写开始生效。文字填入后由你决定是否发送。"),NSMakeRect(2,y+67,505,19),12,NSFontWeightRegular);
    [self updateExample];
}
- (void)updateExample {
    tint.enabled=[prefs() boolForKey:PrefLive];
    NSString *example=[prefs() boolForKey:PrefNumbers] ? @"今天用XASR节省了25%的时间" : @"今天用XASR节省了百分之二十五的时间";
    if ([prefs() boolForKey:PrefPeriod]) example=[example stringByAppendingString:@"。"];
    preview.stringValue=formatResult(example,@[],[prefs() boolForKey:PrefSpaces]);
}
#endif
- (void)change:(MistSwitch *)sender {
    [prefs() setBool:sender.state==NSControlStateValueOn forKey:sender.identifier];
#ifndef XASR_NATIVE
    if ([sender.identifier isEqual:PrefLive] && sender.state==NSControlStateValueOff) session_release();
    if (current==InputPage) [self updateExample];
#endif
    if ([sender.identifier isEqual:PrefBoost]) [self reloadRules];
    if ([sender.identifier isEqual:PrefLabel]) [commands menuNameChanged:nil];
}
- (NSArray *)rules { return [prefs() arrayForKey:PrefRules] ?: @[]; }
- (void)chooseList:(NSSegmentedControl *)sender {
    rulesPage=sender.selectedSegment==1;
    [self showPage:DictionaryPage];
}
#ifdef XASR_NATIVE
- (void)showTechWords:(id)sender {
    NSAlert *alert=[NSAlert new];
    alert.messageText=FQL(@"内置热词");
    alert.informativeText=FQL(@"内置热词只读。添加同名个人热词可优先使用你的大小写。");
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,340,290)];
    scroll.hasVerticalScroller=YES;
    scroll.borderType=NSBezelBorder;
    NSTextView *text=[[NSTextView alloc] initWithFrame:(NSRect){NSZeroPoint,scroll.contentSize}];
    text.editable=NO; text.font=font(14,NSFontWeightRegular);
    text.textContainerInset=NSMakeSize(10,8);
    text.string=[techHotwords() componentsJoinedByString:@"\n"];
    scroll.documentView=text;
    alert.accessoryView=scroll;
    [alert addButtonWithTitle:FQL(@"完成")].bezelColor=accent();
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}
#endif
- (void)dictionaryPage {
    NSSegmentedControl *tabs=[NSSegmentedControl segmentedControlWithLabels:@[FQL(@"识别热词"),FQL(@"纠错规则")]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(chooseList:)];
    tabs.frame=NSMakeRect(287,31,224,36);
    tabs.selectedSegment=rulesPage?1:0;
    tabs.controlSize=NSControlSizeLarge;
    tabs.selectedSegmentBezelColor=surface();
    [body addSubview:tabs];
    if (rulesPage) {
        label(body,FQL(@"定稿时按字面替换，区分大小写。纠错规则仅保存在这台 Mac 上。"),NSMakeRect(1,79,506,21),13,NSFontWeightRegular);
    } else {
#ifdef XASR_NATIVE
        Canvas *panel=card(body,82,126);
        row(panel,0,FQL(@"启用识别热词"),FQL(@"听写时优先识别个人和内置热词"));
        NSUInteger n=techHotwords().count;
        row(panel,63,FQL(@"内置热词"),n ? [NSString stringWithFormat:FQL(@"共 %lu 个词，个人热词优先"),(unsigned long)n] : FQL(@"未找到内置词表"));
        button(panel,FQL(@"查看词表…"),NSMakeRect(310,78,118,35),self,@selector(showTechWords:)).enabled=n>0;
        tech=[self addSwitch:panel top:63 key:PrefTech title:FQL(@"内置热词")];
#else
        Canvas *panel=card(body,82,68);
        row(panel,0,FQL(@"启用识别热词"),FQL(@"在离线校正时优先识别下方的词语"));
        mode=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(306,17,126,35) pullsDown:NO];
        mode.identifier=PrefWide;
        [mode addItemsWithTitles:@[FQL(@"快速"),FQL(@"专名优先")]];
        [mode selectItemAtIndex:[prefs() boolForKey:PrefWide]?1:0];
        mode.target=self; mode.action=@selector(searchMode:);
        [mode setAccessibilityLabel:FQL(@"热词识别模式")];
        [panel addSubview:mode];
#endif
        [self addSwitch:panel top:2 key:PrefBoost title:FQL(@"启用识别热词")];
    }
    CGFloat height=rulesPage?295:245;
#ifdef XASR_NATIVE
    if (!rulesPage) height=191;
#endif
    Canvas *box=card(body,412-height,height);
    countLabel=label(box,@"",NSMakeRect(18,13,260,19),12,NSFontWeightMedium);
    if (rulesPage) label(box,FQL(@"替换为"),NSMakeRect(263,13,218,19),12,NSFontWeightMedium);
    else {
        NSTextField *hint=label(box,FQL(@"下一次听写生效"),NSMakeRect(282,13,206,19),12,NSFontWeightRegular);
        hint.alignment=NSTextAlignmentRight;
    }
    divider(box,42);
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(9,47,490,height-59)];
    scroll.hasVerticalScroller=YES; scroll.autohidesScrollers=YES; scroll.drawsBackground=NO;
    table=[[NSTableView alloc] initWithFrame:scroll.bounds];
    table.columnAutoresizingStyle=NSTableViewNoColumnAutoresizing;
    table.headerView=nil; table.backgroundColor=NSColor.clearColor; table.rowHeight=34;
    table.target=self; table.doubleAction=rulesPage?@selector(editRule:):@selector(editWord:);
    table.allowsMultipleSelection=NO;
    [table setAccessibilityLabel:rulesPage?FQL(@"纠错规则"):FQL(@"识别热词")];
    for (NSString *key in @[@"0",@"1"]) {
        NSTableColumn *col=[[NSTableColumn alloc] initWithIdentifier:key];
        col.width=rulesPage ? 234 : key.intValue==0 ? 335 : 104;
        [table addTableColumn:col];
    }
    table.dataSource=self; table.delegate=self; scroll.documentView=table; [box addSubview:scroll];
    empty=[[Canvas alloc] initWithFrame:NSMakeRect(10,43,488,height-52)];
    CGFloat center=NSMidY(empty.bounds);
    NSImageView *icon=[NSImageView imageViewWithImage:symbol(rulesPage?@"text.badge.checkmark":@"waveform.badge.plus",25)];
    icon.frame=NSMakeRect(220,center-49,48,33); icon.contentTintColor=accent();
    [empty addSubview:icon];
    label(empty,rulesPage?FQL(@"还没有纠错规则"):FQL(@"添加常说的人名或专有名词"),NSMakeRect(4,center-4,480,24),15,NSFontWeightSemibold).alignment=NSTextAlignmentCenter;
    label(empty,rulesPage?FQL(@"把常见的错写改成你习惯的写法"):FQL(@"例如  Codex、Claude Code、X-ASR"),NSMakeRect(4,center+22,480,21),12.5,NSFontWeightRegular).alignment=NSTextAlignmentCenter;
    [box addSubview:empty];
    remove=button(body,FQL(@"删除"),NSMakeRect(-5,425,76,37),self,@selector(deleteRule:));
    edit=button(body,FQL(@"编辑"),NSMakeRect(74,425,76,37),self,table.doubleAction);
#ifdef XASR_NATIVE
    NSPopUpButton *files=[[MistPopup alloc] initWithFrame:NSMakeRect(238,425,138,37) pullsDown:YES];
    files.controlSize=NSControlSizeLarge;
    [files addItemWithTitle:FQL(@"导入与备份")];
    if (!rulesPage)
        [files.menu addItemWithTitle:FQL(@"导入 TXT 热词…") action:@selector(importWords:) keyEquivalent:@""].target=self;
    [files.menu addItemWithTitle:FQL(@"备份个人词典…") action:@selector(backupDictionary:) keyEquivalent:@""].target=self;
    [files.menu addItemWithTitle:FQL(@"恢复个人词典…") action:@selector(restoreDictionary:) keyEquivalent:@""].target=self;
    [body addSubview:files];
#else
    if (!rulesPage) button(body,FQL(@"导入 TXT…"),NSMakeRect(255,425,120,37),self,@selector(importWords:));
#endif
    MistButton *add=button(body,rulesPage?FQL(@"＋ 添加规则"):FQL(@"＋ 添加热词"),NSMakeRect(381,425,132,37),self,table.doubleAction);
    add.tag=1; add.primary=YES;
    dictionaryHint=label(body,@"",NSMakeRect(1,476,505,19),12,NSFontWeightRegular);
    [self reloadRules];
}
#ifndef XASR_NATIVE
- (void)searchMode:(NSPopUpButton *)sender {
    [prefs() setBool:sender.indexOfSelectedItem==1 forKey:PrefWide];
    [self reloadRules];
}
#endif
- (NSTableRowView *)tableView:(NSTableView *)view rowViewForRow:(NSInteger)row {
    return [MistRow new];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)v { return entries.count; }
- (NSView *)tableView:(NSTableView *)v viewForTableColumn:(NSTableColumn *)col row:(NSInteger)r {
    if (r<0 || r>=(NSInteger)entries.count) return nil;
    BOOL status=!rulesPage && col.identifier.intValue==1;
    NSString *value;
    if (rulesPage) value=entries[r][col.identifier.integerValue];
    else if (status) value=![supported containsIndex:r]?FQL(@"不支持"):[prefs() boolForKey:PrefBoost]?FQL(@"已启用"):FQL(@"已暂停");
    else value=entries[r];
    NSTextField *field=[NSTextField labelWithString:value];
    field.lineBreakMode=NSLineBreakByTruncatingTail; field.toolTip=value;
    field.textColor=ink();
    if (status) {
        field.textColor=[supported containsIndex:r]?muted():ink();
        field.font=font(12,NSFontWeightRegular);
        field.alignment=NSTextAlignmentRight;
    }
    return field;
}
- (void)tableViewSelectionDidChange:(NSNotification *)note { edit.enabled=remove.enabled=table.selectedRow>=0; }
- (void)reloadRules {
    entries=rulesPage?self.rules:savedHotwords();
    if (rulesPage) {
        countLabel.stringValue=FQL(@"识别结果");
        dictionaryHint.stringValue=FQL(@"仅在定稿时替换一次，不会递归修改替换后的文字。");
    } else {
        BOOL on=[prefs() boolForKey:PrefBoost];
#ifdef XASR_NATIVE
        tech.enabled=on && techHotwords().count>0;
#else
        mode.enabled=on;
#endif
        supported=[entries indexesOfObjectsPassingTest:^BOOL(NSString *word, NSUInteger index, BOOL *stop) {
            return hotword_supported(word.UTF8String);
        }];
        countLabel.stringValue=[NSString stringWithFormat:FQL(@"个人热词   %lu / 128"),(unsigned long)entries.count];
        dictionaryHint.stringValue=on ? @"" : FQL(@"已暂停识别热词，词表仍保存在本机。");
#ifndef XASR_NATIVE
        if (on) dictionaryHint.stringValue=
            mode.indexOfSelectedItem==1?FQL(@"专名优先会比较更多候选，定稿可能稍慢。热词不能保证每次命中。"):
            FQL(@"快速模式优先兼顾速度。若专名仍容易出错，可试试「专名优先」。");
#endif
    }
    [table reloadData]; empty.hidden=entries.count>0;
    edit.enabled=remove.enabled=table.selectedRow>=0;
}
- (void)deleteRule:(id)sender {
    NSInteger i=table.selectedRow; if (i<0) return;
    NSMutableArray *items=[entries mutableCopy];
    NSString *key=rulesPage?PrefRules:PrefHotwords;
    NSAlert *alert=[NSAlert new]; alert.messageText=rulesPage?FQL(@"删除这条纠错规则？"):FQL(@"删除这个热词？");
    alert.informativeText=rulesPage?[items[i] componentsJoinedByString:@"  →  "]:items[i];
    [alert addButtonWithTitle:FQL(@"取消")]; [alert addButtonWithTitle:FQL(@"删除")];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse answer) {
        if(answer!=NSAlertSecondButtonReturn) return;
        [items removeObjectAtIndex:i]; [prefs() setObject:items forKey:key]; [self reloadRules];
    }];
}
- (void)showWordEditor:(NSString *)initial index:(NSInteger)index {
    if (self.window.attachedSheet) return;
    // Keep typing and paste in the settings window's normal event loop.
    // An app-modal alert can lose the key window when Settings is reopened.
    BOOL editing=index>=0;
    CGFloat height=editing?60:150;
    NSRect frame=NSMakeRect(0,0,456,height+164);
    NSWindow *sheet=[[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:NO];
    sheet.releasedWhenClosed=NO;
    sheet.title=editing?FQL(@"编辑热词"):initial.length?FQL(@"检查导入的热词"):FQL(@"添加热词");
    Canvas *panel=[[Canvas alloc] initWithFrame:frame];
    panel.background=YES; sheet.contentView=panel;
    label(panel,sheet.title,NSMakeRect(22,16,412,25),17,NSFontWeightSemibold);
    label(panel,editing?FQL(@"填写一个词或短语，保留希望识别的大小写。"):
        FQL(@"每行一个词或短语，可批量粘贴。重复项自动跳过，保留大小写。"),
        NSMakeRect(22,47,412,20),12.5,NSFontWeightRegular);
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(22,76,412,height)];
    scroll.borderType=NSBezelBorder; scroll.hasVerticalScroller=YES; scroll.autohidesScrollers=YES;
    NSTextView *text=[[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    text.insertionPointColor=accent();
    text.selectedTextAttributes=@{NSBackgroundColorAttributeName:selection(),NSForegroundColorAttributeName:ink()};
    text.richText=NO; text.importsGraphics=NO; text.allowsUndo=YES;
    text.automaticQuoteSubstitutionEnabled=NO; text.automaticDashSubstitutionEnabled=NO;
    text.automaticSpellingCorrectionEnabled=NO; text.automaticTextReplacementEnabled=NO;
    text.continuousSpellCheckingEnabled=NO;
    text.font=font(14,NSFontWeightRegular); text.textContainerInset=NSMakeSize(6,8);
    text.verticallyResizable=YES; text.horizontallyResizable=NO;
    text.autoresizingMask=NSViewWidthSizable;
    text.textContainer.widthTracksTextView=YES;
    text.string=initial; [text setAccessibilityLabel:FQL(@"热词内容")];
    scroll.documentView=text; [panel addSubview:scroll];
    wordInput=text;
    wordMessage=label(panel,FQL(@"每条最多 64 个字符"),NSMakeRect(22,height+82,412,20),12,NSFontWeightRegular);
    NSButton *dismiss=button(panel,FQL(@"取消"),NSMakeRect(252,height+110,90,36),self,@selector(cancelWords:));
    MistButton *save=button(panel,FQL(@"保存"),NSMakeRect(348,height+110,90,36),self,@selector(saveWords:));
    dismiss.keyEquivalent=@"\033";
    save.tag=index;
    save.keyEquivalent=@"\r"; save.keyEquivalentModifierMask=NSEventModifierFlagCommand;
    save.primary=YES;
    sheet.initialFirstResponder=text;
    [self.window beginSheet:sheet completionHandler:nil];
    [sheet makeFirstResponder:text];
}
- (void)cancelWords:(NSButton *)sender {
    [self.window endSheet:sender.window returnCode:NSModalResponseCancel];
}
- (void)saveWords:(NSButton *)sender {
    NSInteger index=sender.tag;
    NSString *error=nil;
    NSArray *words=mergedHotwords(entries,wordInput.string,index,&error);
    if (!words) {
        wordMessage.textColor=NSColor.systemRedColor;
        wordMessage.stringValue=error;
        [sender.window makeFirstResponder:wordInput];
        return;
    }
    NSInteger selected=index>=0?index:(NSInteger)entries.count;
    NSUInteger added=words.count-entries.count;
    [prefs() setObject:words forKey:PrefHotwords];
    [self reloadRules];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:selected] byExtendingSelection:NO];
    [table scrollRowToVisible:selected];
    if ([prefs() boolForKey:PrefBoost] && added)
        dictionaryHint.stringValue=[NSString stringWithFormat:FQL(@"已添加 %lu 条热词，下一次听写生效。"),(unsigned long)added];
    [self.window endSheet:sender.window returnCode:NSModalResponseOK];
}
- (void)editWord:(id)sender {
    BOOL adding=sender!=table && [sender tag]==1;
    if (!adding && table.selectedRow<0) return;
    [self showWordEditor:adding?@"":entries[table.selectedRow] index:adding?-1:table.selectedRow];
}
#ifdef XASR_NATIVE
- (void)backupDictionary:(id)sender {
    NSDictionary *backup=dictionaryData(savedHotwords(),self.rules);
    NSData *data=[NSJSONSerialization dataWithJSONObject:backup options:NSJSONWritingPrettyPrinted error:nil];
    NSString *error=nil;
    if (!decodeDictionary(data,&error)) {
        dictionaryHint.stringValue=error; return;
    }
    NSSavePanel *panel=NSSavePanel.savePanel;
    panel.allowedContentTypes=@[UTTypeJSON];
    panel.nameFieldStringValue=FQL(@"FlashQuill 个人词典.json");
    panel.message=FQL(@"备份个人热词和纠错规则，文件以明文保存。");
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse answer) {
        if (answer!=NSModalResponseOK) return;
        self->dictionaryHint.stringValue=[data writeToURL:panel.URL options:NSDataWritingAtomic error:nil]
            ? FQL(@"已备份个人热词和纠错规则。") : FQL(@"无法保存，请检查文件位置和写入权限。");
    }];
}
- (void)restoreDictionary:(id)sender {
    NSOpenPanel *panel=NSOpenPanel.openPanel;
    panel.allowedContentTypes=@[UTTypeJSON]; panel.prompt=FQL(@"预览");
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse answer) {
        if (answer!=NSModalResponseOK) return;
        NSNumber *size=nil, *regular=nil;
        [panel.URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        [panel.URL getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
        NSData *data=regular.boolValue && size && size.unsignedLongLongValue<=backupLimit
            ? [NSData dataWithContentsOfURL:panel.URL] : nil;
        NSString *error=nil;
        NSDictionary *backup=decodeDictionary(data,&error);
        if (!backup) { self->dictionaryHint.stringValue=error; return; }
        NSArray *words=backup[@"hotwords"], *rules=backup[@"corrections"];
        NSAlert *alert=[NSAlert new];
        alert.messageText=FQL(@"用备份替换当前个人词典？");
        alert.informativeText=[NSString stringWithFormat:
            FQL(@"个人热词从 %lu 条变为 %lu 条，纠错规则从 %lu 条变为 %lu 条。旧内容会被覆盖，内置词库和设置保持不变。"),
            (unsigned long)savedHotwords().count,(unsigned long)words.count,
            (unsigned long)self.rules.count,(unsigned long)rules.count];
        [alert addButtonWithTitle:FQL(@"取消")];
        [alert addButtonWithTitle:FQL(@"替换并恢复")].hasDestructiveAction=YES;
        [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
            if (result!=NSAlertSecondButtonReturn) return;
            [prefs() setObject:words forKey:PrefHotwords];
            [prefs() setObject:rules forKey:PrefRules];
            [self->table deselectAll:nil];
            [self reloadRules];
            self->dictionaryHint.stringValue=FQL(@"已恢复个人词典，下一次听写生效。");
        }];
    }];
}
#endif
- (void)importWords:(id)sender {
    NSOpenPanel *open=[NSOpenPanel openPanel];
    open.allowedContentTypes=@[UTTypePlainText]; open.allowsMultipleSelection=NO;
    open.prompt=FQL(@"预览");
    [open beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse answer) {
        if (answer!=NSModalResponseOK) return;
        NSNumber *size=nil;
        [open.URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        NSString *content=nil;
        if (size && size.unsignedLongLongValue<=128*1024)
            content=[NSString stringWithContentsOfURL:open.URL encoding:NSUTF8StringEncoding error:nil];
        if (!content.length) {
            self->dictionaryHint.stringValue=FQL(@"请使用非空的 UTF-8 文本文件，最大 128 KB。"); return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->current==DictionaryPage && !self->rulesPage && self.window.visible)
                [self showWordEditor:content index:-1];
        });
    }];
}
- (void)editRule:(id)sender {
    NSInteger i=sender!=table && [sender tag]==1 ? -1 : table.selectedRow;
    if(i<0 && sender==table) return;
    NSMutableArray *rules=[self.rules mutableCopy];
    NSAlert *alert=[NSAlert new]; alert.messageText=i<0?FQL(@"添加纠错规则"):FQL(@"编辑纠错规则");
    alert.informativeText=FQL(@"例如，将「扣得克斯」替换为「Codex」。");
    Canvas *panel=[[Canvas alloc] initWithFrame:NSMakeRect(0,0,312,112)];
    NSMutableArray<NSTextField *> *fields=[NSMutableArray array];
    for(int j=0;j<2;j++) {
        NSTextField *f=[[NSTextField alloc] initWithFrame:NSMakeRect(0,j*40,312,32)];
        f.placeholderString=j?FQL(@"替换为"):FQL(@"识别结果");
        f.bezelStyle=NSTextFieldRoundedBezel; f.controlSize=NSControlSizeLarge;
        if(i>=0) f.stringValue=rules[i][j];
        [fields addObject:f]; [panel addSubview:f];
    }
    NSTextField *error=label(panel,@"",NSMakeRect(0,84,312,22),12,NSFontWeightRegular);
    error.textColor=NSColor.systemRedColor;
    alert.accessoryView=panel;
    [alert addButtonWithTitle:FQL(@"保存")].bezelColor=accent(); [alert addButtonWithTitle:FQL(@"取消")];
    alert.window.initialFirstResponder=fields[0]; fields[0].nextKeyView=fields[1];
    while ([alert runModal]==NSAlertFirstButtonReturn) {
        NSCharacterSet *ws=NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *from=[fields[0].stringValue stringByTrimmingCharactersInSet:ws];
        NSString *to=[fields[1].stringValue stringByTrimmingCharactersInSet:ws];
        if (!from.length || !to.length || [from isEqual:to]) { error.stringValue=FQL(@"请填写两项不同的内容"); continue; }
        if (from.length>128 || to.length>128) { error.stringValue=FQL(@"每项最多 128 个字符"); continue; }
        NSInteger found=NSNotFound;
        for (NSUInteger j=0;j<rules.count;j++) if ([rules[j][0] isEqual:from]) { found=j; break; }
        if (found!=NSNotFound && found!=i) { error.stringValue=FQL(@"这条识别结果已有规则，请编辑原规则"); continue; }
        if (i<0) [rules addObject:@[from,to]]; else rules[i]=@[from,to];
        [prefs() setObject:rules forKey:PrefRules]; [self reloadRules];
        NSInteger saved=i<0?rules.count-1:i;
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:saved] byExtendingSelection:NO];
        [table scrollRowToVisible:saved]; break;
    }
}
- (void)aboutPage {
    logo(body,NSMakeRect(213,78,82,82));
#ifdef XASR_NATIVE
    NSString *name=FQL(@"FlashQuill 闪羽");
#else
    NSString *name=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"XASR";
#endif
    label(body,name,NSMakeRect(0,172,pageWidth,32),22,NSFontWeightBold).alignment=NSTextAlignmentCenter;
    NSString *version=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: FQL(@"开发版");
    NSTextField *versionLabel=label(body,[FQL(@"版本 ") stringByAppendingString:version],NSMakeRect(0,204,pageWidth,22),13,NSFontWeightRegular);
    versionLabel.alignment=NSTextAlignmentCenter; versionLabel.textColor=muted();
#ifdef XASR_NATIVE
    NSString *timing=FQL(@"离线 CPU 模式，关闭热词。398 条 5–10 秒录音的识别耗时中位数为 29.58 毫秒，不含录音和文本填入时间。");
    NSArray *details=@[
        @[@"bolt.fill",FQL(@"极速语音识别"),FQL(@"5–10 秒语音，约 30 毫秒完成识别"),
          FQL(@"针对 Apple Silicon 优化，支持中英混说和自动标点")],
        @[@"leaf",FQL(@"极致轻量"),FQL(@"本地模型小巧，资源占用低，适合常驻后台")],
        @[@"lock",FQL(@"离线与隐私"),FQL(@"全程离线识别，不上传音频，不保存录音或转录历史")]
    ];
#else
    NSString *model=FQL(@"X-ASR 离线识别");
    if (isDual && [prefs() boolForKey:PrefLive]) model=FQL(@"X-ASR Streaming 160 ms  ·  X-ASR 离线校正");
    NSArray *details=@[
        @[@"waveform",FQL(@"识别模型"),model],
        @[@"lock",FQL(@"本地处理"),FQL(@"不上传音频，不保存录音或转录历史")],
        @[@"clipboard",FQL(@"剪贴板"),FQL(@"无法填入时会复制全文，剪贴板工具可能留存副本")]
    ];
#endif
    CGFloat height=2;
    for (NSArray *entry in details) height+=72+20*(entry.count-3);
    Canvas *panel=card(body,246,height);
    CGFloat y=1;
    for (NSArray<NSString *> *entry in details) {
        if (y>1) divider(panel,y);
        CGFloat h=72+20*(entry.count-3);
        NSImageView *glyph=[NSImageView imageViewWithImage:symbol(entry[0],16)];
        glyph.frame=NSMakeRect(18,y+h/2-10,21,21); glyph.contentTintColor=accent();
        [panel addSubview:glyph];
        label(panel,entry[1],NSMakeRect(51,y+15,440,21),14,NSFontWeightMedium);
        for (NSUInteger line=2;line<entry.count;line++) {
            NSTextField *text=label(panel,entry[line],NSMakeRect(51,y+37+20*(line-2),440,20),12.5,NSFontWeightRegular);
            text.maximumNumberOfLines=1;
#ifdef XASR_NATIVE
            NSRange value=[entry[line] rangeOfString:FQL(@"30 毫秒")];
            if (value.location!=NSNotFound) {
                NSMutableAttributedString *copy=[text.attributedStringValue mutableCopy];
                [copy addAttributes:@{NSFontAttributeName:font(12.5,NSFontWeightSemibold),
                    NSForegroundColorAttributeName:ink()} range:value];
                text.attributedStringValue=copy;
                text.toolTip=timing;
                [text setAccessibilityHelp:timing];
            }
#endif
        }
        y+=h;
    }
}
- (void)updateTrusted:(BOOL)trusted microphone:(AVAuthorizationStatus)status
              testing:(BOOL)testing result:(NSString *)message
               state:(uint8_t)state pending:(BOOL)pending {
    active=state!=Idle; keyTesting=testing;
    BOOL ready=status==AVAuthorizationStatusAuthorized;
    BOOL unknown=status==AVAuthorizationStatusNotDetermined;
    mic.approved=ready;
    access.approved=trusted;
    mic.title=ready?FQL(@"已允许"):unknown?FQL(@"允许麦克风"):FQL(@"打开设置");
    micStatus.stringValue=ready?FQL(@"在本机识别语音，不上传录音"):FQL(@"允许后可使用麦克风听写");
    mic.enabled=!active&&!testing&&!ready;
    accessStatus.stringValue=trusted?FQL(@"快捷键和自动填入已启用"):FQL(@"需允许控制整台 Mac 和所有 App");
    access.title=trusted?FQL(@"已允许"):FQL(@"开启跨应用…");
    access.enabled=!active&&!testing&&!trusted;
#ifdef XASR_NATIVE
    shortcut.enabled=!active&&!testing;
    test.title=testing?FQL(@"结束测试"):FQL(@"测试快捷键");
#else
    test.title=testing?FQL(@"结束测试"):FQL(@"测试右 ⌥");
#endif
    test.enabled=!active&&(trusted||testing);
    if (testing) shortcutHint.stringValue=message ?: FQL(@"请按下再松开快捷键，测试不会录音");
    else if (!trusted && !ready) shortcutHint.stringValue=FQL(@"允许麦克风并开启跨应用填入后，即可用快捷键听写");
#ifdef XASR_NATIVE
    else if (!trusted) shortcutHint.stringValue=FQL(@"开启跨应用填入后即可用快捷键听写");
#else
    else if (!trusted) shortcutHint.stringValue=FQL(@"快捷键需要开启跨应用填入，当前可从菜单录音复制");
#endif
    else if (!ready) shortcutHint.stringValue=FQL(@"允许麦克风后即可听写，快捷键测试不会录音");
    else shortcutHint.stringValue=message ?: FQL(@"在其他应用的输入框里直接听写，无需切换输入法");
#ifdef XASR_NATIVE
    shortcutHint.hidden=trusted && ready && !testing && !message.length;
    shortcut.toolTip=shortcutHint.hidden ? shortcutHint.stringValue : nil;
#endif
    record.title=pending?FQL(@"重试复制"):state==Finishing?FQL(@"正在识别…"):active?FQL(@"结束录音"):ready?FQL(@"开始录音"):mic.title;
    record.enabled=!testing&&state!=Finishing&&!testQueue;
    cancel.title=pending?FQL(@"丢弃"):FQL(@"取消录音"); cancel.hidden=!pending&&!active;
    meterButton.enabled=!active&&!testing;
    device.enabled=!active&&!testing&&!testQueue;
    audioHint.stringValue=pending?FQL(@"复制失败，请重试或丢弃上次结果"):testQueue?FQL(@"正在检测音量，不会识别或复制文字"):
        active?FQL(@"正在听写，结束后请核对原输入框或剪贴板"):FQL(@"从这里录音会将转录结果复制到剪贴板，替换原有内容。");
    [self refreshLogin];
}
@end
