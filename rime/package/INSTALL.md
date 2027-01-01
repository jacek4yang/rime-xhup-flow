# XHUP Flow 3 便携 Rime 包 / Portable Rime package

Linux Mint 22.3 x86_64 用户可在同一 GitHub Release 下载
`xhup-flow-input-method-v<version>-linux-mint-22.3-amd64.deb`。
双击安装，确认系统依赖和授权，再从应用菜单打开「XHUP Flow 输入法」。
按向导安装，若首次切换到 Fcitx5，注销后重新登录。无需安装 Trainer。
本文其余内容适用于手动部署便携 ZIP 的用户。

On Linux Mint 22.3 x86_64, use the input method DEB from the same release.
Open it in the package installer, approve the dependencies, then open
**XHUP Flow Input Method** from the application menu. If prompted, sign out
and back in once. To undo, open Setup and choose **Roll back**. For removal,
choose **Remove for me** before uninstalling `xhup-flow-ime`.
Trainer is an optional practice app. All Chinese input uses joint decoding.

## 学习设置 / Learning

通用 ZIP 默认开启**会话记忆**和**上下文调序**，关闭个人词库学习。
例如输入 `lcui` 选“老是”，再输入 `uij` 提交“时间”，回到 `lcui`
时“老是”会提前。最多在内存中保留 512 条不同的上屏文本，每条最多
256 字节。会话结束或重启输入法后清空，不写入个人词库。
中文候选仍需要兼容的 `librime-lua` 和配套词典索引。
Mint DEB 默认关闭两个会话开关，在插件支持安全写入时尝试个人词库学习。

可从方案选项临时关闭「上下文调序」和「会话记忆」。如希望每次启动都关闭
这两项和个人词库学习，将下列设置合并到 `xhup_flow.custom.yaml` 并重新部署。
开关下标适用于本包的原始顺序，自行调整过顺序时请按名称核对。
已有自定义设置优先，请勿重复创建 `patch` 节点。无需删除原有用户词库。

```yaml
patch:
  switches/@5/reset: 0  # context_ranker
  switches/@6/reset: 0  # user_memory
  flow/enable_user_dict: false
```

Offline neural ranking is on by default in both 3.1.0 packages. To
return to standard ranking, toggle neural_ranker in the Rime switcher.
For a persistent opt-out, merge the following setting under the existing
patch in xhup_flow.custom.yaml and redeploy.

```yaml
patch:
  switches/@7/reset: 0  # neural_ranker
```

Verify the switch name before using this index. In v2, position 7 was
user_memory. Migrate legacy switch indices by name and remove this
new override before downgrading. On a fresh profile, try xiybln with
the switch on and off to compare the first candidate.

The portable ZIP enables context ranking and session memory by default.
Selected text stays in memory for the current session only. Persistent
learning is off. The Mint DEB defaults to bounded native learning with
both session switches off. Joint decoding requires compatible librime-lua.
To disable all three, merge the settings above into `xhup_flow.custom.yaml`
and redeploy. Check switch positions if you reordered them. To opt into
persistent learning, set `flow/enable_user_dict` to `true`.

## 包内容 / Contents

| 文件 | 说明 |
| ---- | ---- |
| `default.custom.yaml` | 空白配置样例，只列出 XHUP Flow。已有共享设置时请合并 |
| `xhup_flow.schema.yaml` | 唯一输入方案，联合解码与本地学习 |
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
| `lua/xhup_flow/native_tail.lua` / `joint_policy.lua` | 中文查询、联合排序、跨度与去重 |
| `lua/xhup_flow/context_ranker.lua` / `user_memory.lua` | 可选会话内上下文；不写按键日志或 TSV |
| `lua/xhup_flow/joint_decoder.lua` | 有界多路径编码与文本搜索、原生候选构造 |
| `lua/xhup_flow/guard.lua` | 解码故障时保护未完成输入 |
| `lua/xhup_flow/mixed_words.lua` / `prefix_index.lua` / `data/*prefix*.lua` | 混码词边与分块前缀索引 |
| `xhup_flow_alias_projection.*.yaml` | 别名反查索引与编译依赖 |
| `lua/xhup_flow/data/native_edges.lua` | 从实际规范词典生成的前缀/码长投影 |
| `lua/xhup_flow/data/joint_scores.lua` | 规范字词频及许可允许的 KDConv 上下文评分数据 |
| `lua/xhup_flow/data/build_info.lua` / `xhup_flow.runtime-manifest.json` | 构建策略、工具、输入及完整产物身份 |
| `xhup_flow.sources.tsv` | clean-v1 来源策略与完整登记 |
| `NOTICE.md` / `licenses/` | 数据署名、项目改动及许可文本（再分发须保留） |
| `INSTALL.md` | 本说明(部署时无需复制) |

## 手工安装和升级

1. 确认前端支持 librime 和 librime-lua。退出输入法，先在用户目录外
   备份原方案、`default.custom.yaml` 和自定义补丁，更新时保留首次备份。
   词库请使用前端支持的导出方式另存。
2. 将包中的 `xhup_flow*.yaml`、`xhup_flow.sources.tsv`、
   `xhup_flow.runtime-manifest.json` 和 `lua/xhup_flow/` 按相对路径
   合并到前端实际用户目录。保留其他文件、`rime.lua`、
   `user.yaml`、`installation.yaml`、`sync/` 和 `*.userdb`。
3. 在方案管理器勾选 XHUP Flow，保留其他方案。没有管理器时，在已有的
   `schema_list` 下追加 `- schema: xhup_flow`。如没有自定义列表，
   可在 `default.custom.yaml` 合并以下内容，不要重复 `patch` 节点。

```yaml
patch:
  "schema_list/+":
    - schema: xhup_flow
```

4. 从旧版升级时，仅移除 `xhup_flow_static`、`xhup_four_key`、
   `xhup_fullcode` 的列表项。旧的 `joint_decoder` 偏好已失效。
   检查 `xhup_flow.custom.yaml`。旧方案下标 4 确为联合开关时才移除
   `switches/@4/reset`，旧下标 5、6、7 按名字移至 4、5、6。
   如果曾自行重排开关，请先比对两份方案，不要猜测下标。
5. 执行“重新部署”，选择「XHUP Flow 小鹤音形」。在普通编辑器中输入
   `jqunihc` 加空格，应得到“就是你好”。重启前端后再测 `dnirx` 加空格，
   应得到“的你”。缺少 Lua 或联合索引异常时请修复插件、恢复整套方案
   并重新部署，或从备份还原原版。仅出现“学习暂停”时联合输入仍可用。

常见位置以各前端实际路径为准。

- 小狼毫 Weasel — `%APPDATA%\Rime`
- 鼠须管 Squirrel — `~/Library/Rime`
- Fcitx5-Rime — `$XDG_DATA_HOME/fcitx5/rime`，默认 `~/.local/share/fcitx5/rime`
- IBus-Rime — `~/.config/ibus/rime`
- Fcitx5 for Android — Rime 插件的用户数据目录，复制后在应用内执行部署

## Manual deployment and rollback

Stop the frontend and back up its active user directory privately. Keep the
first backup through upgrades. Copy the `xhup_flow*.yaml` files, sources TSV,
runtime manifest and `lua/xhup_flow/` tree. Preserve the user's settings.
Enable `xhup_flow` alongside the existing schemes. Use the append example
above if no custom list exists. The supplied `default.custom.yaml` is an
exclusive example for an empty profile. Keep other schemes and hotkeys.

Check old position-based switch patches before deploying. If index 4 was
`joint_decoder`, remove its reset and match later switches by name. The
standard v2.1 indexes 5, 6 and 7 now have indexes 4, 5 and 6. Review any
custom order manually. Do not delete dictionaries or sync information.

Redeploy and select XHUP Flow. Type `jqunihc` followed by Space for
就是你好. Restart the frontend and try `dnirx` followed by Space for 的你.
Chinese decoding requires compatible Lua and indexes. Restore the complete
matching package and redeploy after a fault. A paused learning indicator
means new choices cannot be saved. Joint decoding remains active.

To roll back, restore the previous XHUP files and merge back the old list
entry and switch settings. Preserve later edits. To uninstall, remove the
XHUP entry and only the files you installed. Redeploy in either case.
Retain INSTALL, NOTICE and the licenses with any redistributed package.

## 隐私 / Privacy

本地运行:无账号、无遥测、无云端同步。组句学习数据仅存于本机
`xhup_flow_user.userdb`,可用 `xhup-cli learning export/import` 备份恢复。

Local only: no account, no telemetry, no cloud sync. Sentence-learning
data lives solely in the local `xhup_flow_user.userdb` and can be
exported/imported with `xhup-cli learning export/import`.
