// Render the same layer tree without opening a visible window.
#import "hud.m"
void handleAction(uint8_t action) {}
void targetStopClick(void) {}
int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    hudTestStart();
    NSRect frame = panel.frame;
    assert(frame.size.width == 176 && view.layer.mask == aperture);
    if (!reduced) {
        CABasicAnimation *open = (id)[aperture animationForKey:@"width"];
        assert(open.fromValue && [open.fromValue doubleValue]==40 &&
            [open.toValue doubleValue]==176 && open.duration>0 && open.duration<.2);
    }
    hudUpdate(.1,0,NO);
    assert(NSEqualRects(frame,panel.frame) && panel.ignoresMouseEvents);
    hudUpdate(.1,.08,YES);
    assert(NSEqualRects(frame,panel.frame) && !panel.ignoresMouseEvents);
    for (int i=0; i<25; i++) {
        double a = .32+.28*sin(i*.63)+.19*cos(i*1.24);
        hudUpdate(pow(10,(40*a-54)/20),19+i*.02,YES);
    }
    [CATransaction flush];
    [view displayIfNeeded];
    assert(NSEqualRects(frame,panel.frame) && view.clockText);
    assert(view.layer && view.layer.sublayers.count>=17);
    for(int i=0;i<17;i++){
        CALayer *bar=view->bars[i];
        assert(bar.superlayer==view.layer && !bar.hidden);
        assert(bar.bounds.size.height>=3 && bar.bounds.size.height<=25);
    }
    if (argc==2) {
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:528 pixelsHigh:120 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        CGContextRef ctx=NSGraphicsContext.currentContext.CGContext;
        CGContextScaleCTM(ctx,3,3);
        [view drawRect:view.bounds];
        for(CALayer *bar in view.layer.sublayers) {
            CGContextSaveGState(ctx);
            CGContextTranslateCTM(ctx,bar.frame.origin.x,bar.frame.origin.y);
            CGContextScaleCTM(ctx,bar.transform.m11,1);
            [bar renderInContext:ctx];
            CGContextRestoreGState(ctx);
        }
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES];
    }
    hudHide();
    assert(panel.ignoresMouseEvents);
    if (!reduced) {
        CABasicAnimation *close = (id)[aperture animationForKey:@"width"];
        assert(closing && [close.toValue doubleValue]==40 && close.duration<.16);
    }
    hudStart();
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.22]];
    assert(aperture && recordingHUD && !closing);
    hudMicrophone(@"正在重连");
    hudUpdate(0,20,YES);
    assert(view.microphone.length && view.controls && !panel.ignoresMouseEvents && recordingHUD);
    for (int i=0;i<17;i++) assert(view->bars[i].hidden);
    hudHide();
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.22]];
    assert(!aperture && !closing && !recordingHUD);
    hudMessage(@"正在识别…",0);
    for(int i=0;i<17;i++)assert(view->bars[i].hidden);
    hudHide();
    puts("PASS fixed wave frame, expand, collapse, rapid reopen and teardown");
} }
