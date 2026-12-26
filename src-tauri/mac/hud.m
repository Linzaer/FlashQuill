#import "bridge.h"
#import <QuartzCore/QuartzCore.h>

@interface VoicePanel : NSPanel @end
@implementation VoicePanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface VoiceView : NSView {
@public
    CGFloat history[17];
    CALayer *bars[17];
}
@property(copy) NSString *message;
@property(copy) NSString *clockText;
@property(copy) NSString *microphone;
@property BOOL controls;
@end

@implementation VoiceView
// The compositor keeps interpolating while an editor acknowledges a paste.
// Neither the shell nor the buttons need to be redrawn for each audio frame.
- (void)resetBars {
    self.wantsLayer = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int i=0; i<17; ++i) {
        if (!bars[i]) {
            CALayer *bar = bars[i] = [CALayer layer];
            bar.cornerRadius = 1.5;
            bar.backgroundColor = [NSColor colorWithWhite:.98 alpha:.77+.23*sin(M_PI*i/16)].CGColor;
            [self.layer addSublayer:bar];
        }
        [bars[i] removeAllAnimations];
        bars[i].hidden = YES;
        bars[i].bounds = CGRectMake(0,0,3,3);
    }
    [CATransaction commit];
}
- (void)animateBars:(BOOL)reduce {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int i=0; i<17; i++) {
        CGFloat env = .38 + .62*sin(M_PI*i/16);
        CGFloat h = 3 + 22*env*history[i];
        CALayer *bar = bars[i];
        bar.hidden = NO;
        // Press and latch share the same centered waveform. The clock fits
        // inside the existing shell, without another window resize.
        CGFloat spacing = self.clockText ? 3.25 : 5;
        bar.position = CGPointMake(47.5+spacing*i,20);
        bar.transform = CATransform3DMakeScale(self.clockText ? .72 : 1,1,1);
        if (fabs(bar.bounds.size.height-h)<.12) continue;
        CGFloat from = (bar.presentationLayer ?: bar).bounds.size.height;
        bar.bounds = CGRectMake(0,0,3,h);
        if (!reduce) {
            CABasicAnimation *ease = [CABasicAnimation animationWithKeyPath:@"bounds.size.height"];
            ease.fromValue = @(from);
            ease.toValue = @(h);
            ease.duration = from < h ? .085 : .15;
            ease.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            [bar addAnimation:ease forKey:@"voice"];
        }
    }
    [CATransaction commit];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)mouseDown:(NSEvent *)event {
    if (!self.controls) return;
    CGFloat x = [self convertPoint:event.locationInWindow fromView:nil].x;
    if (x < 38) handleAction(Cancel);
    if (x > NSWidth(self.bounds)-38) { targetStopClick(); handleAction(Stop); }
}
- (void)drawRect:(NSRect)dirty {
    CGFloat w = NSWidth(self.bounds);
    NSBezierPath *shell = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, .5, .5)
                                                         xRadius:20 yRadius:20];
    [[NSColor colorWithRed:.082 green:.082 blue:.094 alpha:1] setFill];
    [shell fill];
    [[NSColor colorWithWhite:1 alpha:.21] setStroke];
    shell.lineWidth = 1.0 / self.window.backingScaleFactor;
    [shell stroke];
    NSDictionary *attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName: NSColor.whiteColor};
    if (self.message) {
        NSSize size = [self.message sizeWithAttributes:attrs];
        [self.message drawAtPoint:NSMakePoint((w-size.width)/2, (40-size.height)/2) withAttributes:attrs];
        return;
    }
    if (self.controls) {
        for (int i = 0; i < 2; i++) {
            NSRect r = NSMakeRect(i ? w-32 : 6, 7, 26, 26);
            [[NSColor colorWithWhite:1 alpha:i ? .96 : .13] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:r] fill];
            NSImage *icon = [NSImage imageWithSystemSymbolName:i ? @"checkmark" : @"xmark" accessibilityDescription:nil];
            [NSGraphicsContext saveGraphicsState];
            NSRect dst = NSInsetRect(r,6,6);
            NSImage *tinted = [NSImage imageWithSize:dst.size flipped:NO drawingHandler:^BOOL(NSRect bounds){
                [icon drawInRect:bounds];
                [(i ? NSColor.blackColor : NSColor.whiteColor) set];
                NSRectFillUsingOperation(bounds, NSCompositingOperationSourceIn);
                return YES;
            }];
            [tinted drawInRect:dst];
            [NSGraphicsContext restoreGraphicsState];
        }
    }

    if (self.microphone) {
        NSSize size=[self.microphone sizeWithAttributes:attrs];
        [self.microphone drawAtPoint:NSMakePoint((w-size.width)/2,(40-size.height)/2) withAttributes:attrs];
    } else if (self.clockText) {
        [self.clockText drawAtPoint:NSMakePoint(105, 12) withAttributes:@{
            NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName:[self.clockText hasPrefix:@"−"] ? NSColor.systemOrangeColor : NSColor.whiteColor}];
    }
}
@end

static VoicePanel *panel;
static VoiceView *view;
static NSScreen *screen;
static NSUInteger version;
static CGFloat peak;
static BOOL reduced;
static int clockSecond;
static BOOL offscreen;
static BOOL closing, recordingHUD;
static CALayer *aperture;
static const CGFloat recordingWidth = 176;

// One Core Animation transaction controls the round ends and opacity. The
// transparent carrier window never changes size during a recording.
static void transition(BOOL opening) {
    CALayer *root = view.layer;
    CGFloat width = NSWidth(view.bounds);
    CGFloat collapsed = MIN(40,width);
    CGFloat from = opening ? collapsed : width;
    float alpha = opening ? 0 : 1;
    if (aperture && aperture.presentationLayer) {
        from = aperture.presentationLayer.bounds.size.width;
        alpha = aperture.presentationLayer.opacity;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!aperture) {
        aperture = [CALayer layer];
        aperture.backgroundColor = NSColor.blackColor.CGColor;
        aperture.cornerRadius = 20;
        root.mask = aperture;
    }
    [aperture removeAllAnimations];
    aperture.position = CGPointMake(width/2,20);
    aperture.bounds = CGRectMake(0,0,opening ? width : collapsed,40);
    aperture.opacity = opening ? 1 : 0;
    if (!reduced) {
        CABasicAnimation *stretch = [CABasicAnimation animationWithKeyPath:@"bounds.size.width"];
        stretch.fromValue = @(from);
        stretch.toValue = @(aperture.bounds.size.width);
        stretch.duration = opening ? .185 : .145;
        stretch.timingFunction = opening ?
            [CAMediaTimingFunction functionWithControlPoints:.18 :.78 :.26 :1] :
            [CAMediaTimingFunction functionWithControlPoints:.4 :0 :.38 :1];
        [aperture addAnimation:stretch forKey:@"width"];
        CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fade.values = opening ? @[@(alpha),@1,@1] : @[@(alpha),@(alpha*.9),@0];
        fade.keyTimes = opening ? @[@0,@.38,@1] : @[@0,@.54,@1];
        fade.duration = stretch.duration;
        [aperture addAnimation:fade forKey:@"visibility"];
    }
    [CATransaction commit];
}

void hudTestStart(void) {
    offscreen = YES;
    hudStart();
}

static void present(CGFloat width) {
    if (!panel) {
        panel = [[VoicePanel alloc] initWithContentRect:NSMakeRect(0,0,width,40)
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        panel.opaque = NO;
        panel.animationBehavior = NSWindowAnimationBehaviorNone;
        panel.backgroundColor = NSColor.clearColor;
        panel.level = NSStatusWindowLevel;
        panel.hasShadow = NO;
        panel.hidesOnDeactivate = NO;
        panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
            NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
        panel.contentView = view;
    }
    if (!screen || ![NSScreen.screens containsObject:screen]) {
        screen = NSScreen.mainScreen;
        for (NSScreen *s in NSScreen.screens)
            if (NSPointInRect(NSEvent.mouseLocation, s.frame)) screen = s;
    }
    NSRect safe = screen.visibleFrame;
    NSRect frame = NSMakeRect(round(NSMidX(safe)-width/2),NSMinY(safe)+24,width,40);
    if (!NSEqualRects(frame, panel.frame)) [panel setFrame:frame display:NO];
    panel.ignoresMouseEvents = !view.controls;
    view.needsDisplay = YES;
}

void hudStart(void) {
    ++version;
    closing = NO;
    recordingHUD = YES;
    if (!view) view = [VoiceView new];
    [view resetBars];
    reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    clockSecond = -1;
    memset(view->history, 0, sizeof(view->history));
    screen = nil;
    peak = 0;
    view.controls = NO;
    view.clockText = nil;
    view.microphone = nil;
    view.message = nil;
    present(recordingWidth);
    [view animateBars:reduced];
    transition(YES);
    [view displayIfNeeded];
    if (!offscreen && !panel.visible) [panel orderFrontRegardless];
    // Submit before focus queries or the first AX edit occupy the main thread.
    [CATransaction flush];
}

// Keep cancel/stop clickable while the device queue is being rebuilt.
void hudMicrophone(NSString *notice) {
    if (!recordingHUD) return;
    NSUInteger token=version;
    view.microphone=notice;
    for (int i=0;i<17;i++) view->bars[i].hidden=YES;
    view.needsDisplay=YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (version!=token || view.microphone!=notice || !recordingHUD) return;
        view.microphone=nil;
        [view animateBars:reduced];
        view.needsDisplay=YES;
    });
}

void hudUpdate(double level, double elapsed, BOOL latched) {
    if (!recordingHUD) return;
    int seconds = (int)elapsed;
    int tick = seconds < 15 ? 0 : seconds;
    if (view.message || view.controls != latched || tick != clockSecond) {
        view.message = nil;
        view.controls = latched;
        clockSecond = tick;
        view.clockText = seconds >= 570 ? [NSString stringWithFormat:@"−%02ds", MAX(0, 600-seconds)] :
            seconds >= 15 ? [NSString stringWithFormat:@"%02d:%02d",seconds/60,seconds%60] : nil;
        panel.ignoresMouseEvents = !latched;
        view.needsDisplay = YES;
    }
    if (view.microphone) return;
    CGFloat x = fmin(1, fmax(0, (20*log10(fmax(level,1e-6))+54)/40));
    peak += (x-peak)*(x > peak ? .68 : .21);
    memmove(view->history,view->history+1,16*sizeof(CGFloat));
    view->history[16] = peak;
    [view animateBars:reduced];
    if (offscreen) {
        NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    }
}

static void finishHide(void) {
    [panel orderOut:nil];
    view.layer.mask = nil;
    aperture = nil;
    closing = NO;
    screen = nil;
}

void hudHide(void) {
    if (closing) return;
    NSUInteger token = ++version;
    recordingHUD = NO;
    panel.ignoresMouseEvents = YES;
    if (!aperture || reduced) { finishHide(); return; }
    closing = YES;
    transition(NO);
    [CATransaction flush];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 155*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
        if (token == version && closing) finishHide();
    });
}

void hudMessage(NSString *message, double duration) {
    NSUInteger token = ++version;
    if (closing) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 155*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
            if (version != token) return;
            finishHide();
            hudMessage(message,duration);
        });
        return;
    }
    recordingHUD = NO;
    view.layer.mask = nil;
    aperture = nil;
    if (!view) view = [VoiceView new];
    view.controls = NO;
    for (int i=0; i<17; ++i) view->bars[i].hidden = YES;
    view.message = message;
    CGFloat width = [message sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]}].width;
    present(ceil(width)+38);
    if (!offscreen && !panel.visible) [panel orderFrontRegardless];
    if (duration > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, duration*NSEC_PER_SEC),
        dispatch_get_main_queue(), ^{ if (version == token) hudHide(); });
}
