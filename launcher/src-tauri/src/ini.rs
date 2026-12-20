//! The package's `key = value` files (options.ini, the game's settings.ini), read and changed
//! in place: comments, sections, the order of lines and the line endings stay as they are.

use std::collections::BTreeMap;
use std::path::Path;

/// The `key = value` lines of `text` (keys lowercased, comments after `;` or `#` dropped). A
/// key that comes twice keeps its last value, as the launcher reads it.
pub fn parse(text: &str) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    for line in text.lines() {
        let line = line.split([';', '#']).next().unwrap_or("").trim();
        if line.starts_with('[') {
            continue;
        }
        if let Some((k, v)) = line.split_once('=') {
            let k = k.trim();
            if !k.is_empty() {
                out.insert(k.to_ascii_lowercase(), v.trim().to_owned());
            }
        }
    }
    out
}

/// `text` with each key of `changes` set: an existing line is rewritten as `key = value`; a key
/// not there is added before the first `[section]` (or at the end), where the launcher's keys
/// without a section live.
pub fn set(text: &str, changes: &BTreeMap<String, String>) -> String {
    let nl = if text.contains("\r\n") { "\r\n" } else { "\n" };
    let mut lines: Vec<String> = text.lines().map(str::to_owned).collect();
    for (key, value) in changes {
        let found = lines.iter().position(|line| {
            let body = line.split([';', '#']).next().unwrap_or("");
            body.split_once('=').is_some_and(|(k, _)| k.trim().eq_ignore_ascii_case(key))
        });
        let new = format!("{key} = {value}");
        match found {
            Some(i) => lines[i] = new,
            None => {
                let at = lines.iter().position(|l| l.trim_start().starts_with('[')).unwrap_or(lines.len());
                lines.insert(at, new);
            }
        }
    }
    let mut out = lines.join(nl);
    if text.ends_with('\n') || text.is_empty() {
        out.push_str(nl);
    }
    out
}

pub fn read(path: &Path) -> BTreeMap<String, String> {
    std::fs::read_to_string(path).map(|t| parse(&t)).unwrap_or_default()
}

pub fn write(path: &Path, changes: &BTreeMap<String, String>) -> Result<(), String> {
    let text = std::fs::read_to_string(path).unwrap_or_default();
    std::fs::write(path, set(&text, changes)).map_err(|e| format!("{}: {e}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_keys_and_skips_comments_and_sections() {
        let m = parse("; c\r\nresolution = 1920x1080\r\n[picture]\r\ngamma = default ; note\r\n");
        assert_eq!(m["resolution"], "1920x1080");
        assert_eq!(m["gamma"], "default");
        assert_eq!(m.len(), 2);
    }

    #[test]
    fn changes_keep_comments_line_endings_and_add_before_sections() {
        let text = "; head\r\nupscaler = fsr\r\n[picture]\r\ngamma = default\r\n";
        let mut ch = BTreeMap::new();
        ch.insert("upscaler".to_owned(), "dlss".to_owned());
        ch.insert("frame_generator".to_owned(), "dlss".to_owned());
        let out = set(text, &ch);
        assert_eq!(out, "; head\r\nupscaler = dlss\r\nframe_generator = dlss\r\n[picture]\r\ngamma = default\r\n");
    }
}
