defmodule ChronogameWeb.MCPController do
  use ChronogameWeb, :controller

  alias Chronogame.MCP

  def handle(conn, params) do
    case authenticate(conn) do
      {:ok, token} ->
        json(conn, dispatch(token, params))

      {:error, _} ->
        conn
        |> put_resp_header("www-authenticate", "Bearer")
        |> put_status(:unauthorized)
        |> json(%{error: "unauthorized"})
    end
  end

  defp authenticate(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] -> MCP.authenticate(String.trim(token))
      ["bearer " <> token] -> MCP.authenticate(String.trim(token))
      _ -> {:error, :unauthorized}
    end
  end

  defp dispatch(_token, %{"method" => "initialize"} = req) do
    rpc(req, %{
      protocolVersion: "2025-03-26",
      capabilities: %{tools: %{}},
      serverInfo: %{name: "chronogame", version: "0.1.0"}
    })
  end

  defp dispatch(_token, %{"method" => "notifications/initialized"} = req) do
    rpc(req, %{})
  end

  defp dispatch(_token, %{"method" => "tools/list"} = req) do
    rpc(req, %{tools: MCP.tools()})
  end

  defp dispatch(token, %{"method" => "tools/call", "params" => params} = req) do
    name = params["name"]
    args = params["arguments"] || %{}

    case MCP.call_tool(token, name, args) do
      {:ok, result} ->
        rpc(req, %{
          content: [%{type: "text", text: Jason.encode!(result)}],
          structuredContent: result
        })

      {:error, reason} ->
        rpc_error(req, -32000, to_string(reason))
    end
  end

  defp dispatch(_token, %{"method" => method} = req) do
    rpc_error(req, -32601, "method not found: #{method}")
  end

  defp dispatch(_token, req), do: rpc_error(req, -32600, "invalid request")

  defp rpc(req, result) do
    %{jsonrpc: "2.0", id: req["id"], result: result}
  end

  defp rpc_error(req, code, message) do
    %{jsonrpc: "2.0", id: req["id"], error: %{code: code, message: message}}
  end
end
