# Contributing

Thanks for helping improve chronogame.

## Local setup

1. Install Elixir 1.17+ and Docker, or PostgreSQL 16 with TimescaleDB.
2. `docker compose up -d`
3. `mix setup`
4. `mix test`

## Pull requests

- Open a pull request against `main`.
- Keep changes focused and include tests for API or dashboard behavior.
- Do not commit secrets, production hostnames, or real player data.
- Screenshots in docs must come from seeded local data.

## Code style

Run `mix format` before submitting. `mix precommit` runs format, unused-dep checks, and tests.
