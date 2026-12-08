:- use_module(library(plunit)).
:- use_module(library(http/thread_httpd)).
:- use_module(library(http/http_dispatch)).
:- use_module(library(http/http_json)).
:- use_module(library(http/http_header)).
:- use_module(library(base64)).

:- prolog_load_context(directory, TestDir),
   atomic_list_concat([TestDir, '/../prolog'], PrologDir),
   asserta(user:file_search_path(library, PrologDir)).

:- use_module(library(nodecode)).

:- dynamic
    mock_port/1,
    retry_429_hits/1,
    retry_503_hits/1,
    stream_events/1.

:- http_handler('/v1/models', handle_models, []).
:- http_handler('/v1/models/nodecode-cyber-v1', handle_single_model, []).
:- http_handler('/v1/usage', handle_usage, []).
:- http_handler('/v1/chat/completions', handle_chat, []).
:- http_handler('/v1/messages', handle_messages, []).
:- http_handler('/v1/responses', handle_responses, []).
:- http_handler('/v1/images/generations', handle_images, []).
:- http_handler('/api/v1/agent/balance', handle_balance, []).
:- http_handler('/api/v1/agent/coins', handle_coins, []).
:- http_handler('/err401/models', handle_401, []).
:- http_handler('/err402/models', handle_402, []).
:- http_handler('/err429/models', handle_429_then_ok, []).
:- http_handler('/err503/models', handle_503_then_ok, []).
:- http_handler('/redirect/models', handle_redirect, []).
:- http_handler('/mcp', handle_mcp, []).

handle_models(_Request) :-
    reply_json_dict(_{
        object: "list",
        data: [
            _{id: "nodecode-cyber-v1", kind: "chat"},
            _{id: "nodecode-decide-v1", kind: "chat"},
            _{id: "nodecode-image-v1", kind: "image"}
        ]
    }).

handle_single_model(_Request) :-
    reply_json_dict(_{id: "nodecode-cyber-v1", context_length: 1048576}).

handle_usage(Request) :-
    (   memberchk(authorization('Bearer sk-nc-test-secret-123'), Request)
    ->  reply_json_dict(_{balance_usd: 12.5, total_requests: 42})
    ;   reply_json_dict(_{error: _{message: "Invalid API key"}}, [status(401)])
    ).

handle_chat(Request) :-
    http_read_json_dict(Request, Body),
    (   get_dict(stream, Body, true)
    ->  format('Content-Type: text/event-stream~n~n'),
        format(': keepalive~n~n'),
        format('data: {"choices":[{"delta":{"reasoning_content":"check "}}]}~n~n'),
        format('data: {"choices":[{"delta":{"content":"Hello "}}]}~n~n'),
        format('data: {"choices":[{"delta":{"content":"Prolog"}}]}~n~n'),
        format('data: [DONE]~n~n')
    ;   get_dict(model, Body, Model),
        reply_json_dict(_{
            id: "chatcmpl-test",
            model: Model,
            choices: [
                _{
                    index: 0,
                    message: _{
                        role: "assistant",
                        content: "ok",
                        reasoning_content: "step-by-step"
                    }
                }
            ]
        })
    ).

handle_messages(Request) :-
    http_read_json_dict(Request, Body),
    (   memberchk(x_api_key('sk-nc-test-secret-123'), Request),
        memberchk(anthropic_version('2023-06-01'), Request),
        \+ memberchk(authorization(_), Request)
    ->  reply_json_dict(_{
            id: "msg_test",
            type: "message",
            model: Body.model,
            content: [_{type: "text", text: "anthropic-ok"}]
        })
    ;   reply_json_dict(_{error: _{message: "Bad Anthropic headers"}}, [status(401)])
    ).

handle_responses(Request) :-
    http_read_json_dict(Request, Body),
    reply_json_dict(_{
        id: "resp_test",
        model: Body.model,
        output_text: "responses-ok"
    }).

handle_images(Request) :-
    http_read_json_dict(Request, Body),
    base64_encoded('PNGDATA', B64Atom, [encoding(octet)]),
    atom_string(B64Atom, B64Str),
    reply_json_dict(_{
        model: Body.model,
        data: [_{b64_json: B64Str}]
    }).

handle_balance(Request) :-
    (   memberchk(authorization('Bearer sk-nc-test-secret-123'), Request)
    ->  reply_json_dict(_{balance_cents: 2500, currency: "usd"})
    ;   reply_json_dict(_{error: _{message: "Unauthorized"}}, [status(401)])
    ).

handle_coins(_Request) :-
    reply_json_dict(_{coins: [_{coin: "btc"}, _{coin: "usdc"}]}).

handle_401(_Request) :-
    reply_json_dict(
        _{error: _{message: "Bad token sk-nc-test-secret-123 in Authorization"}},
        [status(401)]
    ).

handle_402(_Request) :-
    reply_json_dict(
        _{error: _{message: "Insufficient credits", refill_url: "https://nodecode.ai/account/billing"}},
        [status(402)]
    ).

handle_429_then_ok(_Request) :-
    retract(retry_429_hits(N)),
    N1 is N + 1,
    assertz(retry_429_hits(N1)),
    (   N1 =:= 1
    ->  format('Status: 429 Too Many Requests~n'),
        format('Retry-After: 0~n'),
        format('Content-Type: application/json~n~n'),
        format('{"error":{"message":"Slow down"}}')
    ;   reply_json_dict(_{object: "list", data: [], attempts: N1})
    ).

handle_503_then_ok(_Request) :-
    retract(retry_503_hits(N)),
    N1 is N + 1,
    assertz(retry_503_hits(N1)),
    (   N1 =:= 1
    ->  reply_json_dict(_{error: _{message: "Temporary upstream outage"}}, [status(503)])
    ;   reply_json_dict(_{object: "list", data: [], attempts: N1})
    ).

handle_redirect(_Request) :-
    format('Status: 302 Found~n'),
    format('Location: https://evil.example/leak~n'),
    format('Content-Type: text/plain~n~n'),
    format('redirect').

handle_mcp(Request) :-
    http_read_json_dict(Request, Rpc),
    Method = Rpc.method,
    Id = Rpc.id,
    (   Method == "initialize"
    ->  format('Mcp-Session-Id: sess-prolog-42~n'),
        reply_json_dict(_{
            jsonrpc: "2.0",
            id: Id,
            result: _{
                protocolVersion: "2025-03-26",
                serverInfo: _{name: "nodecode-mock", version: "1.0.0"}
            }
        })
    ;   Method == "tools/list"
    ->  (   memberchk(mcp_session_id('sess-prolog-42'), Request)
        ->  reply_json_dict(_{
                jsonrpc: "2.0",
                id: Id,
                result: _{tools: [_{name: "cyber_chat"}, _{name: "decide"}]}
            })
        ;   reply_json_dict(_{
                jsonrpc: "2.0",
                id: Id,
                error: _{code: -32001, message: "Missing Mcp-Session-Id"}
            })
        )
    ;   Method == "tools/call"
    ->  (   Rpc.params.name == "sse_tool"
        ->  format('Content-Type: text/event-stream~n~n'),
            format('event: message~n'),
            format('data: {"jsonrpc":"2.0","id":~w,"result":{"content":[{"type":"text","text":"from-sse"}]}}~n~n', [Id])
        ;   Rpc.params.name == "fail_tool"
        ->  reply_json_dict(_{
                jsonrpc: "2.0",
                id: Id,
                error: _{code: -32602, message: "Invalid tool argument"}
            })
        ;   reply_json_dict(_{
                jsonrpc: "2.0",
                id: Id,
                result: _{content: [_{type: "text", text: "from-json"}]}
            })
        )
    ;   Method == "resources/list"
    ->  reply_json_dict(_{jsonrpc: "2.0", id: Id, result: _{resources: [_{uri: "nodecode://docs"}]}})
    ;   Method == "resources/read"
    ->  reply_json_dict(_{jsonrpc: "2.0", id: Id, result: _{contents: [_{uri: Rpc.params.uri, text: "doc-body"}]}})
    ;   Method == "ping"
    ->  reply_json_dict(_{jsonrpc: "2.0", id: Id, result: _{}})
    ).

start_mock_server :-
    http_server(http_dispatch, [port(Port)]),
    assertz(mock_port(Port)),
    assertz(retry_429_hits(0)),
    assertz(retry_503_hits(0)).

stop_mock_server :-
    (   retract(mock_port(Port))
    ->  http_stop_server(Port, [])
    ;   true
    ),
    retractall(retry_429_hits(_)),
    retractall(retry_503_hits(_)),
    retractall(stream_events(_)).

test_client(Client) :-
    mock_port(Port),
    format(atom(BaseUrl), 'http://127.0.0.1:~w/v1', [Port]),
    format(atom(SiteUrl), 'http://127.0.0.1:~w', [Port]),
    nodecode_client([
        api_key('sk-nc-test-secret-123'),
        base_url(BaseUrl),
        site_url(SiteUrl),
        max_retries(2),
        retry_base_delay(0.01)
    ], Client).

:- begin_tests(nodecode_unit).

test(https_enforced_non_loopback, [throws(error(nodecode_error(configuration, _), _))]) :-
    nodecode_validate_endpoint_url('http://api.nodecode.ai/v1', false).

test(https_allowed_loopback) :-
    nodecode_validate_endpoint_url('http://127.0.0.1:8080/v1', false),
    nodecode_validate_endpoint_url('http://localhost:8080/v1', false).

test(https_override_allowed) :-
    nodecode_validate_endpoint_url('http://api.example.internal/v1', true).

test(secret_redaction) :-
    nodecode_redact_secret("Auth failed for Bearer sk-nc-live-abc123XYZ with key mycustomkey", 'mycustomkey', Safe),
    \+ sub_string(Safe, _, _, _, "sk-nc-live-abc123XYZ"),
    \+ sub_string(Safe, _, _, _, "mycustomkey"),
    once(sub_string(Safe, _, _, _, "[REDACTED]")).

test(sse_parser_multiline_and_crlf) :-
    nodecode_parse_sse_string(": comment\r\nevent: update\r\nid: 7\r\ndata: line1\r\ndata: line2\r\n\r\ndata: [DONE]\n\n", Events),
    Events = [E1, E2],
    assertion(E1.event == "update"),
    assertion(E1.id == "7"),
    assertion(E1.data == "line1\nline2"),
    assertion(E2.data == "[DONE]").

:- end_tests(nodecode_unit).

:- begin_tests(nodecode_http, [setup(start_mock_server), cleanup(stop_mock_server)]).

test(list_and_get_models) :-
    test_client(Client),
    nodecode_list_models(Client, List),
    length(List.data, 3),
    nodecode_get_model(Client, 'nodecode-cyber-v1', Model),
    assertion(Model.context_length =:= 1048576).

test(usage_requires_and_sends_key) :-
    test_client(Client),
    nodecode_usage(Client, Usage),
    assertion(Usage.total_requests =:= 42),
    mock_port(Port),
    format(atom(BaseUrl), 'http://127.0.0.1:~w/v1', [Port]),
    nodecode_client([api_key(none), base_url(BaseUrl)], NoKeyClient),
    catch(
        ( nodecode_usage(NoKeyClient, _), fail ),
        error(nodecode_error(configuration, _), _),
        true
    ).

test(chat_and_extraction) :-
    test_client(Client),
    nodecode_chat(Client, 'hello', [system('be brief')], Resp),
    assertion(Resp.model == "nodecode-cyber-v1"),
    nodecode_first_content(Resp, Content),
    nodecode_first_reasoning(Resp, Reasoning),
    assertion(Content == "ok"),
    assertion(Reasoning == "step-by-step").

test(chat_streaming_sse) :-
    test_client(Client),
    retractall(user:stream_events(_)),
    assertz(user:stream_events([])),
    nodecode_chat_completion_stream(
        Client,
        _{messages: [_{role: "user", content: "hi"}]},
        user:collect_chunk,
        []
    ),
    user:stream_events(RevChunks),
    reverse(RevChunks, Chunks),
    length(Chunks, 3),
    Chunks = [C1, C2, C3],
    nodecode_delta_reasoning(C1, R1),
    nodecode_delta_content(C2, T2),
    nodecode_delta_content(C3, T3),
    assertion(R1 == "check "),
    assertion(T2 == "Hello "),
    assertion(T3 == "Prolog").

test(decide_helper) :-
    test_client(Client),
    nodecode_decide(Client, 'is this safe?', [choices(["yes", "no"])], Resp),
    assertion(Resp.model == "nodecode-decide-v1").

test(anthropic_messages_headers) :-
    test_client(Client),
    nodecode_anthropic_messages(
        Client,
        _{max_tokens: 64, messages: [_{role: "user", content: "hi"}]},
        Resp
    ),
    assertion(Resp.id == "msg_test").

test(responses_endpoint) :-
    test_client(Client),
    nodecode_responses(Client, _{input: "ping"}, Resp),
    assertion(Resp.output_text == "responses-ok").

test(image_generation_and_decode) :-
    test_client(Client),
    nodecode_generate_image(Client, 'a yellow axolotl', Resp),
    assertion(Resp.model == "nodecode-image-v1"),
    nodecode_decode_image_bytes(Resp, Bytes),
    atom_codes('PNGDATA', Expected),
    assertion(Bytes == Expected).

test(agent_balance_and_coins) :-
    test_client(Client),
    nodecode_agent_balance(Client, Bal),
    assertion(Bal.balance_cents =:= 2500),
    nodecode_list_crypto_coins(Client, Coins),
    length(Coins.coins, 2).

test(error_401_redacts_secret) :-
    mock_port(Port),
    format(atom(BaseUrl), 'http://127.0.0.1:~w/err401', [Port]),
    nodecode_client([api_key('sk-nc-test-secret-123'), base_url(BaseUrl), max_retries(0)], Client),
    catch(
        ( nodecode_list_models(Client, _), fail ),
        error(nodecode_error(authentication, Info), _),
        (
            assertion(Info.status =:= 401),
            assertion(\+ sub_string(Info.message, _, _, _, "sk-nc-test-secret-123")),
            assertion(once(sub_string(Info.message, _, _, _, "[REDACTED]")))
        )
    ).

test(error_402_extracts_refill_url) :-
    mock_port(Port),
    format(atom(BaseUrl), 'http://127.0.0.1:~w/err402', [Port]),
    nodecode_client([api_key('sk-nc-test-secret-123'), base_url(BaseUrl), max_retries(0)], Client),
    catch(
        ( nodecode_list_models(Client, _), fail ),
        error(nodecode_error(insufficient_balance, Info), _),
        (
            assertion(Info.status =:= 402),
            assertion(Info.refill_url == "https://nodecode.ai/account/billing")
        )
    ).

test(retry_on_429_recovers) :-
    mock_port(Port),
    format(atom(BaseUrl), 'http://127.0.0.1:~w/err429', [Port]),
    nodecode_client([api_key('sk-nc-test-secret-123'), base_url(BaseUrl), max_retries(2), retry_base_delay(0.01)], Client),
    nodecode_list_models(Client, Resp),
    assertion(Resp.attempts =:= 2).

test(retry_on_503_recovers) :-
    mock_port(Port),
    format(atom(BaseUrl), 'http://127.0.0.1:~w/err503', [Port]),
    nodecode_client([api_key('sk-nc-test-secret-123'), base_url(BaseUrl), max_retries(2), retry_base_delay(0.01)], Client),
    nodecode_list_models(Client, Resp),
    assertion(Resp.attempts =:= 2).

test(redirect_refused) :-
    mock_port(Port),
    format(atom(BaseUrl), 'http://127.0.0.1:~w/redirect', [Port]),
    nodecode_client([api_key('sk-nc-test-secret-123'), base_url(BaseUrl), max_retries(0)], Client),
    catch(
        ( nodecode_list_models(Client, _), fail ),
        error(nodecode_error(transport, Info), _),
        assertion(once(sub_string(Info.message, _, _, _, "redirect")))
    ).

test(mcp_full_lifecycle_json_and_sse) :-
    mock_port(Port),
    format(atom(McpUrl), 'http://127.0.0.1:~w/mcp', [Port]),
    nodecode_mcp_client([endpoint(McpUrl), max_retries(0)], Mcp0),
    nodecode_mcp_initialize(Mcp0, InitRes, Mcp1),
    assertion(InitRes.serverInfo.name == "nodecode-mock"),
    nodecode_mcp_session_id(Mcp1, Sid),
    assertion(Sid == 'sess-prolog-42'),
    nodecode_mcp_list_tools(Mcp1, ToolsRes, Mcp2),
    length(ToolsRes.tools, 2),
    nodecode_mcp_call_tool(Mcp2, "json_tool", _{}, JsonRes, Mcp3),
    assertion(JsonRes.content = [_{text: "from-json", type: "text"}]),
    nodecode_mcp_call_tool(Mcp3, "sse_tool", _{}, SseRes, Mcp4),
    assertion(SseRes.content = [_{text: "from-sse", type: "text"}]),
    nodecode_mcp_list_resources(Mcp4, ResList, Mcp5),
    length(ResList.resources, 1),
    nodecode_mcp_read_resource(Mcp5, "nodecode://docs", ReadRes, Mcp6),
    assertion(ReadRes.contents = [_{text: "doc-body", uri: "nodecode://docs"}]),
    nodecode_mcp_ping(Mcp6, PingRes, Mcp7),
    assertion((is_dict(PingRes), dict_pairs(PingRes, _, []))),
    catch(
        ( nodecode_mcp_call_tool(Mcp7, "fail_tool", _{}, _, _), fail ),
        error(nodecode_error(mcp, ErrInfo), _),
        assertion(ErrInfo.code =:= -32602)
    ).

:- end_tests(nodecode_http).

collect_chunk(Chunk) :-
    retract(stream_events(Existing)),
    assertz(stream_events([Chunk|Existing])).
