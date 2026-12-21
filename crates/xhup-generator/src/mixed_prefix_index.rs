//! Exact syllable-prefix set of the frozen Flow word dictionary.  Each bucket
//! holds equal-width, lexicographically sorted suffixes (not one Lua table
//! entry per prefix).  The index does not define scores or add any words.
use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write;

use crate::lua_build::{LuaBuildError, sha256};

pub(crate) struct Index {
    pub root: String,
    pub pages: Vec<(&'static str, &'static str, String)>,
}

macro_rules! page {
    ($suffix:literal) => {
        (
            concat!("xhup_flow.data.prefix_", $suffix),
            concat!("lua/xhup_flow/data/prefix_", $suffix, ".lua"),
        )
    };
}

/// Runtime module and package path of each read-only sound prefix page.
pub const PAGES: [(&str, &str); 48] = [
    page!("00"),
    page!("01"),
    page!("02"),
    page!("03"),
    page!("04"),
    page!("05"),
    page!("06"),
    page!("07"),
    page!("08"),
    page!("09"),
    page!("10"),
    page!("11"),
    page!("12"),
    page!("13"),
    page!("14"),
    page!("15"),
    page!("16"),
    page!("17"),
    page!("18"),
    page!("19"),
    page!("20"),
    page!("21"),
    page!("22"),
    page!("23"),
    page!("24"),
    page!("25"),
    page!("26"),
    page!("27"),
    page!("28"),
    page!("29"),
    page!("30"),
    page!("31"),
    page!("32"),
    page!("33"),
    page!("34"),
    page!("35"),
    page!("36"),
    page!("37"),
    page!("38"),
    page!("39"),
    page!("40"),
    page!("41"),
    page!("42"),
    page!("43"),
    page!("44"),
    page!("45"),
    page!("46"),
    page!("47"),
];

type Buckets<'a> = BTreeMap<(usize, &'a str), BTreeSet<&'a str>>;

pub(crate) fn generate(flow: &str) -> Result<(Index, String), LuaBuildError> {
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
    // The two largest widths account for over 97% of the index. Keep
    // each first sound on one page. Largest buckets go to the lightest
    // page first, with stable ties by sound then page number.
    let mut weights = BTreeMap::<&str, usize>::new();
    for (&(size, key), suffixes) in &buckets {
        if size == 6 || size == 8 {
            *weights.entry(key).or_default() += (size - 2) * suffixes.len();
        }
    }
    let mut weighted: Vec<_> = weights.into_iter().collect();
    weighted.sort_by_key(|(_, bytes)| std::cmp::Reverse(*bytes));
    let mut loads = [0; PAGES.len()];
    let mut slots = BTreeMap::new();
    for (key, bytes) in weighted {
        let slot = (0..PAGES.len()).min_by_key(|&i| loads[i]).unwrap();
        loads[slot] += bytes;
        slots.insert(key, slot);
    }
    let mut pages: [Buckets; PAGES.len()] = std::array::from_fn(|_| Buckets::new());
    let mut base = Buckets::new();
    for ((size, key), suffixes) in buckets {
        if size == 6 || size == 8 {
            pages[slots[key]].insert((size, key), suffixes);
        } else {
            base.insert((size, key), suffixes);
        }
    }
    let mut out =
        String::from("local index = { policy = 'xhup-exact-sound-prefix-v3', widths = {\n");
    write_buckets(&mut out, base);
    out.push_str("}, slots = {\n");
    for (key, slot) in slots {
        writeln!(out, "  ['{key}'] = {},", slot + 1).unwrap();
    }
    out.push_str("}, pages = {\n");
    let mut parts = Vec::new();
    for ((module, filename), buckets) in PAGES.into_iter().zip(pages) {
        let mut src = String::from("local page = { widths = {\n");
        write_buckets(&mut src, buckets);
        src.push_str("} }\n");
        let id = sha256(src.as_bytes());
        writeln!(src, "page.identity = '{id}'\nreturn page").unwrap();
        writeln!(out, "  function() local page = require(\"{module}\") assert(page.identity == '{id}') return page.widths end,").unwrap();
        parts.push((module, filename, src));
    }
    out.push_str("} }\n");
    let identity = sha256(out.as_bytes());
    writeln!(out, "index.identity = '{identity}'\nreturn index").unwrap();
    Ok((
        Index {
            root: out,
            pages: parts,
        },
        identity,
    ))
}

fn write_buckets(out: &mut String, buckets: Buckets<'_>) {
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
}

#[cfg(test)]
mod tests {
    use super::generate;

    #[test]
    fn exact_prefix_buckets_include_every_suffix_once_in_order() {
        let (out, id) =
            generate("---\n...\n乙丙\taabb\t3\n甲乙丙\taabbcc\t3\n甲乙\taaaa\t4\n单\tdj\t1\n")
                .unwrap();
        assert!(out.root.contains("  [2] = {\n    ['aa'] = '',"));
        assert!(out.root.contains("  [4] = {\n    ['aa'] = 'aabb',"));
        assert!(out.root.contains("  ['aa'] = 1,"));
        assert_eq!(out.pages.len(), 48);
        assert!(out.pages[0].2.contains("  [6] = {\n    ['aa'] = 'bbcc',"));
        assert!(!out.root.contains("['dj']"));
        assert!(out.root.contains(&id));
        assert!(generate("---\n...\n甲乙\taaa\t3\n").is_err());
    }
}
