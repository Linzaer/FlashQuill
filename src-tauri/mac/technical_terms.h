// Final text only. Match known terms in Chinese speech or a standalone abbreviation.
// Literal personal rules and personal spellings always take precedence.
static NSString *technicalText(NSString *text, NSArray *personal, NSArray *rules) {
    static NSRegularExpression *terms, *han, *ai, *code, *hardware, *precision, *network, *model;
    static NSRegularExpression *assistantTask, *cloudContext, *localModel, *modelSuffix, *properNoun;
    static NSDictionary *names, *aliases, *numberNames;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSRegularExpression *(^regex)(NSString *)=^NSRegularExpression *(NSString *pattern) {
            NSError *error=nil;
            NSRegularExpression *result=[NSRegularExpression regularExpressionWithPattern:pattern
                options:NSRegularExpressionCaseInsensitive error:&error];
            NSCAssert(result,@"%@",error);
            return result;
        };
        han=regex(@"\\p{Han}");
        ai=regex(@"模型|推理|对话|智能体|提示词|大语言|生成|总结|人工智能|识别|语音|翻译");
        code=regex(@"修改|代码|编程|开发|项目|配置|运行|安装|脚本|编译|仓库|打开|启动|调试|终端|命令行");
        model=regex(@"模型|推理|智能体|提示词|人工智能|大语言|开源权重|ChatGPT|OpenAI|Claude|LLM|Gemini");
        hardware=regex(@"芯片|处理器|苹果|电脑|性能|运行|测试|推理|兼容|适配|Mac|Apple");
        precision=regex(@"量化|精度|模型|推理|训练|权重|浮点|整数|格式|类型|存储|显存|比特");
        network=regex(@"地址|网络|域名|路由|公网|内网|代理|协议|服务器|端口");
        assistantTask=regex(@"代码|编程|重构|函数|脚本|仓库|报错|修复|单元测试|命令行|终端|上下文|智能体|项目结构|添加技能|增加.{0,3}技能|Codex|Anthropic|"
                             @"写.{0,6}(?:工具|程序|项目|应用|页面)|项目.{0,20}写|修改.{0,5}文件|(?:跑|生成).{0,4}测试");
        cloudContext=regex(@"谷歌|Google|GCP|云端|云开发|云服务|云计算|插件|扩展|通话|呼叫|电话|会议|绘图|画图|图表|曲线|天气|气温");
        localModel=regex(@"模型|推理|量化|部署|拉取|安装|启动|服务|端口|接口|配置|下载|客户端|命令行|终端|版本|本地运行|没装|卸载|跑得动");
        modelSuffix=regex(@"^[ ]*[,，][ ]*(?:服务|模型|接口|端口)");
        properNoun=regex(@"人名|名字|名叫|姓名|团队|先生|女士|同学|朋友|英文单词|拼写|翻译");
        // Allow spoken letters and split brand names, but never join
        // arbitrary words, URLs, paths or parts of code identifiers.
        NSArray *canonical=@[@"ChatGPT",@"OpenAI",@"GitHub",@"GitLab",@"PyTorch",@"DeepSeek",
            @"SwiftUI",@"SenseVoice",@"TypeScript",@"JavaScript",@"TensorFlow",@"VS Code",
            @"Node.js",@"Xcode",@"macOS",@"iOS",@"Claude Code",@"Ollama",@"Codex",@"FastAPI",
            @"ONNX",@"JSON",@"API",@"SDK",@"LLM",@"MCP",@"GPU",@"CPU",@"ASR",@"TTS",@"MLX",
            // Longer spellings first: HTTP must not consume the prefix of H T T P S.
            @"IPv4",@"IPv6",@"HTTPS",@"HTTP",@"DNS",@"VPN",@"TCP",@"UDP",@"SSH",@"URL",
            @"USB",@"HTML",@"CSS",@"SQL",@"GPT",@"XASR",@"NLP",@"CER",@"WER",
            @"CLI",@"XML",@"YAML",@"CUDA",@"LoRA",@"WebSocket",@"GraphQL"];
        NSMutableDictionary *map=[NSMutableDictionary dictionary];
        NSMutableArray *patterns=[NSMutableArray array];
        for (NSString *word in canonical) {
            NSString *key=[[word.lowercaseString stringByReplacingOccurrencesOfString:@" " withString:@""]
                stringByReplacingOccurrencesOfString:@"." withString:@""];
            map[key]=word;
            NSMutableArray *letters=[NSMutableArray array];
            for (NSUInteger i=0;i<key.length;i++) [letters addObject:[key substringWithRange:NSMakeRange(i,1)]];
            [patterns addObject:[letters componentsJoinedByString:@"[ ]*"]];
        }
        // Match only known hardware and data type widths. Do not convert
        // arbitrary letter + number sequences or prefixes of longer numbers.
        NSDictionary *widths=@{@"M":@[@1,@2,@3,@4,@5,@6,@7,@8,@9],
            @"INT":@[@4,@8,@16,@32,@64], @"FP":@[@8,@16,@32,@64], @"BF":@[@16]};
        NSDictionary *spoken=@{@1:@"一",@2:@"二",@3:@"三",@4:@"四",@5:@"五",@6:@"六",
            @7:@"七",@8:@"八",@9:@"九",@16:@"十六",@32:@"三十二",@64:@"六十四"};
        NSMutableDictionary *numbers=[NSMutableDictionary dictionary];
        for (NSString *prefix in widths) {
            for (NSNumber *width in widths[prefix]) {
                NSString *name=[prefix stringByAppendingString:width.stringValue];
                numbers[name.lowercaseString]=name;
                numbers[[prefix.lowercaseString stringByAppendingString:spoken[width]]]=name;
            }
        }
        numberNames=[numbers copy];
        [patterns addObjectsFromArray:@[
            @"(?:m|i *n *t|f *p|b *f) *(?:[0-9]+|[一二三四五六七八九十]+)(?![一二三四五六七八九十百千万个件次下起点样定直切般些种步边天分钟台])",
            @"i +p(?! +v)", @"a +i"]];
        map[@"ip"]=@"IP";
        map[@"ai"]=@"AI";
        names=[map copy];
        aliases=@{@"clockcode":@"Claude Code",@"clotcode":@"Claude Code",@"notejs":@"Node.js",
                  @"cloudcode":@"Claude Code",@"cloudcall":@"Claude Code",
                  @"claudcode":@"Claude Code",@"claudcall":@"Claude Code",
                  @"clockcall":@"Claude Code",@"clockhold":@"Claude Code",@"cloudhold":@"Claude Code",
                  @"plotcode":@"Claude Code",@"plothod":@"Claude Code",@"plothold":@"Claude Code",
                  @"cloudcold":@"Claude Code",@"cloudhot":@"Claude Code",@"clotcoat":@"Claude Code",
                  @"克劳德code":@"Claude Code",
                  @"奥拉玛":@"Ollama",@"奥利玛":@"Ollama",@"olama":@"Ollama",
                  @"奥拉马":@"Ollama",@"欧拉马":@"Ollama",@"欧拉玛":@"Ollama",
                  @"deepc":@"DeepSeek",@"deepsick":@"DeepSeek",
                  @"deepsea":@"DeepSeek",@"sensorvoice":@"SenseVoice"};
        [patterns addObjectsFromArray:@[@"node[ ]*\\.[ ]*js",@"(?:clock|clot) +code",@"note +j +s",
                                        @"(?:cloud|claud) *(?:code|call)",@"(?:cloud|clock) +hold",@"clock +call",
                                        @"plot *(?:code|hod|hold)",@"cloud +(?:cold|hot)",@"clot +coat",
                                        @"克劳德 *code",@"(?:[奥欧]拉[马玛]|奥利玛)",@"o *lama",
                                        @"deep +(?:sea|c|sick)",@"sensor +voice"]];
        terms=regex([NSString stringWithFormat:
            @"(?<![A-Za-z0-9_./@#-])(?:%@)(?!://|[A-Za-z0-9_/@-]|\\.[A-Za-z0-9])",
            [patterns componentsJoinedByString:@"|"]]);
    });
    NSRange all=NSMakeRange(0,text.length);
    BOOL mixed=[han firstMatchInString:text options:0 range:all]!=nil;
    // An isolated acronym can be dictated without a Chinese carrier sentence.
    // Leave running English prose alone (e.g. "a pi approximation").
    NSString *standalone=mixed ? nil : [text stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@" 。！？.!?"]];
    NSMutableString *result=nil;
    for (NSTextCheckingResult *match in [terms matchesInString:text options:0 range:all].reverseObjectEnumerator) {
        NSString *raw=[text substringWithRange:match.range];
        NSString *key=[[raw.lowercaseString stringByReplacingOccurrencesOfString:@" " withString:@""]
            stringByReplacingOccurrencesOfString:@"." withString:@""];
        NSString *name=names[key] ?: numberNames[key] ?: aliases[key];
        if (!name || [name isEqual:raw]) continue;
        if (!mixed) {
            if (![raw isEqual:standalone]) continue;
            BOOL numbered=numberNames[key] || [name isEqual:@"IPv4"] || [name isEqual:@"IPv6"];
            BOOL brand=[key isEqual:@"claudecode"] || [key isEqual:@"ollama"];
            if (!brand && !numbered && (![name isEqual:name.uppercaseString] ||
                [raw rangeOfString:@"^[a-zA-Z]( +[a-zA-Z])+$" options:NSRegularExpressionSearch].location==NSNotFound))
                continue;
        }
        if (numberNames[key] || [key isEqual:@"ip"] || aliases[key]) {
            // Require local context for ambiguous homophones and letter-number pairs.
            NSCharacterSet *stop=[NSCharacterSet characterSetWithCharactersInString:@"，。！？；,!?;\n"];
            NSUInteger start=match.range.location, end=NSMaxRange(match.range);
            while (start && match.range.location-start<16 && ![stop characterIsMember:[text characterAtIndex:start-1]]) start--;
            while (end<text.length && end-NSMaxRange(match.range)<16 && ![stop characterIsMember:[text characterAtIndex:end]]) end++;
            NSRegularExpression *topic=([name isEqual:@"DeepSeek"] || [name isEqual:@"SenseVoice"]) ? ai : code;
            if ([key isEqual:@"deepc"] || [key isEqual:@"deepsick"]) topic=model;
            if (numberNames[key]) topic=[name hasPrefix:@"M"] ? hardware : precision;
            if ([key isEqual:@"ip"]) topic=network;
            NSRange clause=NSMakeRange(start,end-start);
            BOOL hasSuffix=NO;
            if ([name isEqual:@"Claude Code"] || [name isEqual:@"Ollama"]) {
                if ([properNoun firstMatchInString:text options:0 range:clause]) continue;
                if ([name isEqual:@"Ollama"]) {
                    topic=localModel;
                    // A pause can split a compound such as "Ollama，服务".
                    NSUInteger tail=NSMaxRange(match.range);
                    hasSuffix=[modelSuffix firstMatchInString:text options:0
                        range:NSMakeRange(tail,MIN(12,text.length-tail))]!=nil;
                } else {
                    // Cloud Code is also a real product. Mere installation or opening
                    // is insufficient evidence that the speaker means Claude Code.
                    if ([cloudContext firstMatchInString:text options:0 range:clause]) continue;
                    BOOL ambiguous=[key hasPrefix:@"cloud"] || [key hasPrefix:@"plot"] ||
                                   [key hasSuffix:@"call"] || [key hasSuffix:@"hold"] || [key hasSuffix:@"coat"];
                    if (ambiguous || [assistantTask firstMatchInString:text options:0 range:clause]) topic=assistantTask;
                }
            }
            if (!hasSuffix && ![topic firstMatchInString:text options:0 range:clause] &&
                !(numberNames[key] && start==match.range.location && end==NSMaxRange(match.range))) continue;
            if ([name isEqual:@"DeepSeek"]) {
                // A title may be introduced in the preceding clause.
                NSUInteger left=start-MIN(start,16);
                if ([text rangeOfString:@"电影|纪录片|海洋|海底|深海|小说|歌曲|视频|专辑|书名"
                                options:NSRegularExpressionSearch range:NSMakeRange(left,end-left)].location!=NSNotFound)
                    continue;
            }
        }
        BOOL reserved=NO;
        for (NSString *word in personal)
            if ([word caseInsensitiveCompare:name]==NSOrderedSame || [word caseInsensitiveCompare:raw]==NSOrderedSame ||
                [word localizedCaseInsensitiveContainsString:raw]) { reserved=YES; break; }
        for (NSArray *rule in rules) {
            if (![rule isKindOfClass:NSArray.class] || rule.count!=2 || ![rule[0] isKindOfClass:NSString.class] || ![rule[0] length]) continue;
            NSUInteger left=match.range.location-MIN(match.range.location,[rule[0] length]-1);
            NSUInteger right=MIN(text.length,NSMaxRange(match.range)+[rule[0] length]-1);
            if ([text rangeOfString:rule[0] options:NSLiteralSearch range:NSMakeRange(left,right-left)].location!=NSNotFound) {
                reserved=YES; break;
            }
        }
        if (reserved) continue;
        if (!result) result=[text mutableCopy];
        [result replaceCharactersInRange:match.range withString:name];
    }
    return result ?: text;
}
