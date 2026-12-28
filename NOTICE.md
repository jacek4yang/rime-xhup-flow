# 来源、致谢与再分发说明

本项目是一个面向通用 Rime 环境整理的小鹤音形输入方案，不是小鹤官方项目。

**当前产品分发**使用 [clean-v1](docs/distribution-policy.md)，不包含无再分发
授权的搜狗 payload。实际包内说明见 [rime/package/NOTICE.md](rime/package/NOTICE.md)，
来源分类见 `data/xhup/sources.tsv`。下方旧 fullcode/官网整库/搜狗段落记录历史来源，
不能作为当前产品内容清单或再分发授权。所有者风险接受不产生第三方授权。

## 上游来源

基础字词数据来自社区项目：

- `boomker/rime-fast-xhup`
- https://github.com/boomker/rime-fast-xhup

小鹤输入法及编码规则相关资料：

- https://flypy.cc/

本项目固定使用经过校验的上游 Git Blob，而不是在构建时直接跟随上游 `main` 的最新内容，以避免上游更新导致同一版本的 Release 内容发生变化。

### `flypy_base.dict.yaml`

来源仓库：`boomker/rime-fast-xhup`

固定 Git Blob：

```text
8c3303f5cf46f03c9e60fd64f6436bab9eaec294
```

SHA-256：

```text
214f963d1f2f112599c7a6f466ffc1f93f213ef0c018e015d186e34b75f13fbb
```

### `flypy_chars.dict.yaml`

来源仓库：`boomker/rime-fast-xhup`

固定 Git Blob：

```text
3c2773335c8108bbe896b9af588d619e22045132
```

SHA-256：

```text
5eeda7a9976cf7d8ed1bc487bdccc02d7f423425515d814309328ff61b6b4291
```

### `xhup_fullcode_fixed_chars.dict.yaml`

该文件由本项目的 GitHub Actions 根据固定版本的 `flypy_chars.dict.yaml` 可重复生成：

1. 移除编码中的 `~` 分隔符；
2. 在原单字权重基础上增加 `1000000000`；
3. 使用独立词典名 `xhup_fullcode_fixed_chars`。

生成结果 SHA-256：

```text
2279019377051ceaf264c77f09dc2653623ec30d6297a1e40b13ee50044f1507
```

这样可以在四码完整音形输入时提高单字固定候选的优先级，同时保持原始单字数据可追溯。

## 本项目做出的通用化调整

公开版本主要做了以下整理：

- 将设备相关 schema ID 改为通用的 `xhup_fullcode`；
- 移除设备名称、安装标识和同步 UUID；
- 移除 `sync/`、`userdb`、`build/` 等运行时/个人数据；
- 将四码单字高权重表改为可重复生成；
- 增加跨平台中文安装教程和自动 Release 流程。

## 候选排名频率数据

`data/frequency/wanxiang_reading_scores.tsv` 提取自万象单字频率数据并归一化到本项目规范读音：

- 来源仓库：[`amzxyz/rime-wanxiang`](https://github.com/amzxyz/rime-wanxiang)，固定提交 `7ec998b28c9a5c57260d2ba24b264c1c1820e0ef`，文件 `dicts/zi.dict.yaml`（Git Blob `9a69cb891f2e0c158313d14e0ea6c3925ca081ef`）
- 语义上游：[`amzxyz/RIME-LMDG`](https://github.com/amzxyz/RIME-LMDG)
- 该数据集适用 CC BY 4.0 署名要求，许可证全文见 [`data/frequency/LICENSE.wanxiang`](data/frequency/LICENSE.wanxiang)；提取规则与覆盖审计见 [`data/frequency/README.md`](data/frequency/README.md)

再分发该 TSV（包括包含它的生成产物）时须保留上述署名与许可信息。该数据不因入库而改授 LGPL。

## hot 与 extended 词语数据

增量词表 [flow_updates.tsv](data/words/flow_updates.tsv) 来自
[amzxyz/rime-wanxiang-data 的 jichu 与 duoyin](https://github.com/amzxyz/rime-wanxiang-data/tree/58e9de925edb21e4c8ca9bbdc906c5e0a6f0fcbc/dicts)，
依据 [CC BY 4.0](data/words/LICENSE.wanxiang) 使用。项目去除声调，核对规范读音和编码，去重并统一赋予补充词权重。
详见[提取说明](data/words/README.md)和[文件摘要](data/xhup/sources.tsv)。

`data/words/wanxiang_base_words.tsv`（hot）与
`data/words/wanxiang_extended_words.tsv`（其余完整合法快照）提取自万象
基础词库并归一化到本项目规范读音：

- 来源仓库：[`amzxyz/rime-wanxiang`](https://github.com/amzxyz/rime-wanxiang)，固定提交 `4618d67a978ff4f41b165c10b35558d38e333ab1`，文件 `dicts/jichu.dict.yaml`（Git Blob `a0f66e2fc6130f3f1c9b2e5109644c8b893477b0`）
- 语义上游：[`amzxyz/RIME-LMDG`](https://github.com/amzxyz/RIME-LMDG)
- 该数据集适用 CC BY 4.0 署名要求，许可证全文见 [`data/words/LICENSE.wanxiang`](data/words/LICENSE.wanxiang)；提取、选择、碰撞过滤规则与覆盖审计见 [`data/words/README.md`](data/words/README.md)

再分发该 TSV（包括由它生成的 `xhup_flow_words.dict.yaml` 等数据产物）时须保留上述署名与许可信息。该数据不因入库而改授 LGPL。

## attested 小鹤字符编码事实

`data/xhup/attested_char_codes.tsv` 的历史兼容部分从上文固定的
`flypy_chars.dict.yaml`（LGPL-3.0）确定性提取，保留其 sound code、shape
code 与权重，而不再只抽取 8,105 字 core 形码。小鹤官网查形页仅作为少量
回归 oracle；仓库不镜像官网数据库，记录查询标识、响应哈希与事实状态，
项目也不因此成为小鹤官方项目。完整 schema、生成命令与审计见
[`data/xhup/README.md`](data/xhup/README.md)。

## optimizer v2 PRIMARY 词语简码选择集

`data/shortcuts/word_shortcuts_primary.tsv` 由 `data/words/wanxiang_base_words.tsv`
的词汇/频率证据与会话域聚合证据经 optimizer v2 确定性导出。

- 上游来源、固定提交、Git Blob 与 `data/words/wanxiang_base_words.tsv` 完全相同；
- 该选择集同样适用 CC BY 4.0 署名要求，许可证全文见 [`data/words/LICENSE.wanxiang`](data/words/LICENSE.wanxiang)；选择规则与兼容策略见 [`data/shortcuts/README.md`](data/shortcuts/README.md)。

再分发该 TSV（包括由它生成的 `xhup_flow_word_shortcuts.dict.yaml` 等数据产物）时须保留上述署名与许可信息。该数据不因入库而改授 LGPL；项目 Rust 代码仍保持 LGPL-3.0-only。

## optimizer v2 FIXED_FIRST 词语简码选择集

`data/shortcuts/word_fixed_first.tsv` 与 PRIMARY 来自同一 optimizer v2
selected mapping;它是其中可由单调 F/I 格式表达的 rank1 分区。

- 上游来源、固定提交、Git Blob 与 `data/words/wanxiang_base_words.tsv` 完全相同；
- 该选择集同样适用 CC BY 4.0 署名要求，许可证全文见 [`data/words/LICENSE.wanxiang`](data/words/LICENSE.wanxiang)；选择规则与兼容策略见 [`data/shortcuts/README.md`](data/shortcuts/README.md)。

再分发该 TSV（包括由它生成的 `xhup_flow_fixed_first_shortcuts.dict.yaml` 等数据产物）时须保留上述署名与许可信息。该数据不因入库而改授 LGPL；项目 Rust 代码仍保持 LGPL-3.0-only。

## legacy v1 研究 fixture

`data/shortcuts/legacy/` 中的 ZERO_REGRESSION/FIXED_FIRST/二码 TSV
沿用相同万象来源与 CC BY 4.0 要求,但只供历史 selector 重放和
兼容研究,不进入 production 生成包。

- 上游来源、固定提交、Git Blob 与 `data/words/wanxiang_base_words.tsv` 完全相同；
- 该选择集同样适用 CC BY 4.0 署名要求，许可证全文见 [`data/words/LICENSE.wanxiang`](data/words/LICENSE.wanxiang)；选择规则与兼容策略见 [`data/shortcuts/README.md`](data/shortcuts/README.md)。

再分发该些 TSV 时须保留上述署名与许可信息。该数据不因入库而改授 LGPL;项目 Rust 代码仍保持 LGPL-3.0-only。

## 历史官网字形研究记录（不是当前分发清单）

data/xhup/flypy_official_char_codes.tsv 提取自小鹤音形官网查形页数据集:

- 来源:https://www.flypy.cc/ix/(页面随附 ixdata.json)
- 数据集 payload SHA-256:5f0b7856df992efac8e5ec014cd9dbdf698131b49d4adec19c01a85a07aa0b42
- 抓取日期:2026-09-14;覆盖 8,414 字(全码/拆分/读音)
- 许可状态:官网未声明整库再分发许可。历史入库决策不是法律授权；
  当前来源登记仅保留少量回归事实，不将该历史整库记录解释为产品分发依据。
- 该数据不因入库改授 LGPL-3.0。

## 搜狗细胞词库聚合层

data/words/sogou/ 为搜狗细胞词库全站抓取(2026-09-13,109 分类、
6,279 个 .scel)按本项目规范读音归一化后的确定性聚合快照:

- 2~4 字词 2,082,859 条(9 分片)+ 5 字及以上长词 2,170,395 条(9 分片);
- 来源:搜狗细胞词库站 https://pinyin.sogou.com/dict/;
- 许可状态:来源用户协议限非商业且不授权再分发。历史所有者入库决定
  不构成许可；当前 clean-v1 已从生产词典、正常 CLI 嵌入数据与新源码
  归档中排除该 payload 及分类器派生结果。没有取得可再分发授权，
  不得因“知悉限制”而将其放回 Release；不因入库改授 LGPL-3.0。
- 分片清单与 SHA-256 见 data/words/sogou/MANIFEST.tsv;提取与过滤规则
  见 data/words/sogou/README.md。

## 许可证

仓库保留上游配置随附的 LGPL-3.0 许可证文本，见 [`LICENSE`](LICENSE)。

如果以后从其他项目导入新的词库、Lua 插件或配置文件，请在合并和再分发前单独确认对应来源的许可证、署名和再分发要求，不应默认认为所有 Rime 词库都采用同一种许可证。

## 测试用第三方文件

### `tests/librime/win32/rime_api.h`

- 来源仓库:`rime/librime`,标签 `1.13.1`
- https://github.com/rime/librime/blob/1.13.1/src/rime_api.h
- 许可证:BSD-3-Clause(RIME Developers)
- 用途:仅用于 Windows 真机部署探针(`rime_probe.c`)加载 Weasel 自带
  `rime.dll` 时获得稳定的 C API 声明;不是构建依赖,不参与任何产物。
