# XHUP Flow

**XHUP Flow** 是一套离线小鹤音形输入法。只选「XHUP Flow 小鹤音形」
(`xhup_flow`)，就能在同一次输入里混用一级简码、双拼、三四键字码、
词语简码和整句。中文候选统一经过联合解码，无需选择解码模式或安装 Trainer。

## Linux Mint 22.3 x86_64 快速安装

1. 下载 [XHUP Flow 3.1.0 输入法安装包](https://github.com/jacek4yang/rime-xhup-flow/releases/download/xhup-flow-ime-v3.1.0/xhup-flow-input-method-v3.1.0-linux-mint-22.3-amd64.deb)。
   核对 `SHA256SUMS.txt` 后双击，用系统软件包安装器确认依赖并授权。
2. 从应用菜单打开 **XHUP Flow 输入法**。完成当前输入，再选择安装。
   仅首次切换到 Fcitx5 时，按向导提示注销后重新登录，等待向导自动完成验证。
3. 在试打框输入 `jqunihc` 再按空格，应得到“就是你好”。在其他应用用
   Fcitx5 快捷键（通常是 Ctrl+空格）切换到中州韵。必要时按 F4 选择 XHUP Flow。

向导仅配置当前账户，保留其他方案、快捷键和学习词库。系统自带 Lua 插件若
缺少限额学习接口，界面会显示“学习暂停”，仍可正常联合输入。
[安装、升级与回滚](docs/install-guide.zh-CN.md)涵盖旧版开关迁移和异常恢复。

## 通用 Rime ZIP

下载 [3.1.0 通用 Rime ZIP](https://github.com/jacek4yang/rime-xhup-flow/releases/download/xhup-flow-ime-v3.1.0/xhup-flow-rime-v3.1.0.zip)，
核对 [SHA-256](https://github.com/jacek4yang/rime-xhup-flow/releases/download/xhup-flow-ime-v3.1.0/SHA256SUMS.txt)，
按包内 `INSTALL.md` 合并方案并重新部署。默认开启会话记忆和上下文调序，
关闭个人词库学习。保留简码、词表与连续组句，
仍需兼容的 `librime-lua`。已有的自定义开关优先于包内默认值。

早期发布的经典方案「小鹤音形·全码优先」(`xhup_fullcode`,冻结维护)已随
v1 收口从 main 移除;既有版本仍可从 Releases 下载,文档见
[docs/legacy-fullcode-scheme.md](docs/legacy-fullcode-scheme.md)。

[Offline neural ranking](docs/neural-ranker.md) is enabled by default in
3.1.0. Try `xiybln` in a fresh session. Toggle `neural_ranker` in the
Rime switcher to return to standard ranking. Existing overrides win.

## 3.1.0 输入法更新

通用 ZIP 在新会话里输入 `lcui`，前三项为“老师、老是、老实”。按 2 选“老是”，
再输入 `uij` 加空格提交“时间”，此时输入 `lcui` 会优先显示“老是”。
重启输入法后，默认首选恢复为“老师”。想直接打出“老是”也可以用 `lcu`。

沿用 3.0.1 词表和连续组句。输入 `talcuiiidc` 时首选“他老是迟到”，
继续输入 `kutz` 后变为“他老是吃到苦头”。输入时无需网络或大模型。

本次仅发布输入法 DEB 与通用 ZIP。练习应用请使用
[3.0.0 Trainer](https://github.com/jacek4yang/rime-xhup-flow/releases/tag/xhup-flow-v3.0.0)。

## 发布验收范围

当前源码版本为 **3.1.0**（发布状态以 GitHub 为准）；只有 [Releases](https://github.com/jacek4yang/rime-xhup-flow/releases)
中实际发布的附件才是可下载构建。3.1.0 为单独的输入法更新，验证范围见该版本的发布说明。

包含 Trainer 的整套产品正式发布须在至少一个平台用当前版本的准确安装包通过全部十五项验收；
整套产品的 `ACCEPTANCE.json` 明示实际状态，`UNVERIFIED` 始终表示尚未验证。
Linux 底层 librime 测试不能替代 Windows Weasel、macOS Squirrel、Android
Fcitx5-Rime 或完整 Linux 桌面体验验收。Windows/macOS 包未签名，macOS 未公证；
请核对来源和 SHA-256，不要关闭系统防护。

[运行时支持矩阵](docs/runtime-support-matrix.md)列出验收环境与限制。
连续输入、编辑、空格提交及冷启动控制键问题均需在实际前端复测。
[发布资格策略](docs/runtime-qualified-release.md)说明正式版所需的独立凭据。

## 输入与候选

- 输入 `jbzq` 后可以继续按 `u`，再按空格提交“进去”。输入 `nihcnzqu`
  应提交“你好去”。选中一段时，尚未消费的尾键继续参与下一段输入。
- 一级简码和 2,933 个 FIXED_FIRST 词语简码保留指定首选。其他候选综合词频、
  形码、上下文与本机选择排序。例如 `gvyt` 首选“规约”，也能选择“鲑”。
- 旧码表中的 197,719 个映射仍可按原码选择。全量回归按 141,138 个编码
  检查完整跨度、选词提交、保护顺序和重复项，并保留名次变动清单。
- 简码提示可在方案选项中关闭。缺少必要的 Lua 能力或损坏索引时，请修复或回滚。
  学习可用性单独显示，输入数据留在本机。

字符模型明确分层：`CoreStandardHanzi` 是 8,105 字规范语言学子集，
`InputHanzi` 是当前 8,208 字生产输入域（随可审计编码证据扩展，不是新的
Unicode 硬上限）。小鹤官网/历史词典中有来源的
`sound + shape` 编码事实独立保存，不要求伪造语言学拼音；因此「嗯」可用
`ogkx` / `onkx` / `enkx`，「诶」可用 `eiyu`。详见
[data/xhup/README.md](data/xhup/README.md)。

词语同样分层：100,000 条高频固定词保留原有码位；其余
1,301,434 条通过校验的 pinned 万象 semantic entries 进入 secondary
Flow 层，来源外文本仍可逐字或分段输入。连续整串的候选和名次还受
歧义与有界分段影响，**不承诺任意整句都出现在候选头或成为首选**。

## 产品组成

| 组件 | 说明 |
| --- | --- |
| `xhup_flow` 方案 | 唯一中文输入方案，使用联合解码和本地词库 |
| Trainer 训练器 | 独立桌面/Web/Android 练习应用:12 种模式、错题、统计、键位与进度备份；不安装或管理输入法 |
| `xhup-cli` | 命令行:方案生成、运行环境与合同诊断 (doctor)、学习数据管理 |

## 支持平台

以下是目标兼容平台，不代表每个前端版本均已完成实际使用验收。
**Windows / macOS 人工验收由用户执行**；CI 编译或 smoke 通过不替代
真实小狼毫 / 鼠须管与 WebView 测试。请以对应 Release 的验收记录、
发布范围和附件哈希为准；旧 RC 或开发分支不能替代该版本的发布证据。

| 系统 | 前端 | 用户数据目录 |
| --- | --- | --- |
| Windows | 小狼毫 Weasel | `%APPDATA%\Rime` |
| macOS | 鼠须管 Squirrel | `~/Library/Rime` |
| Linux | Fcitx5-Rime | `~/.local/share/fcitx5/rime` |
| Linux | IBus-Rime | `~/.config/ibus/rime` |
| Android | fcitx5-android | 平台中立包手动导入(桌面端不做自动安装) |

### Windows / macOS 用户验收与反馈

请先备份整个 Rime 用户目录，在可恢复的测试环境安装候选版。不要把学习
词库或私人输入日志上传到公开 Issue。每次反馈须注明 **RC/tag、源提交、
下载资产文件名及 SHA-256、操作系统、前端和 librime/librime-lua 版本**。
Windows 可用 `Get-FileHash <文件> -Algorithm SHA256`；macOS 可用
`shasum -a 256 <文件>`。版本未知请明确填“未知”，不要凭文件存在推断模块已加载。

- [ ] **安装与部署**：按照手动教程备份原配置、复制方案、重新部署。
  确认 XHUP Flow 可用，原有方案、热键和用户数据仍在。
- [ ] **真实 Lua**：确认每次中文查询都产生新决策，检查所选结果及其跨度。
  缺失模块的对照必须失败，修复后重新部署并复测。
- [ ] **逐键输入与编辑**：测试 `jbzq` → `jbzqu`（“进去”），
  `nihcnz`（“你好”）、`nihcnzqu`（“你好去”）、
  `nihcnznihcnzqu`（“你好你好去”）。检查候选、未完成尾码、
  退格恢复、部分候选选择后的继续输入及最终上屏；不得丢键或重复上屏。
  连续输入期间不应自动提交。这些是必须测试的回归案例，不是当前已通过的承诺。
- [ ] **学习生命周期**：使用公开的合成测试短语，比较学习前后及前端重启后；
  退出输入法后做导出、导入、重置；确认只影响本方案，重置有确认，
  输入法占用数据库时管理操作安全拒绝。先保留原始备份。
- [ ] **Trainer / WebView**：无需安装 Rime 即可练习，错题、统计、键位、
  训练进度导出/导入及重启恢复可用；应用不能安装、检测或改写 Rime 用户目录。
- [ ] **更新与卸载**：输入方案由用户按教程更新或回退；卸载 Trainer
  不应影响系统输入法、Rime 方案或学习词库。先备份训练应用自己的进度。
- [ ] **性能与异常**：记录冷启动、长输入和连续退格有无明显卡顿；
  安装失败应显示原因和恢复路径，不应悄悄删除原文件。

请到 [Issues](https://github.com/jacek4yang/rime-xhup-flow/issues) 提交上述
版本信息、逐项“通过 / 失败 / 未测”、最小公开复现输入、预期和实际结果。
截图与日志请去除个人内容；不要求提交用户词库。工程门禁和产物验证仍由
项目维护，用户测试仅承担这里列出的平台人工验收，**未收到结果前状态保持待测**。

## 安装

请按[详细安装教程](docs/install-guide.zh-CN.md)操作，其中包含：

- Windows PowerShell、macOS/Linux 下载及 SHA-256 校验命令；
- Android 电脑下载、`adb devices`、指定设备、`adb install -r` 与故障处理；
- Fcitx5 for Android 主程序和 Rime 插件、系统文件入口导入及部署；
- 桌面 Rime 前端、首次备份、方案复制、更新、回退和卸载。

**Trainer 只是训练器，不是系统输入法或安装器。** 不装 Rime 也能使用 Trainer；
训练进度备份与 `xhup_flow_user.userdb` 输入法学习数据彼此独立。

Mint 安装器按项合并 `default.custom.yaml`。手工安装便携包时先在用户目录外
备份，已有共享配置时仅合并方案项，保留其他设置和学习数据。
词典编译用的辅助文件无需出现在方案菜单。

旧版 Trainer 若曾管理输入法文件，请先按手动教程核对并恢复原始配置备份；
新 Trainer 不会接管、迁移或清理旧 Rime 安装。

## 学习与可选会话调序

通用 ZIP 默认关闭个人词库学习。Mint DEB 默认尝试学习。
若需更改，请将 `flow/enable_user_dict: true`（开启）或
`flow/enable_user_dict: false`（关闭）合并到 `xhup_flow.custom.yaml`
的 `patch` 下，再重新部署。切换开关无需删除已有词库。

开启后，原生 `xhup_flow_user` 是唯一持久学习存储。插件缺少所需接口、
更新配额用尽或存储不可用时，候选提示“学习暂停”，仍可继续输入。

通用 ZIP 默认开启 `context_ranker` 和 `user_memory`，Mint DEB 默认关闭这两项。
会话记忆最多在内存中保留 512 项上屏文本，每项最多 256 字节。关闭会话记忆
会清空计数，若上下文调序仍开启，最近一次上屏仍可参与调序。
需要固定顺序时请在方案选项中关闭这两个开关。
它们不控制原生学习。旧 `xhup_flow_user_model.tsv` 不读取、不改写，
需要保留时请自行备份。旧版 `joint_decoder` 选项已退役。
详见 [Lua 支持范围](docs/lua-runtime.md)。

## 学习数据备份与恢复

- 命令行:`xhup-cli learning status|export|import|reset`
  (包装 librime 官方 `rime_dict_manager`,不解析 userdb 内部格式)。

导出的快照是 Rime 标准文本格式,可跨安装、跨机器恢复。重置是破坏性
操作，CLI 要求显式确认。Trainer 仅备份自身训练进度，不管理输入法 userdb。

## 更新与卸载

Mint 用户可在向导内回滚或卸载。便携包用户按[安装教程](docs/install-guide.zh-CN.md#7-更新回退和卸载)
更新、回退或卸载，始终保留首次配置备份与输入法学习数据。
Trainer 使用系统应用安装/卸载机制；更新前可在设置中导出训练进度，
卸载应用不会替你删除 Rime 方案，删除应用数据也不会还原已删除的训练记录。

## 隐私

本地运行:无账号、无遥测、无云端同步、无网络依赖。

- 学习数据只存于本机 `xhup_flow_user.userdb`,绝不进入本仓库。
- Trainer 不探测或修改输入法用户目录，只在自身本地存储保存训练记录。
- 仓库 `.gitignore` 显式排除 `installation.yaml`、`user.yaml`、`sync/`、
  `*.userdb/` 等运行时状态。

## 已知限制

- 联合搜索有长度和计算量上限。复杂长句可能需要分段选择。
- 学习导出/导入依赖 librime 官方 `rime_dict_manager`(发行包
  `librime-bin`);未安装时 CLI 会明确报错。
- 其他平台使用便携包，Android 通过前端公开文件入口导入。
- Windows/macOS 桌面安装物在 CI 中未签名(SmartScreen/Gatekeeper 会
  提示;正式发布签名属人工发布决策)。

## 面向开发者

- 架构与数据流水线:[docs/architecture.md](docs/architecture.md)。
- XHUP Flow 2.0 workstream（当前仅基础、无生产行为变化）:
  [docs/architecture-v2.md](docs/architecture-v2.md)。
- 官方规则、Flow 扩展与离线兼容审计:[docs/xhup-rules.md](docs/xhup-rules.md)。
- 开发约束与验证命令:[AGENTS.md](AGENTS.md)、[CONTRIBUTING.md](CONTRIBUTING.md)。
- 训练器说明:[trainer/README.md](trainer/README.md)。
- 发布前的人工验收清单:[docs/release-readiness.md](docs/release-readiness.md)。
- 性能基线与测量方法:[docs/performance-baseline.md](docs/performance-baseline.md)。

## 上游与授权

小鹤相关词典数据来源及授权信息见 [NOTICE.md](NOTICE.md)。项目不是
小鹤官方项目,也不代表小鹤官方立场。仓库按 [LGPL-3.0](LICENSE) 授权
条款发布;第三方词典或数据仍遵循各自的来源与授权要求。
