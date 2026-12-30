# ci-secret

Stores the secrets the CI of the GitHub organizations needs, from the clipboard or generated, so
nothing is typed or pasted into a terminal. Values travel on stdin only: never printed, never a
process argument. `GH_TOKEN` and `GITHUB_TOKEN` are ignored, so `gh` uses your own login.

| Command | What it does |
|---|---|
| `kings ci-secret anthropic-key` | Anthropic API key (copy it in the Console) to the Keychain and to the org secret `ANTHROPIC_API_KEY` |
| `kings ci-secret claude-token` | Output of `claude setup-token` to the Keychain and to the org secret `CLAUDE_CODE_OAUTH_TOKEN` |
| `kings ci-secret github-webhook` | New webhook secret to the Keychain and to the Cloudflare worker secret `GITHUB_WEBHOOK_SECRET` (wrangler logs in if needed), then creates or updates the "Workflow runs" webhook of each org. Needs the `gh` scope `admin:org_hook`; the command checks it and prints the `gh auth refresh` line when it's missing. Run again to rotate |

`anthropic-key` and `claude-token` read the clipboard, store the value in the Keychain and clear
the clipboard. With an empty clipboard they reuse the Keychain value, to repeat only the GitHub part.
A clipboard that holds something else is refused and left alone. The prefix of tokens made by
`claude setup-token` is not documented, so `claude-token` accepts any single-line token.

## Settings

In `~/.kingsScripts/config.env` (example in [`config.example.env`](../../../install/config.example.env)):

| Variable | Used by | What it is |
|---|---|---|
| `KINGS_CI_ORGS` | all | Organizations, separated by spaces |
| `KINGS_CI_ANTHROPIC_SERVICE` | `anthropic-key` | Keychain service of the API key |
| `KINGS_CI_CLAUDE_TOKEN_SERVICE` | `claude-token` | Keychain service of the OAuth token |
| `KINGS_CI_WEBHOOK_SERVICE` | `github-webhook` | Keychain service of the webhook secret |
| `KINGS_CI_WORKER_DIR` | `github-webhook` | Folder of the Cloudflare worker (where wrangler runs) |
| `KINGS_CI_WEBHOOK_URL` | `github-webhook` | URL GitHub sends the events to |
