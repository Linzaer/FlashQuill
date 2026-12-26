// WeChat 4 may expose the Edit menu but no focused element at all. Only
// submit the final text, once. Never guess a control or rewrite a draft.
typedef struct {
    uint32_t keys, left, right, other, scroll;
} Interaction;
static Interaction activity(void) {
    CGEventSourceStateID s=kCGEventSourceStateCombinedSessionState;
    return (Interaction){CGEventSourceCounterForEventType(s,kCGEventKeyDown),
        CGEventSourceCounterForEventType(s,kCGEventLeftMouseDown),
        CGEventSourceCounterForEventType(s,kCGEventRightMouseDown),
        CGEventSourceCounterForEventType(s,kCGEventOtherMouseDown),
        CGEventSourceCounterForEventType(s,kCGEventScrollWheel)};
}
static BOOL uninterrupted(Interaction a, Interaction b) {
    return a.keys==b.keys && a.left==b.left && a.right==b.right &&
           a.other==b.other && a.scroll==b.scroll;
}
static id wechatWindow;
static Interaction initialActivity;

static BOOL wechatCandidate(NSString *bundle, AXError status) {
    return [bundle isEqual:@"com.tencent.xinwechat"] && status==kAXErrorNoValue;
}

// The checkmark click belongs to this HUD, not the host. Discount just that
// one click, never an earlier click in another conversation.
void targetStopClick(void) {
    initialActivity.left++;
}

void targetStopShortcut(void) {
    // The second invocation of a registered combination is a key-down.
    if (activity().keys==initialActivity.keys+1) initialActivity.keys++;
}

static id wechatMainWindow(pid_t process) {
    if (!checkPermission(NO) || IsSecureEventInputEnabled()) return nil;
    NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
    if (process!=front.processIdentifier ||
        ![front.bundleIdentifier.lowercaseString isEqual:@"com.tencent.xinwechat"]) return nil;
    AXUIElementRef app=AXUIElementCreateApplication(process);
    AXUIElementSetMessagingTimeout(app,.12);
    id window=attribute(app,kAXFocusedWindowAttribute);
    BOOL main=window && [window isEqual:attribute(app,kAXMainWindowAttribute)];
    CFRelease(app);
    if (!main || CFGetTypeID((__bridge CFTypeRef)window)!=AXUIElementGetTypeID()) return nil;
    AXUIElementRef w=(__bridge AXUIElementRef)window;
    NSString *title=attribute(w,kAXTitleAttribute);
    pid_t owner=0;
    if (AXUIElementGetPid(w,&owner)!=kAXErrorSuccess || owner!=process ||
        ![attribute(w,kAXSubroleAttribute) isEqual:@"AXStandardWindow"] ||
        ![attribute(w,kAXMainAttribute) boolValue] || [attribute(w,CFSTR("AXSheets")) count] ||
        !title || ![@[@"微信",@"WeChat",@"Weixin"] containsObject:title]) return nil;
    id paste=editAction(process,NO),cut=editAction(process,YES);
    if (!paste || !cut ||
        ![attribute((__bridge AXUIElementRef)paste,kAXEnabledAttribute) boolValue] ||
        ![attribute((__bridge AXUIElementRef)cut,kAXEnabledAttribute) isEqual:@NO]) return nil;
    return window;
}

static BOOL sameWeChatWindow(void) {
    if (!uninterrupted(initialActivity,activity())) return NO;
    AXError status;
    AXUIElementRef field=readFocus(pid,&status);
    if (field) { sensitive |= secure(field); CFRelease(field); return NO; }
    return status==kAXErrorNoValue && [wechatWindow isEqual:wechatMainWindow(pid)] &&
        uninterrupted(initialActivity,activity());
}

// A successful press cannot be verified by reading this editor. Never retry
// or send a key event. Leave a newer clipboard untouched.
static AXError pasteWindowOnce(NSString *text) {
    NSPasteboard *board=NSPasteboard.generalPasteboard;
    NSInteger before=board.changeCount;
    NSArray *saved=snapshot(board);
    if (!saved || !sameTarget() || board.changeCount!=before) {
        clipboardChanged=!saved || board.changeCount!=before;
        return kAXErrorFailure;
    }
    NSPasteboardItem *item=[NSPasteboardItem new];
    if (![item setString:text forType:NSPasteboardTypeString]) return kAXErrorFailure;
    [item setData:NSData.data forType:@"org.nspasteboard.TransientType"];
    NSInteger token=[board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
    AXError code=kAXErrorFailure;
    if ([board writeObjects:@[item]]) {
        token=board.changeCount;
        if (sameTarget() && validAction(cachedPaste,pid,NO) && board.changeCount==token &&
            uninterrupted(initialActivity,activity()) && !IsSecureEventInputEnabled())
            code=AXUIElementPerformAction((__bridge AXUIElementRef)cachedPaste,kAXPressAction);
    }
    if (code==kAXErrorSuccess || code==kAXErrorCannotComplete) {
        // Leave time for the native menu's asynchronous pasteboard read.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,150*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            if (board.changeCount==token && !restore(board,token,saved))
                hudMessage(FQL(@"剪贴板恢复失败"),2);
        });
    } else if (board.changeCount!=token) clipboardChanged=YES;
    else if (!restore(board,token,saved)) hudMessage(FQL(@"剪贴板恢复失败"),2);
    return code;
}
