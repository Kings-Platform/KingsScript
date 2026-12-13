#!/bin/bash
# `kings signing-key create|show|publish|backup <name> [options]`: Ed25519 keys that sign app
# releases. The private key lives in the Keychain; it is never printed, never in a process
# argument and never left in a file. The whole flow is in README.md next to this script.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/secrets.sh"

# PKCS#8 header of an Ed25519 private key, and SubjectPublicKeyInfo header of its public key.
PKCS8_PREFIX="302e020100300506032b657004220420"
SPKI_PREFIX="302a300506032b6570032100"
DEFAULT_SECRET="RELEASE_SIGNING_KEY"

ACTION=""
NAME=""
REPO=""
SECRET="$DEFAULT_SECRET"
YES=0
ACCOUNT=""
KEY=""
PUBLIC=""
OPENSSL=""

usage() {
  print_error "Usage: kings signing-key create <name> [--repo <owner/repo>] [--secret <NAME>] [--yes]"
  print_error "       kings signing-key show|backup <name>"
  print_error "       kings signing-key publish <name> --repo <owner/repo> [--secret <NAME>] [--yes]"
  print_error "(name: lowercase letters, digits and single dashes, e.g. my-app; publish and backup ask on the terminal)"
  exit 1
}

parse_args() {
  ACTION="$1"
  NAME="$2"
  if [ $# -ge 2 ]; then shift 2; else shift $#; fi
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || usage; REPO="$2"; shift ;;
      --secret) [ $# -ge 2 ] || usage; SECRET="$2"; shift ;;
      --yes) YES=1 ;;
      *) usage ;;
    esac
    shift
  done
}

# Checks the arguments of the action before anything is touched.
validate_args() {
  # In other locales [a-z] also matches capitals, and My-App would share an account with my-app.
  local LC_ALL=C
  case "$ACTION" in
    create) ;;
    publish) [ -n "$REPO" ] || usage ;;
    show | backup) { [ -z "$REPO" ] && [ "$SECRET" = "$DEFAULT_SECRET" ] && [ "$YES" -eq 0 ]; } || usage ;;
    *) usage ;;
  esac
  # One dash between lowercase words, so a name maps to exactly one Keychain account.
  case "$NAME" in
    '' | -* | *- | *--* | *[!a-z0-9-]*) usage ;;
  esac
  [ "${#NAME}" -le 48 ] || usage
  if [ -n "$REPO" ]; then
    case "$REPO" in
      */*/* | */ | /* | *[!A-Za-z0-9._/-]*) usage ;;
      */*) ;;
      *) usage ;;
    esac
  fi
  secret_valid_name "$SECRET" || usage
  case "$SECRET" in
    GITHUB_*) usage ;;
  esac
  ACCOUNT="SIGNING_KEY_$(printf '%s' "$NAME" | tr 'a-z-' 'A-Z_')"
}

# Homebrew's openssl, which may not be in the PATH (macOS's own is LibreSSL). Tests set the variable.
fallback_openssl() {
  if [ -n "${KINGS_SIGNING_OPENSSL_FALLBACKS+set}" ]; then
    printf '%s\n' "$KINGS_SIGNING_OPENSSL_FALLBACKS"
  elif command -v brew > /dev/null; then
    printf '%s/bin/openssl\n' "$(brew --prefix 2> /dev/null)" "$(brew --prefix openssl@3 2> /dev/null)"
  fi
}

# An openssl that really generates Ed25519 keys: the PATH ones first, then the Homebrew one.
find_openssl() {
  local candidate
  for candidate in $(type -ap openssl) $(fallback_openssl); do
    if [ -x "$candidate" ] && "$candidate" genpkey -algorithm ed25519 -out /dev/null > /dev/null 2>&1; then
      OPENSSL="$candidate"
      return 0
    fi
  done
  print_error "No openssl with Ed25519 support found (macOS's built-in one is LibreSSL) — run: brew install openssl@3"
  exit 1
}

require_gh() {
  command -v gh > /dev/null || { print_error "gh not found. Install it with: brew install gh"; exit 1; }
}

# Hex of the bytes a base64 string decodes to.
hex_of_base64() {
  printf '%s' "$1" | base64 --decode 2> /dev/null | xxd -p | tr -d '\n'
}

# Sets KEY (base64 of the 32-byte seed) from a new openssl key. The pipelines run in subshells
# with pipefail, so a failing openssl isn't hidden by xxd or base64; the length is checked too.
generate_key() {
  local der
  der="$( (set -o pipefail; "$OPENSSL" genpkey -algorithm ed25519 -outform DER 2> /dev/null | xxd -p | tr -d '\n') )"
  if [ "${#der}" -ne 96 ] || [ "${der:0:32}" != "$PKCS8_PREFIX" ]; then
    print_error "openssl did not return an Ed25519 key"
    exit 1
  fi
  KEY="$( (set -o pipefail; printf '%s' "${der:32}" | xxd -r -p | base64) )"
  check_key_format
}

# KEY must be one line of base64 that decodes to exactly 32 bytes.
check_key_format() {
  local seed_hex
  seed_hex="$(hex_of_base64 "$KEY")"
  if [ "${#KEY}" -ne 44 ] || [ "${#seed_hex}" -ne 64 ]; then
    print_error "The key '$NAME' is not a base64 Ed25519 seed (44 characters, 32 bytes)"
    exit 1
  fi
}

# Sets PUBLIC (base64 of the 32-byte public key) from KEY, with the seed fed to openssl on stdin.
derive_public() {
  local spki
  spki="$( (set -o pipefail; printf '%s%s' "$PKCS8_PREFIX" "$(hex_of_base64 "$KEY")" | xxd -r -p \
    | "$OPENSSL" pkey -inform DER -pubout -outform DER 2> /dev/null | xxd -p | tr -d '\n') )"
  if [ "${#spki}" -ne 88 ] || [ "${spki:0:24}" != "$SPKI_PREFIX" ]; then
    print_error "openssl could not derive the public key"
    exit 1
  fi
  PUBLIC="$( (set -o pipefail; printf '%s' "${spki:24}" | xxd -r -p | base64) )"
}

# Reads the private key of NAME from the Keychain into KEY.
load_key() {
  KEY="$(secret_get "$ACCOUNT")"
  if [ -z "$KEY" ]; then
    print_error "No key named '$NAME' — run: kings signing-key create $NAME"
    exit 1
  fi
  check_key_format
}

# Whether the GitHub secret already exists in the repository (0 yes, 1 no, 2 couldn't tell).
remote_secret_exists() {
  local names
  if ! names="$(gh secret list --repo "$REPO" --json name --jq '.[].name')"; then
    print_error "Couldn't list the secrets of $REPO (is gh logged in, with access to it?)"
    return 2
  fi
  grep -qx "$SECRET" <<< "$names"
}

# Replacing a secret changes which key signs the next releases, so it is confirmed: --yes, or an
# answer on the terminal; without either, it refuses.
confirm_replace() {
  local answer
  [ "$YES" -eq 1 ] && return 0
  if [ ! -t 0 ]; then
    print_error "$SECRET already exists in $REPO; replacing it changes which key signs the next releases. Run it on a terminal or add --yes"
    return 1
  fi
  printf '%s already exists in %s; replacing it changes which key signs the next releases. Replace? [y/N] ' "$SECRET" "$REPO" >&2
  read -r answer
  case "$answer" in
    y | Y | yes | YES) ;;
    *) print_warn "Not replaced"; return 1 ;;
  esac
}

# Sends KEY to the GitHub Actions secret on stdin, so it is never an argument.
publish_key() {
  local exists
  remote_secret_exists
  exists=$?
  [ "$exists" -eq 2 ] && return 1
  if [ "$exists" -eq 0 ]; then
    confirm_replace || return 1
  fi
  if printf '%s' "$KEY" | gh secret set "$SECRET" --repo "$REPO" > /dev/null; then
    print_success "Key '$NAME' published as $SECRET in $REPO"
  else
    print_error "gh could not set $SECRET in $REPO"
    return 1
  fi
}

command_create() {
  if [ -n "$(secret_source "$ACCOUNT")" ]; then
    print_error "A key named '$NAME' already exists; it is never overwritten (use another name)"
    exit 1
  fi
  [ -n "$REPO" ] && require_gh
  find_openssl
  generate_key
  derive_public
  if ! printf '%s\n' "$KEY" | secret_add_stdin "$ACCOUNT"; then
    print_error "Couldn't store the key in the Keychain"
    exit 1
  fi
  print_success "Key '$NAME' created and stored in the Keychain (public key below)"
  printf '%s\n' "$PUBLIC"
  [ -n "$REPO" ] || return 0
  publish_key || {
    print_error "The key '$NAME' is in the Keychain but not published — run: kings signing-key publish $NAME --repo $REPO"
    exit 1
  }
}

command_show() {
  load_key
  find_openssl
  derive_public
  printf '%s\n' "$PUBLIC"
}

command_publish() {
  require_gh
  load_key
  publish_key || exit 1
}

# Empties the clipboard, but only when it still holds the key (the user may have copied something else).
clear_clipboard() {
  [ "$(pbpaste)" = "$KEY" ] && printf '' | pbcopy
}

command_backup() {
  if [ ! -t 0 ]; then
    print_error "backup needs a terminal: it waits for you to press Enter"
    exit 1
  fi
  if ! command -v pbcopy > /dev/null || ! command -v pbpaste > /dev/null; then
    print_error "pbcopy/pbpaste not found (macOS only)"
    exit 1
  fi
  load_key
  trap clear_clipboard EXIT
  trap 'exit 130' INT TERM
  printf '%s' "$KEY" | pbcopy
  print_info "Private key of '$NAME' copied. Paste it in your password manager, then press Enter to clear the clipboard."
  read -r _
  clear_clipboard
  trap - EXIT
  print_success "Clipboard cleared"
}

parse_args "$@"
validate_args

case "$ACTION" in
  create) command_create ;;
  show) command_show ;;
  publish) command_publish ;;
  backup) command_backup ;;
esac

if [ 1 = 1 ]; then
