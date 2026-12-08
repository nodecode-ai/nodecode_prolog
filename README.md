# nodecode_prolog

Zero-dependency SWI-Prolog SDK for the [Nodecode](https://nodecode.ai/) inference API and Streamable HTTP MCP endpoint. Built for [Cyber v1](https://nodecode.ai/cyber) (`nodecode-cyber-v1`), Decide v1 (`nodecode-decide-v1`), and Image v1 (`nodecode-image-v1`).

Operated by Foresight Labs (based in the EU) with architectural [Zero Data Retention](https://nodecode.ai/zero-data-retention).

## Features

- **Zero external packs:** Uses SWI-Prolog standard libraries (`library(http/http_open)`, `library(http/http_ssl_plugin)`, `library(http/json)`, `library(base64)`, `library(uri)`) only.
- **OpenAI-compatible chat and live SSE streaming:** `nodecode_chat/3`, `nodecode_chat_completion/3`, and `nodecode_chat_completion_stream/4` with reasoning extraction (`nodecode_first_reasoning/2`, `nodecode_delta_reasoning/2`).
- **Anthropic Messages and OpenAI Responses:** `nodecode_anthropic_messages/3` (`x-api-key` and `anthropic-version: 2023-06-01`) and `nodecode_responses/3`.
- **Models, usage, routing, images, and balance:** `nodecode_list_models/2`, `nodecode_get_model/3`, `nodecode_usage/2`, `nodecode_decide/3`, `nodecode_generate_image/3`, `nodecode_decode_image_bytes/2`, `nodecode_agent_balance/2`, and `nodecode_list_crypto_coins/2`.
- **Streamable HTTP MCP client:** JSON-RPC 2.0 over https://nodecode.ai/mcp with functional `Mcp-Session-Id` threading and both `application/json` and `text/event-stream` response decoding.
- **Security defaults:** Enforces HTTPS on non-loopback hosts, disables automatic HTTP redirects (`max_redirect(0)`) to protect credentials, redacts API keys from error messages, and performs zero prompt logging.
- **Typed errors and retries:** Structured `error(nodecode_error(Kind, Info), _)` terms for `authentication` (401), `insufficient_balance` (402 with `refill_url`), `rate_limit` (429), `server` (5xx), and `mcp`, with exponential backoff retries on 429 and 5xx.

## Installation

Install directly from the SWI-Prolog pack registry:

```sh
swipl pack install nodecode_prolog
```

Or inside the SWI-Prolog toplevel:

```prolog
?- pack_install(nodecode_prolog).
```

Requires SWI-Prolog 9.0.0 or newer.

## Quickstart

Create an API key (`sk-nc-...`) at [nodecode.ai/account/keys](https://nodecode.ai/account/keys) and export `NODECODE_API_KEY`:

```prolog
:- use_module(library(nodecode)).

run :-
    nodecode_client(Client),
    nodecode_chat(Client, 'Explain HTTP 402 in one sentence.', Reply),
    writeln(Reply).
```

## Streaming with Cyber v1

```prolog
:- use_module(library(nodecode)).

print_chunk(Chunk) :-
    (   nodecode_delta_content(Chunk, Text)
    ->  write(Text), flush_output
    ;   true
    ).

stream_demo :-
    nodecode_client(Client),
    Payload = _{
        model: "nodecode-cyber-v1",
        messages: [_{role: "user", content: "List three HTTP security headers."}]
    },
    nodecode_chat_completion_stream(Client, Payload, print_chunk, []),
    nl.
```

## Decide v1 Classification

```prolog
:- use_module(library(nodecode)).

classify(Label) :-
    nodecode_client(Client),
    nodecode_decide(
        Client,
        'Classify this log event.',
        [choices(["benign", "suspicious", "malicious"])],
        Resp
    ),
    nodecode_first_content(Resp, Label).
```

## Anthropic Messages, Responses, and Image v1

```prolog
:- use_module(library(nodecode)).

other_endpoints :-
    nodecode_client(Client),
    nodecode_anthropic_messages(
        Client,
        _{ model: "nodecode-cyber-v1",
           max_tokens: 256,
           messages: [_{role: "user", content: "Explain TLS 1.3 handshake."}]
         },
        AnthropicResp
    ),
    writeln(AnthropicResp),

    nodecode_responses(
        Client,
        _{ model: "nodecode-cyber-v1",
           input: "Summarize DNSSEC in one line."
         },
        ResponsesResp
    ),
    writeln(ResponsesResp),

    nodecode_generate_image(Client, 'Minimal geometric radar icon on white background', ImgResp),
    nodecode_decode_image_bytes(ImgResp, Bytes),
    length(Bytes, ByteCount),
    format('Decoded ~w bytes~n', [ByteCount]).
```

## Streamable HTTP MCP Client

```prolog
:- use_module(library(nodecode)).

mcp_demo :-
    nodecode_mcp_client(Mcp0),
    nodecode_mcp_initialize(Mcp0, InitResult, Mcp1),
    format('Server: ~s~n', [InitResult.serverInfo.name]),
    nodecode_mcp_list_tools(Mcp1, ToolsResult, _Mcp2),
    length(ToolsResult.tools, Count),
    format('Tools: ~w~n', [Count]).
```

## Documentation

- [Nodecode home](https://nodecode.ai/)
- [Cyber v1 documentation](https://nodecode.ai/docs/cyber)
- [Model catalog](https://nodecode.ai/docs/models)
- [Pricing](https://nodecode.ai/docs/pricing)
- [Zero Data Retention architecture](https://nodecode.ai/zero-data-retention)
- [Source repository](https://github.com/nodecode-ai/nodecode_prolog)

## Testing

```sh
swipl -q -g "consult('test/test_nodecode.pl'), run_tests, halt"
```

## License

MIT - Copyright (c) 2026 Foresight Labs.
