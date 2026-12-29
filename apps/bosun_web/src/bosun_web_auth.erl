%%%-------------------------------------------------------------------
%%% @doc 认证中间件（cowboy_router 之后、cowboy_handler 之前）。设计见 designs/13-org-auth.md §4.1。
%%%
%%% 按路由 handler opts 里的 `auth' 决定：
%%%   public   不查（注册 / 登录 / workflow.md / 静态文件）
%%%   api_key  只认 `Authorization: Bearer <key>'（/mcp）；带 mcp-session-id 时把主体绑到会话
%%%   admin    Cookie 或 Bearer，且 role = admin，否则 403
%%%   缺省     Cookie 会话或 Bearer key
%%% Cookie 会话的写请求还要带 `X-Bosun-Request' 头（CSRF 纵深防御，见 csrf_check/3）。
%%% 通过后 `bosun_scope:set(P)'（本请求进程），并放进 Req 的 `bosun_principal'。
%%%-------------------------------------------------------------------
-module(bosun_web_auth).
-behaviour(cowboy_middleware).

-export([execute/2]).
-export([principal/1, actor_fields/1, set_session_cookie/2, clear_session_cookie/1, cookie_name/0]).

-define(COOKIE, <<"bosun_session">>).

execute(Req, #{handler_opts := Opts} = Env) ->
    bosun_scope:clear(),
    case auth_mode(Opts) of
        public -> {ok, Req, Env};
        Mode ->
            case authenticate(Mode, Req) of
                {ok, P} when Mode =:= admin, map_get(role, P) =/= admin ->
                    {stop, reply_error(Req, forbidden_role)};
                {ok, P} ->
                    ok = bosun_scope:set(P),
                    case {authorize_scope(Req, P), csrf_check(Mode, Req, P)} of
                        {ok, ok} ->
                            case Mode =:= api_key andalso bind_mcp_session(Req, P) of
                                {error, key_mismatch} ->
                                    {stop, reply_error(Req, mcp_session_key_mismatch)};
                                _ ->
                                    {ok, Req#{bosun_principal => P}, Env}
                            end;
                        {{error, Scope}, _} -> {stop, reply_error(Req, {forbidden_scope, Scope})};
                        {ok, {error, csrf}} -> {stop, reply_error(Req, csrf_header_missing)}
                    end;
                {error, Reason} ->
                    {stop, reply_unauthorized(Req, Mode, Reason)}
            end
    end;
execute(Req, Env) ->
    {ok, Req, Env}.

auth_mode(Opts) when is_map(Opts) -> maps:get(auth, Opts, session);
auth_mode(_) -> session.

authenticate(api_key, Req) ->
    case bearer(Req) of
        undefined -> {error, missing_key};
        Key -> bosun_api_key:authenticate(Key)
    end;
authenticate(_, Req) ->
    case bearer(Req) of
        undefined ->
            case session_token(Req) of
                undefined -> {error, missing_session};
                Token -> bosun_session:lookup(Token)
            end;
        Key -> bosun_api_key:authenticate(Key)
    end.

bearer(Req) ->
    case cowboy_req:header(<<"authorization">>, Req) of
        undefined -> undefined;
        <<S:7/binary, Rest/binary>> ->
            case string:lowercase(S) of
                <<"bearer ">> ->
                    case bosun_util:trim(Rest) of
                        <<>> -> undefined;
                        Key -> Key
                    end;
                _ -> undefined
            end;
        _ -> undefined
    end.

session_token(Req) ->
    try cowboy_req:parse_cookies(Req) of
        Cookies ->
            case lists:keyfind(?COOKIE, 1, Cookies) of
                {_, V} when V =/= <<>> -> V;
                _ -> undefined
            end
    catch
        _:_ -> undefined
    end.

%% Bearer key 和 MCP 用同一套权限模型（读也要 read）；Cookie 会话主体没有 key scopes，不受限。
authorize_scope(Req, #{via := api_key}) ->
    Scope = required_scope(cowboy_req:method(Req), path_segments(Req)),
    case Scope =:= none orelse bosun_scope:has_scope(Scope) of
        true -> ok;
        false -> {error, Scope}
    end;
authorize_scope(_, _) -> ok.

path_segments(Req) ->
    binary:split(cowboy_req:path(Req), <<"/">>, [global]).

%% 与 MCP 的 authorize_tool 同一语义：读接口（GET / HEAD）要 `read'，`*' 或 scopes 未设置
%% 视为全部，write / manage 不隐含 read（0.1.6 起；以前读接口不查 scope，只有 write 的 key 也能读）。
%% `GET /auth/me' 相当于 MCP 的 whoami，始终可用；OPTIONS 不碰数据。
%% 没列出来的**非只读方法一律要 manage**（缺省拒绝）：以前缺省放行，`POST /keys/:id' 这种
%% 表里没有的路径被只读 key 拿来轮换别的 key。新加写接口忘了登记时，宁可拦错也不放错。
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"keys">>]) -> <<"manage">>;
required_scope(<<"DELETE">>, [_, <<"api">>, <<"v1">>, <<"keys">>, _]) -> <<"manage">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"keys">>, _, <<"rotate">>]) -> <<"manage">>;
required_scope(<<"PATCH">>,  [_, <<"api">>, <<"v1">>, <<"org">>]) -> <<"manage">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"users">>]) -> <<"manage">>;
required_scope(<<"PATCH">>,  [_, <<"api">>, <<"v1">>, <<"users">>, _]) -> <<"manage">>;
%% 成员 key 管理（admin）：看列表也要 manage——只读 key 不该拿来盘点别人的 key
required_scope(<<"GET">>,    [_, <<"api">>, <<"v1">>, <<"users">>, _, <<"keys">>]) -> <<"manage">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"projects">>]) -> <<"manage">>;
required_scope(<<"PATCH">>,  [_, <<"api">>, <<"v1">>, <<"projects">>, _]) -> <<"manage">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"projects">>, _, <<"tasks">>]) -> <<"write">>;
required_scope(<<"PATCH">>,  [_, <<"api">>, <<"v1">>, <<"tasks">>, _]) -> <<"write">>;
%% 批量设置任务归属算任务协作（同 PATCH 任务）；milestone 本身的增删改 / 状态走缺省 manage
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"projects">>, _, <<"tasks">>, <<"milestone">>]) -> <<"write">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"tasks">>, _, <<"transition">>]) -> <<"write">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"tasks">>, _, <<"links">>]) -> <<"write">>;
required_scope(<<"DELETE">>, [_, <<"api">>, <<"v1">>, <<"tasks">>, _, <<"links">>, _, _]) -> <<"write">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"tasks">>, _, <<"feedback">>]) -> <<"write">>;
required_scope(<<"PATCH">>,  [_, <<"api">>, <<"v1">>, <<"tasks">>, _, <<"feedback">>, _]) -> <<"write">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"filters">>]) -> <<"manage">>;
required_scope(<<"PATCH">>,  [_, <<"api">>, <<"v1">>, <<"filters">>, _]) -> <<"manage">>;
required_scope(<<"DELETE">>, [_, <<"api">>, <<"v1">>, <<"filters">>, _]) -> <<"manage">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"import">>]) -> <<"manage">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"auth">>, <<"password">>]) -> <<"manage">>;
required_scope(<<"POST">>,   [_, <<"api">>, <<"v1">>, <<"auth">>, <<"logout">>]) -> none;
required_scope(<<"GET">>,    [_, <<"api">>, <<"v1">>, <<"auth">>, <<"me">>]) -> none;
required_scope(<<"OPTIONS">>, _) -> none;
%% /mcp 的授权按工具做（bosun_mcp:authorize_tool/2：read / write / manage 各自对应工具）；
%% 这里再按 HTTP 方法缺省要 manage 的话，只读 / 读写 key 连 initialize 都过不去（0.1.6～0.1.7 的 bug）
required_scope(_, [_, <<"mcp">>]) -> none;
required_scope(Method, _) when Method =:= <<"GET">>; Method =:= <<"HEAD">> -> <<"read">>;
required_scope(_, _) -> <<"manage">>.

%% MCP 工具在会话进程里执行；把主体绑到那个进程，工具调用前从它取作用域。
%% 会话第一次绑定后就钉死在那把 key 上：别的 key 带同一个 session id → key_mismatch（403）。
%% 查无此会话交给 beamai_mcp 回 404（客户端重新 initialize）。
bind_mcp_session(Req, P) ->
    case cowboy_req:header(<<"mcp-session-id">>, Req) of
        undefined -> ok;
        Sid ->
            case beamai_mcp_session_registry:lookup(Sid) of
                {ok, Pid} -> bosun_identity:bind(Pid, P, Sid);
                {error, _} -> ok
            end
    end.

%% CSRF 纵深防御：Cookie 会话的写请求（非 GET / HEAD / OPTIONS）必须带 `X-Bosun-Request'
%% 头。跨站页面加不了自定义头（会触发 CORS 预检，而 /api 不回 CORS 头），SameSite=Lax
%% 挡不住同站（别的端口 / 子域）发起的请求，这个头能挡。前端 axios 统一加；Bearer key 不受影响。
csrf_check(api_key, _Req, _P) -> ok;
csrf_check(_Mode, Req, #{via := session}) ->
    case cowboy_req:method(Req) of
        M when M =:= <<"GET">>; M =:= <<"HEAD">>; M =:= <<"OPTIONS">> -> ok;
        _ ->
            case cowboy_req:header(<<"x-bosun-request">>, Req) of
                undefined -> {error, csrf};
                _ -> ok
            end
    end;
csrf_check(_, _, _) -> ok.

reply_unauthorized(Req, Mode, Reason) ->
    {Status, Body} = bosun_web_api:error_to_http(unauthorized),
    Headers0 = #{<<"content-type">> => <<"application/json; charset=utf-8">>},
    Headers = case Mode of
                  api_key -> Headers0#{<<"www-authenticate">> => <<"Bearer realm=\"bosun\"">>};
                  _ -> Headers0
              end,
    Msg = case Reason of
              missing_key -> <<"missing API key: send Authorization: Bearer <key> (create one on the Account page)">>;
              missing_session -> <<"not logged in">>;
              _ -> <<"invalid or expired credentials">>
          end,
    cowboy_req:reply(Status, Headers, bosun_json:encode(Body#{<<"message">> => Msg}), Req).

reply_error(Req, Reason) ->
    bosun_web_api:reply_error(Req, Reason).

%%====================================================================
%% 给 handler 用
%%====================================================================

-spec principal(cowboy_req:req()) -> bosun_scope:principal().
principal(Req) -> maps:get(bosun_principal, Req).

%% @doc 写操作的署名：主体的显示名，kind 人。REST 不再采信 body 里的 actor / author。
-spec actor_fields(cowboy_req:req()) -> #{actor := binary(), actor_kind := binary()}.
actor_fields(Req) ->
    #{name := Name} = principal(Req),
    #{actor => Name, actor_kind => <<"human">>}.

-spec cookie_name() -> binary().
cookie_name() -> ?COOKIE.

-spec set_session_cookie(binary(), cowboy_req:req()) -> cowboy_req:req().
set_session_cookie(Token, Req) ->
    cowboy_req:set_resp_cookie(?COOKIE, Token, Req, cookie_opts(bosun_session:ttl_seconds())).

-spec clear_session_cookie(cowboy_req:req()) -> cowboy_req:req().
clear_session_cookie(Req) ->
    cowboy_req:set_resp_cookie(?COOKIE, <<>>, Req, cookie_opts(0)).

cookie_opts(MaxAge) ->
    Secure = case os:getenv("BOSUN_COOKIE_SECURE") of
                 "true" -> true;
                 "1" -> true;
                 _ -> application:get_env(bosun_web, cookie_secure, false)
             end,
    #{http_only => true, same_site => lax, path => <<"/">>, max_age => MaxAge, secure => Secure}.
