#!/bin/bash
# `kings agent-token [owner] [--fresh]`: prints a GitHub App installation access token for the
# "Kings Agent" app, so `GH_TOKEN="$(kings agent-token)" gh pr create ...` is authored by the app.
# Needs the secrets KINGS_AGENT_APP_ID and KINGS_AGENT_PRIVATE_KEY (PEM) in the Keychain.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/secrets.sh"
. "$KINGS_CORE/cache.sh"

API="https://api.github.com"
# A cached token is reused while it has more than this many seconds left.
MIN_REMAINING=300

OWNER=""
FRESH=0

usage() {
  print_error "Usage: kings agent-token [owner] [--fresh]   (owner defaults to the origin remote's)"
  exit 1
}

parse_args() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --fresh) FRESH=1 ;;
      -*) usage ;;
      *) [ -n "$OWNER" ] && usage; OWNER="$arg" ;;
    esac
  done
}

# Owner of the current directory's origin remote, from the https, ssh:// and scp-like forms.
owner_from_origin() {
  git remote get-url origin 2> /dev/null \
    | sed -E 's#^(https?://([^/@]+@)?|ssh://([^/@]+@)?|[^/@]+@)[^/:]+[:/]##; s#/.*##'
}

resolve_owner() {
  [ -n "$OWNER" ] || OWNER="$(owner_from_origin)"
  # Only what can be an account name, since it ends up in a URL.
  case "$OWNER" in
    '' | *[!A-Za-z0-9-]*) usage ;;
  esac
  CACHE_KEY="agent_token.$(printf '%s' "$OWNER" | tr '[:upper:]' '[:lower:]')"
}

# Prints the cached token when it is still valid for long enough.
cached_token() {
  local entry token expires
  entry="$(cache_get "$CACHE_KEY")"
  token="${entry%% *}"
  expires="${entry##* }"
  [ -n "$token" ] && [ "$expires" -gt $(($(date +%s) + MIN_REMAINING)) ] 2> /dev/null || return 1
  printf '%s\n' "$token"
}

# Private temp folder for the key and the API answers; removed on exit.
make_workdir() {
  WORKDIR="$(mktemp -d)" || { print_error "Couldn't create a temp folder"; exit 1; }
  chmod 700 "$WORKDIR"
  trap 'rm -rf "$WORKDIR"' EXIT
}

# The PEM through secret_get; the Keychain returns a multi-line value hex-encoded.
write_private_key() {
  local key
  APP_ID="$(secret_get KINGS_AGENT_APP_ID)"
  key="$(secret_get KINGS_AGENT_PRIVATE_KEY)"
  if [ -z "$APP_ID" ] || [ -z "$key" ]; then
    print_error "KINGS_AGENT_APP_ID or KINGS_AGENT_PRIVATE_KEY not set — run: kings secret set <NAME>"
    exit 1
  fi
  case "$key" in
    -----BEGIN*) ;;
    *) key="$(printf '%s' "$key" | xxd -r -p)" ;;
  esac
  KEY_FILE="$WORKDIR/key.pem"
  (umask 077 && printf '%s\n' "$key" > "$KEY_FILE")
}

base64url() {
  openssl base64 -A | tr '+/' '-_' | tr -d '='
}

# RS256 JWT of the app, valid for 10 minutes (iat a minute back for clock drift).
build_jwt() {
  local now header payload signature
  now="$(date +%s)"
  header="$(printf '{"alg":"RS256","typ":"JWT"}' | base64url)"
  payload="$(printf '{"iat":%s,"exp":%s,"iss":"%s"}' $((now - 60)) $((now + 540)) "$APP_ID" | base64url)"
  signature="$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$KEY_FILE" 2> /dev/null | base64url)"
  if [ -z "$signature" ]; then
    print_error "Couldn't sign the JWT — is KINGS_AGENT_PRIVATE_KEY a valid RSA key?"
    exit 1
  fi
  JWT="$header.$payload.$signature"
}

# api <method> <path>: answer body in $WORKDIR/body, HTTP status in $STATUS (000 when curl fails).
# The JWT goes in a header file, not in curl's arguments, which any process can read with ps.
api() {
  (umask 077 && printf 'Authorization: Bearer %s\n' "$JWT" > "$WORKDIR/auth.header")
  STATUS="$(curl -sS -X "$1" -o "$WORKDIR/body" -w '%{http_code}' \
    -H @"$WORKDIR/auth.header" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "$API$2" 2> /dev/null)" || STATUS="000"
}

# Installation of the app on the owner, an organization first and a user account second.
find_installation() {
  api GET "/orgs/$OWNER/installation"
  [ "$STATUS" = "404" ] && api GET "/users/$OWNER/installation"
  case "$STATUS" in
    200) INSTALLATION_ID="$(jq -r '.id' "$WORKDIR/body")" ;;
    404)
      print_error "The Kings Agent app is not installed for '$OWNER'"
      exit 1
      ;;
    *)
      print_error "GitHub installation lookup failed (HTTP $STATUS)"
      exit 1
      ;;
  esac
}

# Creates the token and caches it with its expiry as epoch seconds. The body is never printed.
create_token() {
  local token expires
  api POST "/app/installations/$INSTALLATION_ID/access_tokens"
  if [ "$STATUS" != "201" ]; then
    print_error "GitHub token request failed (HTTP $STATUS)"
    exit 1
  fi
  token="$(jq -r '.token // empty' "$WORKDIR/body")"
  expires="$(jq -r '.expires_at // empty | fromdateiso8601' "$WORKDIR/body" 2> /dev/null)"
  if [ -z "$token" ] || [ -z "$expires" ]; then
    print_error "GitHub token answer had no token or expiry"
    exit 1
  fi
  cache_set "$CACHE_KEY" "$token $expires"
  chmod 600 "$KINGS_CACHE_FILE"
  printf '%s\n' "$token"
}

parse_args "$@"
resolve_owner
[ "$FRESH" -eq 0 ] && cached_token && exit 0
command -v jq > /dev/null || { print_error "jq not found. Install it with: brew install jq"; exit 1; }
make_workdir
write_private_key
build_jwt
find_installation
create_token
