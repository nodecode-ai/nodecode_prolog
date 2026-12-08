:- module(nodecode_transport,
          [ nodecode_validate_endpoint_url/2,
            nodecode_strip_trailing_slash/2,
            nodecode_http_request/6,
            nodecode_http_stream/6
          ]).

/** <module> Secure HTTP/HTTPS transport for the Nodecode SWI-Prolog SDK

Enforces HTTPS on non-loopback endpoints, disables automatic HTTP
redirects (`max_redirect(0)`) to protect API keys, retries transient
429 and 5xx failures with exponential backoff, and performs zero prompt
logging.
*/

:- use_module(library(http/http_open)).
:- use_module(library(http/http_ssl_plugin)).
:- use_module(library(http/http_json)).
:- use_module(library(http/json)).
:- use_module(library(uri)).
:- use_module(library(readutil)).
:- use_module(library(lists)).
:- use_module(errors).

:- meta_predicate nodecode_http_stream(+, +, +, +, +, 2).

%!  nodecode_strip_trailing_slash(+UrlIn, -UrlOut:atom) is det.
%
%   Normalizes UrlIn to an atom without trailing slashes.

nodecode_strip_trailing_slash(UrlIn, UrlOut) :-
    to_atom(UrlIn, A0),
    strip_slashes(A0, UrlOut).

strip_slashes(A0, A) :-
    atom_concat(Prefix, '/', A0),
    Prefix \== '',
    !,
    strip_slashes(Prefix, A).
strip_slashes(A, A).

to_atom(V, A) :-
    (   atom(V)
    ->  A = V
    ;   string(V)
    ->  atom_string(A, V)
    ;   format(atom(A), '~w', [V])
    ).

%!  nodecode_validate_endpoint_url(+Url, +AllowInsecureHttp:boolean) is det.
%
%   Validates that Url uses `https://`, or `http://` only for loopback
%   hosts (`localhost`, `127.0.0.1`, `::1`) unless AllowInsecureHttp is
%   `true`. Throws `nodecode_error(configuration, ...)` otherwise.

nodecode_validate_endpoint_url(Url, AllowInsecure) :-
    to_atom(Url, UrlAtom),
    (   UrlAtom == ''
    ->  nodecode_throw_error(configuration, _{message: "Endpoint URL must not be empty"})
    ;   true
    ),
    uri_components(UrlAtom, Components),
    uri_data(scheme, Components, Scheme),
    uri_data(authority, Components, Authority),
    (   var(Scheme) ; var(Authority)
    ->  nodecode_throw_error(configuration, _{message: "Endpoint URL must include scheme and host"})
    ;   true
    ),
    uri_authority_components(Authority, AuthComp),
    uri_authority_data(host, AuthComp, Host),
    (   var(Host) ; Host == ''
    ->  nodecode_throw_error(configuration, _{message: "Endpoint URL must include a valid host"})
    ;   true
    ),
    downcase_atom(Scheme, LowerScheme),
    (   LowerScheme == https
    ->  true
    ;   LowerScheme == http
    ->  (   ( AllowInsecure == true ; loopback_host(Host) )
        ->  true
        ;   nodecode_throw_error(
                configuration,
                _{message: "Refusing insecure http:// URL for non-loopback host; use https:// or pass allow_insecure_http(true)"})
        )
    ;   nodecode_throw_error(configuration, _{message: "Endpoint URL scheme must be https or http"})
    ).

loopback_host(Host) :-
    downcase_atom(Host, Lower),
    memberchk(Lower, ['localhost', '127.0.0.1', '::1', '[::1]']).

%!  nodecode_http_request(+Method, +Url, +Headers, +BodyOrNone, +Config, -Response) is det.
%
%   Executes an HTTP request with retry handling for 429 and 5xx
%   statuses. Response is a dict:
%   `_{status: Code, body: BodyString, content_type: CT, headers: HeadersDict}`.
%   Throws a typed `nodecode_error(Kind, Info)` on redirects, network
%   errors, or non-2xx responses after retries are exhausted.

nodecode_http_request(Method, Url, Headers, BodyOrNone, Config, Response) :-
    get_dict(max_retries, Config, MaxRetries),
    http_request_attempt(0, MaxRetries, Method, Url, Headers, BodyOrNone, Config, Response).

http_request_attempt(Attempt, MaxRetries, Method, Url, Headers, BodyOrNone, Config, Response) :-
    get_dict(api_key, Config, ApiKey),
    build_open_options(Method, Headers, BodyOrNone, Config, Status, CT, RetryAfterRaw, McpSid, OpenOpts),
    catch(
        setup_call_cleanup(
            http_open(Url, Stream, OpenOpts),
            read_string(Stream, _, RawBody),
            close(Stream)
        ),
        Ex,
        handle_transport_exception(Ex, ApiKey)
    ),
    parse_retry_after(RetryAfterRaw, RetryAfterSecs),
    (   Status >= 200, Status < 300
    ->  Response = _{ status: Status,
                      body: RawBody,
                      content_type: CT,
                      mcp_session_id: McpSid
                    }
    ;   Status >= 300, Status < 400
    ->  nodecode_throw_error(
            transport,
            _{status: Status, message: "Refused HTTP redirect to protect credentials"})
    ;   should_retry(Status, Attempt, MaxRetries)
    ->  compute_backoff(Attempt, RetryAfterSecs, Config, Delay),
        sleep(Delay),
        NextAttempt is Attempt + 1,
        http_request_attempt(NextAttempt, MaxRetries, Method, Url, Headers, BodyOrNone, Config, Response)
    ;   decode_error_body(RawBody, ParsedErr),
        nodecode_build_http_error(Status, ParsedErr, RetryAfterSecs, ApiKey, ErrTerm),
        throw(error(ErrTerm, context(nodecode, http_status(Status))))
    ).

%!  nodecode_http_stream(+Method, +Url, +Headers, +BodyOrNone, +Config, :OnStream) is det.
%
%   Opens a streaming HTTP response and invokes `call(OnStream, Stream, Meta)`
%   once a 2xx response is established. Retries 429 and 5xx before
%   streaming starts. Always closes Stream cleanly.

nodecode_http_stream(Method, Url, Headers, BodyOrNone, Config, OnStream) :-
    get_dict(max_retries, Config, MaxRetries),
    http_stream_attempt(0, MaxRetries, Method, Url, Headers, BodyOrNone, Config, OnStream).

http_stream_attempt(Attempt, MaxRetries, Method, Url, Headers, BodyOrNone, Config, OnStream) :-
    get_dict(api_key, Config, ApiKey),
    build_open_options(Method, Headers, BodyOrNone, Config, Status, CT, RetryAfterRaw, McpSid, OpenOpts),
    catch(
        setup_call_cleanup(
            http_open(Url, Stream, OpenOpts),
            process_opened_stream(Stream, Status, CT, McpSid, RetryAfterRaw, Attempt, MaxRetries, ApiKey, Config, OnStream, Outcome),
            close(Stream)
        ),
        Ex,
        handle_transport_exception(Ex, ApiKey)
    ),
    (   Outcome == done
    ->  true
    ;   Outcome = retry(Delay)
    ->  sleep(Delay),
        NextAttempt is Attempt + 1,
        http_stream_attempt(NextAttempt, MaxRetries, Method, Url, Headers, BodyOrNone, Config, OnStream)
    ).

process_opened_stream(Stream, Status, CT, McpSid, RetryAfterRaw, Attempt, MaxRetries, ApiKey, Config, OnStream, Outcome) :-
    parse_retry_after(RetryAfterRaw, RetryAfterSecs),
    (   Status >= 200, Status < 300
    ->  Meta = _{status: Status, content_type: CT, mcp_session_id: McpSid},
        call(OnStream, Stream, Meta),
        Outcome = done
    ;   Status >= 300, Status < 400
    ->  nodecode_throw_error(
            transport,
            _{status: Status, message: "Refused HTTP redirect to protect credentials"})
    ;   read_string(Stream, _, RawBody),
        (   should_retry(Status, Attempt, MaxRetries)
        ->  compute_backoff(Attempt, RetryAfterSecs, Config, Delay),
            Outcome = retry(Delay)
        ;   decode_error_body(RawBody, ParsedErr),
            nodecode_build_http_error(Status, ParsedErr, RetryAfterSecs, ApiKey, ErrTerm),
            throw(error(ErrTerm, context(nodecode, http_status(Status))))
        )
    ).

build_open_options(Method, Headers, BodyOrNone, Config, Status, CT, RetryAfter, McpSid, OpenOpts) :-
    get_dict(timeout, Config, Timeout),
    get_dict(user_agent, Config, UA),
    to_atom(UA, UAAtom),
    maplist(header_to_opt, Headers, HeaderOpts),
    BaseOpts = [ method(Method),
                 timeout(Timeout),
                 user_agent(UAAtom),
                 max_redirect(0),
                 status_code(Status),
                 header(content_type, CT),
                 header(retry_after, RetryAfter),
                 header(mcp_session_id, McpSid)
               ],
    (   BodyOrNone == none
    ->  BodyOpts = []
    ;   BodyOrNone = json(Dict)
    ->  BodyOpts = [post(json(Dict))]
    ;   BodyOpts = [post(BodyOrNone)]
    ),
    append([BaseOpts, BodyOpts, HeaderOpts], OpenOpts).

header_to_opt(Name=Value, request_header(Name=ValueAtom)) :-
    to_atom(Value, ValueAtom).

handle_transport_exception(error(nodecode_error(K, I), Ctx), _) :-
    !,
    throw(error(nodecode_error(K, I), Ctx)).
handle_transport_exception(Ex, ApiKey) :-
    (   redirect_exception(Ex)
    ->  nodecode_throw_error(
            transport,
            _{message: "Refused HTTP redirect to protect credentials"})
    ;   format(string(Raw), '~w', [Ex]),
        nodecode_redact_secret(Raw, ApiKey, Safe),
        nodecode_throw_error(transport, _{message: Safe})
    ).

redirect_exception(error(permission_error(redirect, http, _), _)) :- !.
redirect_exception(error(existence_error(max_redirects, _), _)) :- !.
redirect_exception(Ex) :-
    format(string(S), '~w', [Ex]),
    ( sub_string(S, _, _, _, "redirect") ; sub_string(S, _, _, _, "max_redirect") ),
    !.

should_retry(Status, Attempt, MaxRetries) :-
    Attempt < MaxRetries,
    ( Status =:= 429 ; Status >= 500 ).

parse_retry_after(Raw, Secs) :-
    nonvar(Raw),
    Raw \== '',
    Raw \== "",
    (   number(Raw)
    ->  Secs = Raw
    ;   atom_number(Raw, Secs)
    ;   string(Raw), number_string(Secs, Raw)
    ),
    Secs >= 0,
    !.
parse_retry_after(_, none).

compute_backoff(_Attempt, RetryAfterSecs, _Config, Delay) :-
    number(RetryAfterSecs),
    !,
    Delay is min(RetryAfterSecs, 30).
compute_backoff(Attempt, _, Config, Delay) :-
    get_dict(retry_base_delay, Config, BaseDelay),
    Delay is min(BaseDelay * (2 ** Attempt), 30).

decode_error_body(RawBody, Parsed) :-
    (   RawBody \== "",
        catch(atom_json_dict(RawBody, Dict, [as(string)]), _, fail)
    ->  Parsed = Dict
    ;   Parsed = RawBody
    ).
