# 12 · 任务关联

两种有方向的关联，都可以跨项目。不做「相关」这种没有语义的链——需要就在 feedback 里引用 id。

| 类型 | A → B | 效果 |
|---|---|---|
| `replaces` 替代 | A 接手 B 的内容 | 建链时 B 若在 NEW / IN_PROGRESS，自动置 CANCELLED（历史 `replaced by A`）；B 已 DONE / VERIFIED / 其它则只记链 |
| `depends_on` 依赖 | B 没做完 A 不能开始 | B 不在 DONE / VERIFIED → A `blocked = true`；A 从 NEW → IN_PROGRESS 被拒 `{blocked, [B, ...]}`（REST 409 `blocked`，detail.blockers）。其它迁移不拦：已经在做的不因新加依赖而停，打回 / 重开也不拦。B 被替代撤销时改看替代者（见下「依赖跟随替代者」） |

与 REJECTED / CANCELLED 的关系：替代是撤销的一种来源，撤销原因直接写进历史，不需要再写 feedback。

## 依赖跟随替代者（0.1.6）

以前依赖只认 DONE / VERIFIED，B 被 C `replaces`（自动 CANCELLED）后 A 永远 blocked，只能人去删链重建。现在：

- **规则**：判断 A depends_on B 是否满足时，先解析 B（`bosun_link:resolve/1`）：B 是 **CANCELLED** 且有任务 `replaces` 它 → 换成那些替代者 C，再对 C 同样解析（C 又被 D 替代就看 D，可传递）；其余情况就是 B 本身。解析出的每个任务都 DONE / VERIFIED 才算满足。
- **手动撤销不变**：B 被人撤销、没有任何任务 replaces 它 → 解析结果仍是 B（CANCELLED），A 仍 blocked，需要人处理（删依赖或改依赖别的任务）。B 若先被手动撤销、之后才有人建 `C replaces B`，同样跟随 C——替代关系是明确表态。B 没撤销（例如 DONE 的 B 被替代，只记链）不跟随，按 B 自己的状态。
- **多个替代者**：B 被 C、D 都 replaces → A 要等 C 和 D 都完成。
- **防环**：一条解析路径上走过的任务不再走；替代者都走过了就停在当前任务（它是 CANCELLED，仍算未满足），不会死循环。
- **替代到自己**：A depends_on B 且 A replaces B → 解析到 A 自己，算已满足（A 接手了自己的依赖）。
- **不改写记录**：链、历史都保持原样（A 的依赖仍指向 B），只是判断时跟随；删掉 `C replaces B` 后 A 立刻回到看 B。
- **一处判断**：`blockers/1`（返回实际要等的未完成任务 id，去重排序）→ `blocked/1`；任务 JSON 的 `blocked`、NEW → IN_PROGRESS 的检查（`{blocked, [C]}` 报的是替代者）、BQL `blocked` 条件与排序、统计 / 看板「需要关注」（`bosun_stats`、`bosun_task` 的 attention 过滤）全走它。

## 模型

```erlang
-record(link, {
    key        :: {From, To, Type},   %% 同一对同类型只一条；重复 add 幂等
    from, to   :: binary(),
    type       :: replaces | depends_on,
    actor      :: binary(),
    created_at :: integer()
}).
```

Mnesia 表 `link`，`from` / `to` 建索引。校验：两端存在、不能自链、类型合法；`depends_on` 不能成环——沿 depends_on 从 B 能走到 A 就拒绝 `{cycle, [A, B, ..., A]}`（REST 409 `cycle`，detail.path）。同一对可同时有两种类型。删链允许（不是审计记录），删链不改任何状态。任务不能删，所以链不需要级联。

`blocked` / `links` 都是脏读派生的：`bosun_link:add/remove` 在事务提交后再取详情，否则事务里看不到自己的写。建链后两端都重建搜索索引（对端可能被撤销）。

## JSON

- 摘要：`blocked :: boolean()`。
- 详情：`links :: [#{type, direction (out | in), task, title, status, kind, actor, created_at}]`，出链在前，再按类型、id 排。out = 本任务 → 对方（我依赖 / 我替代），in = 对方 → 本任务（被依赖 / 被替代）。
- 依赖出链（`depends_on` + `out`）另带 `blocking :: boolean()`（这条依赖还挡不挡本任务，按上面的规则算）与 `replaced_by :: [binary()]`（对端被替代时实际要等的任务 id；没替代为 `[]`）。`task` / `status` 仍是原依赖 B 本身。

## 接口

- `bosun_link:add(From, To, Type, #{actor, actor_kind})` / `remove(From, To, Type)` → From 的详情；`blockers/1`、`blocked/1`、`resolve/1`、`of_task/1`、`links_json/1`。
- REST `POST /api/v1/tasks/:id/links {to, type}` → 201（署名 = 登录用户）；`DELETE /api/v1/tasks/:id/links/:type/:to` → 200；404 链不存在；400 `invalid type/to/from`。
- MCP `link_tasks(from, to, type)`、`unlink_tasks(from, to, type)`；`get_task` 带 `links` / `blocked`；transition 被拦时错误文本列出阻塞任务并提示 unlink。
- BQL：`blocked = true|false`；`depends_on = X`（出链）、`blocks = X`（入链：X 依赖本任务）、`replaces = X`、`replaced_by = X`，支持 = != IN NOT IN / IS EMPTY。
- 备份：`links` 数组，导入 replace / merge 都写（key 相同覆盖）。

## 前端

- 详情页右栏「关联」卡片：依赖 / 被依赖 / 替代 / 被替代 分组；未满足的依赖前有 🔒（按 `blocking`）；被替代的依赖显示「已由 X 替代」（`replaced_by`，可点）；hover 出删除（ConfirmDialog）；「添加」→ SidePanel：类型切换 + 跨项目搜索（也可直接输 ID）。替代成功后提示「X 已自动撤销」。
- 列表行与详情头：`blocked` 显示灰色「被阻塞」chip，tooltip 列阻塞者（被替代的列替代者）。「开始」按钮被阻塞时禁用并 tooltip。详情页「被依赖挡住」提示条里被替代的依赖显示「已由 X 替代」。
