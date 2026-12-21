//! Lua 简码提示数据(`lua/xhup_flow/data/quick_hints.lua`)的确定性生成。
//!
//! 提示视图 = canonical v2 简码映射(PRIMARY + FIXED_FIRST)按词聚合:
//! 每词保留最简码(键数最小,平手取字典序最小,
//! 确定性)。只收录**严格短于该词全码**的简码 —— 不省键的「简码」没有
//! 提示价值。本模块只生成规范数据；生产模块编译与依赖校验由 lua_build 负责。

use crate::fixed_first_shortcuts::canonical_fixed_first_shortcut_entries;
use crate::primary_shortcuts::canonical_primary_shortcut_entries;

/// 简码提示数据产物文件名(生成器产出,相对包根)。
pub const LUA_QUICK_HINT_DATA_FILENAME: &str = "lua/xhup_flow/data/quick_hints.lua";

/// Each Lua translation can trigger a full VM collection. Store the immutable
/// hints in 1024 packed strings, preserving both indexing and iteration. A
/// plain search compares the entire delimited word even on a bucket collision.
pub fn generate_lua_quick_hints_data() -> String {
    use std::fmt::Write;

    let mut buckets = vec![String::new(); 1024];
    for (word, (shortcut, _)) in quick_hints_view_with_full_lens().0 {
        let bytes = word.as_bytes();
        assert!(bytes.len() >= 3 && !word.contains(['"', '\\', '|', ':', '\n']));
        assert!(shortcut.bytes().all(|b| b.is_ascii_lowercase()));
        let bucket = usize::from(bytes[1] % 16) * 64 + usize::from(bytes[2] % 64);
        write!(buckets[bucket], "|{word}:{shortcut}").unwrap();
    }
    let mut out = String::from("local rows = {\n");
    for bucket in buckets {
        writeln!(out, "  \"{bucket}|\",").unwrap();
    }
    out.push_str(
        r#"}
local function get(_, word)
  if type(word) ~= "string" or #word < 3 then return nil end
  local a, b = word:byte(2, 3)
  local row = rows[a % 16 * 64 + b % 64 + 1]
  local _, last = row:find("|" .. word .. ":", 1, true)
  if last then return row:sub(last + 1, row:find("|", last + 1, true) - 1) end
end
local function all()
  local i, pos = 1, 1
  return function()
    while rows[i] do
      local row = rows[i]
      local stop = row:find("|", pos + 1, true)
      if stop then
        local start = pos + 1
        local split = row:find(":", start, true)
        pos = stop
        return row:sub(start, split - 1), row:sub(split + 1, stop - 1)
      end
      i, pos = i + 1, 1
    end
  end
end
return setmetatable({}, { __index = get, __pairs = all })
"#,
    );
    out
}

/// 提示视图结构化访问(审计与提示消费共用同一实现,§9 效用语义统一):
/// 词 → 最简码。只收录严格短于全码的简码;确定性:词按 Unicode 标量升序。
pub fn lua_hints_view() -> std::collections::BTreeMap<String, String> {
    let (best, _) = quick_hints_view_with_full_lens();
    best.into_iter()
        .map(|(w, (c, _))| (w.to_string(), c))
        .collect()
}

/// 提示视图 + 词 → 全码键数伴生表(两表键集一致)。
pub fn lua_hints_view_with_full_lens() -> (
    std::collections::BTreeMap<String, String>,
    std::collections::BTreeMap<String, usize>,
) {
    let (best, ()) = quick_hints_view_with_full_lens();
    let hints = best
        .iter()
        .map(|(w, (c, _))| (w.to_string(), c.clone()))
        .collect();
    let lens = best.iter().map(|(w, (_, l))| (w.to_string(), *l)).collect();
    (hints, lens)
}

/// 内部实现:canonical 两层简码按词聚合最简码。
fn quick_hints_view_with_full_lens() -> (
    std::collections::BTreeMap<&'static str, (String, usize)>,
    (),
) {
    // 词 → (最优简码, 该词全码键数)。
    let mut best: std::collections::BTreeMap<&str, (String, usize)> =
        std::collections::BTreeMap::new();
    fn consider<'w>(
        best: &mut std::collections::BTreeMap<&'w str, (String, usize)>,
        word: &'w str,
        shortcut: &str,
        full_code_len: usize,
    ) {
        let shortcut_len = shortcut.chars().count();
        if shortcut_len >= full_code_len {
            return; // 不省键,无提示价值
        }
        let entry = best
            .entry(word)
            .or_insert_with(|| (shortcut.to_string(), full_code_len));
        let better = shortcut_len < entry.0.chars().count()
            || (shortcut_len == entry.0.chars().count() && shortcut < entry.0.as_str());
        if better {
            entry.0 = shortcut.to_string();
        }
    }
    for entry in canonical_primary_shortcut_entries() {
        consider(
            &mut best,
            entry.word(),
            &entry.shortcut_code().to_string(),
            entry.full_code().len(),
        );
    }
    for entry in canonical_fixed_first_shortcut_entries() {
        consider(
            &mut best,
            entry.word(),
            &entry.shortcut_code().to_string(),
            entry.full_code().len(),
        );
    }
    (best, ())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn data_is_deterministic() {
        assert_eq!(
            generate_lua_quick_hints_data(),
            generate_lua_quick_hints_data()
        );
    }

    #[test]
    fn data_carries_known_shortcuts() {
        let data = generate_lua_quick_hints_data();
        // 时间 的 canonical v2 FIXED_FIRST 简码 uij(3 键 < 全码 uijm 4 键)。
        assert!(data.contains("|时间:uij|"), "应含 时间 → uij");
        // 全码桶检查:每条提示码都严格短于对应全码由生成逻辑保证;
        // 抽查条数与层规模一致(三层合计去重后 ≥ 各层最小值)。
        let entries = data
            .lines()
            .filter(|s| s.starts_with("  \"|"))
            .map(|s| s.matches(':').count())
            .sum::<usize>();
        assert!(entries > 40_000, "提示视图应覆盖简码词主体,实际 {entries}");
    }

    #[test]
    fn every_hint_is_shorter_than_full_code() {
        // 与生产码表交叉:提示词必须存在于词词典且其全码更长。
        let words: std::collections::BTreeMap<String, usize> = crate::canonical_word_code_entries()
            .iter()
            .map(|e| (e.word().to_string(), e.code().len()))
            .collect();
        let mut unpacked = std::collections::BTreeMap::new();
        for line in generate_lua_quick_hints_data().lines() {
            let Some(row) = line.trim().strip_prefix('"') else {
                continue;
            };
            let row = row.strip_suffix("\",").expect("complete bucket");
            for pair in row.split('|').filter(|s| !s.is_empty()) {
                let (word, hint) = pair.split_once(':').expect("complete hint");
                assert!(hint.len() < words[word]);
                assert!(unpacked.insert(word.to_owned(), hint.to_owned()).is_none());
            }
        }
        assert_eq!(unpacked, lua_hints_view());
    }
}
