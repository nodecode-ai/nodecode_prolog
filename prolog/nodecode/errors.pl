:- module(nodecode_errors,
          [ nodecode_redact_secret/3,
            nodecode_build_http_error/5,
            nodecode_throw_error/2,
            nodecode_extract_error_message/2,
            nodecode_extract_refill_url/2
          ]).

/** <module> Typed errors and secret redaction for the Nodecode SDK

Provides structured `nodecode_error(Kind, Info)` exceptions, API key
redaction, and human-readable `prolog:message//1` formatting.
*/

:- multifile prolog:message//1.

prolog:message(error(nodecode_error(Kind, Info), _)) -->
    { ( get_dict(status, Info, Status)
      -> format(atom(StatusPart), ' (HTTP ~w)', [Status])
      ;  StatusPart = ''
      ),
      ( get_dict(message, Info, Msg)
      -> true
      ;  Msg = 'Request failed'
      )
    },
    [ 'Nodecode ~w error~w: ~w'-[Kind, StatusPart, Msg] ].

%!  nodecode_throw_error(+Kind:atom, +Info:dict) is det.
%
%   Throws a structured `error(nodecode_error(Kind, Info), _)` term.

nodecode_throw_error(Kind, Info) :-
    throw(error(nodecode_error(Kind, Info), context(nodecode, Kind))).

%!  nodecode_redact_secret(+TextIn, +ApiKey, -TextOut:string) is det.
%
%   Redacts any configured API key and `sk-nc-...` or `Bearer ...`
%   tokens from TextIn before exposing error details.

nodecode_redact_secret(TextIn, ApiKey, TextOut) :-
    to_string(TextIn, S0),
    redact_exact_key(S0, ApiKey, S1),
    redact_prefix_token(S1, "sk-nc-", "[REDACTED]", S2),
    redact_bearer_header(S2, TextOut).

to_string(Value, Str) :-
    (   string(Value)
    ->  Str = Value
    ;   atom(Value)
    ->  atom_string(Value, Str)
    ;   format(string(Str), '~w', [Value])
    ).

redact_exact_key(S, Key, S) :-
    ( var(Key) ; Key == '' ; Key == "" ; Key == none ),
    !.
redact_exact_key(S0, Key, SOut) :-
    to_string(Key, KeyStr),
    (   KeyStr == ""
    ->  SOut = S0
    ;   replace_all_string(S0, KeyStr, "[REDACTED]", SOut)
    ).

replace_all_string(S, Needle, Replacement, Out) :-
    (   sub_string(S, Before, Len, After, Needle)
    ->  sub_string(S, 0, Before, _, Prefix),
        Start is Before + Len,
        sub_string(S, Start, After, 0, Rest),
        replace_all_string(Rest, Needle, Replacement, RestOut),
        string_concat(Prefix, Replacement, Head),
        string_concat(Head, RestOut, Out)
    ;   Out = S
    ).

redact_prefix_token(S0, Prefix, Replacement, Out) :-
    (   sub_string(S0, Before, PLen, _, Prefix)
    ->  sub_string(S0, 0, Before, _, Head),
        TokenStart is Before + PLen,
        sub_string(S0, TokenStart, _, 0, Tail),
        string_codes(Tail, TailCodes),
        take_token_codes(TailCodes, RestCodes),
        string_codes(RestStr, RestCodes),
        redact_prefix_token(RestStr, Prefix, Replacement, RestOut),
        string_concat(Head, Replacement, P1),
        string_concat(P1, RestOut, Out)
    ;   Out = S0
    ).

redact_bearer_header(S0, Out) :-
    (   sub_string(S0, Before, 7, _, "Bearer ")
    ->  sub_string(S0, 0, Before, _, Head),
        TokenStart is Before + 7,
        sub_string(S0, TokenStart, _, 0, Tail),
        string_codes(Tail, TailCodes),
        take_token_codes(TailCodes, RestCodes),
        string_codes(RestStr, RestCodes),
        redact_bearer_header(RestStr, RestOut),
        string_concat(Head, "Bearer [REDACTED]", P1),
        string_concat(P1, RestOut, Out)
    ;   Out = S0
    ).

take_token_codes([C|Cs], Rest) :-
    token_code(C),
    !,
    take_token_codes(Cs, Rest).
take_token_codes(Rest, Rest).

token_code(C) :-
    (   between(0'a, 0'z, C)
    ;   between(0'A, 0'Z, C)
    ;   between(0'0, 0'9, C)
    ;   memberchk(C, [0'_, 0'-, 0'., 0'+, 0'/, 0'=])
    ),
    !.

%!  nodecode_extract_error_message(+ParsedBody, -Message:string) is det.
%
%   Extracts a human-readable error message from a decoded JSON error
%   body or falls back to a trimmed text representation.

nodecode_extract_error_message(Dict, Message) :-
    is_dict(Dict),
    get_dict(error, Dict, ErrVal),
    !,
    (   is_dict(ErrVal),
        get_dict(message, ErrVal, M)
    ->  to_string(M, Message)
    ;   to_string(ErrVal, Message)
    ).
nodecode_extract_error_message(Dict, Message) :-
    is_dict(Dict),
    get_dict(message, Dict, M),
    !,
    to_string(M, Message).
nodecode_extract_error_message(Other, Message) :-
    to_string(Other, S0),
    split_string(S0, "", " \t\r\n", [Trimmed]),
    (   Trimmed == ""
    ->  Message = "HTTP error"
    ;   string_length(Trimmed, Len),
        (   Len > 300
        ->  sub_string(Trimmed, 0, 300, _, Message)
        ;   Message = Trimmed
        )
    ).

%!  nodecode_extract_refill_url(+ParsedBody, -RefillUrl:string) is semidet.
%
%   Extracts `refill_url` or `topup_url` from a 402 response body.

nodecode_extract_refill_url(Dict, Url) :-
    is_dict(Dict),
    (   get_dict(refill_url, Dict, U)
    ;   get_dict(topup_url, Dict, U)
    ;   get_dict(error, Dict, Err),
        is_dict(Err),
        ( get_dict(refill_url, Err, U) ; get_dict(topup_url, Err, U) )
    ),
    nonvar(U),
    U \== null,
    !,
    to_string(U, Url).

%!  nodecode_build_http_error(+Status, +ParsedBody, +RetryAfter, +ApiKey, -ErrorTerm) is det.
%
%   Builds a typed `nodecode_error(Kind, Info)` term from an HTTP status
%   code, parsed body, optional Retry-After value, and redacted secrets.

nodecode_build_http_error(Status, ParsedBody, RetryAfter, ApiKey, nodecode_error(Kind, Info)) :-
    status_error_kind(Status, Kind),
    nodecode_extract_error_message(ParsedBody, RawMsg),
    nodecode_redact_secret(RawMsg, ApiKey, SafeMsg),
    Base0 = _{status: Status, message: SafeMsg},
    (   nodecode_extract_refill_url(ParsedBody, RefillUrl)
    ->  Base1 = Base0.put(refill_url, RefillUrl)
    ;   Base1 = Base0
    ),
    (   number(RetryAfter)
    ->  Info = Base1.put(retry_after, RetryAfter)
    ;   Info = Base1
    ).

status_error_kind(401, authentication) :- !.
status_error_kind(402, insufficient_balance) :- !.
status_error_kind(429, rate_limit) :- !.
status_error_kind(Code, server) :-
    Code >= 500,
    !.
status_error_kind(_, api).
