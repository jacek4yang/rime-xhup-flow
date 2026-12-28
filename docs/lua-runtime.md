# Lua 运行时：当前支持范围

本文描述实际发布路径，取代早期路线图中的实验能力声明。

## 组件与职责

| 组件 | 当前作用 |
|---|---|
| `native_tail` | 唯一中文翻译器，调用只读词典、联合搜索、排序与单一学习写入器 |
| `joint_decoder` | 在原始按键位置保留多条切分路径，结合音码、形码、字词频和上下文 |
| `mixed_words` / `prefix_index` | 用简码和字码查找词语，按需打开前缀索引 |
| `joint_policy` | 合并所有证据，优先完整跨度，保护指定首选，按文本去重并生成真实候选 |
| `guard` | 在解码故障时阻止空格、数字或标点误提交，允许继续编辑或取消 |
| `quick_hint` / `annotation` | 格式化简码和状态提示 |
| `context_ranker` / `user_memory` | 可选的会话信息，关闭时不收集提交内容 |
| `init` | 预检模块，实际查询另行验证 |

唯一公开方案是 `xhup_flow`。无独立静态或原生输出模式。
词典和别名保留原有编码事实，候选都由联合策略决定。
输入超过 128 键时，当前查询只处理前 128 键，余下按键保留在组合中。
不完整切分允许先选择前缀，再继续输入。检索有上限，不能保证任意整句首选。

## 加载与故障

Rime 直接加载 `lua_translator@*xhup_flow.native_tail`，无需全局 `rime.lua`。
命中缓存仍须完成本次候选决策。易失的 `xhup_flow_decision` 记录查询序号、
起点、输入长度、候选终点、证据来源和文本。验收同时检查真实候选与最终提交。

Lua 或关键索引缺失、查询异常时不输出另一套中文结果。
安装器先在临时目录部署并实际输入，再验证安装文件与前端。
无法初始化 Lua 时插件自身不能显示错误，请根据安装器或前端诊断
修复插件和配套文件，或回滚。仅学习接口不可用时继续联合解码。

有界学习还要求可用的原生 memorization callback、disconnect 和用户词典 tick
接口；仅有 `Component.TableTranslator` 不够。旧版/部分回移的插件可能只能
只读组句，显示 `bounded_api_unavailable`；存储与配额拒绝也会显示原因。
CI 分别检查实际旧插件降级和固定源码新版的完整持久学习，不能互相替代。

CLI doctor、Trainer 和 Lua 文件预检均不得把安装完整视为运行 PASS。
实际注册、filter 执行、存储写入需要分别观察，未观察则为 Unknown。
见 [runtime-capabilities.md](runtime-capabilities.md)。

## 隐私与持久化

- 无网络、账号、遥测或持久按键日志。
- 原生 `xhup_flow_user` 是唯一持久运行时学习存储，具备保守更新配额。
- 通用 ZIP 默认开启上下文调序和会话记忆，关闭持久学习。Mint DEB 默认设置相反。
- 会话记忆最多 512 项，每项最多 256 字节。关闭后清空计数，关闭两个开关后清除最近上屏。重启为空，多引擎隔离，历史 TSV 不读取、不改写、不自动迁移。
- 原生学习与会话调序是不同开关；关闭本地学习请给当前方案设置 `flow/enable_user_dict: false`。

见 [context-memory-persistence.md](context-memory-persistence.md)。

## 验证边界

Lua stub 单测证明纯逻辑合同，不替代真实 librime。
`run-lua-audit.sh` 检查注释开关与菜单不变；
`run-context-ranker-audit.sh` 检查会话同意、隔离、关闭清除和排序；
`run-flow-audit.sh` 检查完整跨度、逐键编辑、实际上屏、原生学习与管理；
全量审计单独覆盖旧映射的完整选择、受保护首选、重复和名次变化。仅当前构建的完成结果才是证据。

历史研究模块留在 `tests/research/`，其旧测试不代表发布功能。平台 GUI、
WebView、安装升级与最终 RC 来源/资产验收仍须独立完成；稳定发布需人工授权。
