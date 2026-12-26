//! Compile literal user phrases into the punctuated X-ASR model's token format.
use std::collections::HashSet;

pub struct Vocabulary(HashSet<String>);

impl Vocabulary {
    pub fn parse(tokens: &str) -> Self {
        Self(
            tokens
                .lines()
                .filter_map(|line| {
                    let (piece, id) = line.rsplit_once(' ')?;
                    (id.parse::<usize>().ok()? >= 2 && !piece.starts_with('<'))
                        .then(|| piece.to_owned())
                })
                .collect(),
        )
    }

    pub fn encode(&self, phrase: &str) -> Option<String> {
        // Never pass configuration syntax, reserved symbols or arbitrary text
        // to sherpa's slash-delimited, space-tokenized hotword parser.
        if phrase.len() > 256
            || phrase.chars().count() > 64
            || !phrase.chars().any(char::is_alphanumeric)
            || !phrase
                .chars()
                .all(|c| c.is_alphanumeric() || " -.'".contains(c))
        {
            return None;
        }
        let mut source = String::new();
        let mut boundary = true;
        for ch in phrase.chars() {
            if ch == ' ' {
                boundary = true;
                continue;
            }
            let han = matches!(ch, '一'..='鿿' | '㐀'..='䶿');
            if boundary || han {
                source.push('▁');
            }
            source.push(ch);
            boundary = han;
        }
        // Longest prefix with a tokenizable suffix. A greedy split alone can
        // leave a tail which has no valid tokenization.
        let mut next = vec![0; source.len() + 1];
        next[source.len()] = source.len();
        for (start, _) in source.char_indices().rev() {
            for end in (start + 1..=source.len()).rev() {
                if next[end] != 0 && self.0.contains(&source[start..end]) {
                    next[start] = end;
                    break;
                }
            }
        }
        let mut result = Vec::new();
        let mut i = 0;
        while i < source.len() {
            if next[i] == 0 {
                return None;
            }
            result.push(&source[i..next[i]]);
            i = next[i];
        }
        Some(result.join(" "))
    }

    pub fn compile(&self, words: &str) -> String {
        self.compile_with_limit(words, 128)
    }

    // 128 personal slots, up to 144 built-ins and 16 pronunciation variants.
    // Add variants last, and only if the corresponding spelling is active.
    pub fn compile_native(&self, words: &str) -> String {
        self.compile_native_ranked(words, 0)
    }

    // Personal entries come first in the app's merged dictionary. Mark the
    // encoded tokens, never the literal spelling or generated pronunciation.
    pub fn compile_native_ranked(&self, words: &str, personal: usize) -> String {
        const VARIANTS: &[(&str, &str)] = &[
            ("INT", "I N T"),
            ("FP", "F P"),
            ("CER", "C E R"),
            ("WER", "W E R"),
            ("Ollama", "奥拉玛"),
            ("Ollama", "奥利玛"),
        ];
        let active: HashSet<_> = words.lines().collect();
        let mut extended = words.to_owned();
        for &(word, spoken) in VARIANTS {
            if active.contains(word) {
                extended.push('\n');
                extended.push_str(spoken);
            }
        }
        let mut used = HashSet::new();
        let priority = personal.min(words.lines().count()).min(128);
        extended.lines().enumerate()
            .filter_map(|(i, word)| {
                let encoded = self.encode(word)?;
                if !used.insert(encoded.clone()) {
                    return None;
                }
                Some(if i < priority { format!("!{encoded}") } else { encoded })
            })
            .take(288)
            .collect::<Vec<_>>()
            .join("/")
    }

    pub fn compile_with_limit(&self, words: &str, limit: usize) -> String {
        let mut used = HashSet::new();
        words
            .lines()
            .filter_map(|word| self.encode(word))
            .filter(|v| used.insert(v.clone()))
            .take(limit)
            .collect::<Vec<_>>()
            .join("/")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn vocab() -> Vocabulary {
        Vocabulary::parse("<blk> 0\n<sos/eos> 1\n▁ 2\n▁大 3\n▁坝 4\nX 5\n- 6\nA 7\nS 8\nR 9\n▁ab 10\n▁a 11\nbc 12\n")
    }
    #[test]
    fn mixed_phrases_and_valid_suffix() {
        let v = vocab();
        assert_eq!(
            v.encode("大坝X-ASR").as_deref(),
            Some("▁大 ▁坝 ▁ X - A S R")
        );
        assert_eq!(v.encode("abc 大坝").as_deref(), Some("▁a bc ▁大 ▁坝"));
    }
    #[test]
    fn unknowns_and_control_syntax_do_not_poison_neighbors() {
        let v = vocab();
        for s in [
            "", "  ", "-", "渥", "大/坝", "X:5", "X\0", "X\nR", "X #1", "<blk>", "▁大",
        ] {
            assert_eq!(v.encode(s), None);
        }
        assert_eq!(v.encode(&"大".repeat(65)), None);
        assert_eq!(v.compile("大坝\n渥\n大坝\nX-ASR"), "▁大 ▁坝/▁ X - A S R");
        assert!(v.compile("渥\n-").is_empty());
    }
}
