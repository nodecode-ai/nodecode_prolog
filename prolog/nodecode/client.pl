:- module(nodecode_client,
          [ nodecode_sdk_version/1,
            nodecode_default_base_url/1,
            nodecode_default_site_url/1,
            nodecode_default_model/1,
            nodecode_default_decide_model/1,
            nodecode_default_image_model/1,
            nodecode_default_anthropic_version/1,
            nodecode_client/1,
            nodecode_client/2,
            nodecode_list_models/2,
            nodecode_get_model/3,
            nodecode_usage/2,
            nodecode_chat_completion/3,
            nodecode_chat/3,
            nodecode_chat/4,
            nodecode_chat_completion_stream/4,
            nodecode_first_content/2,
            nodecode_first_reasoning/2,
            nodecode_delta_content/2,
            nodecode_delta_reasoning/2,
            nodecode_decide/3,
            nodecode_decide/4,
            nodecode_anthropic_messages/3,
            nodecode_anthropic_messages/4,
            nodecode_responses/3,
            nodecode_generate_image/3,
            nodecode_generate_image/4,
            nodecode_decode_image_bytes/2,
            nodecode_agent_balance/2,
            nodecode_list_crypto_coins/2
          ]).

/** <module> Nodecode Inference and Account API Client

Zero-dependency SWI-Prolog client for the Nodecode inference API
(`https://api.nodecode.ai/v1`) and agent funding endpoints
(`https://nodecode.ai/api/v1/agent/balance`, `coins`). Supports Cyber v1, Decide v1,
Image v1, OpenAI Chat Completions (with SSE streaming), Anthropic
Messages, and OpenAI Responses.
*/

:- use_module(library(option)).
:- use_module(library(uri)).
:- use_module(library(http/json)).
:- use_module(library(base64)).
:- use_module(errors).
:- use_module(sse).
:- use_module(transport).

:- meta_predicate nodecode_chat_completion_stream(+, +, 1, +).

nodecode_sdk_version('1.0.0').
nodecode_default_base_url('https://api.nodecode.ai/v1').
nodecode_default_site_url('https://nodecode.ai').
nodecode_default_model('nodecode-cyber-v1').
nodecode_default_decide_model('nodecode-decide-v1').
nodecode_default_image_model('nodecode-image-v1').
nodecode_default_anthropic_version('2023-06-01').

%!  nodecode_client(-Client:dict) is det.
%
%   Constructs a client configured from environment variables
%   `NODECODE_API_KEY`, `NODECODE_BASE_URL`, and `NODECODE_SITE_URL`.

nodecode_client(Client) :-
    nodecode_client([], Client).

%!  nodecode_client(+Options:list, -Client:dict) is det.
%
%   Constructs a validated Nodecode API client dict. Supported options:
%
%     * api_key(+Key) - API key (`sk-nc-...`). Falls back to `NODECODE_API_KEY`.
%     * base_url(+Url) - Inference API base URL (default `https://api.nodecode.ai/v1`).
%     * site_url(+Url) - Site base URL (default `https://nodecode.ai`).
%     * timeout(+Seconds) - HTTP timeout in seconds (default `60`).
%     * max_retries(+Count) - Retries on 429/5xx (default `2`).
%     * retry_base_delay(+Seconds) - Base exponential backoff delay (default `0.5`).
%     * user_agent(+UA) - Custom User-Agent header.
%     * allow_insecure_http(+Bool) - Allow `http://` on non-loopback hosts (default `false`).

nodecode_client(Options, Client) :-
    env_or_default('NODECODE_API_KEY', none, EnvKey),
    nodecode_default_base_url(DefBase),
    env_or_default('NODECODE_BASE_URL', DefBase, EnvBase),
    nodecode_default_site_url(DefSite),
    env_or_default('NODECODE_SITE_URL', DefSite, EnvSite),
    nodecode_sdk_version(Ver),
    format(atom(DefUA), 'nodecode-prolog/~w', [Ver]),
    option(api_key(ApiKey0), Options, EnvKey),
    option(base_url(BaseUrl0), Options, EnvBase),
    option(site_url(SiteUrl0), Options, EnvSite),
    option(timeout(Timeout), Options, 60),
    option(max_retries(MaxRetries), Options, 2),
    option(retry_base_delay(RetryDelay), Options, 0.5),
    option(user_agent(UserAgent), Options, DefUA),
    option(allow_insecure_http(AllowInsecure), Options, false),
    normalize_api_key(ApiKey0, ApiKey),
    nodecode_strip_trailing_slash(BaseUrl0, BaseUrl),
    nodecode_strip_trailing_slash(SiteUrl0, SiteUrl),
    nodecode_validate_endpoint_url(BaseUrl, AllowInsecure),
    nodecode_validate_endpoint_url(SiteUrl, AllowInsecure),
    Client = nodecode_client{
        api_key: ApiKey,
        base_url: BaseUrl,
        site_url: SiteUrl,
        timeout: Timeout,
        max_retries: MaxRetries,
        retry_base_delay: RetryDelay,
        user_agent: UserAgent,
        allow_insecure_http: AllowInsecure
    }.

env_or_default(EnvVar, Default, Value) :-
    (   getenv(EnvVar, Raw),
        Raw \== ''
    ->  Value = Raw
    ;   Value = Default
    ).

normalize_api_key(none, none) :- !.
normalize_api_key('', none) :- !.
normalize_api_key("", none) :- !.
normalize_api_key(Key, KeyAtom) :-
    ( atom(Key) -> KeyAtom = Key ; atom_string(KeyAtom, Key) ).

%!  nodecode_list_models(+Client:dict, -ModelsResponse:dict) is det.
%
%   Lists all public Nodecode models and live pricing (`GET /v1/models`).
%   Does not require an API key.

nodecode_list_models(Client, Response) :-
    format(atom(Url), '~w/models', [Client.base_url]),
    request_json(get, Url, none, false, bearer, none, Client, Response).

%!  nodecode_get_model(+Client:dict, +ModelId, -Model:dict) is det.
%
%   Fetches metadata and live pricing for a single model (`GET /v1/models/{id}`).
%   Does not require an API key.

nodecode_get_model(Client, ModelId, Response) :-
    ( atom(ModelId) -> IdAtom = ModelId ; atom_string(IdAtom, ModelId) ),
    uri_encoded(segment, IdAtom, EncodedId),
    format(atom(Url), '~w/models/~w', [Client.base_url, EncodedId]),
    request_json(get, Url, none, false, bearer, none, Client, Response).

%!  nodecode_usage(+Client:dict, -Usage:dict) is det.
%
%   Fetches account balance and usage totals (`GET /v1/usage`). Costs
%   nothing. Requires an API key.

nodecode_usage(Client, Response) :-
    format(atom(Url), '~w/usage', [Client.base_url]),
    request_json(get, Url, none, true, bearer, none, Client, Response).

%!  nodecode_chat_completion(+Client:dict, +Payload:dict, -Response:dict) is det.
%
%   Creates an OpenAI-compatible chat completion (`POST /v1/chat/completions`).
%   Defaults `model` to `nodecode-cyber-v1` if omitted.

nodecode_chat_completion(Client, Payload0, Response) :-
    ensure_default_model(Payload0, Payload),
    format(atom(Url), '~w/chat/completions', [Client.base_url]),
    request_json(post, Url, json(Payload), true, bearer, none, Client, Response).

%!  nodecode_chat(+Client:dict, +Prompt, -Reply:string) is det.
%
%   Sends a single user prompt to Cyber v1 and returns the assistant
%   reply text (falling back to reasoning content if content is empty).

nodecode_chat(Client, Prompt, Reply) :-
    nodecode_chat(Client, Prompt, [], Response),
    (   nodecode_first_content(Response, Content),
        Content \== ""
    ->  Reply = Content
    ;   nodecode_first_reasoning(Response, Reasoning)
    ->  Reply = Reasoning
    ;   Reply = ""
    ).

%!  nodecode_chat(+Client:dict, +Prompt, +Options:list, -Response:dict) is det.
%
%   Ergonomic chat helper accepting `model(M)`, `system(S)`,
%   `temperature(T)`, and `max_tokens(N)` options.

nodecode_chat(Client, Prompt, Options, Response) :-
    nodecode_default_model(DefModel),
    option(model(Model), Options, DefModel),
    to_string(Prompt, PromptStr),
    (   option(system(Sys), Options),
        Sys \== none, Sys \== '', Sys \== ""
    ->  to_string(Sys, SysStr),
        Messages = [_{role: "system", content: SysStr}, _{role: "user", content: PromptStr}]
    ;   Messages = [_{role: "user", content: PromptStr}]
    ),
    to_string(Model, ModelStr),
    P0 = _{model: ModelStr, messages: Messages},
    maybe_put_opt(temperature, Options, P0, P1),
    maybe_put_opt(max_tokens, Options, P1, Payload),
    nodecode_chat_completion(Client, Payload, Response).

%!  nodecode_chat_completion_stream(+Client:dict, +Payload:dict, :OnChunk, +Options:list) is det.
%
%   Streams an OpenAI-compatible chat completion over Server-Sent Events
%   (`POST /v1/chat/completions` with `stream: true`). Invokes
%   `call(OnChunk, ChunkDict)` for each parsed JSON chunk until `[DONE]`.

nodecode_chat_completion_stream(Client, Payload0, OnChunk, _Options) :-
    ensure_default_model(Payload0, Payload1),
    Payload = Payload1.put(stream, true),
    format(atom(Url), '~w/chat/completions', [Client.base_url]),
    build_headers(true, bearer, none, Client, ['Accept'='text/event-stream'], Headers),
    nodecode_http_stream(
        post, Url, Headers, json(Payload), Client,
        handle_sse_stream(OnChunk)
    ).

handle_sse_stream(OnChunk, Stream, _Meta) :-
    nodecode_read_sse_stream(Stream, dispatch_sse_chunk(OnChunk)).

dispatch_sse_chunk(OnChunk, EventDict) :-
    Data = EventDict.data,
    split_string(Data, "", " \t\r\n", [Trimmed]),
    (   Trimmed == "[DONE]"
    ->  fail
    ;   Trimmed == ""
    ->  true
    ;   atom_json_dict(Trimmed, Chunk, [as(string)]),
        call(OnChunk, Chunk)
    ).

%!  nodecode_first_content(+Response:dict, -Content:string) is semidet.
%
%   Extracts `choices[0].message.content` from a chat completion dict.

nodecode_first_content(Response, Content) :-
    get_dict(choices, Response, [First|_]),
    get_dict(message, First, Msg),
    get_dict(content, Msg, Raw),
    Raw \== null,
    to_string(Raw, Content).

%!  nodecode_first_reasoning(+Response:dict, -Reasoning:string) is semidet.
%
%   Extracts `choices[0].message.reasoning_content` or `reasoning`.

nodecode_first_reasoning(Response, Reasoning) :-
    get_dict(choices, Response, [First|_]),
    get_dict(message, First, Msg),
    (   get_dict(reasoning_content, Msg, Raw)
    ;   get_dict(reasoning, Msg, Raw)
    ),
    Raw \== null,
    !,
    to_string(Raw, Reasoning).

%!  nodecode_delta_content(+Chunk:dict, -Content:string) is semidet.
%
%   Extracts `choices[0].delta.content` from a streaming SSE chunk.

nodecode_delta_content(Chunk, Content) :-
    get_dict(choices, Chunk, [First|_]),
    get_dict(delta, First, Delta),
    get_dict(content, Delta, Raw),
    Raw \== null,
    to_string(Raw, Content).

%!  nodecode_delta_reasoning(+Chunk:dict, -Reasoning:string) is semidet.
%
%   Extracts `choices[0].delta.reasoning_content` or `reasoning`.

nodecode_delta_reasoning(Chunk, Reasoning) :-
    get_dict(choices, Chunk, [First|_]),
    get_dict(delta, First, Delta),
    (   get_dict(reasoning_content, Delta, Raw)
    ;   get_dict(reasoning, Delta, Raw)
    ),
    Raw \== null,
    !,
    to_string(Raw, Reasoning).

%!  nodecode_decide(+Client:dict, +Prompt, -Response:dict) is det.
%!  nodecode_decide(+Client:dict, +Prompt, +Options:list, -Response:dict) is det.
%
%   Calls Decide v1 (`nodecode-decide-v1`) with `temperature: 0` for
%   deterministic classification and routing. Options: `system(S)`,
%   `max_tokens(N)` (default `256`), `choices(ListOfLabels)`.

nodecode_decide(Client, Prompt, Response) :-
    nodecode_decide(Client, Prompt, [], Response).

nodecode_decide(Client, Prompt, Options, Response) :-
    nodecode_default_decide_model(DecideModel),
    option(max_tokens(MaxTokens), Options, 256),
    to_string(Prompt, PromptStr0),
    (   option(choices(Choices), Options),
        Choices \== []
    ->  maplist(to_string, Choices, ChoiceStrs),
        atomics_to_string(ChoiceStrs, ", ", Joined),
        format(string(PromptStr), '~s\n\nReply with exactly one of: ~s', [PromptStr0, Joined])
    ;   PromptStr = PromptStr0
    ),
    (   option(system(Sys), Options),
        Sys \== none, Sys \== '', Sys \== ""
    ->  to_string(Sys, SysStr),
        Messages = [_{role: "system", content: SysStr}, _{role: "user", content: PromptStr}]
    ;   Messages = [_{role: "user", content: PromptStr}]
    ),
    to_string(DecideModel, ModelStr),
    Payload = _{
        model: ModelStr,
        messages: Messages,
        temperature: 0,
        max_tokens: MaxTokens
    },
    nodecode_chat_completion(Client, Payload, Response).

%!  nodecode_anthropic_messages(+Client:dict, +Payload:dict, -Response:dict) is det.
%!  nodecode_anthropic_messages(+Client:dict, +Payload:dict, +Options:list, -Response:dict) is det.
%
%   Calls the Anthropic Messages-compatible endpoint (`POST /v1/messages`)
%   authenticating with `x-api-key` and `anthropic-version`.

nodecode_anthropic_messages(Client, Payload, Response) :-
    nodecode_anthropic_messages(Client, Payload, [], Response).

nodecode_anthropic_messages(Client, Payload0, Options, Response) :-
    nodecode_default_anthropic_version(DefVer),
    option(anthropic_version(AnthropicVer), Options, DefVer),
    ensure_default_model(Payload0, Payload),
    format(atom(Url), '~w/messages', [Client.base_url]),
    request_json(post, Url, json(Payload), true, anthropic, AnthropicVer, Client, Response).

%!  nodecode_responses(+Client:dict, +Payload:dict, -Response:dict) is det.
%
%   Calls the OpenAI Responses API endpoint (`POST /v1/responses`).

nodecode_responses(Client, Payload0, Response) :-
    ensure_default_model(Payload0, Payload),
    format(atom(Url), '~w/responses', [Client.base_url]),
    request_json(post, Url, json(Payload), true, bearer, none, Client, Response).

%!  nodecode_generate_image(+Client:dict, +PromptOrPayload, -Response:dict) is det.
%!  nodecode_generate_image(+Client:dict, +Prompt, +Options:list, -Response:dict) is det.
%
%   Generates an image with Image v1 (`POST /v1/images/generations`).
%   Accepts either a full payload dict or a prompt string/atom.

nodecode_generate_image(Client, Payload0, Response) :-
    is_dict(Payload0),
    !,
    (   get_dict(model, Payload0, _)
    ->  Payload = Payload0
    ;   nodecode_default_image_model(ImgModel),
        to_string(ImgModel, ImgModelStr),
        Payload = Payload0.put(model, ImgModelStr)
    ),
    format(atom(Url), '~w/images/generations', [Client.base_url]),
    request_json(post, Url, json(Payload), true, bearer, none, Client, Response).
nodecode_generate_image(Client, Prompt, Response) :-
    nodecode_generate_image(Client, Prompt, [], Response).

nodecode_generate_image(Client, Prompt, Options, Response) :-
    nodecode_default_image_model(DefImgModel),
    option(model(Model), Options, DefImgModel),
    option(response_format(Fmt), Options, "b64_json"),
    to_string(Prompt, PromptStr),
    to_string(Model, ModelStr),
    to_string(Fmt, FmtStr),
    P0 = _{model: ModelStr, prompt: PromptStr, response_format: FmtStr},
    maybe_put_opt(size, Options, P0, P1),
    maybe_put_opt(n, Options, P1, Payload),
    nodecode_generate_image(Client, Payload, Response).

%!  nodecode_decode_image_bytes(+ImageResponse:dict, -Bytes:list(integer)) is det.
%
%   Decodes the base64 `b64_json` field of the first `data` element in
%   an image generation response into a list of raw byte values (0..255).

nodecode_decode_image_bytes(Response, Bytes) :-
    (   get_dict(data, Response, [First|_]),
        get_dict(b64_json, First, B64),
        nonvar(B64),
        B64 \== null
    ->  atom_string(B64Atom, B64),
        base64_encoded(RawAtom, B64Atom, [encoding(octet)]),
        atom_codes(RawAtom, Bytes)
    ;   nodecode_throw_error(api, _{message: "Image response does not contain data[0].b64_json"})
    ).

%!  nodecode_agent_balance(+Client:dict, -Balance:dict) is det.
%
%   Returns prepaid agent credit balance (`GET /api/v1/agent/balance` on
%   `site_url`). Requires an API key.

nodecode_agent_balance(Client, Response) :-
    format(atom(Url), '~w/api/v1/agent/balance', [Client.site_url]),
    request_json(get, Url, none, true, bearer, none, Client, Response).

%!  nodecode_list_crypto_coins(+Client:dict, -Coins:dict) is det.
%
%   Lists supported crypto payment rails for agent funding
%   (`GET /api/v1/agent/coins` on `site_url`). Public endpoint.

nodecode_list_crypto_coins(Client, Response) :-
    format(atom(Url), '~w/api/v1/agent/coins', [Client.site_url]),
    request_json(get, Url, none, false, bearer, none, Client, Response).

% Internal helpers

request_json(Method, Url, BodyOrNone, RequireAuth, AuthStyle, AnthropicVer, Client, Dict) :-
    build_headers(RequireAuth, AuthStyle, AnthropicVer, Client, ['Accept'='application/json'], Headers),
    nodecode_http_request(Method, Url, Headers, BodyOrNone, Client, Resp),
    decode_json_response(Resp.body, Dict).

decode_json_response(Body, Dict) :-
    (   Body == ""
    ->  Dict = _{}
    ;   catch(
            atom_json_dict(Body, Dict, [as(string)]),
            _,
            nodecode_throw_error(api, _{message: "Failed to parse JSON response body"})
        )
    ).

build_headers(RequireAuth, AuthStyle, AnthropicVer, Client, Extra, Headers) :-
    ApiKey = Client.api_key,
    (   RequireAuth == true,
        ApiKey == none
    ->  nodecode_throw_error(
            configuration,
            _{message: "Missing API key; set NODECODE_API_KEY or pass api_key(Key)"})
    ;   true
    ),
    auth_headers(ApiKey, AuthStyle, AnthropicVer, AuthHdrs),
    append(AuthHdrs, Extra, Headers).

auth_headers(none, _, _, []) :- !.
auth_headers(Key, anthropic, Ver, ['x-api-key'=Key, 'anthropic-version'=Ver]) :- !.
auth_headers(Key, bearer, _, ['Authorization'=Bearer]) :-
    format(atom(Bearer), 'Bearer ~w', [Key]).

ensure_default_model(Payload, Payload) :-
    get_dict(model, Payload, _),
    !.
ensure_default_model(Payload0, Payload) :-
    nodecode_default_model(DefModel),
    to_string(DefModel, ModelStr),
    Payload = Payload0.put(model, ModelStr).

maybe_put_opt(Key, Options, Dict0, Dict) :-
    Term =.. [Key, Val],
    (   memberchk(Term, Options)
    ->  Dict = Dict0.put(Key, Val)
    ;   Dict = Dict0
    ).

to_string(V, S) :-
    ( string(V) -> S = V ; atom(V) -> atom_string(V, S) ; format(string(S), '~w', [V]) ).
