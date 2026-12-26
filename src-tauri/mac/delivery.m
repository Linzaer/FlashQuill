#import "localization.h"
#import "bridge.h"
#import <Carbon/Carbon.h>
#import <unistd.h>

// UI thread only. A partial belongs to exactly one target and one session.
// Only commit to the original focused field. Never broadcast keyboard events.
static AXUIElementRef target;
static AXObserverRef observer;
static NSString *reason;
static BOOL sensitive, tracking, uncertain, clipboardChanged;
static pid_t pid;
static NSRange origin;
static NSString *written;
static NSInteger originalLength;
static id guardedWindow;
static NSArray *sublimeDocument;
static BOOL finalOnly;

static id attribute(AXUIElementRef element, CFStringRef name) {
    CFTypeRef value = NULL;
    if (element) AXUIElementCopyAttributeValue(element, name, &value);
    return CFBridgingRelease(value);
}

static BOOL secure(AXUIElementRef element) {
    return IsSecureEventInputEnabled() ||
        [attribute(element,CFSTR("AXProtectedContent")) boolValue] ||
        [attribute(element, kAXSubroleAttribute) isEqual:(__bridge NSString *)kAXSecureTextFieldSubrole];
}

// A single allowed destination also passes plain AXIsProcessTrusted on 27.3.
// Ask for global access only from the explicit settings action.
BOOL checkPermission(BOOL prompt) {
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (prompt) options[(__bridge NSString *)kAXTrustedCheckOptionPrompt] = @YES;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270300
    if (@available(macOS 27.3, *))
        options[(__bridge NSString *)kAXTrustedCheckOptionTargetBundleIdentifier] =
            (__bridge NSString *)kAXTrustedCheckTargetAllApplications;
#endif
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
}

static AXUIElementRef readFocus(pid_t process, AXError *status) {
    *status = kAXErrorNoValue;
    if (process <= 0 || process == getpid()) return NULL;
    if (!checkPermission(NO)) { *status = kAXErrorAPIDisabled; return NULL; }
    AXUIElementRef app = AXUIElementCreateApplication(process);
    AXUIElementSetMessagingTimeout(app, 0.15);
    CFTypeRef result = NULL;
    *status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute, &result);
    // Some custom applications expose focus only on their active window.
    if (!result && (*status==kAXErrorAttributeUnsupported || *status==kAXErrorNotImplemented)) {
        id window=attribute(app,kAXFocusedWindowAttribute);
        if (window && CFGetTypeID((__bridge CFTypeRef)window)==AXUIElementGetTypeID())
            *status=AXUIElementCopyAttributeValue((__bridge AXUIElementRef)window,kAXFocusedUIElementAttribute,&result);
    }
    id element = CFBridgingRelease(result);
    CFRelease(app);
    if (*status != kAXErrorSuccess || !element ||
        CFGetTypeID((__bridge CFTypeRef)element) != AXUIElementGetTypeID()) return NULL;
    AXUIElementRef field = (__bridge AXUIElementRef)element;
    AXUIElementSetMessagingTimeout(field, 0.15);
    // Some web hosts first expose the document. Only follow an explicit focus
    // chain, never pick a text box merely because it is present on the page.
    if ([attribute(field, kAXRoleAttribute) isEqual:@"AXWebArea"]) {
        id child = attribute(field, kAXFocusedUIElementAttribute);
        if (child && CFGetTypeID((__bridge CFTypeRef)child) == AXUIElementGetTypeID() &&
            [attribute((__bridge AXUIElementRef)child, kAXFocusedAttribute) boolValue])
            element = child;
    }
    pid_t owner=0;
    if (AXUIElementGetPid((__bridge AXUIElementRef)element,&owner) || owner!=process) {
        *status=kAXErrorInvalidUIElement;
        return NULL;
    }
    return (__bridge_retained AXUIElementRef)element;
}

static AXUIElementRef focused(pid_t process) {
    AXError status;
    return readFocus(process, &status);
}

static NSString *focusFailure(AXError status) {
    if (status == kAXErrorAPIDisabled) return FQL(@"未获跨应用填入权限");
    if (status == kAXErrorCannotComplete) return FQL(@"原应用未响应");
    if (status == kAXErrorNoValue) return FQL(@"未检测到焦点");
    return FQL(@"无法访问原输入框");
}

static BOOL canSet(AXUIElementRef field, CFStringRef key) {
    Boolean allowed = false;
    return field && AXUIElementIsAttributeSettable(field, key, &allowed) == kAXErrorSuccess && allowed;
}

// Reading a selection, setting selected text and accepting Paste are three
// separate host capabilities. Never infer editability from a menu alone.
static BOOL editableField(AXUIElementRef field, BOOL *direct) {
    *direct=NO;
    NSString *role=attribute(field,kAXRoleAttribute);
    if (!role || [attribute(field,kAXEnabledAttribute) isEqual:@NO] ||
        [attribute(field,CFSTR("AXReadOnly")) boolValue]) return NO;
    id editable=attribute(field,CFSTR("AXEditable"));
    if ([editable isEqual:@NO]) return NO;
    BOOL text=[@[@"AXTextArea",@"AXTextField",@"AXComboBox",@"AXSearchField"] containsObject:role];
    BOOL rich=[role isEqual:@"AXGroup"] || [role isEqual:@"AXWebArea"];
    if (!text && !rich) return NO;
    *direct=text && canSet(field,kAXSelectedTextAttribute);
    return *direct || [editable isEqual:@YES] || (text && canSet(field,kAXValueAttribute));
}

static inline BOOL writable(AXUIElementRef field) {
    BOOL direct;
    return editableField(field,&direct) && direct;
}

// The Codex desktop app ships its own Chromium framework. It needs both
// accessibility priming and the same verified menu edits as Chrome.
static BOOL chromiumBrowser(NSString *bundle) {
    return bundle && [@[@"com.openai.codex", @"com.google.chrome", @"com.google.chrome.beta",
        @"com.google.chrome.canary", @"org.chromium.chromium", @"com.microsoft.edgemac",
        @"com.brave.browser", @"company.thebrowser.browser", @"net.qihoo.360browser"] containsObject:bundle];
}

// Detect embedded Chromium by runtime, including apps with renamed
// frameworks. An unknown app can still use Paste based on field capabilities.
static BOOL prefersEditMenu(NSString *bundle, NSURL *url) {
    if (chromiumBrowser(bundle) || [bundle isEqual:@"com.stablyai.orca"] ||
        [bundle isEqual:@"com.apple.safari"] || [bundle hasPrefix:@"org.mozilla.firefox"]) return YES;
    if (!url.isFileURL) return NO;
    NSURL *path=[url URLByAppendingPathComponent:@"Contents/Frameworks"];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:path.path error:nil]) {
        if ([name isEqual:@"Electron Framework.framework"] || [name isEqual:@"Chromium Embedded Framework.framework"] ||
            [name containsString:@"QtWebEngine"] || [name hasSuffix:@" Helper (Renderer).app"]) return YES;
        if ([name hasSuffix:@" Framework.framework"]) {
            NSURL *helpers=[[path URLByAppendingPathComponent:name] URLByAppendingPathComponent:@"Helpers"];
            for (NSString *helper in [NSFileManager.defaultManager contentsOfDirectoryAtPath:helpers.path error:nil])
                if ([helper hasSuffix:@" Helper (Renderer).app"]) return YES;
        }
    }
    return NO;
}

void prepareBrowser(NSRunningApplication *front) {
    pid_t process=front.processIdentifier;
    if (process<=0 || process==getpid() || process!=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier ||
        !prefersEditMenu(front.bundleIdentifier.lowercaseString,front.bundleURL) || !checkPermission(NO)) return;
    AXUIElementRef app=AXUIElementCreateApplication(process);
    AXUIElementSetMessagingTimeout(app,0.05);
    AXUIElementSetAttributeValue(app,CFSTR("AXManualAccessibility"),kCFBooleanTrue);
    AXUIElementSetAttributeValue(app,CFSTR("AXEnhancedUserInterface"),kCFBooleanTrue);
    CFRelease(app);
}

static NSRange selection(AXUIElementRef field) {
    id value = attribute(field, kAXSelectedTextRangeAttribute);
    CFRange r;
    if (!value || CFGetTypeID((__bridge CFTypeRef)value) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)value,kAXValueCFRangeType,&r) ||
        r.location < 0 || r.length < 0 || r.location > LONG_MAX-r.length) return NSMakeRange(NSNotFound,0);
    return NSMakeRange(r.location,r.length);
}

static NSInteger lengthOf(AXUIElementRef field) {
    id n = attribute(field,kAXNumberOfCharactersAttribute);
    return [n isKindOfClass:NSNumber.class] ? [n integerValue] : -1;
}

static BOOL matchesRange(AXUIElementRef field, NSRange range, NSString *expected, BOOL *unsupported) {
    if (range.length == 0) return expected.length == 0;
    CFRange cf = CFRangeMake(range.location,range.length);
    AXValueRef key = AXValueCreate(kAXValueCFRangeType,&cf);
    CFTypeRef value = NULL;
    AXError code = AXUIElementCopyParameterizedAttributeValue(field,kAXStringForRangeParameterizedAttribute,key,&value);
    CFRelease(key);
    id result = CFBridgingRelease(value);
    if (unsupported) *unsupported=code==kAXErrorParameterizedAttributeUnsupported || code==kAXErrorNotImplemented;
    return code == kAXErrorSuccess && [result isEqual:expected];
}

static BOOL matches(AXUIElementRef field, NSRange range, NSString *expected) {
    return matchesRange(field,range,expected,NULL);
}

// For final edits only, hosts without AXStringForRange can still prove
// both the exact caret movement and expected character count.
static BOOL verifiedInsertion(AXUIElementRef field, NSRange range, NSString *delta) {
    BOOL unsupported=NO;
    if (matchesRange(field,NSMakeRange(range.location,delta.length),delta,&unsupported)) return YES;
    return unsupported && !written.length && originalLength>=0 && NSEqualRanges(range,origin) &&
        lengthOf(field)==originalLength-(NSInteger)range.length+(NSInteger)delta.length;
}

static BOOL selectRange(AXUIElementRef field, NSRange range) {
    CFRange cf = CFRangeMake(range.location,range.length);
    AXValueRef key = AXValueCreate(kAXValueCFRangeType,&cf);
    AXError code = AXUIElementSetAttributeValue(field,kAXSelectedTextRangeAttribute,key);
    CFRelease(key);
    if (code != kAXErrorSuccess) return NO;
    // Chromium may acknowledge the request before publishing the new caret.
    for (int i=0; i<6; ++i) {
        if (i) usleep(5000);
        if (NSEqualRanges(selection(field),range)) return YES;
    }
    return NO;
}

// Chromium can focus a span inside contenteditable. Use only the editable
// ancestor explicitly reported for that focused group. Never scan the page.
static id resolveEditor(AXUIElementRef field, pid_t process) {
    if (!field || ![attribute(field,kAXRoleAttribute) isEqual:@"AXGroup"] ||
        ![attribute(field,kAXFocusedAttribute) isEqual:@YES] || secure(field)) return (__bridge id)field;
    id ancestor = attribute(field,CFSTR("AXEditableAncestor"));
    if (!ancestor || CFGetTypeID((__bridge CFTypeRef)ancestor)!=AXUIElementGetTypeID()) return (__bridge id)field;
    AXUIElementRef editor = (__bridge AXUIElementRef)ancestor;
    pid_t owner = 0;
    if (AXUIElementGetPid(field,&owner) || owner!=process ||
        AXUIElementGetPid(editor,&owner) || owner!=process) return (__bridge id)field;
    AXUIElementSetMessagingTimeout(editor,0.15);
    if (secure(editor)) { sensitive=YES; return (__bridge id)field; }
    NSRange caret=selection(field);
    BOOL direct;
    if (!editableField(editor,&direct) || caret.location==NSNotFound ||
        !NSEqualRanges(caret,selection(editor))) return (__bridge id)field;
    return ancestor;
}

static BOOL sameTarget(void);
#import "editor.h"
#import "wechat.h"
#import "tint.h"

// A browser can publish its AX window before the renderer supplies a focus.
// This state exists only until the first focused element or a cancellation.
static NSTimer *focusRetry;
static NSString *waitingDraft;
static NSUInteger waitingCommitted;

static void stopFocusRetry(void) {
    [focusRetry invalidate];
    focusRetry=nil;
    waitingDraft=nil;
}

static void invalidate(NSString *why) {
    stopFocusRetry();
    clearShade();
    if (!reason) reason = why;
    session_live(0);
}

void targetClear(void) {
    stopFocusRetry();
    clearShade();
    cachedPaste = nil;
    wechatWindow = guardedWindow = nil;
    sublimeDocument=nil;
    finalOnly=NO;
    session_live(0);
    if (observer) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopCommonModes);
        CFRelease(observer);
        observer = NULL;
    }
    if (target) { CFRelease(target); target = NULL; }
    reason = nil;
    written = nil;
    tracking = sensitive = uncertain = useEditMenu = clipboardChanged = NO;
    pid = 0;
}

void targetChanged(void) { invalidate(FQL(@"焦点已变化")); }
void targetActivated(pid_t active) { if (pid && pid != active) targetChanged(); }

static void focusChanged(AXObserverRef source, AXUIElementRef element, CFStringRef event, void *context) {
    // Hosts can send duplicate notifications for the very same editor.
    if (source != observer || (target && element && CFEqual(target,element))) return;
    if (element) sensitive |= secure(element);
    if (target && element && [resolveEditor(element,pid) isEqual:(__bridge id)target]) return;
    targetChanged();
}

static void beginTracking(void) {
    origin = selection(target);
    originalLength = lengthOf(target);
    // An existing selection may carry formatting. Leave it intact until final commit.
    tracking = origin.location != NSNotFound && origin.length == 0 &&
        canSet(target,kAXSelectedTextRangeAttribute);
    written = @"";
}

// Some hosts put their renderer in a separate helper application. Their
// web editors still expose DOM metadata and can acknowledge AXSelectedText
// without firing an input event. Choose Paste before attempting any write.
static BOOL embeddedWebField(AXUIElementRef field) {
    id classes=attribute(field,CFSTR("AXDOMClassList"));
    if ([classes isKindOfClass:NSArray.class]) return YES;
    id identifier=attribute(field,CFSTR("AXDOMIdentifier"));
    return [identifier isKindOfClass:NSString.class] && [identifier length]>0;
}

static id browserWindow(void);
static void bindEditor(NSString *bundle) {
    id editor=resolveEditor(target,pid);
    if (sensitive) { invalidate(FQL(@"安全输入")); return; }
    if (editor!=(__bridge id)target) {
        CFRelease(target);
        target=(__bridge_retained AXUIElementRef)editor;
    }
    BOOL direct;
    if (!editableField(target,&direct) || !bundle ||
        [bundle containsString:@"terminal"] || [bundle containsString:@"iterm"] ||
        [bundle containsString:@"ghostty"] || [bundle containsString:@"warp"] ||
        [bundle containsString:@"alacritty"] || [bundle containsString:@"kitty"] ||
        [bundle containsString:@"wezterm"]) {
        invalidate(FQL(@"未检测到可写输入框"));
        return;
    }
    useEditMenu = useEditMenu || !direct || embeddedWebField(target);
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.15);
    AXError status = AXObserverCreate(pid, focusChanged, &observer);
    if (status == kAXErrorSuccess)
        status = AXObserverAddNotification(observer, app, kAXFocusedUIElementChangedNotification, NULL);
    if (status == kAXErrorSuccess) {
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopCommonModes);
    } else if (status!=kAXErrorNotificationUnsupported && status!=kAXErrorNotImplemented) {
        invalidate(status == kAXErrorAPIDisabled ? focusFailure(status) : FQL(@"无法跟踪原输入框"));
        CFRelease(app);
        return;
    }
    beginTracking();
    finalOnly=!direct || status!=kAXErrorSuccess || origin.location==NSNotFound;
    if (finalOnly) tracking=NO;
    if (status!=kAXErrorSuccess || origin.location==NSNotFound) {
        // Without the caret or notifications, require a stable, focused field
        // inside the same window and no intervening mouse or keyboard input.
        guardedWindow=browserWindow();
        if (!guardedWindow || ![guardedWindow isEqual:attribute(target,kAXWindowAttribute)] ||
            ![attribute(target,kAXFocusedAttribute) boolValue] || !uninterrupted(initialActivity,activity()))
            invalidate(FQL(@"无法确认原输入框"));
        if (origin.location==NSNotFound) useEditMenu=YES;
    }
    CFRelease(app);
}

#import "browser_focus.h"

// Sublime's canvas exposes only its window as AX focus. Its Cut action
// is enabled even without a selection. Require a stable document identity
// and uninterrupted input, then send one native Paste, never a key sequence.
static NSArray *sublimeIdentity(AXUIElementRef field) {
    if (!field || ![attribute(field,kAXRoleAttribute) isEqual:@"AXWindow"] ||
        ![attribute(field,kAXMainAttribute) boolValue] ||
        ![attribute(field,kAXFocusedAttribute) boolValue] ||
        ![(__bridge id)field isEqual:browserWindow()] ||
        !uninterrupted(initialActivity,activity())) return nil;
    NSString *title=attribute(field,kAXTitleAttribute);
    id document=attribute(field,kAXDocumentAttribute);
    if (!title.length || ![attribute((__bridge AXUIElementRef)editAction(pid,NO),
                                     kAXEnabledAttribute) boolValue]) return nil;
    return @[title,document ?: NSNull.null];
}

static void targetStartForApplication(NSRunningApplication *front) {
    targetClear();
    pid = front.processIdentifier;
    if (pid == getpid()) { invalidate(FQL(@"窗口录音")); return; }
    if (IsSecureEventInputEnabled()) { sensitive=YES; invalidate(FQL(@"安全输入")); return; }
    NSString *bundle = front.bundleIdentifier.lowercaseString;
    initialActivity = activity();
    AXError status;
    target = readFocus(pid, &status);
    sensitive = secure(target);
    useEditMenu = prefersEditMenu(bundle,front.bundleURL);
    if (sensitive) { invalidate(FQL(@"安全输入")); return; }
    if ([bundle isEqual:@"com.sublimetext.4"] && (sublimeDocument=sublimeIdentity(target))) return;
    if (placeholderFocus(target)) {
        CFRelease(target);
        target=NULL;
        status=kAXErrorNoValue;
    }
    if (!target && wechatCandidate(bundle,status)) {
        wechatWindow = wechatMainWindow(pid);
        if (wechatWindow) return;
    }
    if (!target && transientFocus(status) && waitForBrowser(front)) return;
    if (!target) { invalidate(focusFailure(status)); return; }
    bindEditor(bundle);
}

void targetStart(void) {
    targetStartForApplication(NSWorkspace.sharedWorkspace.frontmostApplication);
}

void targetLive(uint64_t uid) {
    if (!reason && !sensitive && (focusRetry || (target && tracking))) session_live(uid);
}

// Keep looking for the original browser focus while the final model runs,
// but never flush a held preview after the user pressed Stop.
void targetFinishing(void) { waitingDraft=nil; }

static BOOL sameTarget(void) {
    pid_t current = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    sensitive |= IsSecureEventInputEnabled();
    if (reason || sensitive) return NO;
    if (wechatWindow) return sameWeChatWindow();
    if (!target) return NO;
    if (current != pid) { targetChanged(); return NO; }
    AXUIElementRef field = focused(pid);
    sensitive |= secure(field);
    if (sublimeDocument) {
        BOOL valid=!sensitive && field && CFEqual(field,target) &&
            [sublimeDocument isEqual:sublimeIdentity(field)] && uninterrupted(initialActivity,activity());
        if (field) CFRelease(field);
        if (!valid) targetChanged();
        return valid;
    }
    if (!field || ![resolveEditor(field,pid) isEqual:(__bridge id)target]) targetChanged();
    if (field) CFRelease(field);
    if (reason || sensitive) return NO;
    if (guardedWindow && (![guardedWindow isEqual:browserWindow()] ||
        ![guardedWindow isEqual:attribute(target,kAXWindowAttribute)] ||
        ![attribute(target,kAXFocusedAttribute) boolValue] || !uninterrupted(initialActivity,activity()))) {
        targetChanged();
        return NO;
    }
    if (!useEditMenu) return writable(target);
    BOOL direct;
    return editableField(target,&direct);
}

// Verify the caret and only the UTF-16 range we inserted. Never fetch the
// document, the user's selection text or text preceding the insertion point.
static BOOL ownsDraft(void) {
    NSRange caret = selection(target);
    if (!tracking || caret.length || caret.location != origin.location + written.length) return NO;
    if (originalLength >= 0 && lengthOf(target) != originalLength + (NSInteger)written.length) return NO;
    return matches(target,NSMakeRange(origin.location,written.length),written);
}

static NSUInteger sharedPrefix(NSString *a, NSString *b) {
    NSUInteger n = [a commonPrefixWithString:b options:NSLiteralSearch].length;
    // A non-BMP character, combining mark or ZWJ sequence may straddle the boundary.
    if (n < a.length) n = [a rangeOfComposedCharacterSequenceAtIndex:n].location;
    if (n < b.length) n = [b rangeOfComposedCharacterSequenceAtIndex:n].location;
    return n;
}

static AXError applyEdit(NSString *delta, NSRange range, BOOL final) {
    if (useEditMenu) return editWithMenu(target,delta,range,final);
    if (range.location==NSNotFound || !NSEqualRanges(selection(target),range) || secure(target))
        return kAXErrorFailure;
    AXError code = AXUIElementSetAttributeValue(target,kAXSelectedTextAttribute,(__bridge CFStringRef)delta);
    // Unsupported setters are a definitive refusal, unlike timeouts or
    // silent success. Only a refusal can switch to the paste path.
    if ((code==kAXErrorAttributeUnsupported || code==kAXErrorNotImplemented) &&
        final && delta.length && !written.length && NSEqualRanges(range,origin)) {
        useEditMenu=YES;
        return editWithMenu(target,delta,range,YES);
    }
    if (code!=kAXErrorSuccess) return code;
    // Some editors ignore a successful AX setter. Check only our own text.
    for (int i=0; i<6; ++i) {
        if (i) usleep(5000);
        if (NSEqualRanges(selection(target),NSMakeRange(range.location+delta.length,0)) &&
            verifiedInsertion(target,range,delta)) return kAXErrorSuccess;
    }
    return kAXErrorCannotComplete;
}

static BOOL revise(NSString *next) {
    if (reason || !ownsDraft()) { invalidate(FQL(@"光标或文字已改变")); return NO; }
    if ([written isEqual:next]) return YES;
    NSUInteger keep = sharedPrefix(written,next);
    NSRange tail = NSMakeRange(origin.location+keep,written.length-keep);
    if (tail.length && (!selectRange(target,tail) ||
        !matches(target,tail,[written substringFromIndex:keep]))) {
        invalidate(FQL(@"无法确认修订范围"));
        return NO;
    }
    // The selection may have changed while the editor acknowledged the request.
    if (!NSEqualRanges(selection(target),tail) || secure(target)) {
        invalidate(FQL(@"选区已改变"));
        return NO;
    }
    NSString *delta = [next substringFromIndex:keep];
    AXError code = applyEdit(delta,tail,NO);
    if (code != kAXErrorSuccess) {
        uncertain = code == kAXErrorCannotComplete;
        invalidate(FQL(@"输入框写入失败"));
        return NO;
    }
    // Orca includes its empty-state hint in AXNumberOfCharacters until the
    // first paste. Only discount it when that confirmed paste at offset zero
    // accounts for the entire field. Later length changes still stop editing.
    if (useEditMenu && !written.length && originalLength > 0 &&
        origin.location == 0 && next.length && lengthOf(target) == (NSInteger)next.length &&
        NSEqualRanges(selection(target),NSMakeRange(next.length,0)) &&
        matches(target,NSMakeRange(0,next.length),next)) {
        originalLength = 0;
    }
    written = next;
    return YES;
}

void targetPreview(NSString *text, NSUInteger committed) {
    if (focusRetry) {
        waitingDraft=[text copy];
        waitingCommitted=committed;
        return;
    }
    // An empty offline correction can retract only a verified owned draft.
    if (!tracking || reason || (!text.length && !written.length) || !sameTarget()) return;
    if (!revise(text)) return;
    if (committed >= text.length) { clearShade(); return; }
    // Range checks run after the target has acknowledged the write.
    if (ownsDraft()) tintDraft(committed);
    else clearShade();
}

void targetPartial(NSString *text) {
    targetPreview(text, text.length);
}

BOOL targetCancel(void) {
    BOOL restored = !uncertain && (!written.length || (sameTarget() && revise(@"")));
    targetClear();
    return restored;
}

static BOOL writeLocal(NSPasteboard *board, NSString *text) {
    [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
    return [board setString:text forType:NSPasteboardTypeString];
}

static void copyResult(NSString *text, BOOL checkFirst) {
    if (sensitive || IsSecureEventInputEnabled()) {
        hudMessage(FQL(@"安全输入已保护，已停止写入"), 2);
        return;
    }
    if (clipboardChanged) {
        pendingChanged(text);
        hudMessage(FQL(@"已保留原剪贴板，可从菜单复制全文"), 3);
        return;
    }
    if (writeLocal(NSPasteboard.generalPasteboard, text)) {
        pendingChanged(nil);
        NSString *message = FQL(@"✓  已复制到剪贴板，按 ⌘V 粘贴");
        if (checkFirst) message = [(reason ?: FQL(@"写入未确认")) stringByAppendingString:FQL(@"，全文已复制，请核对已写文字")];
        else if (reason && ![reason isEqual:FQL(@"窗口录音")])
            message = [reason stringByAppendingString:FQL(@"，已复制，按 ⌘V 粘贴")];
        hudMessage(message, 2.5);
    } else {
        pendingChanged(text);
        hudMessage(FQL(@"复制失败，可从菜单栏重试"), 3);
    }
}

void copyPending(NSString *text) {
    if (text.length && !IsSecureEventInputEnabled()) copyResult(text, NO);
}

void deliver(uint64_t uid, NSString *text) {
    clearShade();
    if (focusRetry) {
        waitingDraft=nil;
        [focusRetry fire];
        if (focusRetry) invalidate(FQL(@"原应用尚未返回焦点"));
    }
    BOOL same = sameTarget();
    if (same && !wechatWindow && !sublimeDocument && !written.length &&
        (!NSEqualRanges(origin,selection(target)) ||
         (originalLength>=0 && lengthOf(target)!=originalLength))) {
        invalidate(FQL(@"光标或选区已改变"));
        same = NO;
    }
    uint8_t action = session_claim(uid, sensitive, same, text.length > 0);
    if (action == Stale) return;
    if (action == Discard) {
        if (!sensitive && same && written.length) revise(@"");
        hudMessage(sensitive ? FQL(@"安全输入已保护，已停止写入") : FQL(@"未检测到有效语音"), 2);
    } else if (action == Insert && (wechatWindow || sublimeDocument)) {
        AXError code = pasteWindowOnce(text);
        if (code == kAXErrorSuccess) hudHide();
        else if (code == kAXErrorCannotComplete)
            copyResult(text,YES);
        else copyResult(text,NO);
    } else if (action == Insert) {
        if (written.length) {
            if (revise(text)) hudHide();
            else copyResult(text, YES);
        } else {
            AXError result = applyEdit(text,origin,YES);
            if (result == kAXErrorSuccess) hudHide();
            else {
                if (!reason && result!=kAXErrorCannotComplete) reason=FQL(@"原输入框未接受文字");
                copyResult(text, result == kAXErrorCannotComplete);
            }
        }
    } else if (action == CopyOnly) {
        copyResult(text, uncertain || written.length > 0);
    }
    targetClear();
}

// An offscreen editor and a unique pasteboard keep the smoke test isolated from user data.
BOOL checkDelivery(uint64_t uid, NSString *text, BOOL insert) {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board setString:@"original" forType:NSPasteboardTypeString];
    static NSTextView *editor;
    if (!editor) editor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 80)];
    editor.string = @"[replace]";
    editor.selectedRange = NSMakeRange(1, 7);
    uint8_t action = session_claim(uid, false, insert, text.length > 0);
    if (action == Insert) [editor insertText:text replacementRange:editor.selectedRange];
    if (action == CopyOnly) writeLocal(board, text);
    NSString *expected = insert ? [NSString stringWithFormat:@"[%@]", text] : @"[replace]";
    BOOL ok = text.length && [editor.string isEqual:expected] &&
        [[board stringForType:NSPasteboardTypeString] isEqual:insert ? @"original" : text] &&
        session_claim(uid, false, true, true) == Stale;
    [board releaseGlobally];
    return ok;
}

// Apply each suffix edit between fixed sentinels. Verify both context and caret.
NSUInteger checkRevision(NSString *previous, NSString *next) {
    static NSTextView *editor;
    if (!editor) {
        editor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 80)];
        editor.allowsUndo = NO;
        editor.string = @"【】";
        editor.selectedRange = NSMakeRange(1,0);
    }
    if (![editor.string isEqual:[NSString stringWithFormat:@"【%@】",previous]] ||
        !NSEqualRanges(editor.selectedRange,NSMakeRange(previous.length+1,0))) exit(12);
    NSUInteger keep = sharedPrefix(previous,next);
    NSRange tail = NSMakeRange(1+keep, previous.length-keep);
    if (![previous isEqual:next])
        [editor insertText:[next substringFromIndex:keep] replacementRange:tail];
    if (![editor.string isEqual:[NSString stringWithFormat:@"【%@】",next]] ||
        !NSEqualRanges(editor.selectedRange,NSMakeRange(next.length+1,0))) exit(13);
    return tail.length;
}
