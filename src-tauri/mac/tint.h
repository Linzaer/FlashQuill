// Only tint verified, provisional text. Never change the target's rich text,
// paste formatting, draw guessed character positions or intercept a click.
#import <QuartzCore/QuartzCore.h>

static NSPanel *shade;
static AXUIElementRef shadeLeaf;
static CGRect shadeAnchor;
static NSRange shadeEnd;
static NSTimer *shadeWatch;

static BOOL geometry(id value, AXValueType type, void *out) {
    return value && CFGetTypeID((__bridge CFTypeRef)value)==AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)value,type,out);
}

static CGRect textBox(AXUIElementRef field, NSRange range) {
    CFRange r = CFRangeMake(range.location,range.length);
    AXValueRef key = AXValueCreate(kAXValueCFRangeType,&r);
    CFTypeRef value = NULL;
    AXUIElementCopyParameterizedAttributeValue(field,kAXBoundsForRangeParameterizedAttribute,key,&value);
    CFRelease(key);
    CGRect box;
    if (!geometry(CFBridgingRelease(value),kAXValueCGRectType,&box) ||
        !isfinite(box.origin.x+box.origin.y+box.size.width+box.size.height) ||
        CGRectIsEmpty(box)) return CGRectNull;
    return box;
}

// A Chromium contenteditable can have an empty bounds result on its root.
// Only descend a unique text chain and verify offsets before using a leaf.
static id tintSource(AXUIElementRef field, NSRange span, NSString *text) {
    id node = (__bridge id)field;
    for (int depth=0; node && depth<6; depth++) {
        AXUIElementRef el = (__bridge AXUIElementRef)node;
        if ((!depth || matches(el,span,text)) &&
            !CGRectIsNull(textBox(el,NSMakeRange(span.location,1)))) return node;
        NSArray *children = attribute(el,kAXChildrenAttribute);
        if (children.count!=1) break;
        node = children.firstObject;
    }
    return nil;
}

// Query actual line fragments. A multi-line bounding box would also dim
// committed words at the beginning of the first line.
static NSArray<NSValue *> *tintLines(AXUIElementRef leaf, NSRange range, CGRect clip) {
    NSMutableArray *lines = [NSMutableArray array];
    NSUInteger end = NSMaxRange(range);
    for (NSUInteger start=range.location; start<end;) {
        CGRect first = textBox(leaf,NSMakeRange(start,1));
        if (CGRectIsNull(first) || first.size.height>80 || lines.count>=10) return nil;
        CGRect rest = textBox(leaf,NSMakeRange(start,end-start));
        if (CGRectIsNull(rest)) return nil;
        NSUInteger lo=start+1, hi=end;
        CGRect line=first;
        if (rest.size.height<=first.size.height+3) { lo=end; line=rest; }
        while (lo<hi) {
            NSUInteger mid=lo+(hi-lo+1)/2;
            CGRect candidate = textBox(leaf,NSMakeRange(start,mid-start));
            if (CGRectIsNull(candidate)) return nil;
            if (candidate.size.height<=first.size.height+3) { lo=mid; line=candidate; }
            else hi=mid-1;
        }
        CGRect visible = CGRectIntersection(clip,line);
        if (!CGRectIsEmpty(visible)) [lines addObject:[NSValue valueWithRect:visible]];
        start=lo;
    }
    return lines;
}

static void clearShade(void) {
    [shadeWatch invalidate];
    shadeWatch=nil;
    if (shadeLeaf) { CFRelease(shadeLeaf); shadeLeaf=NULL; }
    [shade orderOut:nil];
}

static void tintDraft(NSUInteger confirmed) {
    if (!tracking || reason || !target || confirmed>=written.length ||
        !NSEqualRanges(selection(target),NSMakeRange(origin.location+written.length,0))) {
        clearShade();
        return;
    }
    CGRect clip;
    if (!geometry(attribute(target,kAXPositionAttribute),kAXValueCGPointType,&clip.origin) ||
        !geometry(attribute(target,kAXSizeAttribute),kAXValueCGSizeType,&clip.size) ||
        CGRectIsEmpty(clip) || clip.size.width>5000 || clip.size.height>3000) { clearShade(); return; }
    NSRange span=NSMakeRange(origin.location+confirmed,written.length-confirmed);
    NSString *draft=[written substringFromIndex:confirmed];
    id node=tintSource(target,span,draft);
    if (!node) { clearShade(); return; }
    AXUIElementRef el=(__bridge AXUIElementRef)node;
    NSArray *lines=tintLines(el,span,clip);
    if (!lines.count) { clearShade(); return; }
    NSRange anchor=NSMakeRange(NSMaxRange(span)-1,1);
    CGRect end=textBox(el,anchor);
    if (CGRectIsNull(end) || !CGRectIntersectsRect(end,clip)) { clearShade(); return; }
    if (!shade) {
        shade=[[NSPanel alloc] initWithContentRect:NSZeroRect
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:YES];
        shade.opaque=NO;
        shade.backgroundColor=NSColor.clearColor;
        shade.hasShadow=NO;
        shade.ignoresMouseEvents=YES;
        shade.hidesOnDeactivate=NO;
        shade.level=NSFloatingWindowLevel;
        shade.collectionBehavior=NSWindowCollectionBehaviorMoveToActiveSpace|NSWindowCollectionBehaviorFullScreenAuxiliary;
        shade.contentView.wantsLayer=YES;
    }
    CGRect frame=CGRectNull;
    for (NSValue *v in lines) frame=CGRectUnion(frame,v.rectValue);
    CGFloat top=NSMaxY(NSScreen.screens.firstObject.frame);
    [shade setFrame:NSMakeRect(frame.origin.x,top-CGRectGetMaxY(frame),frame.size.width,frame.size.height) display:NO];
    BOOL dark = [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    NSMutableArray *layers=[NSMutableArray array];
    for (NSValue *v in lines) {
        CGRect r=v.rectValue;
        CALayer *layer=[CALayer layer];
        layer.frame=CGRectMake(r.origin.x-frame.origin.x,CGRectGetMaxY(frame)-CGRectGetMaxY(r),r.size.width,r.size.height);
        layer.backgroundColor=[NSColor colorWithWhite:dark?.10:1 alpha:1].CGColor;
        layer.opacity=.40;
        [layers addObject:layer];
    }
    shade.contentView.layer.sublayers=layers;
    [CATransaction commit];
    if (shadeLeaf) CFRelease(shadeLeaf);
    shadeLeaf=(AXUIElementRef)CFRetain(el);
    shadeAnchor=end; shadeEnd=anchor;
    if (!shade.visible) [shade orderFrontRegardless];
    if (!shadeWatch) {
        shadeWatch=[NSTimer timerWithTimeInterval:.12 repeats:YES block:^(NSTimer *timer){
            if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid ||
                !target || !tracking || reason || !shadeLeaf ||
                !NSEqualRanges(selection(target),NSMakeRange(origin.location+written.length,0)) ||
                !CGRectEqualToRect(textBox(shadeLeaf,shadeEnd),shadeAnchor)) clearShade();
        }];
        [NSRunLoop.mainRunLoop addTimer:shadeWatch forMode:NSRunLoopCommonModes];
    }
}
