%%%-------------------------------------------------------------------
%%% @doc MCP 会话身份。
%%%
%%% beamai_mcp 每个会话一个 `beamai_mcp_server' 进程，tool handler 就在该进程里
%%% 执行，所以 `self()' 就是会话标识。身份存在 ETS（`session pid → identity'），
%%% 由本 gen_server 持有并 monitor 会话进程，会话退出即清。
%%%
%%% 身份来源：`identify' 工具显式设置 > 自动名 `agent-<会话短id>'（首次用到时生成并
%%% 记住，同一会话内稳定）。不强制 identify——自动名已经保证多个 worktree 互不混淆，
%%% 只是可读性差，workflow 文档催 Agent 一开始就 identify。
%%%
%%% 会话与 key 绑死：第一次 `bind/3' 记下 key_id 与 mcp-session-id，之后换别的 key（或换成
%%% 别的用户）带同一个 session id 一律 `key_mismatch'，不改写主体。key 被撤销 / 轮换、用户被
%%% 停用时 web 层调 `drop_sessions/1' 主动终止相关会话（顺带关掉 SSE 推送流）。
%%%-------------------------------------------------------------------
-module(bosun_identity).
-behaviour(gen_server).

-export([start_link/0, identify/1, bind/2, bind/3, drop_sessions/1, current/0, current/1, lookup/1, to_map/1, principal/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(TAB, bosun_identity).

%% user：这个会话用的 API key 的主人（bosun_web_auth 每个请求绑一次），决定数据作用域
-type identity() :: #{name := binary(), kind := human | agent,
                      project => binary() | undefined, worktree => binary() | undefined,
                      explicit := boolean(), user => bosun_scope:principal() | undefined,
                      session_id => binary() | undefined}.
-export_type([identity/0]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

%% @doc 显式设置当前会话（调用进程）的身份；同时登记进 actor 表。
-spec identify(map()) -> {ok, identity()} | {error, term()}.
identify(Args) ->
    case bosun_util:get_bin(<<"name">>, Args, <<>>) of
        <<>> -> {error, {invalid, name, <<"must not be empty">>}};
        Name ->
            Kind = case bosun_actor:parse_kind(maps:get(<<"kind">>, Args, <<"agent">>)) of
                       undefined -> agent;
                       K -> K
                   end,
            Project = case bosun_util:get_opt_bin(<<"project">>, Args) of
                          undefined -> undefined;
                          <<>> -> undefined;
                          P -> bosun_id:normalize_key(P)
                      end,
            Worktree = case bosun_util:get_opt_bin(<<"worktree">>, Args) of
                           <<>> -> undefined;
                           W -> W
                       end,
            User = case lookup(self()) of
                       {ok, #{user := U}} -> U;
                       _ -> undefined
                   end,
            case impersonates(Name, User) of
                true ->
                    {error, {invalid, name, <<"is the display name of another user in this organization; pick a name like <project>/<worktree>">>}};
                false ->
                    Id = #{name => Name, kind => Kind, project => Project, worktree => Worktree, explicit => true, user => User},
                    ok = gen_server:call(?MODULE, {set, self(), Id}),
                    ok = bosun_scope:with(User, fun() ->
                        bosun_actor:touch(Name, Kind, #{project => Project, worktree => Worktree})
                    end),
                    {ok, Id}
            end
    end.

%% 署名就是身份（只有原作者能修订 feedback、自验收看 assignee）：绑定了 API key 的会话不能
%% 自称组织里**别的用户**的显示名。自己的名字、任意 Agent 名照旧。
impersonates(Name, #{org_id := OrgId, user_id := UserId}) ->
    bosun_user:name_taken_by_other(OrgId, Name, UserId);
impersonates(_Name, _NoPrincipal) ->
    false.

%% @doc 把主体（API key 的主人）绑到会话进程；identify 过的名字保留。
-spec bind(pid(), bosun_scope:principal()) -> ok | {error, key_mismatch}.
bind(Pid, P) -> bind(Pid, P, undefined).

%% @doc 同 bind/2，并记下 mcp-session-id（drop_sessions 靠它终止会话）。
%% 会话已绑过别的 key / 别的用户 → `{error, key_mismatch}'，原绑定不动。
-spec bind(pid(), bosun_scope:principal(), binary() | undefined) -> ok | {error, key_mismatch}.
bind(Pid, P, Sid) ->
    case lookup(Pid) of
        {ok, #{user := #{} = Old} = Existing} ->
            case same_credential(Old, P) of
                true -> gen_server:call(?MODULE, {set, Pid, with_sid(Existing#{user => P}, Sid)});
                false -> {error, key_mismatch}
            end;
        {ok, Existing} ->
            gen_server:call(?MODULE, {set, Pid, with_sid(Existing#{user => P}, Sid)});
        error ->
            gen_server:call(?MODULE, {set, Pid, with_sid((auto_identity(Pid))#{user => P}, Sid)})
    end.

same_credential(#{user_id := U} = Old, #{user_id := U} = New) ->
    maps:get(key_id, Old, undefined) =:= maps:get(key_id, New, undefined);
same_credential(_, _) -> false.

with_sid(Id, undefined) -> Id;
with_sid(Id, Sid) -> Id#{session_id => Sid}.

%% @doc 终止匹配的 MCP 会话：`{key, KeyId}'（撤销 / 轮换）或 `{user, UserId}'（停用）。
%% 返回终止了几个。会话进程退出后本表的 'DOWN' 会清掉条目。
-spec drop_sessions({key, binary()} | {user, binary()}) -> non_neg_integer().
drop_sessions(Match) ->
    Entries = try ets:tab2list(?TAB) catch error:badarg -> [] end,
    Hits = [{Pid, maps:get(session_id, Id, undefined)}
            || {Pid, #{user := #{} = U} = Id} <- Entries, matches(Match, U)],
    lists:foreach(fun({Pid, Sid}) -> stop_session(Pid, Sid) end, Hits),
    length(Hits).

matches({key, Kid}, #{key_id := Kid}) -> true;
matches({user, Uid}, #{user_id := Uid}) -> true;
matches(_, _) -> false.

%% 有 session id 走 registry（同时停 SSE 流、摘登记）；没有就直接停会话进程
stop_session(Pid, Sid) when is_binary(Sid) ->
    case catch beamai_mcp_session_registry:delete(Sid) of
        ok -> ok;
        _ -> stop_session(Pid, undefined)
    end;
stop_session(Pid, _) ->
    exit(Pid, kill),
    ok.

%% @doc 当前会话绑定的主体（没有 = 系统作用域，只在纯领域测试里出现）。
-spec principal() -> bosun_scope:principal() | undefined.
principal() ->
    case lookup(self()) of
        {ok, #{user := U}} -> U;
        _ -> undefined
    end.

%% @doc 当前会话身份；没有显式身份时生成并记住一个自动名。
-spec current() -> identity().
current() -> current(self()).

-spec current(pid()) -> identity().
current(Pid) ->
    case lookup(Pid) of
        {ok, Id} -> Id;
        error ->
            Id = auto_identity(Pid),
            %% 表可能还没起来（纯领域测试直接调 handler）：那就每次现算，名字仍然稳定
            catch gen_server:call(?MODULE, {set, Pid, Id}),
            Id
    end.

auto_identity(Pid) ->
    #{name => auto_name(Pid), kind => agent, project => undefined, worktree => undefined,
      explicit => false, user => undefined}.

-spec lookup(pid()) -> {ok, identity()} | error.
lookup(Pid) ->
    try ets:lookup(?TAB, Pid) of
        [{_, Id}] -> {ok, Id};
        [] -> error
    catch
        error:badarg -> error
    end.

%% 由 pid 派生的稳定短名：同一会话内不变，不同会话几乎不会撞
auto_name(Pid) ->
    Hash = erlang:phash2(Pid, 16#FFFFFF),
    <<"agent-", (list_to_binary(io_lib:format("~6.16.0b", [Hash])))/binary>>.

-spec to_map(identity()) -> map().
to_map(#{name := N, kind := K, explicit := E} = Id) ->
    User = case maps:get(user, Id, undefined) of
               undefined -> undefined;
               #{user_id := Uid, org_id := Org, name := UName, email := Email} ->
                   #{<<"id">> => Uid, <<"name">> => UName, <<"email">> => Email, <<"org_id">> => Org}
           end,
    #{<<"name">> => N, <<"kind">> => atom_to_binary(K, utf8),
      <<"project">> => maps:get(project, Id, undefined),
      <<"worktree">> => maps:get(worktree, Id, undefined),
      <<"identified">> => E,
      <<"user">> => User}.

%%====================================================================

init([]) ->
    ?TAB = ets:new(?TAB, [named_table, set, protected, {read_concurrency, true}]),
    {ok, #{}}.

handle_call({set, Pid, Id}, _From, Monitors) ->
    ets:insert(?TAB, {Pid, Id}),
    Monitors1 = case maps:is_key(Pid, Monitors) of
                    true -> Monitors;
                    false -> Monitors#{Pid => erlang:monitor(process, Pid)}
                end,
    {reply, ok, Monitors1};
handle_call(_, _From, St) ->
    {reply, {error, unknown_call}, St}.

handle_cast(_, St) -> {noreply, St}.

handle_info({'DOWN', _Ref, process, Pid, _}, Monitors) ->
    ets:delete(?TAB, Pid),
    {noreply, maps:remove(Pid, Monitors)};
handle_info(_, St) -> {noreply, St}.
