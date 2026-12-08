:- use_module(library(nodecode)).

main :-
    nodecode_client(Client),
    nodecode_list_models(Client, ModelsResp),
    length(ModelsResp.data, ModelCount),
    format('Available models: ~w~n', [ModelCount]),

    nodecode_mcp_client(Mcp0),
    nodecode_mcp_initialize(Mcp0, InitRes, Mcp1),
    format('MCP server: ~s~n', [InitRes.serverInfo.name]),
    nodecode_mcp_list_tools(Mcp1, ToolsRes, _Mcp2),
    length(ToolsRes.tools, ToolCount),
    format('MCP tools: ~w~n', [ToolCount]),

    (   getenv('NODECODE_API_KEY', Key),
        Key \== ''
    ->  nodecode_chat(Client, 'Summarize RFC 9110 status 402 in one sentence.', Reply),
        format('Cyber v1: ~s~n', [Reply])
    ;   writeln('Set NODECODE_API_KEY to run authenticated inference calls.')
    ).
