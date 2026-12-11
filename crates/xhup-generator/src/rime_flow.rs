//! Flow 引擎词典的确定性序列化(两个专用词典)。
//!
//! - **组句源词典 `xhup_flow_flow`**:包含 hot / extended 词汇证据与
//!   单字音码/全码原语,由学习词典 import;默认部署不再单独编译重复表。
//! - **运行时词典 `xhup_flow_user`**:通过 `import_tables` 复用完整
//!   组句源词典,保留 encoder 与全码补充。一个原生提供者同时承担组句和
//!   有界学习;只读探测与旧 API 降级也用此表。primary 静态 translator
//!   的质量栅栏保护冻结菜单。逻辑词条/编码不变,仅移除未使用的物理副本。
//!
//! 两个词典都只含 canonical 完整关系,**显式排除全部简码别名**
//! (一级简码 / canonical v2 PRIMARY + FIXED_FIRST):简码别名是肌肉记忆
//! 入口路由,不应成为组句/学习编码原语。
//!
//! 学习短语编码(encoder rules,内嵌于学习词典):对 4..=20 字学习短语
//! 定义「逐字声码首键」编码 —— 每字取其双拼音码第一键
//! 按字序拼接(5 字 → 5 键),机械可从 canonical 编码推导,无哈希/随机
//! 别名;≥ 5 字的键数 = 字数,与固定词全码键数(4/6/8)天然错开,
//! 4 字组合词可能与 4 键码位重合但受优先级栅栏保护(见 flow_encoder_yaml)。
//!
//! 组句词典的词条权重列携带**万象聚合频率分数**；官网 attested 单字码
//! 在组句语言内获得独立高置信权重（不改写 linguistic reading，也不改变
//! primary 静态排名）。librime `dict_compiler` 建表时对权重取 log，
//! quality 再 exp 还原,组句(`poet`)按句子权重总和比较分段路径 —— 只有
//! 真实频率证据才能让常用词路径压倒垃圾分段路径;排名权重(组内名次
//! 1..N)在同码组间不可比,无法区分高频词与生僻词。学习词典导入相同的
//! Flow 频率关系，避免共享 userdb 的内部 id 被不同系统词典误译。
//!
//! 行顺序只是确定性序列化顺序,不承担候选排序。输出 UTF-8、LF、恰好一个
//! 末尾换行、无 BOM;不含时间戳/主机/路径等易变内容,相同规范数据与源码
//! 下字节级一致。

use crate::analysis::word_code_analysis_entries;
use crate::char_codes::{canonical_input_char_code_entries, finalized_char_code_entries};
use crate::technical_terms::{EDITORIAL_WEIGHT, editorial_phrase_codes};
use crate::word_codes::canonical_extended_word_code_entries;

/// 词典名称(组句词典:词条 + 两键单字音码原语)。
const DICTIONARY_NAME: &str = "xhup_flow_flow";

/// 生成的 Flow 组句词典文件名(生成器拥有的产物标识,调用方不得自行命名)。
pub const RIME_FLOW_DICTIONARY_FILENAME: &str = "xhup_flow_flow.dict.yaml";

/// 与既有用户库同名的规范词典；只读 Phrase 工厂与唯一 writer 共享语言身份。
pub(crate) const LEARN_DICTIONARY_NAME: &str = "xhup_flow_user";

/// 生成的 Flow 学习词典文件名。
pub const RIME_LEARN_DICTIONARY_FILENAME: &str = "xhup_flow_user.dict.yaml";

/// 词典内 encoder rules(组句/学习短语的确定性编码规则)。
///
/// 短语编码采用「逐字声码首键」:每字取其双拼音码第一键,按字序拼接
/// (N 字短语 → N 键),机械可从 canonical 编码推导,不引入哈希/随机
/// 别名。覆盖 4..=20 字:
///
/// - 4 字:组合词(如 我们+时间 → 我们时间,码 = 四字首键 4 键)。
///   固定词层只收录单词条,组合出的 4 字短语不在其中;其 4 键码可能
///   命中既有 4 键码位(单字全码 / 2 字词),但 learn translator 的
///   低于 primary 的 initial_quality 栅栏保证静态候选次序不变，用户短语
///   只追加在后
///   (与 FIXED_FIRST 同构的追加语义);
/// - ≥ 5 字:超出固定词层长度,键数 = 字数,与固定词全码键数
///   (4/6/8)天然错开。
///
/// 规则公式使用 librime TableEncoder 坐标语法:`A` = 首字、`B`/`C`/…
/// = 第 2/3/…字、`Z` = 末字;小写 `a` = 该字码的第一键。每个长度一条
/// 规则,覆盖 4..=20 字;超过 20 字的长句由 sentence 组句覆盖,不单独
/// 造短语词条(与 librime max_phrase_length 语义对齐)。
pub const FLOW_ENCODER_MAX_PHRASE_LENGTH: usize = 20;

/// 学习短语编码的最短长度(4 字组合词起)。
pub const FLOW_ENCODER_MIN_PHRASE_LENGTH: usize = 4;

/// 生成学习词典的 encoder 段(YAML 片段,供词典模板引用)。
pub fn flow_encoder_yaml() -> String {
    let mut out = String::new();
    out.push_str("encoder:\n");
    out.push_str("  exclude_patterns:\n");
    out.push_str("    - '^z.*$'\n");
    out.push_str("  rules:\n");
    for length in FLOW_ENCODER_MIN_PHRASE_LENGTH..=FLOW_ENCODER_MAX_PHRASE_LENGTH {
        // 逐字声码首键:每字坐标 → 首键。
        let formula: String = (0..length)
            .map(|index| {
                let char_pos = if index == length - 1 {
                    'Z' // 末字
                } else {
                    // A=首字,B=第 2 字,…
                    char::from(b'A' + index as u8)
                };
                format!("{char_pos}a")
            })
            .collect();
        out.push_str(&format!(
            "    - length_equal: {length}\n      formula: \"{formula}\"\n"
        ));
    }
    out
}

/// 生成完整的 Flow 组句 Rime 源词典文本。
///
/// hot / extended 词条携带万象聚合频率，逐字两键音码原语补齐词表外
/// 组合与语气字路径。该 translator 由 `initial_quality` 与 primary 静态层
/// 隔离，因此开放组句只追加候选，不改变冻结 static exact 前缀。
pub fn generate_rime_flow_dictionary() -> String {
    let mut rows: Vec<(String, String, u32)> = Vec::new();
    // 单字分割原语:**全部 canonical 输入码长**(2 键声码 + 3/4 键全码)。
    //
    // #151 变长自动分段:连续 Flow 输入(如 `jbzqu` = jbz + qu → 进去)
    // 需要组句词典同时持有 3/4 键全码原语,否则奇数键流(2+3 / 3+2 等
    // 相邻组合)在 Flow 空间内无任何完整覆盖路径,连续输入只能靠手工
    // 分隔。
    //
    // 码长先验(librime poet 组句合同):无 grammar 组件时句子总分 =
    // Σ log10(词权重) − kPenalty×词数,kPenalty 随 librime 版本不同:
    // 1.10 = 18.4207(log 1e-8)、1.16 = 13.8155(log 1e-6)。关键不变量:
    // **每多一个词必付一次 kPenalty,而任意频率差距最多贡献
    // log10(u32 上限)≈9.63 nats < kPenalty**。因此若 3/4 键全码行携带
    // 与声码行可比的权重,任何「2 字全码分段」都结构性压倒「3+ 字
    // 声码分段」(CI librime 1.10 真机复现:tiogei 的 提|嗯|诶 被
    // 题|蛤 劫持)。修复(在 1.10 与 1.16 上同时成立):
    // - 全码原语权重:每个同码组第一名 2、其余 1。不能 clamp(rank,1,2),
    //   因为原始 rank 是 N..1,clamp 会把前 N-1 名错误折叠为相同的 2。它们
    //   的语义是「奇数键流的可达性兜底」;跨分段的胜负由声码/词条行
    //   的频率证据决定。min(2,·) 保住同码组内第一名辨识(否则
    //   jbzqu 的 进|去 与 近|去 权重全平,poet 按词典文本序取 近去)。
    // - 官方声码行加成提到 1e8(log10≈8):保证「2 字全码 + 1 字声码
    //   相争」的 worst case(三字声码行均为官方)下声码分段有 ≥2
    //   nats 余量,不再依赖边际差(10M 加成时 tiogei 仅差 0.008)。
    let mut best_by_code = std::collections::BTreeMap::new();
    for entry in finalized_char_code_entries()
        .iter()
        .filter(|e| e.code().len() >= 3)
    {
        let best = best_by_code.entry(entry.code()).or_insert(0);
        *best = (*best).max(entry.rime_weight());
    }
    for entry in finalized_char_code_entries().iter() {
        let base = u32::try_from(entry.frequency_score())
            .unwrap_or(u32::MAX / 2)
            .max(1);
        let weight = match entry.code().len() {
            2 if entry.is_official() => 100_000_000u32.saturating_add(base),
            2 => base,
            _ => {
                if best_by_code.get(entry.code()) == Some(&entry.rime_weight()) {
                    2
                } else {
                    1
                }
            }
        };
        rows.push((
            entry.hanzi().as_char().to_string(),
            entry.code().to_string(),
            weight,
        ));
    }
    for entry in word_code_analysis_entries() {
        rows.push((
            entry.word().to_string(),
            entry.code().to_string(),
            u32::try_from(entry.frequency_score()).unwrap_or(u32::MAX),
        ));
    }
    for entry in canonical_extended_word_code_entries() {
        rows.push((
            entry.word().to_string(),
            entry.code().to_string(),
            u32::try_from(entry.frequency_score()).unwrap_or(u32::MAX),
        ));
    }
    add_editorial_phrases(&mut rows, editorial_phrase_codes());
    rows.sort_by(|a, b| {
        a.1.chars()
            .count()
            .cmp(&b.1.chars().count())
            .then(a.1.cmp(&b.1))
            .then(b.2.cmp(&a.2))
            .then(a.0.cmp(&b.0))
    });
    render_dictionary(DICTIONARY_NAME, &rows, &[], None)
}

/// 追加编辑词语，不覆盖相同 (text, code) 的上游词条或权重。
fn add_editorial_phrases(rows: &mut Vec<(String, String, u32)>, terms: &[(&str, String)]) {
    let mut missing: std::collections::HashMap<_, _> = terms
        .iter()
        .map(|(text, code)| (*text, code.as_str()))
        .collect();
    for (text, code, _) in rows.iter().filter(|(_, code, _)| code.len() >= 6) {
        if missing
            .get(text.as_str())
            .is_some_and(|known| *known == code)
        {
            missing.remove(text.as_str());
        }
    }
    rows.extend(
        missing
            .into_iter()
            .map(|(text, code)| (text.to_owned(), code.to_owned(), EDITORIAL_WEIGHT)),
    );
}

/// 生成 Flow 学习 Rime 源词典文本(导入组句词典 + encoder)。
///
/// 单一原生提供者及只读 Phrase 工厂使用同一张规范表。物理词典名称与
/// 既有 `xhup_flow_user` 用户库相同，因此原生 Language 身份一致；用户库
/// 不改名、不清空。导入关系和本地数据行保持不变，不把简码加入此音节空间。
/// 本地 3/4 键单字行及 encoder 继续保留，避免改变旧学习条目的规范编码。
pub fn generate_rime_learn_dictionary() -> String {
    let rows: Vec<_> = canonical_input_char_code_entries()
        .into_iter()
        .filter(|entry| entry.code().len() > 2)
        .map(|entry| {
            (
                entry.hanzi().as_char().to_string(),
                entry.code().to_string(),
                entry.weight(),
            )
        })
        .collect();
    render_dictionary(
        LEARN_DICTIONARY_NAME,
        &rows,
        &[DICTIONARY_NAME],
        Some(&flow_encoder_yaml()),
    )
}

/// Conservative prefix/length projection of the exact serialized native tables.
/// False positives still go through native lookup; no vocabulary is duplicated.
pub(crate) fn generate_native_edge_index(
    dictionaries: [&str; 2],
) -> Result<(String, String), crate::lua_build::LuaBuildError> {
    use sha2::{Digest, Sha256};
    use std::fmt::Write;

    let mut groups = std::collections::BTreeMap::<[u8; 2], std::collections::BTreeSet<u8>>::new();
    for dictionary in dictionaries {
        let (_, rows) = dictionary.split_once("\n...\n").ok_or_else(|| {
            crate::lua_build::LuaBuildError::new("native_edges", "missing dictionary body")
        })?;
        for row in rows.lines() {
            let code = row.split('\t').nth(1).ok_or_else(|| {
                crate::lua_build::LuaBuildError::new("native_edges", "missing dictionary code")
            })?;
            if code.is_empty() || !code.bytes().all(|byte| byte.is_ascii_lowercase()) {
                return Err(crate::lua_build::LuaBuildError::new(
                    "native_edges",
                    "native spelling must contain only lowercase ASCII keys",
                ));
            }
            if code.len() < 2 {
                continue; // The native structural planner starts at two keys.
            }
            let length = u8::try_from(code.len()).map_err(|_| {
                crate::lua_build::LuaBuildError::new("native_edges", "spelling exceeds 255 keys")
            })?;
            groups
                .entry([code.as_bytes()[0], code.as_bytes()[1]])
                .or_default()
                .insert(length);
        }
    }
    // Bind the schema to this projection, not to a require() cache entry left
    // over from another deployment. Counts delimit the sorted length sets.
    let mut hash = Sha256::new();
    hash.update(b"xhup-native-prefix-length-v1\0");
    for (prefix, lengths) in &groups {
        hash.update(prefix);
        hash.update([u8::try_from(lengths.len()).expect("at most 254 distinct byte lengths")]);
        for length in lengths {
            hash.update([*length]);
        }
    }
    let identity = format!("{:x}", hash.finalize());
    let capacity = 100
        + groups
            .values()
            .map(|lengths| 15 + 4 * lengths.len())
            .sum::<usize>();
    let mut out = String::with_capacity(capacity);
    writeln!(out, "return {{\n  identity = \"{identity}\",").expect("writing a String cannot fail");
    for (prefix, lengths) in groups {
        write!(
            out,
            "  [\"{}{}\"] = \"",
            char::from(prefix[0]),
            char::from(prefix[1])
        )
        .expect("writing a String cannot fail");
        for length in lengths {
            write!(out, "\\{length:03}").expect("writing a String cannot fail");
        }
        out.push_str("\",\n");
    }
    out.push_str("}\n");
    Ok((out, identity))
}

/// 词典 YAML 渲染共享(确定性；import_tables / encoder 段可选)。
fn render_dictionary(
    name: &str,
    rows: &[(String, String, u32)],
    import_tables: &[&str],
    encoder_yaml: Option<&str>,
) -> String {
    let mut out = String::new();
    out.push_str("# Rime dictionary\n");
    out.push_str("# encoding: utf-8\n");
    out.push_str("---\n");
    out.push_str("name: ");
    out.push_str(name);
    out.push_str("\nversion: \"");
    out.push_str(env!("CARGO_PKG_VERSION"));
    out.push_str("\"\nsort: by_weight\nuse_preset_vocabulary: false\n");
    if !import_tables.is_empty() {
        out.push_str("import_tables:\n");
        for table in import_tables {
            out.push_str("  - ");
            out.push_str(table);
            out.push('\n');
        }
    }
    if let Some(encoder) = encoder_yaml {
        // The encoder only consumes initials. Deduplicated native stems avoid
        // enumerating 2/3/4-key variants that encode the same learned phrase.
        out.push_str("columns: [text, code, weight, stem]\n");
        out.push_str(encoder);
    }
    out.push_str("...\n");
    for (text, code, weight) in rows {
        out.push_str(text);
        out.push('\t');
        out.push_str(code);
        out.push('\t');
        out.push_str(&weight.to_string());
        if encoder_yaml.is_some() {
            out.push('\t');
            out.push(char::from(code.as_bytes()[0]));
        }
        out.push('\n');
    }
    out
}

#[cfg(test)]
mod tests {
    #[test]
    fn full_code_prior_preserves_exactly_one_static_winner_per_code() {
        use std::collections::BTreeMap;
        let mut maxima = BTreeMap::new();
        for entry in crate::char_codes::finalized_char_code_entries()
            .iter()
            .filter(|e| e.code().len() >= 3)
        {
            let best = maxima
                .entry(entry.code().to_string())
                .or_insert((0, entry.hanzi().as_char()));
            if entry.rime_weight() > best.0 {
                *best = (entry.rime_weight(), entry.hanzi().as_char());
            }
        }
        let dictionary = super::generate_rime_flow_dictionary();
        let mut winners = BTreeMap::new();
        for line in dictionary.lines() {
            let fields: Vec<_> = line.split('\t').collect();
            if fields.len() != 3 || fields[0].chars().count() != 1 {
                continue;
            }
            let Some((_, winner)) = maxima.get(fields[1]) else {
                continue;
            };
            let character = fields[0].chars().next().unwrap();
            assert_eq!(
                fields[2],
                if character == *winner { "2" } else { "1" },
                "full-code prior must not collapse competing ranked characters: {}",
                fields[1]
            );
            if fields[2] == "2" {
                *winners.entry(fields[1].to_owned()).or_insert(0) += 1;
            }
        }
        assert_eq!(winners.len(), maxima.len());
        assert!(winners.values().all(|count| *count == 1));
    }

    use super::*;

    #[test]
    fn editorial_phrases_do_not_override_an_existing_relation() {
        let mut rows = vec![("内存序".to_owned(), "nwcyxu".to_owned(), 1234)];
        let terms = [
            ("内存序", "nwcyxu".to_owned()),
            ("工具调用", "gsjudnys".to_owned()),
        ];
        add_editorial_phrases(&mut rows, &terms);
        assert_eq!(rows[0].2, 1234);
        assert_eq!(rows.len(), 2);
        assert_eq!(rows[1].0, "工具调用");
        assert_eq!(rows[1].2, EDITORIAL_WEIGHT);
    }

    #[test]
    fn dictionary_filename_matches_dictionary_name() {
        // 产物文件名由词典名机械派生,防止两者漂移。
        assert_eq!(
            RIME_FLOW_DICTIONARY_FILENAME,
            format!("{DICTIONARY_NAME}.dict.yaml")
        );
    }

    #[test]
    fn generation_is_byte_identical() {
        assert_eq!(
            generate_rime_flow_dictionary(),
            generate_rime_flow_dictionary(),
            "两次生成字节级一致"
        );
    }

    #[test]
    fn flow_dictionary_contains_all_two_key_character_primitives() {
        let flow = generate_rime_flow_dictionary();
        let rows: Vec<_> = flow
            .lines()
            .skip_while(|line| *line != "...")
            .skip(1)
            .filter(|line| {
                let fields: Vec<_> = line.split('\t').collect();
                fields[0].chars().count() == 1 && fields[1].len() == 2
            })
            .collect();
        assert_eq!(rows.len(), 9_254, "两键声码原语数量不变");
        for line in &rows {
            let fields: Vec<_> = line.split('\t').collect();
            assert_eq!(fields.len(), 3);
            assert_eq!(fields[0].chars().count(), 1);
            assert_eq!(fields[1].len(), 2);
            assert!(fields[2].parse::<u32>().unwrap() > 0);
        }
        assert!(flow.lines().any(|line| line.starts_with("嗯\tog\t")));
        assert!(flow.lines().any(|line| line.starts_with("诶\tei\t")));
    }

    /// #151 变长自动分段:全部 3/4 键全码单字原语必须在 Flow 词典中,
    /// 否则奇数键连续流(2+3 / 3+2 等相邻组合)没有任何完整覆盖路径。
    /// `jbz + qu → 进去` 哨兵依赖 进@jbz 与 去@qu 同时在词典。
    #[test]
    fn flow_dictionary_contains_full_code_character_primitives() {
        let flow = generate_rime_flow_dictionary();
        let rows: Vec<_> = flow
            .lines()
            .skip_while(|line| *line != "...")
            .skip(1)
            .filter(|line| {
                let fields: Vec<_> = line.split('\t').collect();
                fields[0].chars().count() == 1 && matches!(fields[1].len(), 3 | 4)
            })
            .collect();
        // canonical_input_char_code_entries 中码长 > 2 的条目数
        // (learn 词典的既有锚点 9_724 + 9_873 = 19_597)。
        assert_eq!(rows.len(), 9_724 + 9_873);
        for line in &rows {
            let fields: Vec<_> = line.split('\t').collect();
            assert_eq!(fields.len(), 3);
            assert_eq!(fields[0].chars().count(), 1);
            assert!(matches!(fields[1].len(), 3 | 4));
            assert!(fields[2].parse::<u32>().unwrap() > 0);
        }
        // 哨兵事实:进@jbz(3 键)与 去@qu(2 键)同在 → jbz+qu 可分段。
        assert!(flow.lines().any(|line| line.starts_with("进\tjbz\t")));
        assert!(flow.lines().any(|line| line.starts_with("去\tqu\t")));
    }

    #[test]
    fn flow_rows_are_complete_unique_and_include_old_top_n_tail() {
        let flow = generate_rime_flow_dictionary();
        let rows: Vec<_> = flow
            .lines()
            .skip_while(|line| *line != "...")
            .skip(1)
            .collect();
        let mut added: std::collections::HashMap<_, _> = editorial_phrase_codes()
            .iter()
            .map(|(term, code)| (*term, code))
            .collect();
        for entry in word_code_analysis_entries() {
            if added
                .get(entry.word())
                .is_some_and(|code| **code == entry.code().to_string())
            {
                added.remove(entry.word());
            }
        }
        for entry in canonical_extended_word_code_entries() {
            if added
                .get(entry.word())
                .is_some_and(|code| **code == entry.code().to_string())
            {
                added.remove(entry.word());
            }
        }
        assert_eq!(
            rows.len(),
            9_254
                + 9_724
                + 9_873
                + word_code_analysis_entries().len()
                + canonical_extended_word_code_entries().len()
                + added.len()
        );
        let relations: std::collections::BTreeSet<_> = rows
            .iter()
            .map(|line| {
                let mut fields = line.split('\t');
                (fields.next().unwrap(), fields.next().unwrap())
            })
            .collect();
        assert_eq!(relations.len(), rows.len(), "Flow 不得有重复 (text, code)");
        for (word, code) in editorial_phrase_codes() {
            assert!(relations.contains(&(*word, code.as_str())), "{word}");
        }
        assert!(
            relations.contains(&("提示词", "tiuici")),
            "旧三字 Top-N 外来源词必须由完整 secondary tier 保留"
        );
    }

    /// 组句词典权重携带万象频率分数(而非排名输出权重):逐条与分析投影
    /// 一致。这是组句质量的根基 —— librime 经 log/exp 往返后以词典权重
    /// 原值作为候选 quality,句权重 = 路径分数之和,频率证据决定分段胜负。
    #[test]
    fn flow_weights_carry_frequency_evidence() {
        let weights = flow_dict_weights();
        for entry in word_code_analysis_entries() {
            let scores = weights
                .get(entry.word())
                .unwrap_or_else(|| panic!("词条不在组句词典: {}", entry.word()));
            assert!(
                scores.contains(&entry.frequency_score()),
                "组句词典权重应包含万象频率分数: {} {:?}",
                entry.word(),
                entry.frequency_score()
            );
        }
        for entry in canonical_extended_word_code_entries() {
            let scores = weights
                .get(entry.word())
                .unwrap_or_else(|| panic!("扩展词条不在组句词典: {}", entry.word()));
            assert!(
                scores.contains(&entry.frequency_score()),
                "扩展词典权重应包含 (词, 码) 聚合分数: {} {:?} vs {:?}",
                entry.word(),
                entry.frequency_score(),
                scores
            );
        }
    }

    /// 回归守卫(组句审计失败根因):常用词路径必须在频率证据上压倒
    /// 垃圾分段路径。我们/时间/工作 的分数必须远高于 我们是/剪发/战功
    /// 等恰好拼出同码序列的生僻分段词,否则组句产出 我们是剪发战功…。
    #[test]
    fn common_words_outweigh_garbage_segmentation() {
        let weights = flow_dict_weights();
        let weight_of = |word: &str| {
            weights
                .get(word)
                .map(|scores| scores.iter().max().copied().unwrap_or(0))
                .unwrap_or(0)
        };
        for (common, garbage) in [
            ("我们", "我们是"),
            ("时间", "剪发"),
            ("工作", "战功"),
            ("发展", "做客"),
        ] {
            assert!(
                weight_of(common) > weight_of(garbage) * 10,
                "{common}({}) 的分数应远超垃圾分段词 {garbage}({})",
                weight_of(common),
                weight_of(garbage),
            );
        }
    }

    /// 一次性解析组句词典为 词→权重列表 映射(测试辅助,避免逐条线性扫描)。
    ///
    /// 同一词可携带多个读音序列(不同码),各自拥有独立权重行;
    /// 搜狗细胞词库聚合层引入跨源同词多码后,单词单值映射不再成立。
    fn flow_dict_weights() -> std::collections::HashMap<String, Vec<u64>> {
        let mut map: std::collections::HashMap<String, Vec<u64>> = std::collections::HashMap::new();
        for line in generate_rime_flow_dictionary()
            .lines()
            .skip_while(|line| *line != "...")
            .skip(1)
        {
            let mut fields = line.split('\t');
            let word = fields.next().expect("词字段存在").to_string();
            let weight = fields
                .nth(1)
                .expect("权重字段存在")
                .parse()
                .expect("权重为整数");
            map.entry(word).or_default().push(weight);
        }
        map
    }

    /// Flow 词典排除全部简码别名；两键行只能是单字 sound primitive，
    /// 词条仍只使用逐字双拼完整码。
    #[test]
    fn excludes_shortcut_aliases() {
        let dict = generate_rime_flow_dictionary();
        // 时间 的全码 uijm 在词典中(固定词),但其 ZR/FF 简码 uij/ujm 不在
        //(3 键词行只来自固定词全码 = 6 键,不存在 3 键词行;uij 只可能是
        // 单字 3 码或被排除的别名)。
        assert!(dict.contains("时间\tuijm\t"), "固定词全码必须在词典中");
        assert!(
            !dict.contains("时间\tuij\t"),
            "ZR/FF 简码别名不得进入 Flow 词典"
        );
        assert!(
            !dict.contains("时间\tujm\t"),
            "非单调/FF 简码别名不得进入 Flow 词典"
        );
        assert!(
            !dict.contains("记得\tjd\t"),
            "二码零冲突别名不得进入 Flow 词典"
        );
        // 全部数据行:单字 = 全部 canonical 码长 {2,3,4}(#151 变长分段
        // 原语);词条 = 逐字两键全码(4/6/8)。
        for line in dict.lines().skip_while(|l| *l != "...").skip(1) {
            let fields: Vec<&str> = line.split('\t').collect();
            assert_eq!(fields.len(), 3, "每行 词<TAB>码<TAB>权重: {line}");
            let code_len = fields[1].chars().count();
            let is_char = fields[0].chars().count() == 1;
            let is_word = fields[0].chars().count() * 2 == code_len;
            assert!(
                (is_char && matches!(code_len, 2..=4)) || is_word,
                "Flow 词典行应为单字全码(2/3/4)或逐字两键词码,实际 {code_len}: {line}"
            );
            if !is_char {
                assert_eq!(fields[0].chars().count() * 2, code_len, "逐字两键: {line}");
            }
        }
    }

    /// 单字原语完整进入隔离的 Flow translator，解除固定词表边界。
    /// #151:原语覆盖全部 canonical 码长(两键声码 + 3/4 键全码)。
    #[test]
    fn includes_all_sound_primitives_without_short_codes() {
        let dict = generate_rime_flow_dictionary();
        let char_rows = dict
            .lines()
            .skip_while(|line| *line != "...")
            .skip(1)
            .filter(|line| {
                line.split('\t')
                    .next()
                    .is_some_and(|text| text.chars().count() == 1)
            })
            .count();
        // 9,254 两键 + 19,597 三/四键全码 = 28,851(与 P0 输入可达性
        // 承诺的 2/3/4 码关系总数一致)。
        assert_eq!(char_rows, 9_254 + 9_724 + 9_873);
        assert!(
            !dict
                .lines()
                .any(|line| line.split('\t').nth(1).is_some_and(|code| code.len() == 1))
        );
    }

    /// 学习词典导入组句词典而不复制百万行，并携带 encoder 段。
    #[test]
    fn learn_dictionary_reuses_flow_syllable_space() {
        let dict = generate_rime_learn_dictionary();
        assert!(dict.contains("import_tables:\n  - xhup_flow_flow\n"));
        let rows = dict
            .lines()
            .skip_while(|line| *line != "...")
            .skip(1)
            .collect::<Vec<_>>();
        assert_eq!(rows.len(), 9_724 + 9_873);
        assert!(rows.iter().all(|line| {
            line.split('\t')
                .nth(1)
                .is_some_and(|code| matches!(code.len(), 3 | 4))
        }));
        assert!(dict.len() < 500_000, "学习词典不得复制百万行词汇数据");
    }
}
