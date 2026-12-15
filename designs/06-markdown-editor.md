# 06 · Markdown 编辑与渲染

> Milkdown（Crepe）编辑；react-markdown + remark-gfm 渲染（GitHub 模式）；Mermaid。

## 1. 两条管线

- 编辑：`@milkdown/crepe`（WYSIWYG）。包装组件 `MarkdownEditor`（lazy 加载 `CrepeEditor`），`markdownUpdated` 每次内容变化就回调、不防抖（以前防抖 200ms，打完最后几个字马上保存会丢稿）；不做双向受控，换内容请换 `key`；`fill` 模式撑满容器；`compact` 隐藏块手柄；非紧凑模式左侧留 72px 给 Crepe 的块拖拽手柄；`autoFocus` 把光标放到文末。
- 展示：`MarkdownView` = react-markdown + remark-gfm + rehype-highlight；不启用 raw HTML；站内相对链接走 react-router；GFM 复选框只读。

## 2. 样式

`markdownStyles.tsx`（`MarkdownBody`，Tailwind 工具类）给出 GitHub 风格排版，编辑器与展示共用；`styles/markdown.css` 定义 `--md-*` 配色变量、highlight.js token 配色与 Crepe 的 `--crepe-*` 变量，颜色取自 `theme.css` 的 token、按明暗模式切换。Crepe 的 CodeMirror 缺省主题是固定深色 oneDark，改为 `cmTheme.ts`（同一组 CSS 变量）。

## 3. Mermaid

`mermaid.ts` 动态 import、`securityLevel: strict`、主题跟随明暗模式；编辑器的 `renderPreview` 与展示端共用。mermaid 12 的 elk 布局（`flowchart-elk` 等）在主线程跑，相应的块只在画这类图时才下载；改走 Web Worker 不行（mermaid 交给 elk 的图对象含函数，`postMessage` 克隆不了）。
