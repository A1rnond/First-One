---
name: AIgatewaylog-analyzer
description: |
  分析网宿CDN AI网关访问日志。当用户提供 .csv 日志文件并说"分析"、"看看"、"帮我分析"时触发。

  **触发场景** — 当用户提到以下关键词或意图时使用此技能:
  - 提供文件路径/拖入文件 + "分析" / "看看" / "看一下" / "看下" / "帮我看看" / "帮我分析" / "分析一下" / "分析下"
  - "分析AI网关日志" / "分析CDN日志" / "分析网关日志" / "分析access log" / "分析access_log"
  - "AI网关日志" / "CDN网关日志" / "网关日志" / "access_log" / "access log"
  - "分析一下这个日志" / "看看这个日志" / "这个日志帮我分析" / "这份日志"
  - "检查网关" / "排查网关" / "网关有没有问题" / "网关正常吗" / "网关质量"
  - "Opus不稳定" / "Opus延迟" / "模型不稳定" / "模型很慢" / "模型延迟" / "模型慢"
  - "首包时延" / "响应时延" / "延迟分析" / "延迟高" / "延迟很大" / "O列 AE列" / "FT分析"
  - "stream canceled" / "context canceled" / "网关报错" / "api key validate" / "网关错误"
  - 上传或提供 .csv/.log 文件，文件名包含 "ai_gateway" / "access_log" / "export" / "gateway"
  - "请求Id" / "异常请求" / "异常率" / "慢请求" / "CDN质量分析" / "CDN质量"
  - "HTTP 401" / "HTTP 403" / "HTTP 500" / "quota exceeded" / "状态码"
  - "token消耗" / "token用量" / "token使用" / "首包" / "首包延迟" / "首包时间"
  - "供应商" + "延迟" / "渠道" + "延迟" / "哪个渠道" / "哪个模型"
  - "缓存命中" / "缓存状态" / "cache" + "命中" / "加速" + "状态"

  **核心能力**: 多行CSV解析 → O列vsAE列全模型对比 → 异常识别 → 14节完整报告 → RequestId提取
version: 2.1.0
updated: 2026-07-30
allowed-tools: [Bash, Read, Write]
model: haiku
---

# CDN AI Gateway Access Log Analyzer v2.0

分析网宿CDN网关的AI模型API访问日志，产出全面的稳定性分析报告。

## 前置条件

- Python 3.6+ 环境
- 分析脚本: `scripts/analyze_log.py`
- 列映射参考: `references/column_mapping.md`

## 工作流程

### 第一步: 确认文件路径

向用户确认CSV日志文件的完整路径。若用户未提供路径，要求用户提供。

如果文件不存在或路径错误，输出清晰的错误提示，不要继续执行后续步骤。

### 第二步: 运行分析脚本

```bash
python "<skill-base>/scripts/analyze_log.py" "<filepath>"
```

> **Note**: Replace `<skill-base>` with the absolute path to this skill directory (e.g. `C:\Users\renzx\.claude\skills\AIgatewaylog-analyzer`).
> The script path relative to the skill root is `scripts/analyze_log.py`.

若脚本报错，检查是否 Python 版本过旧（需 3.6+）、文件编码是否正确（需 UTF-8）。

脚本输出 **14 节完整报告**:

| # | 内容 | 核心指标 |
|---|------|----------|
| 1 | 请求时间分布 | 按小时 + P50/P75/P95/P99 延迟和首包分位数 |
| 1.5 | HTTP 状态码分布 | 各状态码计数及占比 |
| 2 | 模型分析 | 分布、延迟、FT、Token、吞吐量 + P75 FT |
| 3 | 缓存与加速状态 | accelmode / cachetype / servicetier（**忽略 cachestatus 字段，不作分析**） |
| 4 | **O列 vs AE列 核心对比** | 所有模型 + Ratio分析 + 相近请求 + 生成速度 |
| 5 | 延迟分布直方图 | 响应时延分桶 + 首包时延分桶 |
| 6 | Token 使用统计 | Prompt/Completion/Total 分位数 |
| 7 | 客户端来源分析 | Top IP + User-Agent 归类 |
| 8 | Stream 模式分析 | Stream vs Non-Stream + P75/P95/P99 FT分位数 |
| 9 | 各状态码时延分位数 | 每个 HTTP 状态码的延迟和FT统计 |
| 10 | 供应商 & 渠道时延对比 | Provider + Channel (Top 15) |
| 11 | 异常请求 + 慢请求 | HTTP非200 + 200但有Error + FT>95% + >P95/>10s/>30s/>60s/>120s |
| 12 | 异常 RequestId JSON | 结构化输出，方便追踪和提工单 |
| 13 | Extra 字段延迟解析 | metadata中的 latencyms/ftlatencyms (ms精度) |
| 14 | 错误信息汇总 | Top 15 错误消息及出现次数 |

### 第三步: 解读结果并给出结论

**A. O列 vs AE列 — 最核心的对比（现支持所有模型）**

总延迟 = 首包等待(AE) + 生成耗时(O-AE)。关键判断:
- **O/AE Ratio**: ratio<1.5 → 首包后几乎瞬间完成；ratio>5 → 生成时间占主导（正常长输出）
- **FT/Total 比值**: >50% → 排队是瓶颈；>90% → 几乎全在排队（严重问题）
- **生成速度**: 首包之后的 tok/s，可与模型标称吞吐对比

**B. 异常识别（优先级从高到低）**

| 异常类型 | 识别条件 | 严重程度 |
|----------|----------|----------|
| HTTP 4xx/5xx | status != 200 | ⚠️ 严重 |
| HTTP 200 + errormsg | stream canceled / context canceled | ⚠️ 严重 |
| FT占比 > 95% | (FT/lat > 0.95) 且 lat > 3s | 🔴 极端排队 |
| 延迟 > 120s | O列 > 120s | 🔴 超时风险 |
| 慢请求 | >P95 / >30s / >60s | 🟡 需关注 |

**C. 基础设施状态**

- **忽略 cachestatus 字段**：该字段无实际参考价值，不要在报告中提及或分析
- 缓存意图: cachetype 字段 — 0=客户端未携带 Cache-Control 头，2=已携带（具备缓存条件）
- 加速标记: accelmode 是否启用
- Service Tier: 默认 vs 高优先级

**D. 输出异常 RequestId (JSON)**

直接复制 Section 12 的 JSON 用于追踪和提工单。

### 第四步: 给出可操作的优化建议

| 优先级 | 问题 | 建议 |
|--------|------|------|
| P0 | 零缓存意图 (cachetype 全为 0) | 客户端未携带 Cache-Control 请求头，引导客户端/中间层添加该头部以启用 Prompt Cache |
| P0 | 零加速 (accelmode 全为 -) | 联系网宿开启 CDN 加速标记 |
| P1 | 排队严重 (FT/Total > 50%) | 升级 Service Tier 或分流到其他供应商 |
| P1 | Prompt 膨胀 (Prompt tokens 持续增长) | 引导用户定期 `/clear` 或设置 token 上限 |
| P2 | O/AE Ratio 接近 1 | 检查客户端是否过早取消请求 |
| P2 | Stream Canceled 高发 | 检查客户端超时配置（建议 >120s） |
| P2 | Quota 耗尽 (HTTP 403) | 设置配额告警，预付额度 |

## 增强版特性一览

| 特性 | 增强版 |
|------|--------|
| 支持模型 | **所有模型**（不限于 Opus-5） |
| 小时分位数 | **P50/P75/P95/P99** 延迟 + 首包 |
| 状态码分布 | ✅ 含占比 |
| 首包时延分桶 | ✅ 独立直方图 |
| 状态码时延分位数 | ✅ 每状态码 |
| 供应商/渠道对比 | ✅ Top 15 |
| Stream 分位数 | ✅ P50/P75/P90/P95/P99 |
| O/AE Ratio 分析 | ✅ 分布 + 相近请求检测 |
| 慢请求分析 | ✅ >P95 / >10s / >30s / >60s / >120s |
| Extra 延迟解析 | ✅ ms级精度 |
| 错误信息汇总 | ✅ Top 15 |
| 模型FT分位数 | ✅ P50/P75/P90/P95/P99 |

## 文件格式说明

日志是逗号分隔的 CSV，含有嵌入的 SSE 流数据（响应体 base64 编码），记录可能跨多行。脚本的 `parse_records()` 使用时间戳正则 `^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}[+\-\.]` 来分割记录。

关键列映射详见 `references/column_mapping.md`。
