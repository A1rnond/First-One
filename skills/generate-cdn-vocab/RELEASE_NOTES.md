# generate-cdn-vocab 2.0 Release Notes

## 总结

v2.0 从一个"纯生成词表"的工具，升级为**带完整闪卡复习、SM-2 间隔重复、学习进度追踪、一键重置**的词汇学习系统。核心引擎 `build_html.ps1` 从 9.7KB 增长到 49KB，新增了一条完整的复习链路。

---

## 🆕 新增功能

### 1. 闪卡复习系统（本轮最大改动）
`build_html.ps1` 全新加入：
- **SM-2 间隔重复算法**（spaced repetition），复习调度存浏览器 localStorage
- **双复习入口**：
  | 入口 | 范围 | 规则 |
  |------|------|------|
  | History Review | 全部历史词汇 | 按 SM-2 due 过滤，最多 50 张 |
  | Today Review | 仅当前页生成的词汇 | 全量回顾，不看 due、不设上限 |
- 卡片正反面翻转、←认识 / →不认识评分、实时正确率统计
- 内嵌英美双音 `<audio>` 播放器（Google TTS，Base64 内嵌，HTML 完全自包含）
- **全局学习仪表盘**：Total / Mastered / Due / Learning / Accuracy
- **进度管理**：导出 / 导入 / 重置（localStorage）

### 2. 词条存档机制
新增 `archive_words.ps1` + `__word_archive.json`，把每次生成的完整词条存档，供闪卡与仪表盘读取全部历史词汇。

### 3. 智能分层选词 `-Stratified`
`check_dupes.ps1` 新增 `-Stratified` 开关：按六大类别**可用词数比例**分配配额，实现均匀覆盖，优先从词多的类别多取。

### 4. reset.bat 自动生成
首次生成时在词汇根目录自动创建 `reset.bat`（幂等）：删除 docx/html/cache + 生成 `reset_localstorage.html` 清除浏览器学习进度。

### 5. 扩词数据分离
`__expand_pool.ps1` 从 25KB 硬编码瘦身至 2.2KB，词表改为独立 JSON 数据源：
- `__expand_cdn.json` / `__expand_comm.json` / `__expand_ts.json`

### 6. 输入验证
新增 `validate_input.ps1`，pipeline 启动前校验 JSON 结构完整性。

### 7. 词库去重维护
新增 `dedup_map.ps1`，一次性检查并清理 `__category_map.json` 重复词条。

---

## 🔧 改进与增强

### 1. 事务化生成流水线 `build_all.ps1`
- v1.0：顺序调用 4 个脚本，失败会留下脏状态
- v2.0：`Start-Job` **并行**生成 docx + html，任一方失败则**缓存不更新**（防脏状态）；完整错误透传（不再吞 stderr）；共享时间戳保证两份文件名一致

### 2. 缓存备份
`append_cache.ps1` / `archive_words.ps1` 写入前自动创建 `.bak` 备份。

### 3. 缓存健壮性
缓存读取失败时从"视为空继续"改为"**拒绝覆盖并报错**"，防止数据损坏。

### 4. 中文乱码自修复
`check_dupes.ps1` 对嵌套 PowerShell 调用导致的中文参数乱码（GBK/UTF-8 冲突）自动修复。

### 5. XSS 防护
`Encode-Html` 增加双引号转义（`"` → `&quot;`），防止属性注入。

### 6. 音频本地缓存
`audio_cache\` 目录缓存 Google TTS 音频，避免重复下载。

---

## 🐛 修复

1. **取消 Done 后 due 数不恢复**：修正 `toggleMastered`，取消 Done 时把该词 `nextReview` 设为今天，立即重新进入 due 池，同时**保留** interval/easeFactor/repetitions 复习进度。
2. **复习模式状态残留**：重构 `startReview` → `enterReview`，抽出共享启动逻辑，避免 History / Today 模式切换时状态串扰。

---

## 📄 文档更新

- SKILL.md：16KB → 24KB，补充双复习模式、Reset.bat 用法、SM-2 机制、已知失败模式
- INSTALL.md：8.6KB → 10.8KB，补充目录结构、运行时文件、全量重置章节

---

## 🗄️ 词库数据

- `__category_map.json`：105KB → 95KB（去重后更精简）

---

## ⚠️ 兼容性说明

- 学习进度存浏览器 localStorage，**跨 HTML 文件共享**（同一浏览器）
- 新闪卡功能需**重新生成 HTML** 才生效，已生成的旧 HTML 不含复习功能
- 复习进度仅保存在当前浏览器，不跨设备同步