%%%-------------------------------------------------------------------
%%% @doc 组织用户管理（admin）：GET/POST /api/v1/users · GET/PATCH /api/v1/users/:id
%%%      · 成员的 API key：GET /api/v1/users/:id/keys（列表，含已撤销）
%%%        · DELETE /api/v1/users/:id/keys（吊销全部有效 key）
%%%        · DELETE /api/v1/users/:id/keys/:kid（吊销一把）
%%% 吊销 / 停用后立即终止相关 MCP 会话（bosun_identity:drop_sessions/1），不等下一次请求才 401。
%%%-------------------------------------------------------------------
-module(bosun_web_users_h).

-export([init/2]).

-import(bosun_web_api, [reply/3, reply_result/3, reply_error/2, with_body/2, method_not_allowed/2]).

init(Req0, State) ->
    P = bosun_web_auth:principal(Req0),
    Mode = maps:get(mode, State, users),
    Req = handle(Mode, cowboy_req:method(Req0), cowboy_req:binding(id, Req0), P, Req0),
    {ok, Req, State}.

handle(users, <<"GET">>, undefined, #{org_id := OrgId}, Req) ->
    {ok, Us} = bosun_user:list(OrgId),
    reply(200, #{<<"users">> => Us}, Req);
handle(users, <<"POST">>, undefined, #{org_id := OrgId}, Req) ->
    with_body(Req, fun(Body, Req1) ->
        case bosun_user:create(OrgId, Body) of
            {ok, #{<<"name">> := Name, <<"id">> := Uid} = U} ->
                ok = bosun_actor:touch(Name, human, #{org_id => OrgId, user_id => Uid}),
                reply(201, U, Req1);
            E -> reply_result(201, E, Req1)
        end
    end);
handle(users, _, undefined, _, Req) ->
    method_not_allowed(Req, <<"GET, POST">>);
handle(users, <<"GET">>, Id, #{org_id := OrgId}, Req) ->
    reply_result(200, bosun_user:get_in_org(OrgId, Id), Req);
handle(users, <<"PATCH">>, Id, #{org_id := OrgId}, Req) ->
    with_body(Req, fun(Body, Req1) ->
        Res = bosun_user:update(OrgId, Id, Body),
        case Res of
            {ok, #{<<"status">> := <<"disabled">>}} -> _ = bosun_identity:drop_sessions({user, Id});
            _ -> ok
        end,
        reply_result(200, Res, Req1)
    end);
handle(users, _, _, _, Req) ->
    method_not_allowed(Req, <<"GET, PATCH">>);

handle(user_keys, <<"GET">>, Id, #{org_id := OrgId}, Req) ->
    case bosun_api_key:list_for_admin(OrgId, Id) of
        {ok, Ks} -> reply(200, #{<<"keys">> => Ks}, Req);
        {error, R} -> reply_error(Req, R)
    end;
handle(user_keys, <<"DELETE">>, Id, #{org_id := OrgId, user_id := AdminId}, Req) ->
    case bosun_api_key:admin_revoke_all(OrgId, AdminId, Id) of
        {ok, Ks} ->
            [bosun_identity:drop_sessions({key, Kid}) || #{<<"id">> := Kid} <- Ks],
            reply(200, #{<<"revoked">> => Ks}, Req);
        {error, R} -> reply_error(Req, R)
    end;
handle(user_keys, _, _, _, Req) ->
    method_not_allowed(Req, <<"GET, DELETE">>);
handle(user_key, <<"DELETE">>, Id, #{org_id := OrgId, user_id := AdminId}, Req) ->
    Kid = cowboy_req:binding(kid, Req),
    case bosun_api_key:admin_revoke(OrgId, AdminId, Id, Kid) of
        {ok, K} ->
            _ = bosun_identity:drop_sessions({key, Kid}),
            reply(200, K, Req);
        {error, R} -> reply_error(Req, R)
    end;
handle(user_key, _, _, _, Req) ->
    method_not_allowed(Req, <<"DELETE">>).
