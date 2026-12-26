#import "localization.h"
// Before binding, some hosts first publish the window or the page itself.
// Never rebind an editor that was already identified.
static BOOL transientFocus(AXError code) {
    return code==kAXErrorNoValue || code==kAXErrorCannotComplete;
}

static BOOL placeholderFocus(AXUIElementRef element) {
    if (!element || !useEditMenu) return NO;
    NSString *role=attribute(element,kAXRoleAttribute);
    if ([role isEqual:@"AXWindow"]) return YES;
    return [role isEqual:@"AXWebArea"] && ![attribute(element,CFSTR("AXEditable")) boolValue] &&
        selection(element).location==NSNotFound && !canSet(element,kAXSelectedTextAttribute);
}

static id browserWindow(void) {
    if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid) return nil;
    AXUIElementRef app=AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app,.05);
    id window=attribute(app,kAXFocusedWindowAttribute);
    CFRelease(app);
    if (!window || CFGetTypeID((__bridge CFTypeRef)window)!=AXUIElementGetTypeID()) return nil;
    AXUIElementRef w=(__bridge AXUIElementRef)window;
    pid_t owner=0;
    if (AXUIElementGetPid(w,&owner) || owner!=pid ||
        ![attribute(w,kAXSubroleAttribute) isEqual:@"AXStandardWindow"] ||
        [attribute(w,CFSTR("AXSheets")) count]) return nil;
    return window;
}

static BOOL waitForBrowser(NSRunningApplication *front) {
    id window=browserWindow();
    if (!window || !uninterrupted(initialActivity,activity())) return NO;
    prepareBrowser(front);
    const double until=NSProcessInfo.processInfo.systemUptime+2.6;
    focusRetry=[NSTimer timerWithTimeInterval:.08 repeats:YES block:^(NSTimer *timer){
        if (timer!=focusRetry) return;
        sensitive |= IsSecureEventInputEnabled();
        if (sensitive || !checkPermission(NO) || !uninterrupted(initialActivity,activity()) ||
            ![window isEqual:browserWindow()]) { targetChanged(); return; }
        if (NSProcessInfo.processInfo.systemUptime>until) {
            invalidate(FQL(@"原应用尚未返回焦点"));
            return;
        }
        AXError status;
        target=readFocus(pid,&status);
        if (!target) {
            if (!transientFocus(status)) invalidate(focusFailure(status));
            return;
        }
        sensitive |= secure(target);
        if (sensitive) { invalidate(FQL(@"安全输入")); return; }
        if (placeholderFocus(target)) {
            CFRelease(target);
            target=NULL;
            return;
        }
        NSString *draft=waitingDraft;
        stopFocusRetry();
        if (![attribute(target,kAXFocusedAttribute) isEqual:@YES] ||
            ![window isEqual:attribute(target,kAXWindowAttribute)]) { targetChanged(); return; }
        bindEditor(front.bundleIdentifier.lowercaseString);
        // Never delete a pre-existing selection on the delayed path.
        if (reason || origin.length || ![window isEqual:browserWindow()] ||
            !uninterrupted(initialActivity,activity())) { targetChanged(); return; }
        if (draft.length) targetPreview(draft,waitingCommitted);
    }];
    [NSRunLoop.mainRunLoop addTimer:focusRetry forMode:NSRunLoopCommonModes];
    return YES;
}
