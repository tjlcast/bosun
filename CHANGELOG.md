# 更新日志

本文件记录 Bosun 各版本的变化，格式参照 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。
每一版的细节见 [`TASK.md`](TASK.md) 与 [`tasks/`](tasks/) 下的任务记录；设计见 [`designs/`](designs/)。

## [0.1.8] — 2026-12-29

跟随 bitcask 16.2.0；API Key 与 MCP 会话安全加固（审查记录见 [`tasks/2026-12-28-bitcask-16.2.0-key-security.md`](tasks/2026-12-28-bitcask-16.2.0-key-security.md)）。

### 新增

- 管理员管理成员的 API key：`GET /api/v1/users/:id/keys`（含已撤销）、`DELETE /api/v1/users/:id/keys/:kid`（吊销一把）、`DELETE /api/v1/users/:id/keys`（吊销全部有效 key）；只限本组织，Bearer 调用要 `manage`。组织页成员行菜单「API Key…」。吊销是终态，主人不能轮换；主人的 key 列表显示「管理员已吊销」（key 多 `revoked_by` / `revoked_by_admin` 字段）。

### 安全

- key 撤销 / 轮换 / 被管理员吊销、用户被停用后，**立即终止**相关 MCP 会话（含 SSE 推送流），不再等下一次请求才 401。
- MCP 会话钉死在建立它的 key 上：别的 key（哪怕同一用户）带同一个 `mcp-session-id` → 403 `mcp_session_key_mismatch`。以前会把会话主体改成后来的 key。
- 没绑定主体的 MCP 会话缺省拒绝执行工具 / 资源 / 提示（兜底，避免落进看得到所有组织的系统作用域）。
- Cookie 会话的写请求必须带 `X-Bosun-Request` 头，否则 403 `csrf_header_missing`（CSRF 纵深防御，挡同站跨端口 / 子域请求）；前端已统一加，Bearer key 不受影响。⚠ 自己用 Cookie 调写接口的脚本要加这个头。

### 修复

- 只读 / 读写 key 连不上 MCP：REST 的「未登记写方法要 manage」把 `POST /mcp` 也算进去，initialize 直接 403（0.1.6 起）。现在 `/mcp` 只按工具授权。
- 过期的 key 在列表里显示「有效」：`status` 增加 `expired`。

### 变更

- **Erlang 依赖**
  - bitcask `16.1.1` → `16.2.0`（经 16.1.2）：libbitcask 15.1.2 读路径 fd 统一 `CLOEXEC`；15.2.0 上游 C API 新增 compact / 段统计（Erlang 门面未暴露）。接口与盘上格式不变，已有索引直接打开。
- 表 `api_key` 增加 `revoked_by` 列，启动时自动迁移。

## [0.1.7] — 2026-12-16

跟随 bitcask 上游 16.1.1 的小版本修复，Bosun API 与数据格式不变。

### 变更

- **Erlang 依赖**
  - bitcask `16.1.0` → `16.1.1`（仍按 `git_subdir` 取 `apps/bitcask`）：上游随 libbitcask `15.1.0` → `15.1.1` 统一检索入口边界 `k` 的口径（`k = 0` 回空、`k` 极大不报错，`_ex` 分页的 `k + offset` 饱和）。C++ ABI 兼容、盘上格式不变；Bosun 的 Erlang 调用本来就对 `k <= 0` 取缺省、对超大 `k` 夹取，API 行为不变。重编 NIF 即获得上游修复，已有索引直接打开。

## [0.1.6] — 2026-12-14

依赖升级到最新版并完成适配，Node 升到 26；另去掉 MCP 工具 schema 里必被拒的 actor / author 参数；修掉文档核对时发现的 4 个代码问题（REST 读权限、迁移与反馈不在一个事务、被替代的依赖永远阻塞、BQL 说明漏字段）。

### 行为变更

- **Bearer key 读 REST 也要 `read`**（[设计 13](designs/13-org-auth.md) §4.1）：以前 REST 只有写接口按 key 的 scope 拦，一个只有 `write` 的 key 也能读全部数据；现在 GET / HEAD 要求 `read`，与 MCP 读工具同一语义（`*` 或没设 scopes 的旧 key 视为全部，`write` / `manage` 不隐含 `read`），不足回 403 `forbidden_scope`（`missing required scope: read`）。`GET /api/v1/auth/me` 仍不要求 scope（相当于 `whoami`）。Web 登录会话不受影响。**只勾了 `write` 的脚本 key 需要补上 `read`**（新建 key 缺省就是 `read`）。
- **依赖跟随替代者**（[设计 12](designs/12-link.md)）：A 依赖 B、B 被 C `replaces`（自动撤销）后，判断 A 是否被阻塞改看 C（C 又被 D 替代就看 D，可传递、防环）；以前 A 永远被阻塞。不改写已有关联与历史，删掉替代链即恢复看 B；B 被手动撤销（没人替代）时仍阻塞。任务 JSON 的 `blocked`、开始迁移的检查（`blocked` 错误改为列出实际要等的替代者）、BQL `blocked`、统计 / 看板「需要关注」同一口径（`bosun_link:resolve/1`）。依赖出链新增 `blocking`、`replaced_by` 字段，前端关联卡片与「被依赖挡住」提示条显示「已由 X 替代」。

### 新增

- **状态迁移可附带反馈**（[设计 03](designs/03-task-status.md) §4）：REST `POST /api/v1/tasks/:id/transition` 与 MCP `transition_task` 收可选 `feedback {content, kind}`，和迁移写在同一个 Mnesia 事务里——迁移被拒（非法迁移、被阻塞、自验收缺测试…）时反馈也不落库；`comment` 留空时历史备注为 `see <feedback id>`。前端打回 / 拒绝 / 撤销 / 恢复面板（`TransitionPanel`）改为一次调用：以前先 `POST /feedback` 再迁移，迁移失败重试会多出一条相同的反馈。

### 修复

- **`bosun://bql` 资源（英文 BQL 说明）漏字段**：`~` 子串匹配的字段列表漏了 `assignee`，现在与 `bosun_bql` 实际支持的一致（全文：`text` `feedback`；子串：`title` `description` `id` `labels` `created_by` `assignee`，不分大小写），并加了测试钉住。

### 变更

- **MCP 工具 schema 去掉 `actor` / `author`**（`create_task`、`transition_task`、`link_tasks`、`add_feedback`、`update_feedback`）：`/mcp` 的会话都绑定 API key，传这两个参数必被拒（`forbidden_actor_override`），留在 schema 里只会诱导 Agent 犯错；`identify` 的说明同步改掉「可显式传 actor/author」。客户端照传仍得到同样的明确错误，系统作用域（shell / 纯领域测试）行为不变。
- **Erlang 依赖**
  - bitcask `13.2.0` → `16.1.0`（仍按 `git_subdir` 取 `apps/bitcask`）：中间 14.0.0 / 15.0.0 / 16.0.0 的破坏性变化（libbitcask 15 的 C++ ABI、向量生成拆到 `bitcask_vector`、embedder 契约）都不涉及 Bosun 只用的 KV 与全文检索（`search_fields`、`search_wildcard`、`merge`、`status`、jieba 分析器），代码不用改；盘上格式不变，已有索引直接打开。顺带获得 libbitcask 15.1.0 的写 / merge 锁并发竞态修复。
  - beamai_core 跟到 beamai `v3.2.1`（`ef6b12f`），beamai_mcp 跟到 beamai_extra `v3.0.0`（`831d6bf`）；依赖写法仍是 `{branch, "main"}`，`rebar.lock` 记下这两个提交。
  - cowboy `2.12.0` → `2.22.0`（随之 cowlib `2.13.0` → `2.23.0`、ranch `1.8.0` → `2.5.0`）；Bosun 只用 `cowboy:start_clear/3` 的列表式监听参数与 `ranch:get_port/1`，ranch 2 照常接受，不用改。
  - gun `2.1.0` → `2.9.0`；uuid（`uuid_erl`）`2.0.6` → `2.0.7`；gen_smtp `1.3.0` 已是最新。
- **MCP 端点显式走 legacy 协议**：beamai_mcp 2.2.0 起缺省改为 2026-07-28 modern 协议（无 initialize、无会话，每个请求都要带 `MCP-Protocol-Version` 等头），而 Bosun 的 `identify` / `whoami` 身份与 key 吊销检查都挂在 `mcp-session-id` 会话上。`bosun_mcp:cowboy_config/0` 加 `protocol_mode => legacy`，客户端看到的行为与 0.1.5 相同（initialize + 会话）。
- **前端依赖**（`web/`）全部升到最新：vite 7 → 8、vitest 3 → 5、@vitejs/plugin-react 5 → 6、react-router 7 → 8、mermaid 11 → 12、jsdom 26 → 31、@testing-library/jest-dom 6 → 8、@types/node 24 → 26，以及 react / react-dom 19.3.1、radix、codemirror、milkdown、tailwindcss、lucide-react、axios、eslint、typescript-eslint 等小版本。
  - TypeScript 5.9 → 7.0：`tsc -b`（typecheck / build）用 TS 7（`@typescript/native` 别名到 `typescript@7`）；typescript-eslint 还不支持 TS 7，按 TS 7 发布说明的并存写法把 `typescript` 别名到 `@typescript/typescript6`（6.0）给 ESLint 用。
  - TS 7 删掉了 `baseUrl`：`tsconfig.app.json` 去掉 `baseUrl`，`paths` 改为相对写法 `./src/*`。
  - `vite.config.ts` 的 `__dirname` 改为 `import.meta.dirname`（Vite 8 原生配置加载器不支持 `__dirname`）。
- **页面按路由懒加载**（`web/src/routes/router.tsx`，react-router 的 `lazy`）：首屏入口块从约 1.74 MB 降到约 631 kB，各页面（查询页的 CodeMirror、看板等）进入时再下载。mermaid 自带的 elk 布局块（约 1.5 MB，elkjs 单个编译产物）无法再拆，仍只在画 elk 布局的图时懒加载；改走 Web Worker 试过不可行（mermaid 交给 elk 的图对象含函数，`postMessage` 无法克隆），构建的块大小警告上限因此从 1500 kB 调到 1600 kB。
- **Node 升到 26（当前 LTS，26.15.0）**：Docker 前端构建阶段 `node:24-trixie-slim` → `node:26-trixie-slim`；`web/package.json` 的 `engines.node` 改为 `>=26`（`@types/node` 已是 26.x）；README 的依赖说明与 FreeBSD 构建包（`node26` / `npm-node26`）同步。Node 25 起不再自带 corepack，pnpm 要另装（Dockerfile 本来就是 `npm install -g pnpm@10`）。node 26 下 `pnpm install --frozen-lockfile`、typecheck、lint、test（72 例）、build 全过，Docker 前端阶段也单独构建验过。
- **文档全量核对**：README、CLAUDE.md、docs/（FEATURES、BQL、AGENT-WORKFLOW 中 / 英）、designs/00～14、TASK.md、tasks/、deploy/ 的说明逐项对照代码改正，主要是：MCP 示例端口 4000 → 5000 并带 Bearer 头；用 API key 连接的会话不能再传 `actor` / `author`（工作流文档、README、设计 03 / 04 / 05 / 11 / 12 原来还写着可以临时覆盖）；工作流示例 `create_task` 的参数名改为 `project_key`；BQL 的 `title =` 是整串比较、`question` / 相对日期的写法、结果里的 `facets`；设计 14 去掉已删的 `carry_over`；设计 06 的编辑器已不防抖；release 包名与部署注释里的 `bosun-0.1.0.tar.gz` 改为 `bosun-<vsn>.tar.gz`；README 补上只能在 sys.config 里改的 `rate_limits` 与检索 merge 参数。

## [0.1.5] — 2026-11-25

### 变更

- **发布 = 验收**（[设计 14](designs/14-milestone.md) D8）：milestone 里还有新建 / 进行中的任务（含 Epic）时不能发布，提示先完成或移出（REST 409 `unfinished`，MCP 文案给出下一步）；发布面板列出这些任务，可一键移到别的 milestone 或待规划（记「<名称> 发布前移出」）。发布时已完成的任务全部自动变为已验收（历史记「随 <名称> 发布验收」），不再在发布时自动结转。
- 发布记录快照改为：交付、随发布验收、Epic、已拒绝 / 已撤销数、发布说明；MCP `transition_milestone` 去掉 `carry_over` 参数。
- 发布说明草稿不再标「待验收」（发布时都会成为已验收）。
- milestone 切换器不会被已发布的列表撑长：「待规划 / 全部任务」固定在列表上方、「新建 / 管理」固定在底部，已发布的不搜索时只列最近 3 个（当前选中的也保留），其余从「查看全部已发布（N）」进管理页；搜索时全部参与匹配。

## [0.1.4] — 2026-11-25

对应 Bosun 自己的 milestone `0.1.4`。

### 新增

- **Milestone（发布范围）**（[设计 14](designs/14-milestone.md)）
  - 每次发布先规划一组任务（可含若干 Epic 与独立任务）；每个项目同时只有一个进行中的 milestone，状态 规划中 → 进行中 → 已发布，可暂停、可重新打开。
  - 看板只看一次发布：只在选中某个 milestone 时提供（缺省是进行中的那个）；「全部任务」和「待规划」只有列表。页头 milestone 切换器、概况卡片（日期、剩余天数、完成率、待验收）、燃尽图。
  - 管理页 `/projects/:key/milestones`；任务详情、新建任务、看板卡片 / 列表行菜单、列表批量勾选都能设置归属。
  - 归属变更留痕（`milestone_log`）：移入 / 移出 / 发布结转 / 跟随 Epic 都有记录，移出时可写原因；milestone 详情列出「范围变更」，任务动态流里也显示。
  - Epic 可以进 milestone，它没做完的步骤跟着走；Epic 下新建的步骤缺省跟 Epic 进同一个。
  - 发布面板：交付数 / 其中待验收 / 没做完的去向（规划中的 milestone、当场新建、退回待规划）/ 按 Epic 分组自动生成可编辑的发布说明；发布时保存快照（交付、待验收、结转、发布说明）。已完成未验收的算交付。
  - 按 milestone 的统计与燃尽（`/api/v1/stats?milestone=`）：按变更记录逐天回放范围，中途移入 / 移出都算准；已发布的按发布前一刻收尾。
  - REST：`/api/v1/projects/:key/milestones`、`/api/v1/milestones/:id[/activate|pause|reopen|release]`、批量 `/api/v1/projects/:key/tasks/milestone`；任务列表 `milestone=<id|名称|active|backlog>`。
  - BQL：`milestone`（别名 `fixversion`）、`milestone_status`；`milestone = active`、`milestone IS EMPTY`。
  - MCP：`list_milestones` `get_milestone` `create_milestone` `update_milestone` `transition_milestone` `assign_milestone`（工具共 28 个）；`list_tasks` / `create_task` / `update_task` 支持 milestone；`work_on_task` 提示说明任务在不在当前发布里。
  - 导入导出格式升到 3（`milestones`、任务的 `milestone` / `milestone_log`、项目的 `milestone_seq`），旧版本文件照样能导入。
- **项目设置面板**：概况（任务 / 未结 / 已验收 / Epic、完成度）、基本信息（Key 只读可复制）、描述、归档危险区（确认后立即生效）；未保存的修改关闭前会确认。
- **新建任务面板**改两栏：类型卡片、标题、描述 + 属性栏（优先级、Epic、Milestone、执行人、标签）；「创建后继续新建」连续录入。
- **任务详情**：进度卡片（新建 → 进行中 → 已完成 → 已验收，谁在什么时候推进、打回次数）、被依赖阻塞 / 有提问待回答的提示条（「去回答」直接定位）、交付卡片（最近一次测试证据 + 全部提交）。
- 侧栏项目下单独一行子项显示进行中的 milestone、进度条与百分比，点了进它的看板。
- 文档：本更新日志、[功能列表](docs/FEATURES.md)、README 功能截图。

### 变更

- 表单统一 `FormField`（标签 / 控件 / 说明间距一致），短表单侧边面板变窄；新建项目先填名称、Key 自动转大写并预览任务编号。
- 项目统计卡片在选中 milestone 时只统计这个 milestone。

### 修复

- 输入框获得焦点时高亮框压住上方标签（新建项目的 Key 等）。
- 新建任务面板的「取消」按钮和「创建」一样是实心主色。
- 同一毫秒内的「开始」「完成」两条状态记录排序取错（影响燃尽与任务详情的进度 / 交付卡片）。

## [0.1.3] — 2026-11-25

### 新增

- 项目看板（参照 shadcn dashboard）：拖拽改状态（含触屏 / 键盘），拖到完成 / 拒绝等先弹证据或说明面板；列折叠、列内快速添加、工具条（执行人 / 优先级 / 需要关注 / 排序）。
- 列表视图：列显隐、分页、列头排序、执行人 / 优先级分面、行菜单。
- 统计接口 `/api/v1/stats` 与项目列表页 / 详情页的统计卡片、每日新建与完成图。
- BQL 查询页：CodeMirror 编辑器（高亮 + 上下文补全）、结果概览、最近运行、导出 CSV。
- 数据导入前预演（`dry_run`）与预览表。
- 任务详情、账户、组织、数据导入导出、登录 / 注册等页面改版。

### 修复

- `scripts/export.sh` / `import.sh` 不带凭据：改为读 `BOSUN_API_KEY`。
- 导入时筛选器重复：本组织同 id 覆盖、同名同查询跳过。

## [0.1.2] — 2026-11-25

### 变更

- 检索引擎 bitcask 13.1.1 → 13.1.2。
- Docker 构建镜像改用 Debian trixie 与 Node 24，容器固定 hostname（Mnesia 节点名不随容器变）。

## [0.1.1] — 2026-11-24

### 变更

- 检索引擎 bitcask 12.0.1 → 13.1.1（依赖改为 `git_subdir` 取 `apps/bitcask`），已有索引直接可用。

## [0.1.0] — 2026-09-11 ～ 2026-11-20

第一个版本（打 tag 之前的全部历史）。

- 项目、任务（`KEY-N`）、六态状态机（新建 / 进行中 / 已完成 / 已验收 / 已拒绝 / 已撤销）、不可变反馈（提问 / 回答 / 评审 / 说明，修订留痕）。
- Epic（目标 + 步骤、派生进度、步骤做完自动完成）与任务关联（替代、依赖、阻塞、成环拒绝）。
- 全文检索（bitcask + jieba BM25，组织 / 项目 / 类型过滤下推引擎）与 BQL 查询语言、保存的筛选器。
- MCP 服务（工具 / 资源 / `work_on_task` 提示），人与 Agent 的身份、执行方自验收需带通过的测试。
- 多组织、邮箱验证码注册、登录会话、API key（read / write / manage 权限、项目白名单、安全轮换）、按组织隔离；登录 / 发码 / 改密限流。
- 前端全量迁移到 shadcn / Tailwind；导入导出（replace / merge）；生产 release、systemd、FreeBSD rc.d、Docker Compose（端口 5000）。
- 两轮全项目审查的缺陷与安全修复；检索引擎 bitcask 6.7.1 → 12.0.1。

[0.1.8]: https://github.com/TTalkPro/bosun/compare/0.1.7...0.1.8
[0.1.4]: https://github.com/TTalkPro/bosun/compare/0.1.3...0.1.4
[0.1.3]: https://github.com/TTalkPro/bosun/compare/0.1.2...0.1.3
[0.1.2]: https://github.com/TTalkPro/bosun/compare/0.1.1...0.1.2
[0.1.1]: https://github.com/TTalkPro/bosun/compare/bff4465...0.1.1
[0.1.0]: https://github.com/TTalkPro/bosun/commits/bff4465
