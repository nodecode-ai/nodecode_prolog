:- module(nodecode_mcp,
          [ nodecode_default_mcp_url/1,
            nodecode_default_mcp_protocol_version/1,
            nodecode_mcp_client/1,
            nodecode_mcp_client/2,
            nodecode_mcp_session_id/2,
            nodecode_mcp_initialize/3,
            nodecode_mcp_initialize/4,
            nodecode_mcp_list_tools/3,
            nodecode_mcp_call_tool/5,
            nodecode_mcp_list_resources/3,
            nodecode_mcp_read_resource/4,
            nodecode_mcp_ping/3,
            nodecode_mcp_rpc/5
          ]).

/** <module> Streamable HTTP Model Context Protocol (MCP) JSON-RPC 2.0 client

Connects to `https://nodecode.ai/mcp` (or any Streamable HTTP MCP
endpoint), threads `Mcp-Session-Id` functionally across calls, and
decodes both `application/json` and `text/event-stream` responses.
*/

:- use_module(library(option)).
:- use_module(library(http/json)).
:- use_module(client, [nodecode_sdk_version/1]).
:- use_module(errors).
:- use_module(sse).
:- use_module(transport).

nodecode_default_mcp_url('https://nodecode.ai/mcp').
nodecode_default_mcp_protocol_version('2025-03-26').

%!  nodecode_mcp_client(-McpClient:dict) is det.
%!  nodecode_mcp_client(+Options:list, -McpClient:dict) is det.
%
%   Constructs a Streamable HTTP MCP client dict. Supported options:
%
%     * endpoint(+Url) - MCP URL (default `https://nodecode.ai/mcp`).
%     * api_key(+Key) - Optional Bearer API key.
%     * protocol_version(+Ver) - MCP protocol version (default `2025-03-26`).
%     * timeout(+Seconds) - Request timeout (default `60`).
%     * max_retries(+Count) - Retries on 429/5xx (default `2`).
%     * retry_base_delay(+Seconds) - Base backoff delay (default `0.5`).
%     * user_agent(+UA) - Custom User-Agent header.
%     * allow_insecure_http(+Bool) - Allow `http://` on non-loopback hosts (default `false`).

nodecode_mcp_client(Client) :-
    nodecode_mcp_client([], Client).

nodecode_mcp_client(Options, Client) :-
    nodecode_default_mcp_url(DefUrl),
    nodecode_default_mcp_protocol_version(DefProto),
    nodecode_sdk_version(Ver),
    format(atom(DefUA), 'nodecode-prolog/~w', [Ver]),
    option(endpoint(Url0), Options, DefUrl),
    option(api_key(ApiKey0), Options, none),
    option(protocol_version(Proto), Options, DefProto),
    option(timeout(Timeout), Options, 60),
    option(max_retries(MaxRetries), Options, 2),
    option(retry_base_delay(RetryDelay), Options, 0.5),
    option(user_agent(UA), Options, DefUA),
    option(allow_insecure_http(AllowInsecure), Options, false),
    normalize_key(ApiKey0, ApiKey),
    ( atom(Url0) -> Endpoint = Url0 ; atom_string(Endpoint, Url0) ),
    nodecode_validate_endpoint_url(Endpoint, AllowInsecure),
    Client = nodecode_mcp_client{
        endpoint: Endpoint,
        api_key: ApiKey,
        protocol_version: Proto,
        session_id: none,
        next_id: 1,
        timeout: Timeout,
        max_retries: MaxRetries,
        retry_base_delay: RetryDelay,
        user_agent: UA,
        allow_insecure_http: AllowInsecure
    }.

normalize_key(none, none) :- !.
normalize_key('', none) :- !.
normalize_key("", none) :- !.
normalize_key(K, KA) :-
    ( atom(K) -> KA = K ; atom_string(KA, K) ).

%!  nodecode_mcp_session_id(+McpClient:dict, -SessionId:atom) is semidet.
%
%   Unifies SessionId with the active `Mcp-Session-Id` assigned by the
%   server, if one has been negotiated.

nodecode_mcp_session_id(Client, SessionId) :-
    SessionId = Client.session_id,
    SessionId \== none.

%!  nodecode_mcp_initialize(+Mcp0, -Result, -Mcp1) is det.
%!  nodecode_mcp_initialize(+Mcp0, +Options, -Result, -Mcp1) is det.
%
%   Performs the MCP `initialize` handshake and returns the updated
%   client carrying any server-issued `Mcp-Session-Id`.

nodecode_mcp_initialize(Mcp0, Result, Mcp1) :-
    nodecode_mcp_initialize(Mcp0, [], Result, Mcp1).

nodecode_mcp_initialize(Mcp0, Options, Result, Mcp1) :-
    nodecode_sdk_version(Ver),
    option(client_name(ClientName), Options, "nodecode-prolog"),
    option(client_version(ClientVer), Options, Ver),
    option(protocol_version(Proto), Options, Mcp0.protocol_version),
    to_string(ClientName, NameStr),
    to_string(ClientVer, VerStr),
    to_string(Proto, ProtoStr),
    Params = _{
        protocolVersion: ProtoStr,
        capabilities: _{},
        clientInfo: _{name: NameStr, version: VerStr}
    },
    nodecode_mcp_rpc(Mcp0, "initialize", Params, Result, Mcp1).

%!  nodecode_mcp_list_tools(+Mcp0, -Result, -Mcp1) is det.
%
%   Lists available MCP tools (`tools/list`).

nodecode_mcp_list_tools(Mcp0, Result, Mcp1) :-
    nodecode_mcp_rpc(Mcp0, "tools/list", _{}, Result, Mcp1).

%!  nodecode_mcp_call_tool(+Mcp0, +ToolName, +Arguments:dict, -Result, -Mcp1) is det.
%
%   Invokes a named MCP tool (`tools/call`).

nodecode_mcp_call_tool(Mcp0, ToolName, Arguments, Result, Mcp1) :-
    to_string(ToolName, NameStr),
    ( is_dict(Arguments) -> ArgsDict = Arguments ; ArgsDict = _{} ),
    nodecode_mcp_rpc(Mcp0, "tools/call", _{name: NameStr, arguments: ArgsDict}, Result, Mcp1).

%!  nodecode_mcp_list_resources(+Mcp0, -Result, -Mcp1) is det.
%
%   Lists readable MCP resources (`resources/list`).

nodecode_mcp_list_resources(Mcp0, Result, Mcp1) :-
    nodecode_mcp_rpc(Mcp0, "resources/list", _{}, Result, Mcp1).

%!  nodecode_mcp_read_resource(+Mcp0, +Uri, -Result, -Mcp1) is det.
%
%   Reads an MCP resource by URI (`resources/read`).

nodecode_mcp_read_resource(Mcp0, Uri, Result, Mcp1) :-
    to_string(Uri, UriStr),
    nodecode_mcp_rpc(Mcp0, "resources/read", _{uri: UriStr}, Result, Mcp1).

%!  nodecode_mcp_ping(+Mcp0, -Result, -Mcp1) is det.
%
%   Sends an MCP liveness check (`ping`).

nodecode_mcp_ping(Mcp0, Result, Mcp1) :-
    nodecode_mcp_rpc(Mcp0, "ping", _{}, Result, Mcp1).

%!  nodecode_mcp_rpc(+Mcp0, +Method, +Params:dict, -Result, -Mcp1) is det.
%
%   Sends a raw JSON-RPC 2.0 request to the configured MCP endpoint,
%   updates `Mcp-Session-Id` when returned, decodes JSON or SSE
%   responses, and returns the `result` payload.

nodecode_mcp_rpc(Mcp0, Method, Params, Result, Mcp1) :-
    ReqId = Mcp0.next_id,
    NextId is ReqId + 1,
    to_string(Method, MethodStr),
    Envelope = _{
        jsonrpc: "2.0",
        id: ReqId,
        method: MethodStr,
        params: Params
    },
    mcp_headers(Mcp0, Headers),
    nodecode_http_request(post, Mcp0.endpoint, Headers, json(Envelope), Mcp0, Resp),
    update_session(Mcp0, Resp.mcp_session_id, NextId, Mcp1),
    decode_mcp_envelope(Resp.content_type, Resp.body, ReqId, Msg),
    extract_rpc_result(Msg, Mcp0.api_key, Result).

mcp_headers(Mcp, Headers) :-
    Base = [ 'Accept'='application/json, text/event-stream',
             'MCP-Protocol-Version'=Mcp.protocol_version
           ],
    (   Mcp.session_id \== none
    ->  H1 = ['Mcp-Session-Id'=Mcp.session_id|Base]
    ;   H1 = Base
    ),
    (   Mcp.api_key \== none
    ->  format(atom(Bearer), 'Bearer ~w', [Mcp.api_key]),
        Headers = ['Authorization'=Bearer|H1]
    ;   Headers = H1
    ).

update_session(Mcp0, NewSid, NextId, Mcp1) :-
    (   nonvar(NewSid),
        NewSid \== '',
        NewSid \== ""
    ->  ( atom(NewSid) -> SidAtom = NewSid ; atom_string(SidAtom, NewSid) ),
        Mcp1 = Mcp0.put(_{session_id: SidAtom, next_id: NextId})
    ;   Mcp1 = Mcp0.put(next_id, NextId)
    ).

decode_mcp_envelope(ContentType, Body, ReqId, Msg) :-
    (   nonvar(ContentType),
        to_string(ContentType, CTStr),
        string_lower(CTStr, LowerCT),
        sub_string(LowerCT, _, _, _, "text/event-stream")
    ->  nodecode_parse_sse_string(Body, Events),
        find_sse_jsonrpc(Events, ReqId, Msg)
    ;   catch(
            atom_json_dict(Body, Msg, [as(string)]),
            _,
            nodecode_throw_error(mcp, _{message: "Failed to parse JSON-RPC response"})
        )
    ).

find_sse_jsonrpc(Events, ReqId, Msg) :-
    findall(D, (
        member(Ev, Events),
        Data = Ev.data,
        Data \== "",
        Data \== "[DONE]",
        catch(atom_json_dict(Data, D, [as(string)]), _, fail)
    ), Dicts),
    (   member(D, Dicts),
        get_dict(id, D, ReqId)
    ->  Msg = D
    ;   last(Dicts, Msg)
    ->  true
    ;   nodecode_throw_error(mcp, _{message: "Empty SSE stream from MCP server"})
    ).

extract_rpc_result(Msg, ApiKey, Result) :-
    (   get_dict(error, Msg, ErrObj),
        ErrObj \== null
    ->  (   is_dict(ErrObj), get_dict(code, ErrObj, Code) -> true ; Code = -32603 ),
        (   is_dict(ErrObj), get_dict(message, ErrObj, RawMsg)
        ->  to_string(RawMsg, RawStr)
        ;   format(string(RawStr), '~w', [ErrObj])
        ),
        nodecode_redact_secret(RawStr, ApiKey, SafeMsg),
        nodecode_throw_error(mcp, _{code: Code, message: SafeMsg})
    ;   get_dict(result, Msg, Result)
    ->  true
    ;   Result = Msg
    ).

to_string(V, S) :-
    ( string(V) -> S = V ; atom(V) -> atom_string(V, S) ; format(string(S), '~w', [V]) ).
