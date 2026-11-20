use std::collections::HashMap;
use std::fmt;

/// Words kept under
/// their first letter.
pub struct Index {
    words: HashMap<char, Vec<String>>,
}

impl Index {
    pub fn new() -> Self {
        Index {
            words: HashMap::new(),
        }
    }

    pub fn add(
        &mut self,
        word: &str,
        aliases: &[&str],
        limits: &HashMap<char, usize>,
    ) -> Result<usize, fmt::Error> {
        let first = match word.chars().next() {
            Some(c) => c,
            None => return Err(fmt::Error),
        };
        let key = if first.is_alphabetic() {
            first
        } else if first.is_numeric() {
            '#'
        } else {
            return Err(fmt::Error);
        };
        let list = self.words.entry(key).or_default();
        if list.len() + aliases.len() >= limits.get(&key).copied().unwrap_or(usize::MAX) {
            return Err(fmt::Error);
        }
        list.push(word.to_string());
        list.extend(aliases.iter().map(|a| a.to_string()));
        Ok(list.len())
    }
}
