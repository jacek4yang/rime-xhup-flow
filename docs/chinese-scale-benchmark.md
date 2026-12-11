# 纯中文连续输入：公开大样本回放

以前的 56 句是定向问题样例。本评估用两个固定来源扩大覆盖，关注同样按键、
**按一次空格是否准确提交整个片段**，不把“某处能找到同文候选”当作成功。

| 来源 | 固定原句 | 适用范围 |
| --- | ---: | --- |
| [UD Chinese-GSDSimp r2.16](https://universaldependencies.org/treebanks/zh_gsdsimp/) | 3,997 | 简体维基书面语，上游 train 文件在这里仅用于评估 |
| [UD Chinese-HK r2.16](https://universaldependencies.org/treebanks/zh_hk/) | 1,004 | 香港城市大学人工标注的普通话材料（学生电影字幕和立法会记录），转换为简体；不是粤语拼音，不等于真实聊天 |

只采纳来源提供的拼音标注。标点、英文、数字或不确定读音切断片段；只保留
5–64 字的连续汉字串并去掉重复的 `(正文, 按键)`。对繁体源按 token 做
OpenCC 1.1.9 t2s，字数或字音不匹配就排除，不凭词库猜读音。所有排除数和
去重后的片段数保留在摘要里。两个文件都未用于本轮扩词；不能证明旧上游词频
没见过相同文本，所以不声称严格训练隔离。数据与许可证链接、固定提交、源和
生成夹具 SHA-256 见 [chinese-scale-sources.json](../tests/quality/chinese-scale-sources.json)。
**不提交语料原文、含原文的夹具或候选串**，仅提交重建工具与汇总。UD 标注许可
不替代维基、字幕等底层文本的归属与条款。

## 复现

1. 从清单的固定 URL 下载两个源文件到 `INPUT`，采用清单的 filename。
   将固定 OpenCC 配置和两个转换词典放入同一 `OPENCC_DATA` 目录；工具将核验
   OpenCC 版本和三个文件 SHA-256。
2. 为比较的两份源码各生成便携 Rime 源包；按仓库
   [独立部署流程](../tests/librime/run-deploy-audit.sh) 在全新目录用
   `rime_deployer --build` 部署。编译前在各测试用户目录设置
   `xhup_flow.custom.yaml`：

   ```yaml
   patch:
     flow/enable_user_dict: false
   ```

   菜单页长 5，不读取现有用户目录。使用本仓库固定的 [librime-lua 插件](../tests/librime/build-supported-lua.sh)。
3. 生成夹具并做真实按键回放：

   ```sh
   python3 tests/quality/prepare_chinese_scale.py INPUT PREPARED --opencc-data OPENCC_DATA
   tests/quality/run_chinese_scale.sh BEFORE AFTER SHARED PREPARED /path/to/librime-lua.so OUT
   ```

配对核验夹具哈希、全部案例身份和键数；不删除排名差的用例。两侧均用
主方案的默认组句路径（联合解码、会话调序、学习关闭），每段开头清空组合，
校验每键不丢码、不提前提交，以及末键退格再打后的原始码和目标首屏名次；
最后发送**真实空格键**。性能不在本测量范围内，也不代替 Windows、macOS、
Linux 桌面前端或旧用户词库升级验收。

## 两个来源的配对结果

使用 Linux librime 1.13.1，固定插件源码 `68f9c364a2d25a04c7d4794981d7c796b05ab627`
（本机插件 SHA-256 `b4f9c2a0c696c5fe1975e69e1325b370abcc0c68e4e910780627e48d9afb49f6`）。
比较 `7f885bb52f3bb6866328b5f726051074aa7401f8`（改前）
与 `e485a560a6de7c0adfb5ca4126b177b7864d5931`（#255，改后）。生成包清单
SHA-256 分别为 `c898b3eaf0ec250ff77a79a11ef3b46f05aa8c5f4894728abdcb815dd307c376` 与
`46064ed91e6e98feb1f6ceafdaff7cee11bd1ce602ee86403408fb4ed9a5548e`。

| 片段 | 数量 | 改前一次空格正确 | 改后一次空格正确 |
| --- | ---: | ---: | ---: |
| 学生电影对白字幕 | 486 | 264 | 264 |
| 立法会记录 | 548 | 239 | 239 |
| Chinese-HK 合计 | 1,034 | 503 | 503 |

两版每键保留与末键退格重打均无失败；正确的 503 个及不正确的 531 个逐例相同。
[完整聚合结果](../data/benchmarks/chinese-scale-v1.json)还按 5–8、9–16、17–32、
33–64 个汉字分层。**定向句例变好，不代表口语整体变好。** 本实验不改默认解码器，
不将口语指标冒充个人日常表现。书面语独立统计，不合并出单一“准确率”。

书面语 **9,691 段**，一次空格完整正确 **2,964 → 2,964**（30.59% → 30.59%）。
逐例新增命中 0，退步 0；输入丢码检查
0 → 0，退格重打检查失败
0 → 0。两来源共 **10,725 段、115,818 个汉字**。

口语子集不能代替你的日常聊天；两份语料也没有充足的现代计算机术语。把扩大后的
基线作为后续的反退化证据，不复用它来逐句调词再宣称独立验证。下一步应优先看
候选排序和长度分层，另选有明确授权的现代技术语料做独立诊断。
