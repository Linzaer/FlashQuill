// Package the approved full-bleed artwork as a macOS icon. Keep the master
// out of the app and rasterize every scale from the same source.
#import <AppKit/AppKit.h>

static NSData *iconPNG(NSImage *art, NSInteger pixels) {
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:pixels pixelsHigh:pixels bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
        bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *context=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!context) return nil;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=context;
    context.imageInterpolation=NSImageInterpolationHigh;
    NSRect canvas=NSMakeRect(0,0,pixels,pixels);
    CGFloat margin=round(pixels*.09765625);
    NSRect tile=NSInsetRect(canvas,margin,margin);
    CGFloat radius=tile.size.width*.225;
    NSBezierPath *mask=[NSBezierPath bezierPathWithRoundedRect:tile xRadius:radius yRadius:radius];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow=[NSShadow new];
    shadow.shadowBlurRadius=pixels*.028;
    shadow.shadowOffset=NSMakeSize(0,-pixels*.016);
    shadow.shadowColor=[NSColor colorWithWhite:0 alpha:.21];
    [shadow set];
    [NSColor.whiteColor setFill];
    [mask fill];
    [NSGraphicsContext restoreGraphicsState];
    [mask addClip];
    [art drawInRect:tile];
    [[NSColor colorWithWhite:0 alpha:.08] setStroke];
    mask.lineWidth=MAX(1,pixels*.003);
    [mask stroke];
    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc!=3) return 1;
    NSImage *master=[[NSImage alloc] initWithContentsOfFile:@(argv[1])];
    if (!master.valid || master.size.width!=master.size.height) return 2;
    for (NSNumber *n in @[@16,@32,@128,@256,@512]) {
        for (int scale=1; scale<=2; ++scale) {
            NSString *name=[NSString stringWithFormat:@"icon_%@x%@%@.png",n,n,scale==2?@"@2x":@""];
            NSString *path=[@(argv[2]) stringByAppendingPathComponent:name];
            if (![iconPNG(master,n.integerValue*scale) writeToFile:path atomically:YES]) return 3;
        }
    }
    return 0;
} }
