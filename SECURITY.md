# Security

## Reporting a vulnerability

Please report security issues privately to the repository maintainers. Do not open a public issue for an unpatched vulnerability.

Include the affected version or commit, a short description, and reproduction steps that do not use real player data.

## Scope

chronogame stores analytics events, crash reports, feedback, session replays, and admin credentials. Game API keys and MCP tokens must stay secret. Dashboard routes require an admin session.

## Operator responsibilities

Self-hosters are responsible for TLS, secret rotation, backups, and player consent. See the privacy notes in the README.
