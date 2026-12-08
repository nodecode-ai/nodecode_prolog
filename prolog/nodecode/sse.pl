:- module(nodecode_sse,
          [ nodecode_parse_sse_string/2,
            nodecode_read_sse_stream/2
          ]).

/** <module> Server-Sent Events (SSE) parser for Nodecode streaming and MCP

Parses both buffered SSE payloads and live HTTP streams, handling LF and
CRLF line endings, comment lines (`:`), multi-line `data:` blocks, and
`event:` / `id:` fields.
*/

:- use_module(library(readutil)).

:- meta_predicate nodecode_read_sse_stream(+, 1).

%!  nodecode_parse_sse_string(+Text:string, -Events:list(dict)) is det.
%
%   Parses a complete SSE payload string into a list of event dicts
%   containing `data` (string), plus optional `event` and `id` strings.

nodecode_parse_sse_string(Text, Events) :-
    split_string(Text, "\n", "\r", Lines),
    parse_lines(Lines, empty, [], [], Events).

parse_lines([], EventName, Id, DataLines, Events) :-
    finalize_event(EventName, Id, DataLines, Events, []).
parse_lines([Line|Rest], EventName, Id, DataLines, Events) :-
    (   Line == ""
    ->  finalize_event(EventName, Id, DataLines, Events, TailEvents),
        parse_lines(Rest, empty, [], [], TailEvents)
    ;   sub_string(Line, 0, 1, _, ":")
    ->  parse_lines(Rest, EventName, Id, DataLines, Events)
    ;   parse_field(Line, Field, Value),
        update_state(Field, Value, EventName, Id, DataLines, EventName1, Id1, DataLines1),
        parse_lines(Rest, EventName1, Id1, DataLines1, Events)
    ).

%!  nodecode_read_sse_stream(+Stream, :OnEvent) is det.
%
%   Reads SSE events incrementally from Stream, invoking `call(OnEvent, EventDict)`
%   for each completed event. Stops early if OnEvent fails or on EOF.

nodecode_read_sse_stream(Stream, OnEvent) :-
    read_sse_loop(Stream, empty, [], [], OnEvent).

read_sse_loop(Stream, EventName, Id, DataLines, OnEvent) :-
    read_line_to_string(Stream, RawLine),
    (   RawLine == end_of_file
    ->  emit_if_present(EventName, Id, DataLines, OnEvent, _)
    ;   strip_trailing_cr(RawLine, Line),
        (   Line == ""
        ->  emit_if_present(EventName, Id, DataLines, OnEvent, Continue),
            (   Continue == true
            ->  read_sse_loop(Stream, empty, [], [], OnEvent)
            ;   true
            )
        ;   sub_string(Line, 0, 1, _, ":")
        ->  read_sse_loop(Stream, EventName, Id, DataLines, OnEvent)
        ;   parse_field(Line, Field, Value),
            update_state(Field, Value, EventName, Id, DataLines, EventName1, Id1, DataLines1),
            read_sse_loop(Stream, EventName1, Id1, DataLines1, OnEvent)
        )
    ).

emit_if_present(EventName, Id, DataLines, OnEvent, Continue) :-
    (   DataLines == []
    ->  Continue = true
    ;   build_event_dict(EventName, Id, DataLines, EventDict),
        (   call(OnEvent, EventDict)
        ->  Continue = true
        ;   Continue = false
        )
    ).

finalize_event(_EventName, _Id, [], Tail, Tail) :- !.
finalize_event(EventName, Id, DataLines, [EventDict|Tail], Tail) :-
    build_event_dict(EventName, Id, DataLines, EventDict).

build_event_dict(EventName, Id, RevDataLines, EventDict) :-
    reverse(RevDataLines, Ordered),
    atomics_to_string(Ordered, "\n", Data),
    Base0 = _{data: Data},
    (   EventName == empty
    ->  Base1 = Base0
    ;   Base1 = Base0.put(event, EventName)
    ),
    (   Id == []
    ->  EventDict = Base1
    ;   EventDict = Base1.put(id, Id)
    ).

strip_trailing_cr(Line, Clean) :-
    string_concat(Clean, "\r", Line),
    !.
strip_trailing_cr(Line, Line).

parse_field(Line, Field, Value) :-
    (   sub_string(Line, Before, 1, After, ":")
    ->  sub_string(Line, 0, Before, _, Field),
        ValStart is Before + 1,
        sub_string(Line, ValStart, After, 0, RawVal),
        (   string_concat(" ", Value, RawVal)
        ->  true
        ;   Value = RawVal
        )
    ;   Field = Line,
        Value = ""
    ).

update_state("data", Value, EventName, Id, DataLines, EventName, Id, [Value|DataLines]) :- !.
update_state("event", Value, _EventName, Id, DataLines, Value, Id, DataLines) :- !.
update_state("id", Value, EventName, _Id, DataLines, EventName, Value, DataLines) :- !.
update_state(_, _, EventName, Id, DataLines, EventName, Id, DataLines).
