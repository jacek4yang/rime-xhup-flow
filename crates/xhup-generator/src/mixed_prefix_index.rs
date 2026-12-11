//! Exact syllable-prefix set of the frozen Flow word dictionary.  Each bucket
//! holds equal-width, lexicographically sorted suffixes (not one Lua table
//! entry per prefix).  The index does not define scores or add any words.
use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write;

use crate::lua_build::{LuaBuildError, sha256};

pub(crate) fn generate(flow: &str) -> Result<(String, String), LuaBuildError> {
    let error = |message| LuaBuildError::new("mixed_prefix_index", message);
    let body = flow
        .split_once("\n...\n")
        .ok_or_else(|| error("missing Flow body"))?
        .1;
    let mut buckets = BTreeMap::<(usize, &str), BTreeSet<&str>>::new();
    for line in body.lines() {
        let mut fields = line.split('\t');
        let text = fields.next().ok_or_else(|| error("missing word"))?;
        let code = fields.next().ok_or_else(|| error("missing word code"))?;
        let n = text.chars().count();
        if n < 2 {
            continue;
        }
        if code.len() != 2 * n || !code.bytes().all(|b| b.is_ascii_lowercase()) {
            return Err(error("invalid multi-glyph Flow row"));
        }
        for length in (2..=code.len()).step_by(2) {
            buckets
                .entry((length, &code[..2]))
                .or_default()
                .insert(&code[2..length]);
        }
    }
    let mut out =
        String::from("local index = { policy = 'xhup-exact-sound-prefix-v1', widths = {\n");
    let mut width = 0;
    for ((n, key), suffixes) in buckets {
        if n != width {
            if width != 0 {
                out.push_str("  },\n");
            }
            writeln!(out, "  [{n}] = {{").unwrap();
            width = n;
        }
        write!(out, "    ['{key}'] = '").unwrap();
        for suffix in suffixes {
            out.push_str(suffix);
        }
        out.push_str("',\n");
    }
    if width != 0 {
        out.push_str("  },\n");
    }
    out.push_str("} }\n");
    let identity = sha256(out.as_bytes());
    writeln!(out, "index.identity = '{identity}'\nreturn index").unwrap();
    Ok((out, identity))
}

#[cfg(test)]
mod tests {
    use super::generate;

    #[test]
    fn exact_prefix_buckets_include_every_suffix_once_in_order() {
        let (out, id) =
            generate("---\n...\n乙丙\taabb\t3\n甲乙丙\taabbcc\t3\n甲乙\taaaa\t4\n单\tdj\t1\n")
                .unwrap();
        assert!(out.contains("  [2] = {\n    ['aa'] = '',"));
        assert!(out.contains("  [4] = {\n    ['aa'] = 'aabb',"));
        assert!(out.contains("  [6] = {\n    ['aa'] = 'bbcc',"));
        assert!(!out.contains("dj"));
        assert!(out.contains(&id));
        assert!(generate("---\n...\n甲乙\taaa\t3\n").is_err());
    }
}
