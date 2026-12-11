# XHUP Flow · 便携 Rime 源包

跨平台 XHUP 双拼方案源文件,面向标准 librime 客户端:
小狼毫(Windows)、鼠须管(macOS)、Fcitx5-Rime / IBus-Rime(Linux)、
fcitx5-android。无需安装 Trainer 桌面应用即可使用。

# XHUP Flow · Portable Rime source package

Cross-platform XHUP double-pinyin schema sources for standard librime
clients: Weasel (Windows), Squirrel (macOS), Fcitx5-Rime / IBus-Rime
(Linux), fcitx5-android. No Trainer desktop app required.

## 包内容 / Contents

| 文件 | 说明 |
| ---- | ---- |
| `default.custom.yaml` | 独占列表：Rime 只显示 XHUP Flow（替换前必须备份原文件） |
| `xhup_flow.schema.yaml` | 主方案(Flow:静态层 + 组句 + 本地学习) |
| `xhup_flow.dict.yaml` | 顶层词典(导入下列词典) |
| `xhup_flow_chars.dict.yaml` | 单字全码(2/3/4 码) |
| `xhup_flow_words.dict.yaml` | 固定词语层(4/6/8 键) |
| `xhup_flow_shortcuts.dict.yaml` | 26 个一级简码 |
| `xhup_flow_word_shortcuts.dict.yaml` | canonical v2 PRIMARY 词语简码(显式合并候选位) |
| `xhup_flow_fixed_first_shortcuts.dict.yaml` | canonical v2 FIXED_FIRST 词语简码 |
| `xhup_flow_flow.dict.yaml` | Flow 组句词典 |
| `xhup_flow_user.dict.yaml` | 规范组句/学习词典；与既有用户库同名，不是用户数据库文件 |
| `xhup_flow_flow.schema.yaml` | 词典编译 wrapper(同上) |
| `xhup_flow_user.schema.yaml` | 规范词典编译 wrapper |
| `lua/xhup_flow/annotation.lua` | 候选注释格式化模块(极简纯 ASCII,清洗装饰标记) |
| `lua/xhup_flow/quick_hint.lua` | 简码提示模块(追加纯 ASCII 简码注释) |
| `lua/xhup_flow/init.lua` | Lua 命名空间入口与运行时合同自检模块 |
| `lua/xhup_flow/data/quick_hints.lua` | 简码提示数据(生成器产出) |
| `lua/xhup_flow/native_tail.lua` / `full_span.lua` | 有界原生边界候选与同文候选跨度处理 |
| `lua/xhup_flow/context_ranker.lua` / `user_memory.lua` | 可选会话内上下文；不写按键日志或 TSV |
| `lua/xhup_flow/joint_decoder.lua` | 有界多路径编码/文本搜索与真实 Native Phrase 构造；同一方案可切换原生或联合组词 |
| `lua/xhup_flow/data/native_edges.lua` | 从实际规范词典生成的前缀/码长投影 |
| `lua/xhup_flow/data/joint_scores.lua` | 规范字词频及许可允许的 KDConv 上下文评分数据 |
| `lua/xhup_flow/data/build_info.lua` / `xhup_flow.runtime-manifest.json` | 构建策略、工具、输入及完整产物身份 |
| `xhup_flow.sources.tsv` | clean-v1 来源策略与完整登记 |
| `NOTICE.md` / `licenses/` | 数据署名、项目改动及许可文本（再分发须保留） |
| `INSTALL.md` | 本说明(部署时无需复制) |

**唯一方案与 Lua 运行时**:
- 主方案 `xhup_flow` 需要具有相应 API 的 `librime-lua`。客户端版本名本身不能证明
  `TableTranslator`、字典查询及有界学习所需 API 可用；较旧插件可能只读降级。
  `xhup-cli doctor` 区分文件/配置证据与未知的实时能力，不能替代逐键与重启测试。
- Ubuntu 24.04 的 librime 1.10.0 与发行版 Lua 插件（git20230917）支持此方案的
  联合音形输入。若插件未提供安全的本地学习接口，只暂停学习，不关闭联合组词。
  从同一方案的选项菜单选择「联合组句」即可试用；默认仍为「原生组句」。
  默认候选不显示内部状态码；可开启「调试注释」查看。
- 无可用 Lua 插件时，当前方案仍能提供固定码表候选；连续组词需要修好插件后重新部署，
  不要切换到另一套 XHUP。
- 本包完全遵循零 `rime.lua` 架构, 绝不触碰用户 `lua/` 目录下 `lua/xhup_flow/` 以外的任何文件。

**为什么有 wrapper schema**:PRIMARY 与 FIXED_FIRST 是静态主词典的导入表；
默认主方案只依赖 `xhup_flow_user` wrapper，它完整导入 Flow YAML 词汇并供单一原生
组句/学习 provider 使用，不重复编译另一份 Flow table。
Flow wrapper 保留作兼容/研究资源。wrapper 不在 `schema_list` 中，不供用户选择。

**安装后 Rime 的方案列表只有「小鹤音形」(`xhup_flow`)。**
静态对照不随包分发；词典编译 wrapper 不是可选方案。升级时如曾手工加过旧静态、
四码预览或经典方案条目，备份后将自己当前配置的 `patch/schema_list` 改成只包含
`xhup_flow`，保留其他自定义项，再重新部署。无需删除旧方案文件、`user.yaml`、
任何学习词库或系统输入法。可用 `buihys` 检查是否能选中「不常用」。

## 安装 / Install

把全部 YAML、`xhup_flow.sources.tsv` 与 `lua/` 复制到 Rime 用户数据目录
（保持目录结构，不删除其它方案或用户状态）。**先按下述步骤处理共享的
`default.custom.yaml`，不要直接覆盖。** 在下载/备份处保留
`INSTALL.md`、`NOTICE.md` 与 `licenses/`；再分发时必须一并携带：

- Windows 小狼毫:`%APPDATA%\Rime`
- macOS 鼠须管:`~/Library/Rime`
- Linux Fcitx5:`~/.local/share/fcitx5/rime`(或 `$XDG_DATA_HOME/fcitx5/rime`)
- Linux IBus:`~/.config/ibus/rime`(部分发行版为 `~/.config/ibus/rime`)
- fcitx5-android:把文件放入应用可访问的 Rime 目录(应用内「部署」)

### 备份与恢复（手工安装必须执行）

1. 退出输入法或暂停其部署。在用户数据目录外新建一个专用备份目录。
2. 若原来存在 `default.custom.yaml`，把它原样复制到该备份目录并核对内容；
   若不存在，记录「原文件不存在」。**后续升级不得用本包文件覆盖这份首次备份。**
3. 再复制本包文件，包含新的 `default.custom.yaml`。它替换原全局自定义配置，
   因此原文件中的快捷键等自定义项不会继续生效；原始内容仍在备份中。
4. 重新部署并检查方案菜单只有 XHUP Flow。若客户端首次安装向导重写方案列表，
   重新检查 `default.custom.yaml`，不要在菜单另外添加其他方案。
5. 手工卸载或退出独占时，恢复上述原文件；原本不存在则只删除本包的
   `default.custom.yaml`。然后重新部署。不要删除其他方案、`user.yaml`、
   `installation.yaml`、`sync/` 或任何 `*.userdb`。

Trainer 是独立练习工具，不会安装、升级、修复、卸载或部署本方案。
所有复制、首次备份、恢复和重新部署均由用户完成。
旧版管理工具留下的 `.xhup-flow-default-backup.json` 可能含私人原始配置；
先核对并恢复正确的首次备份，不要将当前独占文件误认为原始文件。
不要把配置备份或学习词库随安装包分享。

最后在输入法菜单执行「重新部署」。原子文件替换不等于多文件断电事务；
中断后保留备份，修复前核查磁盘状态。

Before copying, back up the original `default.custom.yaml` outside the user
folder, or record that it was absent. Keep this **first** backup through upgrades.
Copy all YAML files, `xhup_flow.sources.tsv` and `lua/`, then redeploy: the Rime
schema list now contains only XHUP Flow. The replacement also supersedes any
other settings in the old default.custom.yaml; it does not remove system input
methods, other schema files or learning data. Restore the first backup (or remove
our default.custom.yaml if originally absent) when uninstalling, then redeploy.
Trainer is a separate practice application and does not install or manage Rime.
Users perform all backup, copy, restore and deployment steps themselves. Preserve
any existing edits and legacy backups. Retain INSTALL, NOTICE and licenses with the package.

## 隐私 / Privacy

本地运行:无账号、无遥测、无云端同步。组句学习数据仅存于本机
`xhup_flow_user.userdb`,可用 `xhup-cli learning export/import` 备份恢复。

Local only: no account, no telemetry, no cloud sync. Sentence-learning
data lives solely in the local `xhup_flow_user.userdb` and can be
exported/imported with `xhup-cli learning export/import`.
