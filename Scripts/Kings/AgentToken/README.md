# kings agent-token

`kings agent-token [owner] [--fresh]` prints a GitHub App installation token for the Kings Agent app,
so `GH_TOKEN="$(kings agent-token)" gh pr create` is authored by the bot.

- `owner` defaults to the owner of the `origin` remote
- The token is cached in `$KINGS_HOME` until 5 minutes before it expires; `--fresh` asks for a new one
- It needs the secrets `KINGS_AGENT_APP_ID` and `KINGS_AGENT_PRIVATE_KEY` (`kings secret set <NAME>`)
