# MCP

chronogame serves a read-only Model Context Protocol server at `/mcp` using the streamable HTTP transport.

## Create a token

1. Sign in to the dashboard.
2. Open **Admin settings**, then **MCP tokens**.
3. Name the token and choose the games it may read.
4. Copy the token. It is shown once and stored hashed. Revoke it from the same page.

## Connect

Use the MCP URL and a bearer token.

Cursor `mcp.json`:

```json
{
  "mcpServers": {
    "chronogame": {
      "url": "https://chronogame.example.com/mcp",
      "headers": {
        "Authorization": "Bearer mcp_your_token"
      }
    }
  }
}
```

Claude Desktop custom connector:

- URL: `https://chronogame.example.com/mcp`
- Header: `Authorization: Bearer mcp_your_token`

Grok Bot custom MCP:

- URL: `https://chronogame.example.com/mcp`
- Auth: bearer token `mcp_your_token`

Local development uses `http://localhost:4000/mcp`.

## Tools

All tools are read-only: `list_games`, `get_overview`, `query_events`, `event_breakdown`, `list_sessions`, `get_session`, `get_replay_summary`, `get_heatmap_summary`, `list_issues`, `get_issue`, `list_feedback`, `funnel`, `retention`, `players`, and `performance`.

Queries are parameterized, capped, and timed out. Opted-out and deleted players are omitted. The server does not accept arbitrary SQL.
