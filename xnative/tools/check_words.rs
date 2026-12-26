// Check the shipping dictionary against the exact tokens used by this build.
use std::{collections::HashSet, env, fs};
use xasr_core::hotwords::Vocabulary;

fn main() {
    let tokens = fs::read_to_string(env::args().nth(1).unwrap()).unwrap();
    let vocabulary = Vocabulary::parse(&tokens);
    let words = fs::read_to_string("resources/ai-programming.txt").unwrap();
    let mut unique = HashSet::new();
    for word in words.lines() {
        assert_eq!(word, word.trim());
        assert!(unique.insert(word.to_lowercase()), "Duplicate {word}");
        assert!(vocabulary.encode(word).is_some(), "Unsupported {word}");
    }
    assert!((1..=144).contains(&unique.len()));
    let compiled = vocabulary.compile_native(&words);
    assert!(compiled.split('/').count() <= 288 - 128);
    assert_eq!(compiled.split('/').count(), unique.len() + 6);
    assert!(vocabulary.compile_native("").is_empty());
    assert_eq!(vocabulary.compile_native("INT"), vocabulary.compile("INT\nI N T"));
    assert_eq!(vocabulary.compile_native("Ollama"), vocabulary.compile("Ollama\n奥拉玛\n奥利玛"));
    assert_eq!(vocabulary.compile_native("Codex"), vocabulary.compile("Codex"));
    assert_eq!(vocabulary.compile_native_ranked("Codex\nCodex\nINT", 1),
               format!("!{}", vocabulary.compile("Codex\nINT\nI N T")));
    assert_eq!(vocabulary.compile_native_ranked("!Codex\nINT", 1), vocabulary.compile_native("INT"));
    assert_eq!(vocabulary.compile_native_ranked("Ollama", 1),
               format!("!{}", vocabulary.compile_native("Ollama")));
    println!("Verified {} built-in hotwords", unique.len());
}
