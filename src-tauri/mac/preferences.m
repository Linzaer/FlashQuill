#import "localization.h"
#import "settings.h"
#import <CoreAudio/CoreAudio.h>

void registerPreferences(void) {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        PrefLabel:@YES, PrefNumbers:@YES,
#ifdef XASR_NATIVE
        PrefTech:@YES, PrefLive:@NO, PrefTint:@NO,
#else
        PrefLive:@YES, PrefTint:@YES,
#endif
        PrefRules:@[], PrefHotwords:@[], PrefBoost:@YES
    }];
}

// Device UIDs belong to this app only. Never change the Mac's default input.
static NSString *deviceString(AudioDeviceID device, AudioObjectPropertySelector key) {
    AudioObjectPropertyAddress addr = {key, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    CFStringRef string = NULL;
    UInt32 n = sizeof string;
    if (AudioObjectGetPropertyData(device,&addr,0,NULL,&n,&string)) return nil;
    return CFBridgingRelease(string);
}

static NSArray *inputs(void) {
    AudioObjectPropertyAddress devices = {kAudioHardwarePropertyDevices,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
    AudioObjectPropertyAddress streams = {kAudioDevicePropertyStreams,kAudioObjectPropertyScopeInput,kAudioObjectPropertyElementMain};
    UInt32 n = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,&devices,0,NULL,&n) || !n) return @[];
    NSMutableData *data = [NSMutableData dataWithLength:n];
    AudioDeviceID *ids = data.mutableBytes;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject,&devices,0,NULL,&n,ids)) return @[];
    NSMutableArray *result = [NSMutableArray array];
    for (UInt32 i=0; i<n/sizeof(*ids); ++i) {
        UInt32 bytes=0;
        if (AudioObjectGetPropertyDataSize(ids[i],&streams,0,NULL,&bytes) || !bytes) continue;
        NSString *uid = deviceString(ids[i],kAudioDevicePropertyDeviceUID);
        NSString *name = deviceString(ids[i],kAudioObjectPropertyName);
        if (uid.length && name.length) [result addObject:@[uid,name]];
    }
    return result;
}

NSString *systemInputUID(void) {
    AudioObjectPropertyAddress addr={kAudioHardwarePropertyDefaultInputDevice,
        kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
    AudioDeviceID device=kAudioObjectUnknown;
    UInt32 size=sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject,&addr,0,NULL,&size,&device) ||
        device==kAudioObjectUnknown) return nil;
    return deviceString(device,kAudioDevicePropertyDeviceUID);
}

BOOL inputAvailable(NSString *uid) {
    for (NSArray *device in inputs()) if ([device[0] isEqual:uid]) return YES;
    return NO;
}

// Registered once for the lifetime of the menu-bar process.
void watchInputs(dispatch_block_t changed) {
    for (NSNumber *key in @[@(kAudioHardwarePropertyDevices),@(kAudioHardwarePropertyDefaultInputDevice)]) {
        AudioObjectPropertyAddress addr={key.unsignedIntValue,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
        AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject,&addr,dispatch_get_main_queue(),
            ^(UInt32 count,const AudioObjectPropertyAddress *addresses){ changed(); });
    }
}

NSString *selectedUID(void) {
    return [NSUserDefaults.standardUserDefaults stringForKey:PrefDevice] ?: @"";
}

void fillDevices(NSMenu *menu, id receiver, SEL action) {
    NSString *selected = selectedUID();
    [menu removeAllItems];
    NSMutableArray *list = [NSMutableArray arrayWithObject:@[@"",FQL(@"跟随系统")]];
    [list addObjectsFromArray:inputs()];
    BOOL missing = YES;
    for (NSArray *entry in list) if ([entry[0] isEqual:selected]) missing = NO;
    if (missing) [list addObject:@[selected,FQL(@"设备离线 · 暂用系统默认")]];
    for (NSArray *entry in list) {
        NSMenuItem *item = [menu addItemWithTitle:entry[1] action:action keyEquivalent:@""];
        item.target = receiver;
        item.representedObject = entry[0];
        item.state = [entry[0] isEqual:selected] ? NSControlStateValueOn : NSControlStateValueOff;
        if (missing && item.state) item.enabled = NO;
    }
}

void chooseDevice(id represented) {
    if ([represented isKindOfClass:NSString.class])
        [NSUserDefaults.standardUserDefaults setObject:represented forKey:PrefDevice];
}

OSStatus assignInput(AudioQueueRef queue, NSString *uid) {
    if (!uid.length) return noErr;
    CFStringRef value = (__bridge CFStringRef)uid;
    return AudioQueueSetProperty(queue,kAudioQueueProperty_CurrentDevice,&value,sizeof(value));
}

// Match literal rules in one pass, longest first. Never feed replacements
// back through the dictionary, and never read text from the destination.
NSString *formatResult(NSString *text, NSArray *rules, BOOL spaces) {
    if (rules.count) {
        NSMutableArray *keys = [NSMutableArray array];
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        for (NSArray *rule in rules) {
            if (![rule isKindOfClass:NSArray.class] || rule.count!=2 ||
                ![rule[0] isKindOfClass:NSString.class] || ![rule[1] isKindOfClass:NSString.class] ||
                ![rule[0] length] || ![rule[1] length]) continue;
            [keys addObject:rule[0]];
            values[rule[0]]=rule[1];
        }
        [keys sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return [@(b.length) compare:@(a.length)];
        }];
        NSMutableString *out = [NSMutableString string];
        for (NSUInteger i=0; i<text.length;) {
            NSString *found = nil;
            for (NSString *key in keys) {
                if (i+key.length<=text.length && [text compare:key options:NSLiteralSearch
                        range:NSMakeRange(i,key.length)]==NSOrderedSame) { found=key; break; }
            }
            if (found) { [out appendString:values[found]]; i+=found.length; }
            else {
                NSRange range = [text rangeOfComposedCharacterSequenceAtIndex:i];
                [out appendString:[text substringWithRange:range]];
                i = NSMaxRange(range);
            }
        }
        text=out;
    }
    if (spaces) {
        for (NSString *pattern in @[@"(\\p{Han})([A-Za-z])", @"([A-Za-z])(\\p{Han})"]) {
            text = [text stringByReplacingOccurrencesOfString:pattern withString:@"$1 $2"
                options:NSRegularExpressionSearch range:NSMakeRange(0,text.length)];
        }
    }
    return text;
}

// User-entered phrases stay literal in preferences. Only the recognizer
// constructs the slash-delimited token string.
NSArray<NSString *> *savedHotwords(void) {
    NSArray *raw=[NSUserDefaults.standardUserDefaults arrayForKey:PrefHotwords];
    NSMutableArray *words=[NSMutableArray array];
    for (id word in raw) {
        if ([word isKindOfClass:NSString.class] && [word length] && [word length]<=64 &&
            [word rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location==NSNotFound && words.count<128)
            [words addObject:word];
    }
    return words;
}

#ifdef XASR_NATIVE
NSArray<NSString *> *techHotwords(void) {
    static NSArray *list;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
#ifdef XASR_SETTINGS_TEST
        NSString *path=@"resources/ai-programming.txt";
#else
        NSString *path=[NSBundle.mainBundle pathForResource:@"ai-programming" ofType:@"txt"];
#endif
        NSString *raw=path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
        NSMutableArray *words=[NSMutableArray array];
        [raw enumerateLinesUsingBlock:^(NSString *word, BOOL *stop) {
            if (word.length) [words addObject:word];
        }];
        list=[words copy];
    });
    return list;
}
#endif

NSString *activeHotwords(void) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:PrefBoost]) return @"";
    NSArray<NSString *> *personal=savedHotwords();
#ifdef XASR_NATIVE
    if ([NSUserDefaults.standardUserDefaults boolForKey:PrefTech]) {
        NSMutableArray *words=[personal mutableCopy];
        NSMutableSet *overrides=[NSMutableSet set];
        for (NSString *word in personal)
            if (hotword_supported(word.UTF8String)) [overrides addObject:word.lowercaseString];
        for (NSString *word in techHotwords())
            if (![overrides containsObject:word.lowercaseString]) [words addObject:word];
        return [words componentsJoinedByString:@"\n"];
    }
#endif
    return [personal componentsJoinedByString:@"\n"];
}

// Batch validation is atomic. Collapse spaces inside phrases without changing
// capitalization, and preserve the original order when dropping duplicates.
NSArray *mergedHotwords(NSArray *current, NSString *input, NSInteger index, NSString **error) {
    NSMutableArray *merged=[current mutableCopy];
    BOOL editing=index>=0;
    NSCharacterSet *breaks=NSCharacterSet.newlineCharacterSet;
    if (editing && (index>=(NSInteger)current.count || [input rangeOfCharacterFromSet:breaks].location!=NSNotFound)) {
        *error=FQL(@"编辑时只能填写一条热词"); return nil;
    }
    input=[input stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    NSInteger line=0;
    for (NSString *raw in [input componentsSeparatedByCharactersInSet:breaks]) {
        line++;
        NSString *trimmed=[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *word=[trimmed stringByReplacingOccurrencesOfString:@"\\s+" withString:@" "
            options:NSRegularExpressionSearch range:NSMakeRange(0,trimmed.length)];
        if (!word.length) continue;
        if (word.length>64 || [word rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound ||
            !hotword_supported(word.UTF8String)) {
            *error=[NSString stringWithFormat:FQL(@"第 %ld 行%@"),(long)line,word.length>64?FQL(@"超过 64 个字符"):FQL(@"含模型不支持的字或符号，请修改后保存")];
            return nil;
        }
        NSInteger found=[merged indexOfObject:word];
        if (editing) {
            if (found!=NSNotFound && found!=index) { *error=FQL(@"这个热词已存在"); return nil; }
            merged[index]=word;
            return merged;
        }
        if (found!=NSNotFound) continue;
        if (merged.count>=128) { *error=FQL(@"最多保留 128 条热词，请精简后再试"); return nil; }
        [merged addObject:word];
    }
    if (merged.count==current.count) { *error=FQL(@"请填写尚未添加的热词"); return nil; }
    return merged;
}

#ifdef XASR_NATIVE
// Keep all model punctuation and always separate adjacent Han and Latin text.
// Ignore the retired native preferences, including those from older installs.
NSString *nativeFinalText(NSString *text, NSArray *rules) {
    text=formatResult(text,rules,YES);
    // The normal Latin/Han boundary misses the version digit in "IPv6网络".
    // Restrict the extra space to recognized technical identifiers.
    return [text stringByReplacingOccurrencesOfString:@"(?<![A-Za-z0-9_./@#-])(IPv[46]|M[1-9]|INT(?:4|8|16|32|64)|FP(?:8|16|32|64)|BF16)(?=\\p{Han})"
        withString:@"$1 " options:NSRegularExpressionSearch range:NSMakeRange(0,text.length)];
}

NSString *punctuatedText(NSString *text, PunctuationMode mode) {
    if (mode==PunctuationFull) return text;
    if (mode==PunctuationCompact) {
        if ([text hasSuffix:@"。"] || ([text hasSuffix:@"."] && ![text hasSuffix:@".."]))
            return [[text substringToIndex:text.length-1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        return text;
    }
    // Match URLs and intra-token punctuation first. Only the last alternative
    // represents a sentence boundary. Keep technical symbols like +, #, %, /.
    static NSRegularExpression *tokens;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tokens=[NSRegularExpression regularExpressionWithPattern:
            @"((?:https?://|www\\.)[!-~]*[A-Za-z0-9/#_=%~-]|"
             "(?<=[A-Za-z0-9])[.'](?=[A-Za-z0-9])|(?<=[0-9])[:,](?=[0-9]))"
             "|[，。！？、；：…—「」『』《》“”‘’（）【】〈〉〔〕,.!?;:\"'()\\[\\]]"
            options:NSRegularExpressionCaseInsensitive error:NULL];
    });
    NSMutableString *out=[NSMutableString string];
    __block NSUInteger start=0;
    NSCharacterSet *spaces=NSCharacterSet.whitespaceAndNewlineCharacterSet;
    void (^append)(NSUInteger)=^(NSUInteger end) {
        NSString *part=[[text substringWithRange:NSMakeRange(start,end-start)] stringByTrimmingCharactersInSet:spaces];
        if (!part.length) return;
        if (out.length) [out appendString:@" "];
        [out appendString:part];
    };
    [tokens enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length)
        usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
            if (!match || [match rangeAtIndex:1].location!=NSNotFound) return;
            append(match.range.location);
            start=NSMaxRange(match.range);
        }];
    append(text.length);
    return out;
}
#endif
