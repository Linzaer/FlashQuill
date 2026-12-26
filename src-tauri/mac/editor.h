// Compatibility path for Chromium and Electron. Only invoked after verifying the
// focused field, its original process and (for revisions) the exact owned range.
static BOOL useEditMenu;
static id cachedPaste;

static BOOL validAction(id action, pid_t owner, BOOL remove) {
    AXUIElementRef entry = (__bridge AXUIElementRef)action;
    pid_t actual = 0;
    if (!entry || AXUIElementGetPid(entry,&actual) != kAXErrorSuccess || actual != owner) return NO;
    NSString *key = attribute(entry,kAXMenuItemCmdCharAttribute);
    if (key.length && ![key.uppercaseString isEqual:remove ? @"X" : @"V"]) return NO;
    NSArray *names = remove ? @[@"剪切",@"剪下",@"Cut"] : @[@"粘贴",@"粘貼",@"貼上",@"粘帖",@"Paste"];
    NSString *label = attribute(entry,kAXTitleAttribute);
    NSNumber *mods=attribute(entry,kAXMenuItemCmdModifiersAttribute);
    if (!label || ![names containsObject:label]) return NO;
    if (remove) return key.length && [mods isEqual:@0];
    return (!mods || [mods isEqual:@0]) && [attribute(entry,kAXRoleAttribute) isEqual:@"AXMenuItem"];
}

static id editAction(pid_t owner, BOOL remove) {
    // Reuse only the menu reference within this recording. Revalidate before
    // each edit, including when Electron has rebuilt or disabled its menu.
    if (!remove) {
        if (validAction(cachedPaste, owner, NO)) return cachedPaste;
        cachedPaste = nil;
    }
    AXUIElementRef app = AXUIElementCreateApplication(owner);
    AXUIElementSetMessagingTimeout(app,0.15);
    id bar = attribute(app,kAXMenuBarAttribute);
    CFRelease(app);
    for (id item in attribute((__bridge AXUIElementRef)bar,kAXChildrenAttribute)) {
        NSString *title = attribute((__bridge AXUIElementRef)item,kAXTitleAttribute);
        if (!title || ![@[@"编辑",@"編輯",@"Edit",@"编辑(E)",@"编辑(&E)"] containsObject:title]) continue;
        id submenu = [attribute((__bridge AXUIElementRef)item,kAXChildrenAttribute) firstObject];
        for (id action in attribute((__bridge AXUIElementRef)submenu,kAXChildrenAttribute)) {
            if (!validAction(action,owner,remove)) continue;
            if (!remove) cachedPaste = action;
            return action;
        }
    }
    return nil;
}

// Materialize all representations before clearing anything. Keep this bounded
// and never log or persist clipboard contents. Decline protected or lazy items.
static NSArray *snapshot(NSPasteboard *board) {
    NSArray *items = board.pasteboardItems;
    if (items.count > 8 || (!items.count && board.types.count)) return nil;
    NSMutableArray *saved = [NSMutableArray array];
    NSUInteger budget = 8*1024*1024;
    for (NSPasteboardItem *item in items) {
        if (!item.types.count) return nil;
        NSPasteboardItem *copy = [NSPasteboardItem new];
        for (NSString *type in item.types) {
            if ([type localizedCaseInsensitiveContainsString:@"concealed"] ||
                [type localizedCaseInsensitiveContainsString:@"promise"] ||
                [type localizedCaseInsensitiveContainsString:@"password"]) return nil;
            NSData *data = [item dataForType:type];
            if (!data || data.length > budget || ![copy setData:data forType:type]) return nil;
            budget -= data.length;
        }
        [saved addObject:copy];
    }
    return saved;
}

static BOOL restore(NSPasteboard *board, NSInteger token, NSArray *saved) {
    if (board.changeCount != token) return NO; // A newer copy always wins.
    [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
    return !saved.count || [board writeObjects:saved];
}

// Only when the app has no standard menu action. Send a single paste to
// the validated process, never a global key event or Return. No retry.
static AXError pasteToEditor(AXUIElementRef field, NSRange expected, NSInteger token) {
    if (expected.location==NSNotFound || !observer || guardedWindow || written.length ||
        !sameTarget() || !NSEqualRanges(selection(field),expected) || secure(field) ||
        !checkPermission(NO) || NSPasteboard.generalPasteboard.changeCount!=token)
        return kAXErrorFailure;
    CGEventRef down=CGEventCreateKeyboardEvent(NULL,kVK_ANSI_V,true);
    CGEventRef up=CGEventCreateKeyboardEvent(NULL,kVK_ANSI_V,false);
    AXError code=kAXErrorFailure;
    if (down && up && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==pid) {
        CGEventSetFlags(down,kCGEventFlagMaskCommand);
        CGEventSetFlags(up,kCGEventFlagMaskCommand);
        CGEventPostToPid(pid,down);
        CGEventPostToPid(pid,up);
        code=kAXErrorSuccess;
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return code;
}

static AXError editWithMenu(AXUIElementRef field, NSString *delta, NSRange expected, BOOL final) {
    BOOL opaque=expected.location==NSNotFound;
    if ((opaque && (!guardedWindow || !delta.length)) || (!delta.length && !expected.length)) return kAXErrorFailure;
    BOOL cut = !delta.length;
    id action = editAction(pid,cut);
    if (!action && (!final || cut || opaque || guardedWindow || written.length)) return kAXErrorActionUnsupported;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSInteger before = board.changeCount;
    NSArray *saved = snapshot(board);
    if (!saved || !sameTarget() || !NSEqualRanges(selection(field),expected) || board.changeCount!=before) {
        clipboardChanged=!saved || board.changeCount!=before;
        return kAXErrorFailure;
    }
    NSString *cutText = nil;
    if (cut) {
        if (expected.length > written.length || NSMaxRange(expected) != origin.location+written.length)
            return kAXErrorFailure;
        cutText = [written substringFromIndex:written.length-expected.length];
        if (!matches(field,expected,cutText)) return kAXErrorFailure;
    }
    NSInteger token = before;
    if (!cut) {
        NSPasteboardItem *temp = [NSPasteboardItem new];
        if (![temp setString:delta forType:NSPasteboardTypeString]) return kAXErrorFailure;
        [temp setData:NSData.data forType:@"org.nspasteboard.TransientType"];
        token = [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
        if (![board writeObjects:@[temp]]) {
            restore(board,token,saved);
            return kAXErrorFailure;
        }
        token = board.changeCount;
    }
    AXError response = kAXErrorFailure;
    // Paste may be disabled until the temporary text exists. Cut may need a
    // moment to reflect the new selection. Only poll readiness, never replay.
    AXUIElementRef entry=(__bridge AXUIElementRef)action;
    if (!action) response=pasteToEditor(field,expected,token);
    for (int i=0; action && i<24 && board.changeCount==token; ++i) {
        if (i) usleep(5000);
        if (![attribute(entry,kAXEnabledAttribute) boolValue]) {
            // Some hosts replace menu objects as their clipboard state changes.
            if (i==5 || i==15) {
                cachedPaste=nil;
                action=editAction(pid,cut);
                entry=(__bridge AXUIElementRef)action;
            }
            continue;
        }
        if (validAction(action,pid,cut) && sameTarget() && NSEqualRanges(selection(field),expected) &&
            (!cut || matches(field,expected,cutText)) && board.changeCount==token)
            response=AXUIElementPerformAction(entry,kAXPressAction);
        break;
    }
    // A menu action can finish asynchronously. Wait only for a confirmed edit,
    // never resend the command on timeout, and never restore over another copy.
    BOOL confirmed = NO;
    if (response == kAXErrorSuccess || response == kAXErrorCannotComplete) {
        for (int i=0; i<26; ++i) {
            if (i) usleep(i == 1 ? 1000 : i == 2 ? 2000 : 5000);
            if (opaque) {
                if (response==kAXErrorSuccess && originalLength>=0 &&
                    lengthOf(field)==originalLength+(NSInteger)delta.length) { confirmed=YES; break; }
                continue;
            }
            if (NSEqualRanges(selection(field),NSMakeRange(expected.location+delta.length,0)) &&
                verifiedInsertion(field,expected,delta)) {
                confirmed = YES;
                break;
            }
        }
    }
    if (!cut) {
        if (board.changeCount != token) clipboardChanged = YES;
        else if (!restore(board,token,saved)) hudMessage(FQL(@"剪贴板恢复失败"), 2);
    } else if (board.changeCount != before && confirmed) {
        NSInteger current = board.changeCount;
        if ([[board stringForType:NSPasteboardTypeString] isEqual:cutText]) restore(board,current,saved);
        else clipboardChanged = YES;
    }
    if (confirmed) return kAXErrorSuccess;
    return response == kAXErrorSuccess ? kAXErrorCannotComplete : response;
}
