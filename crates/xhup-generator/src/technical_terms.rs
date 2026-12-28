//! 自编术语、中文短语和万象增量词，仅使用已有两键音码。

use std::collections::BTreeSet;
use std::sync::OnceLock;

use xhup_core::{XhupHanzi, XhupInputSyllable};

use crate::char_codes::finalized_char_code_entries;

const TECHNICAL: &str = include_str!("../../../data/words/technical_terms.tsv");
const CHINESE: &str = include_str!("../../../data/words/chinese_phrase_chunks.tsv");
const UPDATES: &str = include_str!("../../../data/words/flow_updates.tsv");

/// 编辑权重，不是语料频率；不上调静态层或既有词条。
pub(crate) const EDITORIAL_WEIGHT: u32 = 64;

pub(crate) fn editorial_phrase_codes() -> &'static [(&'static str, String)] {
    static TERMS: OnceLock<Vec<(&'static str, String)>> = OnceLock::new();
    TERMS.get_or_init(|| {
        let primitives = finalized_char_code_entries()
            .iter()
            .filter(|entry| entry.code().len() == 2)
            .map(|entry| (entry.hanzi().as_char(), entry.code().to_string()))
            .collect();
        let mut rows =
            parse_terms(TECHNICAL, &primitives).expect("technical_terms.tsv 必须使用已有规范音码");
        rows.extend(
            parse_terms(CHINESE, &primitives)
                .expect("chinese_phrase_chunks.tsv 必须使用已有规范音码"),
        );
        rows.extend(
            parse_terms(UPDATES, &primitives).expect("flow_updates.tsv 必须使用已有规范音码"),
        );
        let mut forms = BTreeSet::new();
        for (text, _) in &rows {
            assert!(forms.insert(*text), "编辑词表间词形重复：{text}");
        }
        rows
    })
}

fn parse_terms<'a>(
    source: &'a str,
    primitives: &BTreeSet<(char, String)>,
) -> Result<Vec<(&'a str, String)>, String> {
    let mut terms = Vec::new();
    for (index, line) in source.lines().enumerate() {
        if line.starts_with('#') {
            continue;
        }
        let fail = |reason: &str| format!("第 {} 行 {line:?}: {reason}", index + 1);
        let (term, reading) = line.split_once('\t').ok_or_else(|| fail("需要两列 TSV"))?;
        let length = term.chars().count();
        if !(3..=8).contains(&length) || reading.split(' ').count() != length {
            return Err(fail("只收录三至八字词语，每字对应一个拼音"));
        }
        if terms.last().is_some_and(|(previous, _)| *previous >= term) {
            return Err(fail("词条须按词形严格升序且不能重复"));
        }
        let mut code = String::with_capacity(length * 2);
        for (character, pinyin) in term.chars().zip(reading.split(' ')) {
            let hanzi = XhupHanzi::try_from(character).map_err(|_| fail("字不在规范汉字清单"))?;
            let syllable = pinyin
                .parse::<XhupInputSyllable>()
                .map_err(|_| fail("拼音必须是规范输入音节"))?;
            if !hanzi
                .readings()
                .iter()
                .any(|value| value.as_str() == pinyin)
            {
                return Err(fail("拼音不属于该字的规范读音"));
            }
            let sound = syllable.to_double_pinyin_code().to_string();
            code.push_str(&sound);
            if !primitives.contains(&(character, sound)) {
                return Err(fail("缺少该字对应的已收录两键音码"));
            }
        }
        terms.push((term, code));
    }
    if terms.is_empty() {
        return Err("术语表不能为空".into());
    }
    Ok(terms)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checked_composition_matches_xiaohe_and_rejects_invalid_source() {
        let primitives = BTreeSet::from([
            ('内', "nw".into()),
            ('存', "cy".into()),
            ('序', "xu".into()),
        ]);
        assert_eq!(
            parse_terms("内存序\tnei cun xu\n", &primitives).unwrap(),
            [("内存序", "nwcyxu".to_owned())]
        );
        for invalid in [
            "内存序\tnei cun",
            "内存序\tnei cun que",
            "内存序\tnei  cun xu",
            "内存序\tnei cun xu\t1",
            "内存序\tnei cun xu\n内存序\tnei cun xu",
            "内存🙂\tnei cun xu",
            "",
        ] {
            assert!(parse_terms(invalid, &primitives).is_err(), "{invalid:?}");
        }
        assert!(parse_terms("内存序\tnei cun xu", &BTreeSet::new()).is_err());
    }
}
