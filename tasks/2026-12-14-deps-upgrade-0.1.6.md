# 依赖全部升到最新（0.1.6）

## 背景
Erlang 与前端依赖都落后若干版本（bitcask 还在 13.2.0、cowboy 2.12、vite 7、TypeScript 5.9）。这轮全部升到 2026-12-14 的最新发布，适配后发 0.1.6，功能不变。

## Erlang
| 依赖 | 旧 → 新 | 适配 |
|---|---|---|
| bitcask（`git_subdir` 取 `apps/bitcask`） | 13.2.0 → 16.1.0 | 无。14 / 15 / 16 的破坏性变化（libbitcask 15 的 C++ ABI、向量生成拆到 `bitcask_vector`、embedder 契约）不涉及 bosun 只用的检索接口（`search_fields`、`search_wildcard`、`merge`、`status`、jieba）；盘上格式不变，既有索引直接打开 |
| beamai_core（`branch main`） | → v3.2.1（`ef6b12f`） | 无 |
| beamai_mcp（`branch main`） | → beamai_extra v3.0.0（`831d6bf`） | `bosun_mcp:cowboy_config/0` 加 `protocol_mode => legacy`（缺省改成了无会话的 2026-07-28 modern 协议，ct `mcp_end_to_end` 报 400 `-32020`；bosun 的身份与 key 吊销靠会话） |
| cowboy | 2.12.0 → 2.22.0（cowlib 2.23.0、ranch 1.8.0 → 2.5.0） | 无（`cowboy:start_clear/3` 列表式参数、`ranch:get_port/1` 在 ranch 2 照常） |
| gun | 2.1.0 → 2.9.0 | 无（代码不直接调用） |
| uuid（`uuid_erl`） | 2.0.6 → 2.0.7 | 无 |
| gen_smtp | 1.3.0 | 已是最新 |

`rebar.lock` 这次记下了 bitcask / beamai_core / beamai_mcp 的提交。注意：只要 `_checkouts/` 在，任何 rebar3 命令都会把这三条从 lock 里删掉（checkout 依赖不进 lock）；
要保留就临时挪开 `_checkouts/` 跑一次 `rebar3 upgrade --all`，再把软链放回来。

## 前端（`web/`）
- 大版本：vite 7 → 8、vitest 3 → 5、@vitejs/plugin-react 5 → 6、react-router 7 → 8、mermaid 11 → 12、jsdom 26 → 31、@testing-library/jest-dom 6 → 8、@types/node 24 → 26、TypeScript 5.9 → 7.0。
- TypeScript 7：`tsc -b` 用 TS 7（`@typescript/native` 别名到 `typescript@7`）；typescript-eslint 还不支持 TS 7，`typescript` 别名到 `@typescript/typescript6` 给 ESLint 用。TS 7 去掉了 `baseUrl`，`tsconfig.app.json` 的 `paths` 改相对写法。
- Vite 8 原生配置加载器不认 `__dirname`，`vite.config.ts` 改 `import.meta.dirname`；`engines.node` 先改为 `^22.22.2 || ^24.15.0 || >=26.0.0`，随后整体升到 Node 26（见下）。
- 构建体积：页面改按路由懒加载（`routes/router.tsx` 的 `lazy`），首屏入口块 1.74 MB → 631 kB。mermaid 自带的 elk 布局块约 1.5 MB，是 elkjs 单个编译产物，拆不开；
  试过把 `elkjs/lib/elk.bundled.js` 换成 `elk-api` + Web Worker，真浏览器里 `DataCloneError`（mermaid 交给 elk 的图对象带函数），已撤回。块大小警告上限 1500 → 1600 kB，`vite.config.ts` 有注释。

## Node 26
- 升到当前 LTS 26（26.15.0）：`Dockerfile` 前端阶段 `node:24-trixie-slim` → `node:26-trixie-slim`（`docker manifest inspect` 确认镜像存在）；`engines.node` → `>=26`；`@types/node` 保持 26.x。
- Node 25 起不带 corepack：Dockerfile 一直是 `npm install -g pnpm@10`，不受影响；本机用 `mise exec node@26.15.0 -- npx pnpm@10.31.0 …` 验（没动 mise 全局的 node 24）。
- README 依赖说明改为 Node 26+、FreeBSD 构建包改 `node26 npm-node26`；CLAUDE.md 开发一节注明 Node 26+。
- 验证：node 26 下 `pnpm install --frozen-lockfile`（lockfile 不变）、typecheck、lint（0 错误，3 条原有 react-refresh 警告）、test 15 文件 72 例、build（无体积警告）全过；`docker build --target web` 单独构建前端阶段通过（node v26.15.0、pnpm 10.34.10），验完删了镜像。

## 文档核对
README、CLAUDE.md、docs/、designs/00～14、TASK.md、tasks/、deploy/、release.env.example 逐项对照代码（REST 路由、MCP 工具 / scope / 资源 / 提示、BQL、环境变量、脚本、目录、前端路由）改正，要点见 CHANGELOG 0.1.6「文档全量核对」。

## 验证
- `rebar3 check`：eunit 82、ct 8/8，xref / dialyzer 无告警。
- 前端：typecheck（TS 7）、lint（0 错误，3 条原有 react-refresh 警告）、test 15 文件 72 例、build（无体积警告）全过。
- 没做：Docker 镜像构建（git_subdir 干净拉取 16.1.0）与浏览器里逐页点过懒加载后的页面。
