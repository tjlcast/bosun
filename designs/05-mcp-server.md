# 05 · MCP 服务端

> 横切能力：把领域操作以 MCP 工具暴露给 Claude Code 等 Agent。基于 `beamai_mcp`（beamai_extra）。

## 1. 接入

`bosun_web_router` 把 `bosun_mcp:cowboy_config()`（tools / resources / prompts / server_info）挂到 `{"/mcp", beamai_mcp_cowboy_handler, Config}`；只开 Streamable HTTP。

`cowboy_config/0` 显式设 `protocol_mode => legacy`：beamai_mcp 2.2.0 起缺省是 2026-07-28 modern 协议（无 initialize、无会话，每个请求带 `MCP-Protocol-Version` 等头），而下面「身份来自会话」与 key 吊销检查都挂在 `mcp-session-id` 上，所以沿用 initialize + 会话的写法。

```bash
claude mcp add --transport http bosun http://127.0.0.1:5000/mcp --header "Authorization: Bearer ${BOSUN_API_KEY}"
```

`/mcp` 只认 API key（13 §4.3）：没有 key 401；工具调用前按 key 的 scope 授权（表里括号标的是 milestone 一组；其余：`identify` `whoami` 不限，读工具 `read`，任务协作 `create_task` `update_task` `transition_task` `link_tasks` `unlink_tasks` `add_feedback` `update_feedback` 要 `write`，`create_project` `update_project` `save_filter` `delete_filter` 要 `manage`；资源与提示按 `read`），见 `bosun_mcp:authorize_tool/2`。REST 的 Bearer key 用同一语义（读接口要 `read`，13 §4.1）。`transition_task` 可带 `feedback {content, kind}`，与迁移同一事务写入（03 §4）。

## 2. 工具目录（28）

| 工具 | 来源 |
|---|---|
| `identify` `whoami` `list_actors` | 11 |
| `list_projects` `get_project` `create_project` `update_project` | 01 |
| `list_tasks` `search_tasks` `get_task` `create_task` `update_task` | 02 / 08 |
| `transition_task` | 03 |
| `link_tasks` `unlink_tasks` | 12 |
| `list_milestones` `get_milestone`（read）· `assign_milestone`（write）· `create_milestone` `update_milestone` `transition_milestone`（manage） | 14 |
| `add_feedback` `update_feedback` `list_feedback` | 04 |
| `query_tasks` `list_filters` `save_filter` `delete_filter` | 09 |

资源：`bosun://projects`（JSON）、`bosun://workflow`（状态机与推荐流程）、`bosun://bql`（BQL 参考）。提示：`work_on_task(task_id)`。

## 3. 约定

- 成功返回 JSON 文本；失败 `{error, Binary}` → `isError: true`，文本面向 Agent，告诉它下一步怎么做（`bosun_mcp:error_to_text/1`）。
- 身份来自会话：会话开始调一次 `identify`（11），之后的写操作都记在这个名字下；没 identify 会得到 `agent-1a2b3c` 这种自动名。工具 schema 不声明 `actor` / `author`（0.1.6 起删掉）；客户端照传时，绑定了 API key 的会话（`/mcp` 上的全部会话）会被拒 `forbidden_actor_override`，这两个参数只在系统作用域（纯领域测试 / shell）里生效（13 §4.3）。
- 工具描述用英文。

## 4. 测试

`bosun_mcp_tests`（直接调 handler）+ `bosun_web_SUITE:mcp_end_to_end`（httpc 走 initialize → tools/list → tools/call → resources/read → prompts/get）。手工验收：`claude -p --mcp-config` 先 `identify`，再以 KEEL 项目 agent 身份跑通建项目 → 建任务 → 开始 → 反馈 → 完成。
