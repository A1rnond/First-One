# generate-cdn-vocab 安装与使用指南

## 1. 功能概述

本 skill 用于自动生成 CDN/网络/通信工程领域的英语词汇学习材料，一次性产出两种格式：

- **Word 文档 (.docx)** — 适合打印或在 Word 中阅读，自动排版、分色标注
- **Confluence HTML 片段 (.html)** — 可直接粘贴到 Confluence 的 HTML 宏中使用

词汇覆盖六大类别：CDN基础、问题排查、客户交流、计算机网络、网络工程、通信工程。支持按分类筛选或均匀覆盖，内置去重机制确保每次生成的词汇不重复。

## 2. 环境要求

| 项目 | 要求 |
|------|------|
| 操作系统 | Windows（Windows 10/11，Windows Server 2016+） |
| Shell | PowerShell 5.1（Windows 自带，无需额外安装） |
| 办公软件 | Microsoft Word 2016+（用于打开 .docx 文件） |
| 其他依赖 | **无** — 不需要 Python、Node.js 或任何第三方模块 |

> 纯脚本方案：.docx 通过 PowerShell 内置的 `System.IO.Compression` 直接拼装 OOXML zip 包生成，不依赖 Word 自动化对象。

## 3. 安装步骤

### 3.1 复制 skill 文件夹

将整个 `generate-cdn-vocab` 文件夹复制到目标机器的 Claude Code skills 目录：

```
%USERPROFILE%\.claude\skills\generate-cdn-vocab\
```

> 注意：如果你使用的是 CherryStudio 或其他 Claude Agent SDK 兼容客户端，skills 目录路径可能不同。请参考对应客户端的文档确认路径。

### 3.2 注册 skill

在 Claude Code 对话中执行以下命令完成注册：

```
/mcp__skills__skills action="register" name="generate-cdn-vocab"
```

或者通过 skill 管理界面安装本地 skill：
- 在对话中输入"安装本地 skill"
- 指定 skill 文件夹路径为 `%USERPROFILE%\.claude\skills\generate-cdn-vocab\`

注册完成后，skill 即可通过自然语言触发使用。

### 3.3 验证安装

在对话中输入：

```
生成5个CDN基础词汇
```

如果 skill 正常工作，会在 `E:\CDN-vocabulary\docx\` 和 `E:\CDN-vocabulary\html\` 下生成文件。

## 4. 目录结构

```
generate-cdn-vocab/
├── SKILL.md                      # skill 主指令文件（Claude 读取此文件理解任务）
├── INSTALL.md                    # 安装与使用指南
└── scripts/
    ├── __category_map.json       # 词库数据源（六大类别，数千词汇）
    ├── __expand_cdn.json         # CDN基础分类扩展词
    ├── __expand_comm.json        # 客户交流分类扩展词
    ├── __expand_ts.json          # 问题排查分类扩展词
    ├── __expand_pool.ps1         # 词库扩展工具（合并扩展词）
    ├── check_dupes.ps1           # 去重校验 + 智能选词
    ├── build_all.ps1             # 一键构建入口（调下面脚本）
    ├── build_docx.ps1            # 生成 .docx 文档
    ├── build_html.ps1            # 生成 Confluence HTML 片段（含闪卡复习）
    ├── append_cache.ps1          # 将新词追加到缓存文件
    ├── archive_words.ps1         # 将词条存档到 __word_archive.json（供闪卡）
    ├── validate_input.ps1        # 生成前校验 JSON 结构
    ├── dedup_map.ps1             # 词库去重维护
    └── cleanup.ps1               # 清理临时 JSON 文件
```

### 运行时产生的文件（不在 skill 目录内）

| 文件/目录 | 路径 | 说明 |
|------|------|------|
| `__vocab_cache.json` | `E:\CDN-vocabulary\cache\` | 历史已生成词库，自动维护，用于去重 |
| `__word_archive.json` | `E:\CDN-vocabulary\cache\` | 完整词条存档（供闪卡/仪表盘） |
| `audio_cache\` | `E:\CDN-vocabulary\cache\` | 英美发音音频缓存（Base64 内嵌到 HTML） |
| `CDN词汇_YYYYMMDD_HHMMSS.docx` | `E:\CDN-vocabulary\docx\` | 生成的 Word 文档 |
| `cdn_vocab_YYYYMMDD_HHMMSS.html` | `E:\CDN-vocabulary\html\` | 生成的 HTML 片段 |
| `reset.bat` | `E:\CDN-vocabulary\` | 一键全量重置脚本 |
| `reset_localstorage.html` | `E:\CDN-vocabulary\` | 重置时生成的临时页，用于清浏览器进度 |
| `cdn_input.json` | `scripts/` | 临时 JSON（生成后自动删除） |

## 5. 使用方法

### 5.1 基础用法

在 Claude Code 对话中直接说：

```
生成30个CDN词汇
```

默认生成 30 个词汇，六大类别均匀覆盖。

### 5.2 指定数量

```
生成10个CDN词汇
```

⚠️ 单次最多 100 个，最少 1 个。

### 5.3 指定分类

只生成某个分类的词汇：

```
生成10个客户交流词汇
生成5个问题排查词汇
生成15个通信工程词汇
生成8个计算机网络词汇
生成20个CDN基础词汇
生成12个网络工程词汇
```

支持的分类关键词映射：

| 用户可说的关键词 | 对应类别 |
|-----------------|---------|
| CDN基础 / CDN核心 / 基础概念 | CDN基础 |
| 问题排查 / 故障排查 / 排障 / troubleshooting | 问题排查 |
| 客户交流 / 日常沟通 / 客户沟通 / 商务 | 客户交流 |
| 计算机网络 / 网络协议 / 网络架构 | 计算机网络 |
| 网络工程 / 运维 / 工程实践 | 网络工程 |
| 通信工程 / 通信 / 传输 | 通信工程 |

### 5.4 输出说明

生成成功后，Claude 会告知两个输出文件的完整路径：

- **Word 文档**：双击用 Microsoft Word 打开即可查看排版精美的词汇表
- **HTML 文件**：用记事本打开，全选复制内容，粘贴到 Confluence 页面的 HTML 宏中

## 6. 输出文件格式

### Word 文档特点

- A4 页面，标准页边距
- 英文使用 Cambria 字体，中文使用微软雅黑
- 标题蓝色 `#1A73E8`，每个词条含序号、音标、分类标签（彩色）、多词性释义、独立例句
- 六大类别各有专属配色：CDN基础蓝、问题排查橙、客户交流绿、计算机网络紫、网络工程黄、通信工程红

### HTML 片段特点

- 卡片式布局，左侧彩色边框区分分类
- 顶部图例标注六大类别
- 响应式设计，适合 Confluence 页面宽度
- 每个词性独立例句框

## 7. 去重机制

本 skill 内置完整的去重系统：

1. **词库数据源**：`scripts/__category_map.json` 包含数千个分类词汇
2. **历史缓存**：`E:\CDN-vocabulary\cache\__vocab_cache.json` 记录所有已生成的词
3. **自动去重**：每次选词时自动排除缓存中已有的词，确保不会重复
4. **智能推荐**：如果候选词与历史重复，自动从词库中推荐替代词

> 如需重置去重记录，删除 `E:\CDN-vocabulary\cache\__vocab_cache.json` 即可。下次生成时会自动创建新的空缓存。若想连同生成的文档和浏览器学习进度一起彻底清空，直接运行 `E:\CDN-vocabulary\reset.bat`（见第 12 节）。

## 8. 自定义配置

### 修改输出路径

如需更改输出目录，编辑 `SKILL.md` 中以下位置：

- Step 2b 的 `-OutputDir` 和 `-HtmlDir` 参数
- 存储位置说明中的路径
- `-CachePath` 参数（需与 `check_dupes.ps1` 的 `-CachePath` 保持一致）

### 扩展词库

如需向词库添加新词，编辑 `scripts/__category_map.json`，在对应分类数组中追加词汇。或使用 `scripts/__expand_pool.ps1` 工具脚本。

### 修改排版样式

排版逻辑硬编码在 `scripts/build_docx.ps1`（Word 样式）和 `scripts/build_html.ps1`（HTML 样式）中，直接编辑这两个文件即可调整字体、颜色、间距等。

## 9. 已知问题与注意事项

### 9.1 EDR/DLP 加密

如果目标机器安装了企业端点防护软件（如 Forcepoint、Symantec DLP 等），写入 `E:\` 下的 `.docx` 文件可能被自动包装成 `%TSD-Header-###` 静态加密容器。**这是正常现象**——用 Microsoft Word 双击打开即可自动解密查看，不需要任何额外操作。

> 不要用记事本或解压工具打开被 EDR 包装的 .docx 文件，会看到乱码。

### 9.2 PowerShell 编码问题

- 脚本全部使用 UTF-8 without BOM 编码
- JSON 中的中文弯引号 `"` `"` 会被 PS 5.1 误解析，生成内容中如有引用请用英文单引号 `'` 替代
- 所有 PowerShell 调用均通过 `-ExecutionPolicy Bypass` 跳过执行策略限制

### 9.3 兼容性

- **仅支持 Windows** — 脚本依赖 PowerShell 5.1 和 .NET Framework 的 `System.IO.Compression` 命名空间
- 不支持 Linux/macOS（除非安装了 PowerShell 7+ 且兼容 .NET API）
- 生成的 .docx 兼容 Word 2016 及以上版本

## 10. 常见问题排查

| 问题 | 可能原因 | 解决方法 |
|------|---------|---------|
| 生成无输出 | skill 未正确注册 | 检查 skill 文件夹是否在正确的路径下 |
| .docx 文件打不开/乱码 | 用记事本打开了 EDR 加密文件 | 双击用 Microsoft Word 打开 |
| 提示词池耗尽 | 该分类所有词都已生成过 | 删除 `__vocab_cache.json` 重置，或指定其他分类 |
| 中文显示乱码 | JSON 编码问题 | 确保 JSON 文件为 UTF-8 编码写入 |
| 脚本执行报错 | PowerShell 执行策略限制 | 所有脚本调用已带 `-ExecutionPolicy Bypass`，如仍失败请以管理员运行 `Set-ExecutionPolicy RemoteSigned` |

## 11. 打包分发

将此文件夹打包为 zip 发送给其他人：

1. 确保包含 `SKILL.md` 和 `scripts/` 下所有文件
2. 接收方解压到 `%USERPROFILE%\.claude\skills\generate-cdn-vocab\`
3. 接收方执行 skill 注册（见第 3.2 节）
4. 首次使用时会自动创建 `E:\CDN-vocabulary\` 输出目录

> 提示：如果接收方的 Claude Code skills 目录路径不同，需要调整解压位置。可以用 `mcp__skills__skills action="init" name="generate-cdn-vocab"` 先创建空 skill 目录，再用 skill 文件覆盖。

## 12. 全量重置（Reset.bat）

首次生成词汇时，`E:\CDN-vocabulary\` 下会自动创建 `reset.bat`，用于一键清空所有学习数据。

### 用法

双击 `reset.bat`（或在命令行执行）即可。脚本会：

1. 弹出**两次 Y/N 确认**（防止误删，任一取消则终止、不触碰任何文件）
2. 删除 `docx\`、`html\`、`cache\` 下的所有文件（.docx、.html、`__vocab_cache.json`、`__word_archive.json`、`audio_cache` 音频缓存）
3. 重建这三个空目录
4. 生成 `reset_localstorage.html` 并自动用浏览器打开，清除浏览器 localStorage 中的学习进度（`cdn_vocab_mastered`、`cdn_sm2_schedule`）

结束后 `E:\CDN-vocabulary\` 恢复为初始状态，下次生成会重新创建词库缓存。

### 与页面内 Reset 按钮的区别

| 方式 | 清除范围 |
|------|---------|
| HTML Dashboard 右上角 "Reset" 按钮 | 仅浏览器 localStorage 学习进度（不删任何文件） |
| `reset.bat` | 文件（docx/html/cache）+ 浏览器学习进度，全部清空 |

> 提示：`reset.bat` 不删除 `scripts\__category_map.json` 词库，重置后仍可正常生成新词汇。
