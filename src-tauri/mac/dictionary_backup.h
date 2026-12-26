#import "localization.h"
// Only personal entries travel with a backup. Keep imports side-effect free
// until both lists pass validation and the user confirms replacement.
static const NSUInteger backupLimit=2*1024*1024;

static NSDictionary *dictionaryData(NSArray *words, NSArray *rules) {
    return @{@"format":@"XASR.dictionary", @"version":@1, @"hotwords":words, @"corrections":rules};
}

static NSDictionary *decodeDictionary(NSData *data, NSString **error) {
    *error=FQL(@"请选择闪羽导出的词典 JSON 文件（最大 2 MB）。");
    if (!data.length || data.length>backupLimit) return nil;
    NSDictionary *obj=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![obj isKindOfClass:NSDictionary.class] || ![obj[@"format"] isEqual:@"XASR.dictionary"] ||
        ![obj[@"version"] isEqual:@1] || CFGetTypeID((__bridge CFTypeRef)obj[@"version"])==CFBooleanGetTypeID())
        return nil;
    NSArray *words=obj[@"hotwords"], *rules=obj[@"corrections"];
    if (![words isKindOfClass:NSArray.class] || ![rules isKindOfClass:NSArray.class]) return nil;
    *error=FQL(@"热词无效或重复，最多支持 128 条。");
    if (words.count>128) return nil;
    for (id word in words)
        if (![word isKindOfClass:NSString.class] || ![word length] || [word length]>64) return nil;
    if (words.count && ![mergedHotwords(@[],[words componentsJoinedByString:@"\n"],-1,error) isEqual:words])
        return nil;
    *error=FQL(@"纠错规则无效或存在冲突，请检查识别结果和替换内容。");
    NSMutableSet *seen=[NSMutableSet set];
    for (NSArray *pair in rules) {
        if (![pair isKindOfClass:NSArray.class] || pair.count!=2) return nil;
        for (NSString *part in pair)
            if (![part isKindOfClass:NSString.class] || !part.length || part.length>128 ||
                ![part isEqual:[part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]] ||
                [part rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound) return nil;
        if ([pair[0] isEqual:pair[1]] || [seen containsObject:pair[0]]) return nil;
        [seen addObject:pair[0]];
    }
    *error=nil;
    return dictionaryData(words,rules);
}
