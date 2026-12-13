#!/bin/bash
# Secrets never live in files. An environment variable with the secret's name wins;
# otherwise it comes from the macOS Keychain (service "kings", account = secret name).
#
#   secret_get <NAME>      prints the value, fails if not set
#   secret_source <NAME>   prints where it comes from: env, keychain or nothing
#   secret_set <NAME>      stores in the Keychain, prompting for the value
#   secret_add_stdin <NAME>  stores the value read from stdin, never overwriting an existing entry
#   secret_delete <NAME>   removes from the Keychain

KINGS_KEYCHAIN_SERVICE="kings"

# Letters, digits and _, not starting with a digit: a valid environment variable name.
secret_valid_name() {
  case "$1" in
    '' | [0-9]* | *[!A-Za-z0-9_]*) return 1 ;;
  esac
}

_secret_keychain() {
  security find-generic-password -s "$KINGS_KEYCHAIN_SERVICE" -a "$1" -w 2> /dev/null
}

secret_get() {
  secret_valid_name "$1" || return 1
  # ${!1} reads the variable whose name is in $1.
  if [ -n "${!1}" ]; then
    printf '%s\n' "${!1}"
    return 0
  fi
  _secret_keychain "$1"
}

secret_source() {
  secret_valid_name "$1" || return 1
  if [ -n "${!1}" ]; then
    echo env
  elif _secret_keychain "$1" > /dev/null; then
    echo keychain
  fi
}

secret_set() {
  secret_valid_name "$1" || return 1
  # -U updates an existing entry; -w last makes `security` prompt for the value.
  security add-generic-password -U -s "$KINGS_KEYCHAIN_SERVICE" -a "$1" -w
}

# The value comes from stdin and reaches `security` through its own stdin (`security -i`), never
# as an argument: arguments are readable by any process with `ps`. No -U, so an existing entry
# is never replaced. The value must be one line of base64-like characters, safe to put in the
# command line `security -i` parses. `security -i` can exit 0 after a failed command, so the
# result is read back.
secret_add_stdin() {
  local value
  secret_valid_name "$1" || return 1
  IFS= read -r value
  case "$value" in
    '' | *[!A-Za-z0-9+/=_.-]*) return 1 ;;
  esac
  printf 'add-generic-password -s %s -a %s -w "%s"\n' "$KINGS_KEYCHAIN_SERVICE" "$1" "$value" \
    | security -i > /dev/null 2>&1 || return 1
  [ "$(_secret_keychain "$1")" = "$value" ]
}

secret_delete() {
  secret_valid_name "$1" || return 1
  security delete-generic-password -s "$KINGS_KEYCHAIN_SERVICE" -a "$1" > /dev/null 2>&1
}
