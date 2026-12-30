#!/bin/bash
# `kings ci-secret anthropic-key|claude-token|github-webhook`: CI secrets for the GitHub orgs in
# config.env. Values come from the clipboard (or the Keychain) or are generated, and travel on
# stdin only: never printed, never a process argument. Settings are in README.md next to this script.

. "$KINGS_CORE/print.sh"

# GH_TOKEN would make gh act as another identity than the user's own login.
unset GH_TOKEN GITHUB_TOKEN

ACTION="$1"
ACCOUNT="${USER:-$(id -un)}"
VALUE=""

usage() {
  print_error "Usage: kings ci-secret anthropic-key | claude-token | github-webhook"
  exit 1
}

# Stops with the names of the settings the command needs and config.env lacks.
require_config() {
  local name missing=""
  for name in "$@"; do
    [ -n "${!name}" ] || missing="$missing $name"
  done
  if [ -n "$missing" ]; then
    print_error "Set in ~/.kingsScripts/config.env:$missing (see install/config.example.env)"
    exit 1
  fi
}

require_tool() {
  command -v "$1" > /dev/null || { print_error "$1 not found${2:+. $2}"; exit 1; }
}

# Names that end up inside a `security -i` command line or a GitHub path: no quotes, no spaces.
check_safe_settings() {
  local org
  case "$1" in
    '' | *[!A-Za-z0-9._-]*) print_error "Keychain service name has characters outside letters, digits, . _ -"; exit 1 ;;
  esac
  for org in $KINGS_CI_ORGS; do
    case "$org" in
      *[!A-Za-z0-9-]*) print_error "Invalid organization name in KINGS_CI_ORGS: $org"; exit 1 ;;
    esac
  done
}

# Stores VALUE under the service. `security -i` reads the command from stdin, so the value never
# shows up in the process list; it can exit 0 after a failed command, so the result is read back.
keychain_store() {
  local service="$1"
  printf 'add-generic-password -U -a "%s" -s "%s" -w "%s"\n' "$ACCOUNT" "$service" "$VALUE" | security -i > /dev/null 2>&1
  [ "$(security find-generic-password -a "$ACCOUNT" -s "$service" -w 2> /dev/null)" = "$VALUE" ]
}

# An Anthropic key: sk-ant-api plus the key body.
valid_anthropic_key() {
  [[ "$1" =~ ^sk-ant-api[A-Za-z0-9_-]{20,}$ ]]
}

# The prefix of tokens made by `claude setup-token` is not documented, so any one-line token with
# characters safe for the Keychain command is accepted.
valid_claude_token() {
  [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]]
}

# Sets VALUE from the clipboard (validated, stored in the Keychain, then clearing the clipboard) or,
# with an empty clipboard, from the Keychain. $1 service, $2 validator, $3 what to copy.
load_secret() {
  local service="$1" validator="$2" what="$3" clip
  require_tool pbpaste "macOS only"
  clip="$(pbpaste)"
  VALUE="${clip#"${clip%%[![:space:]]*}"}"
  VALUE="${VALUE%"${VALUE##*[![:space:]]}"}"
  if [ -z "$VALUE" ]; then
    VALUE="$(security find-generic-password -a "$ACCOUNT" -s "$service" -w 2> /dev/null)" ||
      { print_error "Nothing in the clipboard or the Keychain: copy $what and run it again"; exit 1; }
    print_info "Empty clipboard: using the value in the Keychain ($service)"
    return 0
  fi
  if ! "$validator" "$VALUE"; then
    print_error "The clipboard does not look like $what (a single line, nothing else copied)"
    exit 1
  fi
  keychain_store "$service" || { print_error "Couldn't store the value in the Keychain ($service)"; exit 1; }
  printf '' | pbcopy
  print_success "Saved in the Keychain ($service); clipboard cleared"
}

# Sets the org secret $1 in every configured org, the value on stdin.
set_org_secrets() {
  local name="$1" org
  require_tool gh "Install it with: brew install gh"
  for org in $KINGS_CI_ORGS; do
    printf '%s' "$VALUE" | gh secret set "$name" --org "$org" --visibility all > /dev/null ||
      { print_error "gh could not set $name in $org"; exit 1; }
    print_info "$org: $name set"
  done
  print_success "$name is a secret of: $KINGS_CI_ORGS"
}

command_anthropic_key() {
  require_config KINGS_CI_ORGS KINGS_CI_ANTHROPIC_SERVICE
  check_safe_settings "$KINGS_CI_ANTHROPIC_SERVICE"
  load_secret "$KINGS_CI_ANTHROPIC_SERVICE" valid_anthropic_key "the Anthropic API key (starts with sk-ant-api)"
  set_org_secrets ANTHROPIC_API_KEY
}

command_claude_token() {
  require_config KINGS_CI_ORGS KINGS_CI_CLAUDE_TOKEN_SERVICE
  check_safe_settings "$KINGS_CI_CLAUDE_TOKEN_SERVICE"
  load_secret "$KINGS_CI_CLAUDE_TOKEN_SERVICE" valid_claude_token "the token printed by 'claude setup-token'"
  set_org_secrets CLAUDE_CODE_OAUTH_TOKEN
}

# Creating org webhooks needs the admin:org_hook scope, which gh doesn't have by default.
require_hook_scope() {
  require_tool gh "Install it with: brew install gh"
  if ! gh auth status 2>&1 | grep -q 'admin:org_hook'; then
    print_error "gh lacks the admin:org_hook scope. Run: gh auth refresh -h github.com -s admin:org_hook"
    exit 1
  fi
}

# Logs in to Cloudflare through wrangler when it isn't yet.
wrangler_login() {
  if npx --no-install wrangler whoami 2>&1 | grep -q "not authenticated"; then
    npx --no-install wrangler login || { print_error "wrangler login failed"; exit 1; }
  fi
}

# JSON body of the "Workflow runs" webhook; the secret is hex, so it needs no escaping.
webhook_body() {
  printf '{"name":"web","active":true,"events":["workflow_run"],"config":{"url":"%s","content_type":"json","insecure_ssl":"0","secret":"%s"}}' \
    "$KINGS_CI_WEBHOOK_URL" "$VALUE"
}

# Creates the webhook of the org, or updates the one that already points at the worker.
upsert_webhook() {
  local org="$1" id
  id="$(gh api "orgs/$org/hooks" --jq ".[] | select(.config.url == \"$KINGS_CI_WEBHOOK_URL\") | .id" | head -1)"
  if [ -n "$id" ]; then
    webhook_body | gh api -X PATCH "orgs/$org/hooks/$id" --input - > /dev/null &&
      print_info "$org: webhook updated"
  else
    webhook_body | gh api -X POST "orgs/$org/hooks" --input - > /dev/null &&
      print_info "$org: webhook created"
  fi || { print_error "gh could not write the webhook of $org"; exit 1; }
}

command_github_webhook() {
  local org
  require_config KINGS_CI_ORGS KINGS_CI_WORKER_DIR KINGS_CI_WEBHOOK_URL KINGS_CI_WEBHOOK_SERVICE
  check_safe_settings "$KINGS_CI_WEBHOOK_SERVICE"
  case "$KINGS_CI_WEBHOOK_URL" in
    https://*[\"\\\ ]*) print_error "KINGS_CI_WEBHOOK_URL has characters that are not allowed"; exit 1 ;;
    https://*) ;;
    *) print_error "KINGS_CI_WEBHOOK_URL must start with https://"; exit 1 ;;
  esac
  [ -d "$KINGS_CI_WORKER_DIR" ] || { print_error "Worker folder not found: $KINGS_CI_WORKER_DIR"; exit 1; }
  require_hook_scope
  require_tool npx "Install Node.js"
  require_tool openssl
  cd "$KINGS_CI_WORKER_DIR" || exit 1
  wrangler_login
  VALUE="$(openssl rand -hex 32)"
  [ "${#VALUE}" -eq 64 ] || { print_error "openssl did not return a secret"; exit 1; }
  keychain_store "$KINGS_CI_WEBHOOK_SERVICE" || { print_error "Couldn't store the secret in the Keychain"; exit 1; }
  printf '%s' "$VALUE" | npx --no-install wrangler secret put GITHUB_WEBHOOK_SECRET > /dev/null ||
    { print_error "wrangler could not store the secret in Cloudflare"; exit 1; }
  print_success "New secret in the Keychain ($KINGS_CI_WEBHOOK_SERVICE) and in Cloudflare"
  for org in $KINGS_CI_ORGS; do
    upsert_webhook "$org"
  done
  print_success "Done. GitHub sends a ping; check the org's webhook settings"
}

case "$ACTION" in
  anthropic-key) command_anthropic_key ;;
  claude-token) command_claude_token ;;
  github-webhook) command_github_webhook ;;
  *) usage ;;
esac
