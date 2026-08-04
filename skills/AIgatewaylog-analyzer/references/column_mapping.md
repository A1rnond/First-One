# CDN AI Gateway Log — Column Reference (v2.1)

> **Verified against**: `ai_gateway_access_log_36fb18180aab480a8567bf576cb60bf2.csv`
> **Schema version**: 127 columns (expanded schema with video/multimodal support)
> **Last verified**: 2026-07-30

## Quick Reference (Most Used Columns)

| Excel | Index | Field | Use |
|-------|-------|-------|-----|
| **O** | **14** | 响应时延(秒) | 总延迟 — 核心指标 |
| **AE** | **30** | 首包时延(秒) | 首包延迟 — O vs AE 对比 |
| **K** | **10** | HTTP 状态码 | 过滤正常/异常请求 |
| **S** | **18** | 错误信息 | 定位异常原因 |
| **V** | **21** | 请求模型 | 按模型分组分析 |
| **H** | **7** | 渠道名 | 按渠道分组 |
| **I** | **8** | 供应商名 | 按供应商分组 |
| AF | 31 | Stream模式 | 0=非流式, 1=流式 |
| AM | 39 | 结束原因 | stop/length/tool_use等 |
| — | 95 | servicetier | 服务层级 (standard/default) |
| — | 97 | cachetype | 缓存意图 (0/2) |
| — | 98 | speed | 加速模式 |

## Full Column Reference (0-indexed)

| Index | Excel | Field Name | Description |
|-------|-------|------------|-------------|
| 0 | A | 请求时间-timestamp | Request timestamp (ISO 8601) |
| 1 | B | 请求Id-requestid | Unique request ID |
| 2 | C | 客户端ip-clientip | Client IP address |
| 3 | D | ua-useragent | User-Agent string |
| 4 | E | 用户Id-userid | User ID |
| 5 | F | 用户名-username | Username |
| 6 | G | 网关名-gatewayname | Gateway name |
| 7 | H | 渠道名-channelname | Channel name |
| 8 | I | 供应商名-provider | Provider name |
| 9 | J | token名-tokenname | Token name |
| **10** | **K** | **http响应状态码-status** | HTTP status code |
| 11 | L | 总token数-totaltokens | Total tokens |
| 12 | M | 请求token数-prompttokens | Prompt tokens |
| 13 | N | 响应token数-completiontokens | Completion tokens |
| **14** | **O** | **响应时延(秒)-latency** | Total response latency (seconds) |
| 15 | P | 请求行-requestline | HTTP request line (method + path) |
| 16 | Q | 请求体base64编码-reqbody | Request body (base64) |
| 17 | R | 响应体base64编码-respbody | Response body (base64, contains SSE data) |
| **18** | **S** | **错误信息-errormsg** | Error message |
| 19 | T | 主账号id-accountid | Account ID |
| 20 | U | 缓存状态-cachestatus | Cache status (hit/miss/-) |
| **21** | **V** | **请求模型-model** | Model name (e.g., `anthropic.claude-opus-5`) |
| 22 | W | 计费模型-billmodel | Billing model |
| 23 | X | 计费供应商-billprovider | Billing provider |
| 24 | Y | 下游网关主账号id-downaccountid | Downstream account ID |
| 25 | Z | 访问地址-endpoint | Endpoint URL |
| 26 | AA | 透明代理模式标记-transportmode | Transport mode |
| 27 | AB | 加速标记-accelmode | Acceleration mode |
| 28 | AC | 配额-quota | Quota limit |
| 29 | AD | 图片数量-itemnum | Image count |
| **30** | **AE** | **首包时延(秒)-ftlatency** | First-token latency (seconds) |
| 31 | AF | 是否stream模式-isstream | Stream mode (1=true, 0=false) |
| 32 | AG | metadata | Request metadata |
| 33 | AH | issearch | Is web search request |
| 34 | AI | 计费语音时长-duration | Audio billing duration |
| 35 | AJ | contentaudit | Content audit status |
| 36 | AK | ratelimit | Rate limit status |
| 37 | AL | inputcharacters | Input character count |
| 38 | AM | item_num | Item count (alt) |
| **39** | **AN** | **结束原因-finishreason** | Finish reason (stop/length/tool_use/etc.) |
| 40 | AO | responseid | Response ID |
| 45 | AT | gatewayid | Gateway node ID (string UUID) |
| **95** | — | **servicetier** | Service tier (default/standard/auto) |
| **97** | — | **cachetype** | Cache type (0=no Cache-Control header, 2=client sent Cache-Control) |
| **98** | — | **speed** | Speed mode |
| 112 | — | realstatuscode | Real (upstream) status code |
| 126 | — | extra | Extra metadata field (may contain `latencyms`/`ftlatencyms` with ms precision) |

## Core Analysis Pairs

### O (index 14) vs AE (index 30): Total Latency vs First-Token Latency

This is the single most important comparison in the report.

```
O = AE + (O - AE)
Total = First-token wait + Token generation time
```

| FT/Total Ratio | Interpretation | Severity |
|----------------|----------------|----------|
| **< 20%** | Generation-bound — normal for long outputs | ✅ Normal |
| **20-50%** | Balanced — acceptable | 🟡 Acceptable |
| **50-70%** | Queue-bound — noticeable wait | 🟠 Investigate |
| **70-90%** | Heavy queue — significant delay | 🔴 Problematic |
| **> 90%** | Extreme queue — barely generating tokens | 🔴 Critical |

### FT vs Completion Tokens: Token Generation Speed

```
tokens_per_second = completion_tokens / (total_latency - ft_latency)
```

- High tps + high FT ratio → queue is the bottleneck, not model speed
- Low tps + low FT ratio → model speed is the bottleneck, not queue
- Low tps + high FT ratio → both problems

### Cache Status vs Latency

| Cache Status | Expected Latency |
|--------------|-----------------|
| hit | Very low (near zero latency) |
| miss | Normal (server-side generation) |
| - | Unknown (field not populated) |

### Stream vs Non-Stream

| Mode | Expected FT | Expected Total |
|------|------------|----------------|
| Stream (isstream=1) | Faster perceived start | Similar total |
| Non-Stream (isstream=0) | No intermediate output | Similar total |

## Common Error Patterns

| Pattern | HTTP Status | Description |
|---------|------------|-------------|
| `Error #01: ApiKey Validate fail` | 401 | Invalid or expired API key |
| `Error #01: test customer quota exceeded or expired.` | 403 | Quota exhausted |
| `Error #01: error reading stream: context canceled` | 200 | Client disconnected or timed out |
| `Error #01: request timeout` | 504 | Upstream model timeout |
| `Error #01: rate limit exceeded` | 429 | Too many requests |
| `Error #01: model overloaded` | 529/503 | Upstream model overloaded |

## Notes

- The actual CSV schema has 127 columns (v2.1+); this mapping covers the most relevant ones for analysis.
- Excel column letters beyond "AZ" are not standard in all tools; use the 0-indexed number for reliable reference in code.
- The response body (column R, index 17) is base64-encoded and may contain SSE streaming data — decoding it reveals per-chunk timing and content.
- The "extra" field (index 126) may contain `latencyms` and `ftlatencyms` with millisecond precision — useful for sub-second latency analysis.
- Column indices 39–94 and 99–111 contain video, multimodal, and other extended fields not covered here.
