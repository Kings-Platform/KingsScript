#!/bin/bash
# Shared by the signing-key tests: a stateful fake Keychain (`security`, including `security -i`),
# fakes for gh, pbcopy and pbpaste, a pseudo-terminal runner, and the lookup of a real openssl
# with Ed25519 for the tests that generate and verify keys. Nothing real is ever touched.

# Real openssl with Ed25519, found the way the script does; empty when the machine has none.
find_real_openssl() {
  local candidate
  for candidate in $(type -ap openssl) /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do
    if "$candidate" genpkey -algorithm ed25519 -out /dev/null 2> /dev/null; then
      printf '%s' "$candidate"
      return 0
    fi
  done
}

require_ed25519() {
  [ -n "$REAL_OPENSSL" ] || skip "no openssl with Ed25519 on this machine"
}

# The Keychain: entries are files in $KEYCHAIN. Argument calls and `security -i` commands are
# recorded (calls, stdin); -i with FAKE_SECURITY_FAIL set exits 1 without storing.
install_keychain() {
  cat > "$FAKE_BIN/security" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/security.calls"
if [ "\$1" = "-i" ]; then
  read -r line
  printf '%s\n' "\$line" >> "$FAKE_LOG/security.stdin"
  [ -f "$FAKE_LOG/security.fail" ] && exit 1
  eval "set -- \$line"
fi
command="\$1"; shift
account=""; value=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -a) account="\$2"; shift ;;
    -w) [ "\$command" = add-generic-password ] && { value="\$2"; shift; } ;;
  esac
  shift
done
case "\$command" in
  add-generic-password) [ -f "$KEYCHAIN/\$account" ] && exit 45; printf '%s' "\$value" > "$KEYCHAIN/\$account" ;;
  find-generic-password) [ -f "$KEYCHAIN/\$account" ] || exit 44; cat "$KEYCHAIN/\$account"; printf '\n' ;;
esac
STUB
  chmod +x "$FAKE_BIN/security"
}

# gh: `secret list` prints the names in $FAKE_LOG/gh.secrets; `secret set` stores its stdin in
# gh.stdin.N. gh.list.fail / gh.set.fail make that subcommand exit 1.
install_gh() {
  cat > "$FAKE_BIN/gh" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/gh.calls"
case "\$2" in
  list) [ -f "$FAKE_LOG/gh.list.fail" ] && exit 1; cat "$FAKE_LOG/gh.secrets" 2> /dev/null ;;
  set)
    n="\$(grep -c ' set ' "$FAKE_LOG/gh.calls")"
    cat > "$FAKE_LOG/gh.stdin.\$n"
    [ -f "$FAKE_LOG/gh.set.fail" ] && exit 1
    ;;
esac
exit 0
STUB
  chmod +x "$FAKE_BIN/gh"
  : > "$FAKE_LOG/gh.secrets"
}

# The clipboard is the file $CLIPBOARD; with $FAKE_LOG/clip.changed pbpaste reports other text,
# as if the user had copied something else meanwhile.
install_clipboard() {
  cat > "$FAKE_BIN/pbcopy" <<STUB
#!/bin/bash
printf 'pbcopy\n' >> "$FAKE_LOG/pbcopy.calls"
cat > "$CLIPBOARD"
STUB
  cat > "$FAKE_BIN/pbpaste" <<STUB
#!/bin/bash
if [ -f "$FAKE_LOG/clip.changed" ]; then printf 'something else'; else cat "$CLIPBOARD"; fi
STUB
  chmod +x "$FAKE_BIN/pbcopy" "$FAKE_BIN/pbpaste"
}

# run_in_pty <typed line> <command...>: like `run`, with a terminal on stdin and stdout.
run_in_pty() {
  command -v python3 > /dev/null || skip "python3 needed for a pseudo-terminal"
  run python3 -I "$BATS_TEST_DIRNAME/pty_run.py" "$@"
}

setup() {
  common_setup
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  export KEYCHAIN="$BATS_TEST_TMPDIR/keychain"
  export CLIPBOARD="$BATS_TEST_TMPDIR/clipboard"
  mkdir -p "$TMPDIR" "$KEYCHAIN" "$FAKE_LOG"
  REAL_OPENSSL="$(find_real_openssl)"
  export KINGS_SIGNING_OPENSSL_FALLBACKS="$REAL_OPENSSL"
  install_keychain
  install_gh
  install_clipboard
}

# The stored private key of an account.
stored_key() {
  cat "$KEYCHAIN/$1"
}

# assert_no_key <key>: the key is nowhere a command could have leaked it: not in the output of the
# last run, not in any recorded argument list, not in the log, not in any file under HOME or TMPDIR.
assert_no_key() {
  [[ "${output:-}" != *"$1"* ]] || return 1
  [[ "${stderr:-}" != *"$1"* ]] || return 1
  ! grep -rqF -- "$1" "$FAKE_LOG"/*.calls "$KINGS_HOME" "$HOME" "$TMPDIR" 2> /dev/null
}
