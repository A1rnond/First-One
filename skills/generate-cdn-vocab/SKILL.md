---
name: generate-cdn-vocab
description: 生成 CDN/网络/通信工程领域的英语词汇学习材料，同时产出 Word 文档（.docx）和 Confluence HTML 片段，覆盖 CDN基础、问题排查、客户交流、计算机网络、网络工程、通信工程六大类别。当用户说"生成CDN词汇"、"生成网络英语单词"、"生成N个客户交流词汇"等时触发。
---

# 生成 CDN 英语词汇学习材料（Word + Confluence HTML）

## 触发条件

当用户说类似下面的话时调用本 skill：
- "帮我生成 N 个 CDN 词汇"
- "生成 CDN 英语词汇"
- "生成 N 个 CDN/网络英语单词"
- "生成 N 个 CDN 客户交流/基础/问题排查/计算机网络/网络工程/通信工程/词汇"（或其他分类关键词：CDN基础/问题排查/计算机网络/网络工程/通信工程）
- 任何要求生成 CDN/网络/通信相关英语词汇学习材料的请求

数量 N 从用户输入解析（默认 30 个）。

**分类关键词识别**：当用户在请求中明确提到某个分类名（如"客户交流"、"问题排查"、"CDN基础"等）时，表示**只需要该分类的词汇**，而不是均匀覆盖六大类。分类关键词与六大类别的映射：

| 用户可能说的关键词 | 对应类别 |
|-------------------|---------|
| CDN基础、CDN核心、基础概念 | CDN基础 |
| 问题排查、故障排查、排障、troubleshooting | 问题排查 |
| 客户交流、日常沟通、客户沟通、商务 | 客户交流 |
| 计算机网络、网络协议、网络架构 | 计算机网络 |
| 网络工程、运维、工程实践 | 网络工程 |
| 通信工程、通信、传输 | 通信工程 |

**默认行为**：用户未指定分类 → 从全部六大类别中随机抽取（各类词数不同，分布比例与词库一致，不保证均匀）。**用户指定了分类 → 只生成该分类的词**。

本 skill 默认**同时产出两个文件**：
1. `.docx`（供 Word 阅读/打印）—— `E:\CDN-vocabulary\docx\`
2. `.html`（Confluence HTML 宏片段）—— `E:\CDN-vocabulary\html\`

## 关键事实（环境）

- 本机**没有** Python，也没有 Node。
- 生成 .docx 使用 PowerShell 脚本 `scripts/build_docx.ps1`，纯内置依赖。
- 词条数据通过 JSON 文件传给脚本。
- 去重依赖两个文件：
  - `E:\CDN-vocabulary\cache\__vocab_cache.json` — 历史已生成词库（`scripts/append_cache.ps1` 自动维护）
  - `scripts/__category_map.json` — CDN/网络/通信参考词库（统一数据源），将所有词按六大类别组织。`check_dupes.ps1` 通过 `-Category` 参数可按分类筛选，不指定时从全部类别合并提取。
- **本机装有企业端点防护（EDR/DLP）**，会自动把脚本写入到 `E:\` 下的 `.docx` 文件包装成 `%TSD-Header-###` 静态加密容器。生成的文件用户能在 Word 中正常打开，不需要做任何特殊解封操作。
- **调用脚本使用 `-NoProfile` 而非 `-ExecutionPolicy Bypass`**：本机 `CurrentUser` 执行策略为 `RemoteSigned`，本地脚本本就可以直接运行，`-ExecutionPolicy Bypass` 是多余的，且会被 Claude Code 权限分类器标记为 `Security Weaken` 阻塞工具调用。**所有脚本调用统一用 `powershell -NoProfile -File "scripts/xxx.ps1" ...`**（`-NoProfile` 是中性参数，不触发安全标记）。本 skill 内所有命令示例均已按此约定书写，不要改回 `-ExecutionPolicy Bypass`。

## 输出要求

### 存储位置
- docx: `E:\CDN-vocabulary\docx\`，文件名格式：`CDN词汇_YYYYMMDD_HHMMSS.docx`
- html: `E:\CDN-vocabulary\html\`，文件名格式：`cdn_vocab_YYYYMMDD_HHMMSS.html`

### 词汇内容规则

1. **数量**：用户指定的数量（如 30 个），必须严格符合。
2. **领域**：CDN 基础词汇、问题排查、日常客户交流、计算机网络、网络工程、通信工程。**若用户明确指定了某个分类（如"客户交流词汇"），则全部词条必须属于该分类；若未指定，则从全部类别中随机抽取（分布比例与词库各类词数一致，不保证均匀）。**
3. **乱序**：词汇顺序必须是随机的，不同类别交错排列。
4. **去重（关键约束）**：
   - 本 skill 通过 `scripts/check_dupes.ps1` 自动校验候选词是否与历史词库重复，**Claude 不需要手动读取 `__vocab_cache.json`**。
   - 本次生成的所有单词都不能与历史词库中已出现的词重复。
   - 即使本次生成的单词之间也不能互相重复。
   - 生成完成后，`scripts/append_cache.ps1` 会自动将新词追加到 `__vocab_cache.json`。
5. **智能推荐**：
   - `scripts/__category_map.json` 是统一词库数据源，所有词按六大类别组织。
   - `check_dupes.ps1` 如检测到重复词，会自动从词库中随机推荐**不在缓存中、也不在本次候选词中**的替代词（`SUGGEST: word1, word2`）。若指定了 `-Category`，推荐词限定为该分类。
   - Claude 应**直接采用**这些推荐词替换重复词，无需自己重新思索。

6. **分类标签**：每个词必须标注所属类别。六大类别：
   - `CDN基础` — CDN 核心概念（cache, edge, origin, purge, POP, latency...）
   - `问题排查` — 故障诊断与排查（timeout, bottleneck, root cause, escalation...）
   - `客户交流` — 日常工作沟通（SLA, ticket, follow-up, deployment, maintenance...）
   - `计算机网络` — 网络协议与架构（TCP, DNS, BGP, subnet, routing, firewall...）
   - `网络工程` — 工程实践与运维（provisioning, redundancy, automation, monitoring...）
   - `通信工程` — 通信与传输（fiber, wavelength, modulation, attenuation, spectrum...）

### 每个词条的模板

排版与色彩规则已内置于脚本（`build_all.ps1`）中，Claude 只需按 Step 2 的 JSON 结构填充数据即可。

要点：
- 序号 `[N]` 是当前列表中的位置序号（1 到 N）。
- **必须列出该词在 CDN/网络领域的所有常用词性**。若一个词只有一种主流用法（如 latency 只作 n.），则 `meanings` 数组长度 1；若多义，则每个词性一个对象。
- **`meanings` 数组顺序按使用频率排序，最常用的放第一位**。
- **每个词性都必须配独立的 CDN 场景英文例句 + 中文翻译**。例句要贴近真实工作场景（运维日志、客户邮件、技术文档、排查报告等），避免用同一模板套。
- 同一词性下若有多个常用释义，`zh_def` 用 `；` 分隔列全。
- 例句翻译要自然、贴合 CDN/网络专业语境，不要直译。

## 执行步骤

### Step 1: 选词策略 —— 先判断用户是否指定了分类

**这是最关键的一步，选错策略会导致生成的词汇不符合用户要求。**

#### 情况 A：用户指定了分类（如"客户交流词汇"、"问题排查词汇"等）

**直接使用 `-Count` + `-Category` 参数一次完成选取**，脚本会自动从词池中筛选目标分类的词，排除缓存中已有的，随机返回 N 个：

```powershell
powershell -NoProfile -File "scripts/check_dupes.ps1" -CachePath "E:\CDN-vocabulary\cache\__vocab_cache.json" -Category "客户交流" -Count N
```

分类参数值必须是以下六者之一（与 `__category_map.json` 的键名一致）：
`CDN基础`、`问题排查`、`客户交流`、`计算机网络`、`网络工程`、`通信工程`

- 输出 `=== CATEGORY: XXX (M words in map) ===` + `PICKED: word1, word2, ...`（exit 0）→ 直接得到 N 个不重复的指定类别词汇，进入 Step 2。
- 输出 `PICKED: <少于N个>` + Warning → 该分类剩余词不足 N 个，按实际可用数量继续。
- **输出为空 → 视为失败**，检查工具是否正确，重试一次。
- **Pool exhausted**（exit 1）→ 该分类词已耗尽，告知用户。

**备选方案（当分类词不足或需要手动指定时）**：Claude 自行挑选候选词，用 `-Words` + `-Category` 传给脚本校验（此时 `-Category` 用于过滤 SUGGEST 推荐词）：

```powershell
powershell -NoProfile -File "scripts/check_dupes.ps1" -CachePath "E:\CDN-vocabulary\cache\__vocab_cache.json" -Category "客户交流" -Words "word1,word2,word3,..."
```

- 输出 `OK`（exit 0）→ 全部通过，进入 Step 2。
- 输出 `DUPLICATES: wordA, wordB` + `SUGGEST: suggestA, suggestB`（exit 1）→ SUGGEST 中的词已限定为目标分类，直接用其替换重复词即可。

#### 情况 B：用户未指定分类（默认）

使用 `-Count` 从全部词库中随机抽取（各类词数比例与词库一致，不保证均匀）：

**必须使用 PowerShell 工具（非 Bash）调用**，因为 Bash 工具在 Windows 上调用 `powershell.exe` 时 stdout 可能被截断，导致无输出被误判。

```powershell
powershell -NoProfile -File "scripts/check_dupes.ps1" -CachePath "E:\CDN-vocabulary\cache\__vocab_cache.json" -Count N
```

- 输出 `PICKED: word1, word2, ..., wordN`（exit 0）→ 直接得到 N 个不重复的 CDN 词汇，进入 Step 2 为这些词准备完整释义信息。
- 输出 `PICKED: <少于N个>` + Warning → 词池剩余词不足 N 个，按实际可用数量继续。
- **输出为空 → 视为失败**，检查工具是否正确，重试一次。
- **Pool exhausted**（exit 1）→ 词池已耗尽，告知用户。

**备选方案（当词池耗尽或用户指定手动词汇时）**：由 Claude 挑选候选词，传给脚本校验：

```powershell
powershell -NoProfile -File "scripts/check_dupes.ps1" -CachePath "E:\CDN-vocabulary\cache\__vocab_cache.json" -Words "word1,word2,word3,..."
```

- 输出 `OK`（exit 0）→ 全部通过，进入 Step 2。
- 输出 `DUPLICATES: wordA, wordB` + `SUGGEST: suggestA, suggestB`（exit 1）→ 用 SUGGEST 中的词直接替换重复词，再次校验。
- 输出 `DUPLICATES: ...` 无 `SUGGEST` 行 → 词池不可用，需 Claude 自行替换。

**Claude 全程不需要用 Read 工具读取 `__vocab_cache.json` 或 `__category_map.json`**，缓存与词库读写由脚本完成。

通过后，为每个词准备完整信息：

### Step 2: 把词条写成 JSON 文件，生成 .docx 和 .html

JSON 结构（**统一格式**，docx 与 html 共用）：
```json
{
  "items": [
    {
      "idx": 1,
      "word": "latency",
      "ipa": "/ˈleɪtənsi/",
      "category": "CDN基础",
      "meanings": [
        {
          "pos": "n.",
          "en_def": "the time delay between a request and the corresponding response across a network",
          "zh_def": "延迟；网络请求与响应之间的时间差",
          "example": "The CDN reduced page load latency from 800ms to under 50ms for users in Southeast Asia.",
          "translation": "CDN 将东南亚用户的页面加载延迟从 800 毫秒降至 50 毫秒以内。"
        }
      ]
    },
    {
      "idx": 2,
      "word": "throttling",
      "ipa": "/ˈθrɒtlɪŋ/",
      "category": "CDN基础",
      "meanings": [
        {
          "pos": "n.",
          "en_def": "the intentional limitation of data transfer rate or request frequency to control resource usage",
          "zh_def": "限流；对数据传输速率或请求频率的有意限制",
          "example": "We applied rate throttling on the origin to prevent it from being overwhelmed during the flash sale.",
          "translation": "我们对源站应用了速率限制，防止在秒杀活动期间被压垮。"
        }
      ]
    },
    {
      "idx": 3,
      "word": "escalation",
      "ipa": "/ˌeskəˈleɪʃn/",
      "category": "问题排查",
      "meanings": [
        {
          "pos": "n.",
          "en_def": "the process of raising an unresolved issue to a higher support tier or management level",
          "zh_def": "升级；将未解决的问题上报至更高级别支持团队或管理层",
          "example": "After two hours without resolution, the on-call engineer initiated an escalation to the network operations team.",
          "translation": "两小时仍未解决后，值班工程师将问题升级至网络运营团队。"
        }
      ]
    }
  ]
}
```

**关键要求**：
- 每个词必须包含 `category` 字段，值来自六大类别之一。
- **例句必须贴近 CDN/网络真实工作场景**：运维告警、客户邮件、技术文档片段、排查记录、部署变更通知等。不要用通用英语教材例句。
- 同一个词可能会兼具多个分类特征（如 `latency` 既属于 CDN 基础也属于问题排查），选最核心的一个分类。
- 若未指定分类，词汇从全部类别中随机抽取，分布比例自然跟随词库各类词数。

#### 2a. 用 Write 工具写 JSON 文件

**必须使用 Write 工具**直接写 UTF-8 JSON 文件，**禁止**在 PowerShell 中嵌入 JSON 字符串。原因：

- PS 5.1 的字符串解析器会把中文弯引号 `"` `"`（U+201C/U+201D）误认为字符串分隔符，导致语法错误。
- `Start-Job -ArgumentList` 的远程序列化机制会破坏 UTF-8 中文字符，造成 `ConvertFrom-Json` 失败。

**固定路径**：`scripts/cdn_input.json`

**注意事项**：
- JSON 中的翻译文本如果包含引号，使用英文单引号 `'` 替代弯引号，避免与 JSON 的双引号冲突。
- `example` 和 `translation` 字段中不要出现中文弯引号 `"` `"`，如遇到引用内容可用英文单引号 `'...'` 包裹。

#### 2b. 调用 build_all.ps1 一次性完成生成 + 缓存 + 清理

```powershell
powershell -NoProfile -File "scripts/build_all.ps1" `
  -InputJson "scripts/cdn_input.json" `
  -OutputDir "E:\CDN-vocabulary\docx" `
  -HtmlDir "E:\CDN-vocabulary\html" `
  -CacheFile "E:\CDN-vocabulary\cache\__vocab_cache.json" `
  -ArchiveFile "E:\CDN-vocabulary\cache\__word_archive.json"
```

该脚本分三个阶段执行：

1. **生成阶段**：先生成 .docx，再生成 .html（HTML 中内嵌 Base64 音频，无需外部文件）。任一步失败即终止，**不会更新缓存**（避免脏状态）。
2. **缓存+存档阶段**：仅当两个文件都生成成功后，才将词条追加到 `__vocab_cache.json` 并同步存档完整词条数据到 `__word_archive.json`（供复习闪卡使用）。
3. **清理阶段**：仅当全部成功后，删除临时 `cdn_input.json`。

> 若 .docx 成功但 .html 失败：缓存不更新，临时 JSON 保留以供排查。用户可重试，不会产生重复词条。

### Step 3: 把生成的两个文件路径告诉用户

输出格式（简短，**不要**附加词汇 Markdown 表格）：
- Word 文档：`E:\CDN-vocabulary\docx\CDN词汇_YYYYMMDD_HHMMSS.docx`
- Confluence HTML：`E:\CDN-vocabulary\html\cdn_vocab_YYYYMMDD_HHMMSS.html`
- 共 N 个词汇，缓存状态见上方 `=== CACHE ===` 输出。
- 提示：.docx 在磁盘上被 EDR 包装成 `%TSD` 容器，在 Word 中打开会自动解密；.html 可直接粘贴到 Confluence HTML 宏，内嵌英美双音 `<audio>` 播放器（Base64 内嵌，无需外部音频文件）。

## HTML 内嵌音频

HTML 生成时，`build_html.ps1` 会通过 Google Translate TTS 为每个词汇获取英美双音发音，以 Base64 data URI 形式直接内嵌到 HTML 的 `<audio>` 标签中。HTML 文件完全自包含，无需外部音频文件即可点击播放。

- 音频来源：Google Translate TTS（`translate.google.com`），零 API Key
- 英美双音：`tl=en`（美音）/ `tl=en-GB`（英音）
- 容错：单个词 TTS 下载失败不影响文档生成，该词不显示播放器
- 注意：docx 不支持内嵌 Base64 音频，仅 HTML 包含发音功能

## 错误处理

- 如果用户给的数量 N < 1 或 > 100，告知并询问是否调整。
- 如果可挑选的剩余词不足 N 个（历史词库已经很大），告诉用户实际能生成多少个，并询问是否继续。
- 如果 PowerShell 脚本失败，把 stderr 显示给用户，不要静默吞掉。
- 如果用户报告"文件打不开 / 文件看起来损坏"：先确认是否是用记事本/解压工具打开的——EDR 加密内容只能通过 Word 解密查看。让用户**双击用 Word 打开**即可。

## 已知失败模式（不要在后续会话重犯）

1. **PowerShell Start-Job 编码损坏**：PS 5.1 的 `Start-Job -ArgumentList` 跨进程传递参数时，UTF-8 中文字符会被序列化破坏，导致子进程 `ConvertFrom-Json` 报错。**永远不要用 Start-Job 传递含中文的 JSON 路径或内容。** 应改为顺序 `powershell ... -File` 调用。

2. **中文弯引号导致 PS 解析错误**：`"` `"`（U+201C/U+201D）在 PS 双引号字符串中会被误认为字符串分隔符。**不要在 PowerShell 代码块中嵌入含中文弯引号的字符串。** JSON 中的引用内容改用英文单引号 `'...'`。

3. **Bash 工具调用 check_dupes.ps1 吞掉 stdout**：Bash 工具（Windows Git Bash）执行 `powershell.exe -File ...` 时，stdout 可能完全不输出（程序正常 exit 0 但 output 为空）。这会导致 Claude 把"无输出"误判为"校验通过"，而实际上候选词可能全部是重复的。**`check_dupes.ps1` 必须用 PowerShell 工具调用**，拿到显式的 `OK` 字符串才算通过；空输出或不含 `OK` 则视为失败。

4. **PowerShell 5.1 不支持 `2>&1` 和 `&` 调用运算符组合**：在 PS 5.1 中，`& powershell ... 2>&1` 会导致解析错误。**永远不要在 PS 5.1 命令中使用 `2>&1` 或 `&` 前缀调用子进程**。直接用 `powershell -File ...` 即可。

5. **用户指定分类时仍用 `-Count` 随机抽取**（已于 2026-07-21 修复）：`check_dupes.ps1` 现已支持 `-Category` 参数，可指定分类直接选取（如 `-Category "客户交流" -Count 5`）。脚本依赖 `scripts/__category_map.json` 分类映射文件。若映射文件中不存在该分类，脚本会报错并列出可用分类名。

6. **嵌套 PowerShell 调用导致中文参数乱码**：通过 `powershell -Command "powershell -File check_dupes.ps1 -Category '客户交流' ..."` 这种**双层嵌套**方式调用时，内层参数会经过 cmd/CNDLL 的命令行重组，UTF-8 中文被系统 ANSI 代码页（CP936）破坏成乱码，导致 `Category '瀹㈡埛浜ゆ祦' not found` 报错。**永远只单层调用**：`powershell -NoProfile -File "scripts/check_dupes.ps1" -CachePath "..." -Category "客户交流" -Count N`。从 PowerShell 工具或 Git Bash 直接发起单层调用均不受影响。

## 排版说明（已在 build_all.ps1 中实现，不需要 Claude 重新做）

- 页面：A4，四周边距 2.54cm。
- 中英文字体：英文 Cambria，中文 微软雅黑。
- 标题居中加粗 18pt 蓝色 `#1A73E8`，副标题居中 12pt 深灰。
- 序号+单词 14pt 粗体深蓝 `#1A73E8`。
- 分类标签 9pt 分类对应色。
- 音标 11pt 斜体灰 `#666666`，左缩进。
- 词性粗体对应词性色，释义黑色，分隔符灰色。
- `Ex.` 粗体词性色，例句深灰 `#333333`，翻译 `#555555`。
- 段落 1.5 倍行距，词条间空一行。

## 页内闪卡复习（HTML 内嵌）

每次生成的 HTML 页面底部自带 "Flashcard Review" 区域，无需额外步骤。提供两个复习入口：

| 入口 | 范围 | 规则 |
|------|------|------|
| **History Review** | 全部历史词汇（`__word_archive.json`） | 按 SM-2 due 过滤，最多 50 张；due>50 时自动出现 "Review all" 按钮放开上限 |
| **Today Review** | 仅当前页面生成的那批词汇 | 全量回顾，不看 due、不设 50 张上限 |

### 工作原理

- 页面加载时从 `__word_archive.json`（含本次新词）读取所有历史词汇
- SM-2 调度数据存储在浏览器 localStorage 中（`cdn_sm2_schedule` key）
- 进入闪卡模式：正面显示单词+音标+分类+音频，点击/Space 翻面显示释义+例句
- ← 不认识 / → 已掌握，实时统计正确率
- 复习进度仅保存在当前浏览器中，不跨设备同步
- 两个模式共用同一份 SM-2 排期，复习进度跨模式、跨 HTML 文件一致

### 存档机制

- `scripts/archive_words.ps1` 在每次 `build_all.ps1` 成功后将 `cdn_input.json` 的完整词条合并到 `E:\CDN-vocabulary\cache\__word_archive.json`
- 按 `word` 字段去重，新词追加
- 闪卡从存档中随机抽取，覆盖用户所有历史学过的词汇

## 音频本地缓存

`build_html.ps1` 内置音频缓存机制，避免重复下载 Google TTS 音频：

- 缓存目录：`E:\CDN-vocabulary\cache\audio_cache\`
- 文件命名：`{word}_{lang}.mp3`（如 `latency_en.mp3`、`latency_en-GB.mp3`）
- 生成流程：先检查本地缓存（`Get-AudioBase64`），命中则直接读取转 Base64；未命中才请求 Google TTS 并写入缓存
- 存档词复习音频：`Get-CachedAudio` 从缓存目录读取历史词音频（只读，不发起网络请求），避免复习时提示 "(no audio for this word)"
- 音频缓存无过期机制：可手动删除 `audio_cache` 目录清空缓存，或删除单个文件强制重新下载

## 全局学习仪表盘

每次生成的 HTML 页面顶部有 Dashboard 面板，显示实时学习统计：

- **Total**：存档中总词汇数
- **Mastered**：已掌握词汇数（Done 标记或 SM-2 评分 > 0）
- **Due**：今日到期待复习词汇数
- **Learning**：SM-2 学习中词汇数
- **Accuracy**：整体正确率（基于 SM-2 repetitions 估算）
- 所有数据来自 localStorage，跨 HTML 文件共享（同一浏览器）

## 进度导出/导入/重置

Dashboard 右侧有三个管理按钮：

- **Export**：下载当前进度（mastered 列表 + SM-2 schedule）为 JSON 文件
- **Import**：从 JSON 文件恢复进度，导入后自动刷新页面
- **Reset**：清除所有学习记录（需二次确认），清空 mastered 列表 + SM-2 调度数据

### Done/Mastered 全局统一

- "Done" 按钮的状态全局共享（key: `cdn_vocab_mastered`，不再是 per-timestamp），在一个 HTML 中标记的 "Done" 在其他 HTML 文件中也会显示
- 标记 "Done" 自动调用 `sm2(4)` 标记为已掌握（`nextReview` 排到未来，due 数减少）
- 取消 "Done" 把该词的 `nextReview` 设为今天，使其立即重新进入 due 池；同时**保留** interval/easeFactor/repetitions 复习进度，不丢 SM-2 间隔

## 全量重置（Reset.bat）

`E:\CDN-vocabulary\reset.bat` 是首次生成词汇时自动创建的一键重置脚本，用于清空所有学习数据（文件 + 浏览器进度）。用法：

- **双击** `reset.bat` 运行（或命令行执行）
- 会弹出**两次 Y/N 确认**（防止误删），任一取消则终止、不触碰任何文件
- 确认后执行：
  1. 删除 `docx\`、`html\`、`cache\` 下的所有文件（含 .docx、.html、`__vocab_cache.json`、`__word_archive.json`、`audio_cache` 音频缓存）
  2. 重建这三个空目录
  3. 生成 `reset_localstorage.html` 并自动用浏览器打开，清除浏览器 localStorage 中的学习进度（`cdn_vocab_mastered`、`cdn_sm2_schedule`）
- 结束后 `E:\CDN-vocabulary\` 恢复初始状态，下次生成会重新创建词库缓存

> 仅想清空浏览器学习进度、不删文件：在任意 HTML 页面 Dashboard 右上角点 "Reset" 按钮即可（需二次确认）。

## 并行生成

`build_all.ps1` 使用 `Start-Job` 并行执行 `build_docx.ps1` 和 `build_html.ps1`，Word 和 HTML 同时生成，显著缩短总耗时。两个 Job 互相独立，任一方失败会终止另一方并报错。

## 词库去重维护

`scripts/dedup_map.ps1` 一次性检查并清理 `__category_map.json` 中的重复词条：

```powershell
powershell -NoProfile -File "scripts/dedup_map.ps1" -MapPath "scripts/__category_map.json"
```

- 报告每个分类的原始/唯一词数
- 自动备份原文件为 `.dedup_bak`
- 仅在有重复时才写入（否则不变）

## 扩词数据分离

`__expand_pool.ps1` 不再硬编码词表。新增词数据存储在独立 JSON 文件中：

- `scripts/__expand_cdn.json` — CDN基础分类扩展词
- `scripts/__expand_comm.json` — 客户交流分类扩展词
- `scripts/__expand_ts.json` — 问题排查分类扩展词

添加新词时只需编辑对应 JSON 文件（纯字符串数组），然后运行脚本合并。

## 已知改进

- **XSS 防护**：`Encode-Html` 增加双引号转义（`"` → `&quot;`），防止属性注入
- **Backup**：`append_cache.ps1` 和 `archive_words.ps1` 写入前自动创建 `.bak` 备份
- **进度反馈**：音频下载日志显示百分比进度（如 `[12/30] 40% - Fetching audio for: latency`）
- **输入验证**：`validate_input.ps1` 在 pipeline 启动前校验 JSON 结构完整性
