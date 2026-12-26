// Independent app process, offscreen windows and synthetic text only.
// Do not request microphone access, change login items or open the pasteboard.
#import "settings.m"
#import "preferences.m"
#ifdef XASR_NATIVE
#import "flashquill.h"
#import "technical_terms.h"
static void checkStatusIcons(void) {
    NSImage *idle=flashQuillMenuIcon(NO), *live=flashQuillMenuIcon(YES);
    assert(idle.isTemplate && live.isTemplate && idle==flashQuillMenuIcon(NO));
    assert(NSEqualSizes(idle.size,NSMakeSize(18,18)) && NSEqualSizes(idle.size,live.size));
    NSBitmapImageRep *a=[NSBitmapImageRep imageRepWithData:idle.TIFFRepresentation];
    NSBitmapImageRep *b=[NSBitmapImageRep imageRepWithData:live.TIFFRepresentation];
    assert(a && b && a.pixelsWide==b.pixelsWide);
    // The upper-left recording indicator changes independently of the wing.
    NSInteger k=a.pixelsWide/18;
    assert(k>0 && [a colorAtX:3*k y:3*k].alphaComponent<.1 && [b colorAtX:3*k y:3*k].alphaComponent>.9);
    assert([a colorAtX:6*k y:12*k].alphaComponent>.9 && [b colorAtX:6*k y:12*k].alphaComponent>.9);
    puts("PASS FlashQuill menu template and recording indicator");
}
static void checkSpelledTerms(void) {
    NSString *(^final)(NSString *)=^NSString *(NSString *text) {
        return nativeFinalText(technicalText(text,@[],@[]),@[]);
    };
    assert([final(@"呢，如果打开 I P V 6的话，你怎么，那你打开之后你准备怎么测试？")
        isEqual:@"呢，如果打开 IPv6 的话，你怎么，那你打开之后你准备怎么测试？"]);
    for (NSString *input in @[@"I P V 6",@"IP V6",@"i p v 6",@"IPV6",@"IPv 6",@"IPv6"])
        assert([final(input) isEqual:@"IPv6"]);
    assert([final(@"D N S。") isEqual:@"DNS。"]);
    assert([final(@"从I P V 4切换到IP V 6网络。") isEqual:@"从 IPv4 切换到 IPv6 网络。"]);
    assert([final(@"请检查D N S、H T T P S和V P N。") isEqual:@"请检查 DNS、HTTPS 和 VPN。"]);
    assert([final(@"这个A P I支持T C P和U D P。") isEqual:@"这个 API 支持 TCP 和 UDP。"]);
    for (NSString *text in @[@"请用 I am ready 造句。",@"a pi",@"this is a pi approximation.",@"测试 A B C 和 I P V 60。",@"今天有6个请求，延迟25毫秒。",
                             @"路径 /tmp/ipv6.txt 和 my_ipv6",@"访问 https://ipv6.example.com",
                             @"不要合并 I P，V 6 或 I P\nV 6。",@"打开 IPv6 的话"])
        assert([final(text) isEqual:text]);
    NSArray *rules=@[@[@"I P V 6",@"协议六"]];
    assert([nativeFinalText(technicalText(@"开启 I P V 6",@[],rules),rules) isEqual:@"开启 协议六"]);
    assert([technicalText(@"测试 I P V 6",@[@"I P V 6"],@[]) isEqual:@"测试 I P V 6"]);
    assert([final(@"在M四芯片上测试I N T 八量化。") isEqual:@"在 M4 芯片上测试 INT8 量化。"]);
    assert([final(@"对比 F P 十六和 B F 16格式。") isEqual:@"对比 FP16 和 BF16 格式。"]);
    assert([final(@"统计C E R和W E R。") isEqual:@"统计 CER 和 WER。"]);
    assert([final(@"检查I P地址和A I服务。") isEqual:@"检查 IP 地址和 AI 服务。"]);
    assert([final(@"M 4") isEqual:@"M4"]);
    for (NSString *text in @[@"在电脑上按 M 一下。", @"测试 M 一百。", @"衣服尺码 M 一件。",
                             @"打开 /tmp/int8.bin 文件。", @"变量 model_M4 和 FP160 不能替换。",
                             @"量化到 INT 四十。", @"I am ready", @"他买了三台电脑。"])
        assert([final(text) isEqual:text]);
    assert([technicalText(@"模型量化到 I N T 八",@[@"I N T 八"],@[]) isEqual:@"模型量化到 I N T 八"]);
    assert([final(@"用 Deep Sick 模型做推理。") isEqual:@"用 DeepSeek 模型做推理。"]);
    for (NSString *text in @[@"电影 Deep Sea", @"介绍一下 Deep C", @"电影 Deep Sea 的模型是什么？",
                             @"一部纪录片，名字叫 Deep Sea。", @"Deep Sick is the title."])
        assert([final(text) isEqual:text]);
    assert([final(@"请用CloudCode审查代码。") isEqual:@"请用 Claude Code 审查代码。"]);
    assert([final(@"让 Clock hold 生成单元测试。") isEqual:@"让 Claude Code 生成单元测试。"]);
    assert([final(@"在终端用克劳德 Code 运行脚本。") isEqual:@"在终端用 Claude Code 运行脚本。"]);
    assert([final(@"让 Cloud Code 分析项目结构。") isEqual:@"让 Claude Code 分析项目结构。"]);
    assert([final(@"用 plothod 写个脚本。") isEqual:@"用 Claude Code 写个脚本。"]);
    assert([final(@"这台机器跑得动奥拉玛吗？") isEqual:@"这台机器跑得动 Ollama 吗？"]);
    assert([final(@"用奥拉玛在本地跑模型。") isEqual:@"用 Ollama 在本地跑模型。"]);
    assert([final(@"帮我看看奥利玛，服务有没有启动。") isEqual:@"帮我看看 Ollama，服务有没有启动。"]);
    assert([final(@"O llama。") isEqual:@"Ollama。"]);
    puts("PASS spelled technical terms, numeric boundaries, protected identifiers and corrections");
}
static void checkPersonalDictionary(void) {
    NSString *error=nil;
    NSData *(^json)(id)=^NSData *(id object) {
        return [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted error:nil];
    };
    NSDictionary *backup=dictionaryData(@[@"Claude Code",@"大坝"],@[@[@"扣得",@"Codex"]]);
    assert([decodeDictionary(json(backup),&error) isEqual:backup] && !error);
    assert(decodeDictionary(json(dictionaryData(@[],@[])),&error));
    assert(!decodeDictionary(json(@{}),&error) && error);
    assert(!decodeDictionary(json(dictionaryData(@[@"a",@"a"],@[])),&error));
    assert(!decodeDictionary(json(dictionaryData(@[@"渥"],@[])),&error));
    assert(!decodeDictionary(json(dictionaryData(@[@"a\nb"],@[])),&error));
    assert(!decodeDictionary(json(dictionaryData(@[],@[@[@"a",@"b"],@[@"a",@"c"]])),&error));
    assert(!decodeDictionary(json(dictionaryData(@[],@[@[@"a",@1]])),&error));
    assert(!decodeDictionary([NSMutableData dataWithLength:backupLimit+1],&error));
    assert([technicalText(@"用 Swift U I 和 node JS 做项目",@[],@[]) isEqual:@"用 SwiftUI 和 Node.js 做项目"]);
    assert([technicalText(@"打开 clock code，测试 A P I",@[],@[]) isEqual:@"打开 Claude Code，测试 API"]);
    assert([technicalText(@"用 Cloud Code 修改代码",@[@"Cloud Code"],@[]) isEqual:@"用 Cloud Code 修改代码"]);
    assert([technicalText(@"安装奥利玛",@[],@[@[@"奥利玛",@"别名"]]) isEqual:@"安装奥利玛"]);
    for (NSString *text in @[@"画图脚本中的 plot code",@"天气预报用了 cloud cold 数据",@"安装 plot code",
                             @"用 Google Cloud Code 调试代码",@"安装 Cloud Code",@"Cloud Code 的扩展可以写脚本",
                             @"Cloud call 电话里讨论代码",@"奥利玛先生的模型",@"先启动 Llama 模型",
                             @"打开 /tmp/cloudcode 并检查代码",@"看一下奥拉玛。启动模型。",@"安装 Cloud Code，检查仓库"])
        assert([technicalText(text,@[],@[]) isEqual:text]);
    assert([technicalText(@"提交到 github",@[@"github"],@[]) isEqual:@"提交到 github"]);
    assert([technicalText(@"我的 github",@[],@[@[@"我的 github",@"主页"]]) isEqual:@"我的 github"]);
    for (NSString *text in @[@"电影 Deep Sea 的总结",@"介绍一下 deep sea",@"clock code 的意思",
                             @"文件 /tmp/github.txt 和 github.com",@"read api docs",@"我的 mycodex 和 my_api"])
        assert([technicalText(text,@[],@[]) isEqual:text]);
    puts("PASS dictionary JSON round trip, invalid files, conflicts, mixed text and personal overrides");
}
#endif

// The real vocabulary is exercised by the Rust replay and app tests.
bool hotword_supported(const char *word) { return !strstr(word,"渥"); }
static int releases;
void session_release(void) { ++releases; }
void hudMessage(NSString *text, double seconds) { abort(); }
@interface SettingsTest : NSObject <NSWindowDelegate, SettingsActions> @end
@implementation SettingsTest
#ifdef XASR_NATIVE
- (UInt32)currentShortcut { return savedShortcut(); }
- (NSString *)applyShortcut:(UInt32)value {
    if (shortcutProblem(value)) return shortcutProblem(value);
    [prefs() setInteger:value forKey:PrefShortcut];
    return nil;
}
#endif
- (void)refreshSettings:(id)sender {}
- (void)menuNameChanged:(id)sender {}
- (void)microphone:(id)sender { abort(); }
@end

static id control(NSView *view,NSString *key) {
    if ([view.identifier isEqual:key]) return view;
    for (NSView *child in view.subviews) {
        id v=control(child,key); if (v) return v;
    }
    return nil;
}
static void show(XSettings *settings, SettingsPage page) {
    [settings showPage:page];
    [settings updateTrusted:YES microphone:AVAuthorizationStatusAuthorized testing:NO result:nil state:Idle pending:NO];
    NSView *root=settings.window.contentView;
    [root layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[root bitmapImageRepForCachingDisplayInRect:root.bounds];
    [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
#ifdef XASR_SETTINGS_TEST
    NSString *dir=NSProcessInfo.processInfo.environment[@"XASR_PREVIEW"];
    if (page==AboutPage) {
        BOOL english=[FQL(@"通用") isEqual:@"General"];
        NSArray *headings=english ? @[@"Fast speech recognition",@"Lightweight",@"Offline and private"] : @[@"极速语音识别",@"极致轻量",@"离线与隐私"];
        NSMutableArray *found=[NSMutableArray array];
        BOOL hasTiming=NO;
        for (NSView *panel in root.subviews.lastObject.subviews) {
            if (![panel isKindOfClass:Canvas.class] || ![(Canvas *)panel card]) continue;
            for (NSView *v in panel.subviews) {
                if (![v isKindOfClass:NSTextField.class]) continue;
                NSTextField *field=(NSTextField *)v;
                assert(field.intrinsicContentSize.width<=NSWidth(field.bounds));
                assert(![field.stringValue containsString:@"剪贴板"]);
                if ([headings containsObject:field.stringValue]) [found addObject:field.stringValue];
                if ([field.stringValue containsString:FQL(@"30 毫秒")]) {
                    assert([field.toolTip containsString:@"398"] && [field.toolTip containsString:english ? @"Median" : @"中位数"]);
                    hasTiming=YES;
                }
            }
        }
        assert([found isEqual:headings] && hasTiming);
    }
    if (page==GeneralPage || page==AboutPage) {
        NSInteger scale=rep.pixelsWide/774;
        NSColor *left=[[rep colorAtX:8*scale y:110*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        NSColor *right=[[rep colorAtX:210*scale y:110*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(fabs(left.redComponent-right.redComponent)>.015);
        assert(fabs(left.redComponent-left.blueComponent)<.02);
    }
    if (dir.length && (page==GeneralPage || page==DictionaryPage || page==AboutPage)) {
        NSString *path=[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%ld.png",(long)page]];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    }
#endif
    assert(rep.pixelsWide>=774 && !settings.window.visible);
}
// A settings reopen must not replace the dictionary underneath an active edit.
// Keep all text input inside this process, including IME composition.
static NSButton *wordButton(NSView *v, NSString *name) {
    if ([v isKindOfClass:NSButton.class] && [[(NSButton *)v title] isEqual:name]) return (id)v;
    for (NSView *sub in v.subviews) {
        NSButton *b=wordButton(sub,name); if (b) return b;
    }
    return nil;
}
static void testWordEditors(XSettings *s) {
    [prefs() removeObjectForKey:PrefHotwords];
    show(s,DictionaryPage);
    for (int i=0; i<2; i++) {
        NSButton *add=wordButton(s.window.contentView,@"＋ 添加热词");
        assert(add);
        void (^exercise)(NSWindow *)=^(NSWindow *editor) {
            assert(editor);
            NSTextView *text=(id)editor.firstResponder;
            assert([text isKindOfClass:NSTextView.class] && text.editable && !text.string.length);
            if (i==1) {
                [s showPage:GeneralPage]; // Finder reopen
                assert(wordButton(s.window.contentView,@"＋ 添加热词") && "Reopen displaced the active dictionary");
                assert(editor.firstResponder==text);
                [text insertText:@"Rust" replacementRange:NSMakeRange(NSNotFound,0)];
                [wordButton(editor.contentView,@"保存") performClick:nil];
                assert(editor.firstResponder==text && [text.string isEqual:@"Rust"] && savedHotwords().count==1);
                [text selectAll:nil];
                [text setMarkedText:@"daba" selectedRange:NSMakeRange(4,0) replacementRange:NSMakeRange(NSNotFound,0)];
                assert(text.hasMarkedText);
            }
            [text insertText:i?@"大坝":@"Rust" replacementRange:NSMakeRange(NSNotFound,0)];
            assert([text.string isEqual:i?@"大坝":@"Rust"]);
            NSButton *save=wordButton(editor.contentView,@"保存"); assert(save);
            [save performClick:nil];
        };
        // Exercise a regression to a blocking dialog in its own run loop instead of hanging.
        NSTimer *fallback=[NSTimer timerWithTimeInterval:.1 repeats:NO block:^(NSTimer *timer) {
            exercise(NSApp.modalWindow);
        }];
        [NSRunLoop.mainRunLoop addTimer:fallback forMode:NSModalPanelRunLoopMode];
        [add sendAction:add.action to:add.target];
        if (fallback.valid) { [fallback invalidate]; exercise(s.window.attachedSheet); }
        assert(savedHotwords().count==i+1);
    }
    assert(([savedHotwords() isEqual:@[@"Rust",@"大坝"]]));
    [prefs() removeObjectForKey:PrefHotwords];
}
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
#ifdef XASR_NATIVE
    checkStatusIcons();
    NSString *previewIcon=NSProcessInfo.processInfo.environment[@"XASR_PREVIEW_ICON"];
    if (previewIcon) {
        NSImage *icon=[[NSImage alloc] initWithContentsOfFile:previewIcon];
        assert(icon.valid);
        NSApp.applicationIconImage=icon;
    }
#endif
    registerPreferences();
    NSArray *rules=@[@[@"扣",@"字"],@[@"扣得",@"Codex"],@[@"Codex",@"代码"]];
    assert([formatResult(@"用扣得写Codex😄",rules,YES) isEqual:@"用 Codex 写代码😄"]);
    assert([formatResult(@"中A文和B句",@[],YES) isEqual:@"中 A 文和 B 句"]);
    assert([formatResult(@"helloXASR你好",@[],NO) isEqual:@"helloXASR你好"]);
    assert([formatResult(@"abc",@[@[@"a",@"b"],@[@"b",@"c"]],NO) isEqual:@"bcc"]);
    SettingsTest *cmd=[SettingsTest new];
    XSettings *s=[[XSettings alloc] initWithCommands:cmd dual:YES];
#ifdef XASR_SETTINGS_TEST
    BOOL night=[NSProcessInfo.processInfo.environment[@"XASR_PREVIEW_DARK"] boolValue];
    s.window.appearance=[NSAppearance appearanceNamed:night?NSAppearanceNameDarkAqua:NSAppearanceNameAqua];
#endif
    show(s,GeneralPage);
    NSButton *access=control(s.window.contentView,@"CrossAppAccess");
#ifdef XASR_NATIVE
    NSString *locale=NSProcessInfo.processInfo.environment[@"FQ_TEST_LANG"];
    BOOL en=[locale isEqual:@"en"];
    NSImageView *logoView=control(s.window.contentView,@"FlashQuillIcon");
    assert(logoView.image.valid && [logoView.accessibilityLabel isEqual:en ? @"FlashQuill" : @"FlashQuill 闪羽"]);
    assert(NSEqualSizes(logoView.image.size,logoView.bounds.size));
    assert(NSEqualSizes(logoView.bounds.size,NSMakeSize(44,44)));
    NSTextField *primary=nil, *secondary=nil;
    for (NSView *v in logoView.superview.subviews) {
        if ([v isKindOfClass:NSImageView.class]) assert(v==logoView);
        if (![v isKindOfClass:NSTextField.class]) continue;
        NSTextField *line=(NSTextField *)v;
        if ([line.stringValue isEqual:@"FlashQuill"]) { assert(!primary); primary=line; }
        else { assert(!secondary && [line.stringValue isEqual:@"闪羽"]); secondary=line; }
        assert(NSMaxX(v.frame)<NSWidth(v.superview.bounds));
    }
    assert(primary && (en ? !secondary : secondary!=nil));
    if (en) assert(fabs(NSMidY(primary.frame)-NSMidY(logoView.frame))<=.5);
    else {
        assert(NSMinX(primary.frame)==NSMinX(secondary.frame));
        assert(NSMaxY(primary.frame)<=NSMinY(secondary.frame));
        assert(primary.font.pointSize>secondary.font.pointSize);
        assert(fabs(NSMidY(NSUnionRect(primary.frame,secondary.frame))-NSMidY(logoView.frame))<=1);
    }
    if (locale) {
        assert([s.window.title isEqual:en ? @"FlashQuill Settings" : @"FlashQuill 设置"]);
        assert(wordButton(s.window.contentView,en ? @"Test Shortcut" : @"测试快捷键"));
        assert([shortcutName(DefaultShortcut) isEqual:en ? @"Right Cmd ⌘" : @"右 Command ⌘"]);
        NSString *micHelp=[NSBundle.mainBundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"];
        assert([micHelp containsString:en ? @"microphone" : @"听写"]);
        show(s,DictionaryPage);
        assert(wordButton(s.window.contentView,en ? @"＋ Add Term" : @"＋ 添加热词"));
        show(s,AboutPage);
        puts("PASS localized settings, dictionary, shortcut, microphone prompt and About");
        return 0;
    }
    assert([s.window.title isEqual:@"FlashQuill 设置"]);
    checkPersonalDictionary();
    checkSpelledTerms();
    [prefs() setInteger:PunctuationNone forKey:PrefPunctuation];
    [prefs() setBool:NO forKey:PrefNumbers];
    [prefs() setBool:NO forKey:PrefSpaces];
    assert([nativeFinalText(@"你好，今天用XASR节省了25%的时间。",@[])
        isEqual:@"你好，今天用 XASR 节省了25%的时间。"]);
    assert(!wordButton(s.window.contentView,@"输入"));
    assert(wordButton(s.window.contentView,@"通用") && wordButton(s.window.contentView,@"我的词典"));
    assert([punctuatedText(@"好。真的？",PunctuationCompact) isEqual:@"好。真的？"]);
    assert([punctuatedText(@"好。真的。",PunctuationCompact) isEqual:@"好。真的"]);
    assert([punctuatedText(@"好。",PunctuationFull) isEqual:@"好。"]);
    assert([punctuatedText(@"2.5...",PunctuationCompact) isEqual:@"2.5..."]);
    assert([punctuatedText(@"你好！ “请用 Node.js v2.0.1，12:30 到。”",PunctuationNone)
        isEqual:@"你好 请用 Node.js v2.0.1 12:30 到"]);
    assert([punctuatedText(@"C++、C# 和 X-ASR：1,000.25，25%！",PunctuationNone)
        isEqual:@"C++ C# 和 X-ASR 1,000.25 25%"]);
    assert([punctuatedText(@"Hi, don't! test@open.ai，https://a.co/p?q=1&b=2。",PunctuationNone)
        isEqual:@"Hi don't test@open.ai https://a.co/p?q=1&b=2"]);
    assert(!punctuatedText(@"？！……",PunctuationNone).length);
    NSButton *test=wordButton(s.window.contentView,@"测试快捷键");
    NSPopUpButton *keys=control(s.window.contentView,PrefShortcut);
    assert(keys && keys.enabled && [keys.selectedItem.representedObject intValue]==kVK_RightCommand);
    assert([keys.selectedItem.title isEqual:@"右 Command ⌘（默认）"]);
    assert(control(s.window.contentView,PrefDevice) && !control(s.window.contentView,PrefLabel));
    NSButton *about=wordButton(s.window.contentView,@"关于");
    NSButton *dictionary=wordButton(s.window.contentView,@"我的词典");
    assert(!wordButton(s.window.contentView,@"音频") && about && about.tag==AboutPage);
    assert(NSMinY(about.frame)>NSMaxY(dictionary.frame));
    for (NSNumber *number in modifierChoices()) {
        UInt16 key=number.unsignedShortValue;
        [keys selectItemAtIndex:[keys indexOfItemWithRepresentedObject:number]];
        [keys sendAction:keys.action to:keys.target];
        assert(savedShortcut()==key);
        OptionState held={0};
        NSUInteger flags=shortcutGroup(key)|shortcutSide(key);
        assert(sampleModifier(&held,key,YES,flags,1)==Down);
        assert(sampleModifier(&held,key,YES,flags,1)==Query);
        assert(sampleModifier(&held,key,NO,0,1)==Up);
        assert(sampleModifier(&held,key,YES,flags|NSEventModifierFlagShift,1)==Query);
        assert(sampleModifier(&held,key,NO,0,1)==Query);
        assert(sampleModifier(&held,key,YES,flags,1)==Down);
        assert(sampleModifier(&held,key,NO,0,2)==Chord);
    }
    [keys selectItemAtIndex:[keys indexOfItemWithRepresentedObject:@(EitherOption)]];
    [keys sendAction:keys.action to:keys.target];
    assert(savedShortcut()==EitherOption && !shortcutProblem(EitherOption));
    assert([keys.selectedItem.title isEqual:@"左右 Option 均可"]);
    NSUInteger alt=NSEventModifierFlagOption;
    assert(!modifierDown(kVK_RightOption,alt|NX_DEVICELALTKEYMASK));
    assert(!modifierDown(kVK_Option,alt|NX_DEVICERALTKEYMASK));
    assert([observedModifiers(alt|NX_DEVICELALTKEYMASK) containsString:@"左 Option"]);
    assert([observedModifiers(NSEventModifierFlagCommand|NX_DEVICERCMDKEYMASK) containsString:@"右 Command"]);
    for (NSNumber *bits in @[@0,@(NX_DEVICELALTKEYMASK),@(NX_DEVICERALTKEYMASK)]) {
        OptionState held={0};
        NSUInteger flags=alt|bits.unsignedIntegerValue;
        assert(modifierDown(EitherOption,flags) && !modifierDown(EitherOption,0));
        assert(sampleModifier(&held,EitherOption,YES,flags,1)==Down);
        assert(sampleModifier(&held,EitherOption,YES,flags,1)==Query);
        assert(sampleModifier(&held,EitherOption,NO,0,1)==Up);
        assert(sampleModifier(&held,EitherOption,YES,flags,1)==Down);
        assert(sampleModifier(&held,EitherOption,NO,0,2)==Chord);
        assert(sampleModifier(&held,EitherOption,YES,flags|NSEventModifierFlagCommand,2)==Query);
        assert(sampleModifier(&held,EitherOption,NO,0,2)==Query);
        assert(sampleModifier(&held,EitherOption,YES,alt|NX_DEVICELALTKEYMASK|NX_DEVICERALTKEYMASK,2)==Query);
    }
    assert(shortcutProblem(kVK_ANSI_A));
    assert(shortcutProblem(shortcutFromKey(kVK_ANSI_C,NSEventModifierFlagCommand)));
    assert(shortcutProblem(shortcutFromKey(kVK_Space,NSEventModifierFlagControl)));
    UInt32 custom=shortcutFromKey(kVK_ANSI_K,NSEventModifierFlagControl|NSEventModifierFlagShift);
    assert(!shortcutProblem(custom) && [shortcutName(custom) isEqual:@"⌃⇧K"]);
    // NSAlert may order its parent on screen while dismissing the sheet.
    s.window.alphaValue=0;
    [s.window setFrameOrigin:NSMakePoint(-32000,-32000)];
    [keys selectItemAtIndex:keys.numberOfItems-1];
    [keys sendAction:keys.action to:keys.target];
    __block NSWindow *sheet=s.window.attachedSheet;
    assert(sheet);
    NSButton *save=wordButton(sheet.contentView,@"保存");
    assert(save && !save.enabled);
    void (^modifier)(UInt16,NSUInteger)=^(UInt16 key,NSUInteger flags) {
        [NSApp sendEvent:[NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint
            modifierFlags:flags timestamp:0 windowNumber:sheet.windowNumber
            context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:key]];
    };
    modifier(kVK_RightCommand,NSEventModifierFlagCommand|NX_DEVICERCMDKEYMASK);
    modifier(kVK_RightCommand,0);
    assert(save.enabled);
    [save performClick:nil];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
    assert(savedShortcut()==kVK_RightCommand);
    [keys selectItemAtIndex:keys.numberOfItems-1];
    [keys sendAction:keys.action to:keys.target];
    sheet=s.window.attachedSheet;
    save=wordButton(sheet.contentView,@"保存");
    assert(sheet && save && !save.enabled);
    modifier(kVK_Control,NSEventModifierFlagControl|NX_DEVICELCTLKEYMASK);
    modifier(kVK_Shift,NSEventModifierFlagControl|NSEventModifierFlagShift);
    assert(!save.enabled);
    for (NSNumber *flags in @[@0,@(NSEventModifierFlagControl|NSEventModifierFlagShift)]) {
        NSEvent *e=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:flags.unsignedIntegerValue timestamp:0 windowNumber:sheet.windowNumber
            context:nil characters:@"k" charactersIgnoringModifiers:@"k" isARepeat:NO keyCode:kVK_ANSI_K];
        [NSApp sendEvent:e];
        assert(save.enabled==(flags.unsignedIntegerValue!=0));
    }
    modifier(kVK_Shift,NSEventModifierFlagControl);
    modifier(kVK_Control,0);
    [save performClick:nil];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
    [s.window orderOut:nil];
    assert(savedShortcut()==custom && [keys.selectedItem.title isEqual:@"⌃⇧K"]);
    [s saveShortcut:DefaultShortcut];
#else
    NSButton *test=wordButton(s.window.contentView,@"测试右 ⌥");
#endif
    assert(access && !access.enabled && test.enabled);
    NSButton *mic=control(s.window.contentView,@"MicrophoneAccess");
    NSTextField *hint=control(s.window.contentView,@"ShortcutHint");
    assert(mic && !mic.hidden && mic.superview==access.superview);
    assert(test.superview!=access.superview && hint.superview==test.superview);
    [s updateTrusted:NO microphone:AVAuthorizationStatusAuthorized testing:NO result:nil state:Idle pending:NO];
    assert(access.enabled && !test.enabled);
    assert([hint.stringValue containsString:@"跨应用"]);
    [s updateTrusted:YES microphone:AVAuthorizationStatusAuthorized testing:NO result:nil state:Idle pending:NO];
    assert(!access.enabled && test.enabled && !mic.enabled && !mic.hidden);
    assert([hint.stringValue containsString:@"输入法"]);
    [s updateTrusted:YES microphone:AVAuthorizationStatusDenied testing:NO result:nil state:Idle pending:NO];
    assert(!access.enabled && test.enabled && mic.enabled && [mic.title isEqual:@"打开设置"]);
    assert([hint.stringValue containsString:@"麦克风"]);
    [s updateTrusted:NO microphone:AVAuthorizationStatusNotDetermined testing:NO result:nil state:Idle pending:NO];
    assert(access.enabled && mic.enabled && [mic.title isEqual:@"允许麦克风"] && !test.enabled);
    [s updateTrusted:YES microphone:AVAuthorizationStatusAuthorized testing:YES result:nil state:Idle pending:NO];
    assert(test.enabled && !mic.enabled && !access.enabled && [hint.stringValue containsString:@"不会录音"]);
    [s updateTrusted:YES microphone:AVAuthorizationStatusAuthorized testing:NO result:nil state:Held pending:NO];
    assert(!test.enabled && !mic.enabled && !access.enabled);
    for(int i=0;i<5;i++) show(s,i);
    show(s,InputPage);
    MistSwitch *live=control(s.window.contentView,PrefLive);
    MistSwitch *tint=control(s.window.contentView,PrefTint);
#ifdef XASR_NATIVE
    assert(!live && !tint && releases==0);
    assert(!keys.enabled);
    assert(control(s.window.contentView,PrefShortcut));
    for (NSString *key in @[PrefPunctuation,PrefPeriod,PrefNumbers,PrefSpaces])
        assert(!control(s.window.contentView,key));
    [prefs() removeObjectForKey:PrefPunctuation];
    [prefs() removeObjectForKey:PrefSpaces];
    [prefs() removeObjectForKey:PrefNumbers];
#else
    assert(live && tint && live.state && tint.enabled);
    live.state=NSControlStateValueOff;
    [live sendAction:live.action to:live.target];
    assert(!tint.enabled && ![prefs() boolForKey:PrefLive] && releases==1);
    const int releasesBeforeITN=releases;
    MistSwitch *numbers=control(s.window.contentView,PrefNumbers);
    assert(numbers.enabled && numbers.state==NSControlStateValueOn);
    numbers.state=NSControlStateValueOff;
    [numbers sendAction:numbers.action to:numbers.target];
    assert(![prefs() boolForKey:PrefNumbers] && releases==releasesBeforeITN);
    show(s,GeneralPage); show(s,InputPage);
    assert(![(MistSwitch *)control(s.window.contentView,PrefNumbers) state]);
    [prefs() removeObjectForKey:PrefNumbers];
    assert([prefs() boolForKey:PrefNumbers]);
    assert(![(MistSwitch *)control(s.window.contentView,PrefLive) state]);
    live=control(s.window.contentView,PrefLive);
    live.state=NSControlStateValueOn;
    [live sendAction:live.action to:live.target];
    assert([prefs() boolForKey:PrefLive] && [(MistSwitch *)control(s.window.contentView,PrefTint) isEnabled] && releases==1);
    [prefs() removeObjectForKey:PrefLive];
    assert([prefs() boolForKey:PrefLive]);
#endif
    NSMenu *menu=[NSMenu new];
    fillDevices(menu,cmd,NULL);
    assert(menu.numberOfItems>0 && [menu itemAtIndex:0].state==NSControlStateValueOn);
    chooseDevice(@"missing-test-device"); fillDevices(menu,cmd,NULL);
    assert(!menu.itemArray.lastObject.enabled && menu.itemArray.lastObject.state==NSControlStateValueOn);
    show(s,AudioPage);
    [prefs() removeObjectForKey:PrefDevice];
    [s refreshDevice];
    NSString *err=nil;
    NSArray *added=mergedHotwords(@[],@"Codex\nClaude    Code\nCodex\n大坝",-1,&err);
    assert(([added isEqual:@[@"Codex",@"Claude Code",@"大坝"]]));
    assert(!mergedHotwords(added,@"Rust\n渥太华",-1,&err) && [err containsString:@"第 2 行"]);
    assert(!mergedHotwords(added,@"Codex",2,&err));
    NSArray *edited=mergedHotwords(added,@"X-ASR",2,&err);
    assert([edited[2] isEqual:@"X-ASR"] && [added[2] isEqual:@"大坝"]);
    [prefs() setObject:edited forKey:PrefHotwords];
    show(s,DictionaryPage);
#ifdef XASR_NATIVE
    assert(!control(s.window.contentView,PrefWide));
    [prefs() setBool:NO forKey:PrefWide];
    show(s,DictionaryPage);
    assert(!control(s.window.contentView,PrefWide));
    [prefs() removeObjectForKey:PrefWide];
    MistSwitch *tech=control(s.window.contentView,PrefTech);
    assert(tech.enabled && tech.state && techHotwords().count==135);
    assert([activeHotwords() componentsSeparatedByString:@"\n"].count==135);
    NSMutableArray *personal=[NSMutableArray arrayWithObject:@"codex"];
    for (int i=1; i<128; ++i) [personal addObject:[NSString stringWithFormat:@"word%d",i]];
    [prefs() setObject:personal forKey:PrefHotwords];
    NSArray *combined=[activeHotwords() componentsSeparatedByString:@"\n"];
    assert(combined.count==262 && [combined.firstObject isEqual:@"codex"]);
    assert(![combined containsObject:@"Codex"] && [combined containsObject:@"OpenClaw"]);
    [prefs() setObject:edited forKey:PrefHotwords];
    [tech performClick:nil];
    assert(tech.state==NSControlStateValueOff);
#endif
    assert([activeHotwords() isEqual:@"Codex\nClaude Code\nX-ASR"]);
    MistSwitch *boost=control(s.window.contentView,PrefBoost);
    assert(boost && boost.state);
    boost.state=NSControlStateValueOff; [boost sendAction:boost.action to:boost.target];
    assert(!activeHotwords().length && savedHotwords().count==3);
#ifdef XASR_NATIVE
    assert(!tech.enabled);
    [prefs() removeObjectForKey:PrefTech];
#endif
    [prefs() removeObjectForKey:PrefBoost];
    [prefs() removeObjectForKey:PrefHotwords];
    [prefs() setObject:rules forKey:PrefRules];
    show(s,DictionaryPage);
    NSSegmentedControl *tabs=[NSSegmentedControl new];
    tabs.segmentCount=2; tabs.selectedSegment=1; [s chooseList:tabs];
    assert([s.rules isEqual:rules]);
    [prefs() removeObjectForKey:PrefRules];
    tabs.selectedSegment=0; [s chooseList:tabs];
    testWordEditors(s);
    [s stopMeter]; [s close];
#ifdef XASR_NATIVE
    puts("PASS native navigation, left/right/generic Option, single and combination recording, fixed input settings and hidden input page");
#endif
    puts("PASS two permission controls, shortcut readiness, per-app devices, persistence, draft toggles, hotword import, consecutive editors, validation retry, IME, reopen, pause, spacing and nonrecursive corrections");
} }
