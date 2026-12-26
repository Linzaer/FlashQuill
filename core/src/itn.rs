//! Conservative Mandarin inverse text normalization for completed utterances.
//! Consume a whole numeral or leave it alone. Never reinterpret a failed suffix.
fn digit(c: char) -> Option<u32> {
    match c {
        '零' | '〇' => Some(0),
        '两' => Some(2),
        _ => "零一二三四五六七八九"
            .chars()
            .position(|d| d == c)
            .map(|n| n as u32)
            .or_else(|| c.to_digit(10)),
    }
}

fn scale(c: char) -> Option<u32> {
    match c {
        '十' => Some(10),
        '百' => Some(100),
        '千' => Some(1000),
        _ => None,
    }
}

fn numeral(s: &str) -> &str {
    let n = s
        .find(|c| digit(c).is_none() && scale(c).is_none())
        .unwrap_or(s.len());
    &s[..n]
}

// Only unambiguous base-10 readings. Keep "一百二" and "一两" as spoken.
fn integer(raw: &str) -> Option<String> {
    if raw.is_empty() || raw.len() > 48 {
        return None;
    }
    if !raw.contains(['十', '百', '千']) {
        if raw.contains('两') && raw != "两" {
            return None;
        }
        return raw
            .chars()
            .map(|c| char::from_digit(digit(c)?, 10))
            .collect();
    }
    let (mut total, mut last, mut pending, mut zero) = (0, 10000, None, false);
    for c in raw.chars() {
        if let Some(unit) = scale(c) {
            if unit >= last {
                return None;
            }
            let n = match pending.take() {
                Some(n) => n,
                None if unit == 10 && total == 0 && !zero => 1,
                _ => return None,
            };
            if total > 0 && (last > 10 * unit) != zero {
                return None;
            }
            total += n * unit;
            last = unit;
            zero = false;
        } else {
            if pending.is_some() {
                return None;
            }
            let n = digit(c)?;
            if n == 0 {
                if total == 0 || zero {
                    return None;
                }
                zero = true;
            } else {
                pending = Some(n);
            }
        }
    }
    if (pending.is_some() && last > 10 && !zero) || (zero && pending.is_none()) {
        return None;
    }
    Some((total + pending.unwrap_or(0)).to_string())
}

fn begins(s: &str, choices: &[&str]) -> bool {
    choices.iter().any(|w| s.starts_with(w))
}
fn ends(s: &str, choices: &[&str]) -> bool {
    choices.iter().any(|w| s.ends_with(w))
}

fn quantity(s: &str) -> bool {
    let s = s.trim_start();
    if begins(
        s,
        &[
            "克服",
            "克制",
            "克拉",
            "元旦",
            "元素",
            "元化",
            "元论",
            "元二次",
            "米饭",
            "米粉",
            "米线",
            "米面",
        ],
    ) {
        return false;
    }
    if begins(
        s,
        &[
            "元",
            "美元",
            "欧元",
            "日元",
            "人民币",
            "块钱",
            "万元",
            "亿元",
            "毫秒",
            "秒钟",
            "秒",
            "小时",
            "公里",
            "千米",
            "厘米",
            "毫米",
            "平方米",
            "米",
            "公斤",
            "千克",
            "毫克",
            "克",
            "升水",
            "毫升",
            "摄氏度",
            "度电",
            "兆字节",
            "吉字节",
            "字节",
            "倍速",
            "个百分点",
            "万次",
            "亿次",
            "兆赫",
            "千瓦",
            "瓦特",
            "英寸",
        ],
    ) {
        return true;
    }
    [
        "gb", "mb", "tb", "kb", "gib", "mib", "ghz", "mhz", "khz", "hz", "ms", "km", "kg", "mm",
        "cm", "mbps", "gbps", "fps", "px", "%", "°C",
    ]
    .iter()
    .any(|u| {
        s.get(..u.len()).is_some_and(|v| v.eq_ignore_ascii_case(u))
            && !s[u.len()..].starts_with(|c: char| c.is_ascii_alphabetic())
    })
}

// Handle coordinated numbers with one trailing unit, e.g. 十一、十二和十三世纪.
fn shared_unit(mut s: &str) -> bool {
    for _ in 0..8 {
        let Some(t) = s.trim_start().strip_prefix(['、', '和', '至', '到', '或']) else {
            return false;
        };
        let t = t.trim_start();
        let n = numeral(t);
        if integer(n).is_none() {
            return false;
        }
        s = &t[n.len()..];
        if begins(s, &["世纪", "年", "月", "日", "号"]) || quantity(s) {
            return true;
        }
    }
    false
}

fn render(before: &str, raw: &str, tail: &str, percent: bool) -> Option<(String, usize)> {
    let mut value = integer(raw)?;
    let n = value.parse::<u64>().ok()?;
    let single = raw.chars().count() == 1;
    let time_context = ends(
        before,
        &[
            "早上",
            "上午",
            "中午",
            "下午",
            "晚上",
            "凌晨",
            "傍晚",
            "今晚",
            "明早",
            "时间是",
        ],
    );
    let version = ends(
        before.trim_end(),
        &[
            "版本",
            "版本号",
            "版本号是",
            "版本是",
            "升级到",
            "更新到",
            "v",
            "V",
            "GPT",
            "gpt",
        ],
    );
    // Ambiguous pairs like 三五元 often express an estimate, not 35.
    if !version
        && !single
        && !raw.contains(['十', '百', '千', '零', '〇'])
        && !raw.is_ascii()
        && value.len() < 4
        && !tail.starts_with('点')
    {
        return None;
    }
    if before.ends_with(['万', '亿']) && !percent {
        return None;
    }
    let mut used = 0;
    if let Some(after) = tail.strip_prefix('点') {
        let mins = numeral(after);
        let rest = &after[mins.len()..];
        // Avoid converting idioms like 两点一线 or 一点一滴 into decimals.
        if !percent && begins(after, &["一线", "一滴"]) {
            return None;
        }
        if !percent
            && n <= 23
            && !mins.is_empty()
            && ((rest.starts_with('分') && !begins(rest, &["分钟", "分之", "分配"]))
                || (time_context && (mins.contains('十') || mins.is_ascii()) && !quantity(rest)))
        {
            let m = integer(mins)?;
            if m.parse::<u32>().ok()? > 59 {
                return None;
            }
            return Some((format!("{value}点{m}"), "点".len() + mins.len()));
        }
        if !percent
            && n <= 23
            && (begins(after, &["一刻", "三刻"])
                || after.starts_with('半')
                || after.starts_with('钟')
                || (mins.is_empty()
                    && (time_context || begins(after, &["开会", "出发", "集合", "见面", "到达"]))
                    && !begins(after, &["点", "也", "都", "儿", "问题", "东西"])))
        {
            return Some((value, 0));
        }
        if mins.is_empty() || begins(rest, &["分之", "分配"]) {
            return None;
        }
        let mut parts = 0;
        while let Some(next) = tail[used..].strip_prefix('点') {
            let digits = numeral(next);
            if digits.is_empty() {
                break;
            }
            if parts >= 6 || (percent && parts > 0) {
                return None;
            }
            if !version && digits.contains(['十', '百', '千', '两']) {
                return None;
            }
            value.push('.');
            value.push_str(&integer(digits)?);
            used += "点".len() + digits.len();
            parts += 1;
        }
        if parts == 1
            && raw == "一"
            && !percent
            && !version
            && !quantity(&tail[used..])
            && begins(
                &tail[used..],
                &[
                    "点", "儿", "个", "样", "起", "般", "定", "共", "切", "滴", "步", "直", "下",
                ],
            )
        {
            return None;
        }
    } else if !percent {
        let ok = if tail.starts_with('年') {
            n >= 100 && n <= 9999 && !tail.starts_with("年级")
        } else if let Some(s) = tail.strip_prefix('月') {
            (1..=12).contains(&n)
                && (before.ends_with('年') || begins(&s[numeral(s).len()..], &["日", "号"]))
        } else if tail.starts_with(['日', '号']) && before.ends_with('月') {
            (1..=31).contains(&n)
        } else if tail.starts_with("世纪") {
            (1..=99).contains(&n)
        } else if tail.starts_with("分钟") {
            !single || time_context
        } else {
            (version
                && !begins(
                    tail,
                    &[
                        "起", "般", "样", "定", "致", "个", "直", "些", "次", "共", "切", "下",
                    ],
                ))
                || quantity(tail)
                || shared_unit(tail)
        };
        if !ok {
            return None;
        }
    }
    if percent {
        value.push('%');
    }
    Some((value, used))
}

pub fn normalize(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while !rest.is_empty() {
        let before = &text[..text.len() - rest.len()];
        let unsigned = rest.strip_prefix('负').unwrap_or(rest);
        let negative = unsigned.len() != rest.len();
        let percent = unsigned.starts_with("百分之");
        let body = unsigned.strip_prefix("百分之").unwrap_or(unsigned);
        let raw = numeral(body);
        if raw.is_empty() {
            let c = rest.chars().next().unwrap();
            out.push(c);
            rest = &rest[c.len_utf8()..];
            continue;
        }
        let tail = &body[raw.len()..];
        let consumed = rest.len() - tail.len();
        if let Some((value, extra)) = render(before, raw, tail, percent) {
            if negative {
                out.push('-');
            }
            out.push_str(&value);
            rest = &tail[extra..];
        } else {
            out.push_str(&rest[..consumed]);
            rest = tail;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::normalize;
    #[test]
    fn formats_supported_contexts_and_preserves_existing_text() {
        for (input, expected) in [
            (
                "二〇二六年十二月二十日，下午三点半",
                "2026年12月20日，下午3点半",
            ),
            ("一九六三年晚上十一点三十五分", "1963年晚上11点35分"),
            ("三月五号早上八点零五分", "3月5号早上8点05分"),
            (
                "合计一千两百五十元，优惠百分之三十五点六。",
                "合计1250元，优惠35.6%。",
            ),
            ("百分之零点八和百分之一百", "0.8%和100%"),
            ("版本号是零点八点三，三十二 GB", "版本号是0.8.3，32 GB"),
            ("负三点五摄氏度，耗时两百毫秒", "-3.5摄氏度，耗时200毫秒"),
            (
                "十一、十二和十三世纪，公元一千到一千三百年",
                "11、12和13世纪，公元1000到1300年",
            ),
            (
                "两千零八年，三千零五十元，三百零一元",
                "2008年，3050元，301元",
            ),
            (
                "内存为十六GB，速度提高百分之二十",
                "内存为16GB，速度提高20%",
            ),
            ("📅 年份是二零二四年。", "📅 年份是2024年。"),
            ("三点开会，八点一刻到", "3点开会，8点一刻到"),
            ("版本零点一点二", "版本0.1.2"),
            ("下午四点二十出发", "下午4点20出发"),
            ("圆周率三点一四", "圆周率3.14"),
        ] {
            assert_eq!(normalize(input), expected, "{input}");
            assert_eq!(normalize(expected), expected);
        }
    }
    #[test]
    fn ordinary_words_and_uncertain_readings_survive() {
        for s in [
            "一起一般一定一一接纳",
            "三思而后行，一心一意",
            "再快一点，一点也不担心",
            "一点一点地进步",
            "三分之一",
            "一两天，十几元，一百二元",
            "一元二次方程",
            "二年级，五四青年节，星期三",
            "明天一点儿也不忙",
            "这样还有一点问题",
            "3.14，GPT-5.4，2026年3月1日",
            "两个人花一分钟看一看",
            "零零七",
            "一千万个理由",
            "百分之百，三百百元",
            "一月二月",
            "十一点六十分",
            "零点",
            "十万火急",
            "一心一意",
            "两个版本一样，GPT 一般不会出错",
            "两点一线，一点一滴",
            "两三元",
            "三五元",
            "一、二、三",
            "一万二千元",
            "一点一滴",
            "今天有一点不一样",
            "统一标准，百分比，三十而立",
        ] {
            assert_eq!(normalize(s), s);
        }
    }
}
