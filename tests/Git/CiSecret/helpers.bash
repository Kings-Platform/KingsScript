#!/bin/bash
# Shared by the ci-secret tests: a config.env with placeholder values, a stateful fake Keychain
# (`security`, including `security -i`), a fake gh that knows scopes and org hooks, and the
# generic fakes for pbpaste, pbcopy, npx and openssl. Nothing real is ever touched.

export ANTHROPIC_KEY="sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAA"
export OAUTH_TOKEN="sk-ant-oat01-BBBBBBBBBBBBBBBBBBBBBBBB"
export WEBHOOK_SECRET="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

write_config() {
  mkdir -p "$KINGS_HOME" "$BATS_TEST_TMPDIR/worker"
  cat > "$KINGS_HOME/config.env" <<CFG
KINGS_CI_ORGS="org-one org-two"
KINGS_CI_ANTHROPIC_SERVICE="svc-anthropic"
KINGS_CI_CLAUDE_TOKEN_SERVICE="svc-token"
KINGS_CI_WEBHOOK_SERVICE="svc-webhook"
KINGS_CI_WORKER_DIR="$BATS_TEST_TMPDIR/worker"
KINGS_CI_WEBHOOK_URL="https://worker.example.com/github"
CFG
}

# Keychain entries are files named after the service in $KEYCHAIN; every call and every `-i`
# line is recorded. $FAKE_LOG/security.fail makes `-i` exit 0 without storing (as the real one can).
install_keychain() {
  cat > "$FAKE_BIN/security" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/security.calls"
if [ "\$1" = "-i" ]; then
  read -r line
  printf '%s\n' "\$line" >> "$FAKE_LOG/security.stdin"
  [ -f "$FAKE_LOG/security.fail" ] && exit 0
  eval "set -- \$line"
fi
command="\$1"; shift
service=""; value=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -s) service="\$2"; shift ;;
    -w) [ "\$command" = add-generic-password ] && { value="\$2"; shift; } ;;
  esac
  shift
done
case "\$command" in
  add-generic-password) printf '%s' "\$value" > "$KEYCHAIN/\$service" ;;
  find-generic-password) [ -f "$KEYCHAIN/\$service" ] || exit 44; cat "$KEYCHAIN/\$service"; printf '\n' ;;
esac
STUB
  chmod +x "$FAKE_BIN/security"
}

# gh: `auth status` prints $GH_SCOPES; `secret set` and `api` calls store their stdin in
# gh.stdin.N; `api orgs/<org>/hooks` (GET) prints $FAKE_LOG/hooks.<org> when it exists;
# $FAKE_LOG/gh.fail makes secret set fail.
install_gh() {
  cat > "$FAKE_BIN/gh" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/gh.calls"
n="\$(wc -l < "$FAKE_LOG/gh.calls" | tr -d ' ')"
case "\$1" in
  auth) printf '%s\n' "Token scopes: \$GH_SCOPES"; exit 0 ;;
  secret) cat > "$FAKE_LOG/gh.stdin.\$n"; [ -f "$FAKE_LOG/gh.fail" ] && exit 1; exit 0 ;;
  api)
    case "\$*" in
      *-X*) cat > "$FAKE_LOG/gh.stdin.\$n" ;;
      *) cat "$FAKE_LOG/hooks.\$(echo "\$2" | cut -d/ -f2)" 2> /dev/null ;;
    esac
    ;;
esac
exit 0
STUB
  chmod +x "$FAKE_BIN/gh"
  export GH_SCOPES="repo, admin:org_hook"
}

clipboard() {
  fake_returns pbpaste --stdout "$1"
  fake_install pbcopy
}

setup() {
  common_setup
  export KEYCHAIN="$BATS_TEST_TMPDIR/keychain"
  mkdir -p "$KEYCHAIN" "$FAKE_LOG"
  export USER="tester"
  write_config
  install_keychain
  install_gh
  fake_reads_stdin npx
  fake_returns openssl --stdout "$WEBHOOK_SECRET"
}

# assert_not_leaked <secret>: not in any recorded argument list, output, log or file under HOME.
assert_not_leaked() {
  [[ "${output:-}" != *"$1"* ]] || return 1
  ! grep -qF -- "$1" "$FAKE_LOG"/*.calls 2> /dev/null
  ! grep -rqF -- "$1" "$HOME" 2> /dev/null
}
