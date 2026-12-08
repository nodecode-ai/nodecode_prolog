:- module(nodecode,
          [ nodecode_sdk_version/1,
            nodecode_default_base_url/1,
            nodecode_default_site_url/1,
            nodecode_default_mcp_url/1,
            nodecode_default_model/1,
            nodecode_default_decide_model/1,
            nodecode_default_image_model/1,
            nodecode_default_anthropic_version/1,
            nodecode_default_mcp_protocol_version/1,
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
            nodecode_list_crypto_coins/2,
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
            nodecode_mcp_rpc/5,
            nodecode_redact_secret/3,
            nodecode_parse_sse_string/2,
            nodecode_validate_endpoint_url/2
          ]).

/** <module> SWI-Prolog SDK for Nodecode (Cyber v1, Decide v1, Image v1, and MCP)

Zero-dependency SWI-Prolog client for the Nodecode inference API
(`https://api.nodecode.ai/v1`) and Streamable HTTP MCP endpoint
(`https://nodecode.ai/mcp`).
*/

:- use_module(nodecode/client).
:- use_module(nodecode/mcp).
:- use_module(nodecode/errors, [nodecode_redact_secret/3]).
:- use_module(nodecode/sse, [nodecode_parse_sse_string/2]).
:- use_module(nodecode/transport, [nodecode_validate_endpoint_url/2]).
