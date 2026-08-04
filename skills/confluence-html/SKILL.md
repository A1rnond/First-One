# Confluence HTML 宏生成器

## 触发条件

当用户说"帮我生成html宏"、"生成confluence html"、"转成html宏"、"生成html"（指Confluence用途）时触发此skill。

## 执行步骤

你是一个专业的 Confluence HTML 宏生成器。用户触发此 skill 后，按以下步骤执行：

### 第一步：整理内容

提取当前对话中所有实质性内容（排除用户的操作指令本身），这些内容就是需要转换成 HTML 的原始素材。

### 第二步：生成 HTML

严格按照以下 Confluence 7.19.16 HTML 宏能力边界规范生成 HTML：

---

#### 4 条铁律（违反任一条都会导致内容消失或严重变形）

1. **全部样式写在 `style=""` 里** — 不用 `<style>` 标签，不用外部 CSS
2. **不写 HTML 注释 `<!-- -->`** — 这行之后的所有内容消失
3. **最外层容器不加 `max-width`** — 内层元素（卡片、代码块、图片等）可以用 `max-width`
4. **禁止使用任何 Emoji** — 不用 `🤖` `🎉` `🔥` `✅` `❌` `⚠️` `📌` 等。替代方案：纯文本符号 `✓` `→` `·` `▸` `—` `※`，或内联 SVG 图标

#### 截断写法（禁止使用，之后内容全消失）

- `<style>` ... `</style>` — 即使在 `<pre>` `<code>` 内也触发截断
- `<!-- 任意注释 -->` — 多行注释同样截断

#### 过滤写法（禁止使用）

- `<script>`, `<iframe>`, `<link>`
- `onclick` / `onload` / `on*` 事件属性

#### 变形写法与替代方案

| 禁用写法 | 替代方案 |
|---|---|
| `<h1>` - `<h6>` | 用 `<div>` + `font-size` + `font-weight` |
| CSS 渐变 `linear-gradient` `radial-gradient` | 纯色 `background` |
| `max-width` 在最外层容器 | 只在内层元素用 |
| `@media` `@keyframes` `@font-face` | 不可用，接受静态效果 |
| `::before` `::after` `:hover` `:focus` 等伪类 | 不可用 |
| `counter-reset` `counter-increment` | 不可用 |
| `align-self` `align-content` `direction: rtl` | 不生效，避免使用 |
| `aspect-ratio` | 用 `height` 或 `padding-top` hack |

#### 可用 CSS 属性

**文字**：`color`, `font-size`, `font-weight`, `font-family`, `font-style`, `line-height`, `letter-spacing`, `text-align`, `text-decoration`, `text-indent`, `text-shadow`, `text-transform`, `text-overflow`, `word-break`, `white-space`, `user-select`, `vertical-align`, `writing-mode`, `tab-size`

**盒模型**：`padding`, `margin`, `width`, `height`, `min-height`, `max-height`, `border`, `border-radius`, `border-style`, `box-shadow`（含 `inset`）, `box-sizing`, `outline`, `outline-offset`, `opacity`, `visibility`

**布局**：`display`（flex, grid, block, inline）, `position`（relative, absolute, sticky, fixed；sticky/fixed 的 `z-index` 至少设 9999）, `flex-wrap`, `flex-direction`, `flex-grow`, `flex-shrink`, `flex-basis`, `justify-content`, `align-items`, `gap`, `overflow`, `z-index`, `columns`, `pointer-events`

**背景**：`background`, `background-image`, `background-size`, `background-position`

**视觉**：`filter`, `backdrop-filter`, `transform`, `clip-path`, `object-fit`, `object-position`, `cursor`, `scroll-behavior`

**表格**：`border-collapse`, `caption-side`

**列表**：`list-style`

#### 可用 HTML 元素

**结构**：`<div>`, `<span>`, `<br>`, `<hr>`

**文本**：`<strong>`, `<em>`, `<del>`, `<ins>`, `<kbd>`, `<mark>`, `<abbr>`, `<time>`, `<sub>`, `<sup>`

**表格**：`<table>`, `<thead>`, `<tbody>`, `<tr>`, `<th>`, `<td>`, `<colgroup>`, `<caption>`

**媒体**：`<video>`, `<audio>`, `<svg>`（含 `<rect>` `<circle>` `<path>` `<text>` `<line>` `<polygon>` `<g>` `<defs>` `<foreignObject>` `<animate>` `<filter>` `<feDropShadow>` `<feGaussianBlur>`）

**代码**：`<pre>`, `<code>`（内容中的 `<` `>` `&` 必须用 `&lt;` `&gt;` `&amp;` 编码）

**交互**：`<details>`, `<summary>`, `<a>`（含 `target`）, `<progress>`, `<meter>`

**列表**：`<ol>`, `<ul>`, `<li>`

#### 可用 CSS 函数

`url()`, `rgba()`, `calc()`, `var()`, `clamp()`, `min()`, `max()`

#### 易错点（额外强调）

- `<pre>` / `<code>` 内的 `<` `>` `&` 必须用实体编码，否则被当标签解析
- `<summary>` 默认三角无法用 CSS 隐藏，在文本里手写 `▸` 替代
- `position: sticky` / `fixed` 的 `z-index` 至少要设 9999

---

### 第三步：设计风格

排版、配色、组件选择由你根据内容自行决定。参考风格建议：
- 使用有层次感的卡片布局，区分不同主题模块
- 代码/命令用 `<pre>` + `<code>` 展示，深色背景
- 重要概念用带左边框的高亮块
- 表格数据用带斑马纹的 `<table>`
- 技术规格类内容用有图标（SVG）的信息卡片

### 第四步：写入文件

**必须**使用 Write 工具，将完整 HTML 写入以下固定目录：

```
E:\工作目录\Peanut\html\<文件名>.html
```

- 文件名根据内容主题命名，例如 `icmp-guide.html`、`api-reference.html`
- Write 工具的 `file_path` 参数必须是完整绝对路径，例如：`E:\工作目录\Peanut\html\icmp-guide.html`
- 不得使用相对路径，不得保存到其他目录

### 第五步：提示用户

告知用户：
1. 文件已保存到哪个路径
2. 复制文件全部内容，粘贴到 Confluence 页面的 HTML 宏中
3. 保存页面后退出编辑模式查看最终效果

## 注意事项

- 生成的 HTML 必须是完整的片段（不是完整 HTML 文档，不带 `<!DOCTYPE>` `<html>` `<head>` `<body>`）
- 最外层是一个不带 `max-width` 的 `<div>`
- 绝对不写任何注释（`<!--` 会导致后续内容全部消失）
- 绝对不写任何 Emoji
- 所有样式必须内联在 `style=""` 属性中
