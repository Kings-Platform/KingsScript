# Scripts/Git/CiSecret/ci-secret.sh github-webhook: generated secret to Keychain, Cloudflare and org webhooks.
#
# Scenario map:
#   happy      scope ok -> secret from openssl -> Keychain (stdin) -> wrangler secret put on stdin ->
#              webhook created in each org without one
#   update     an org that already has a webhook with the worker URL -> PATCH it
#   scope      gh without admin:org_hook -> exit 1 printing the gh auth refresh command, nothing generated
#   login      wrangler not authenticated -> wrangler login first; authenticated -> no login
#   folder     missing worker folder -> exit 1
#   failures   wrangler secret put failing -> exit 1, no webhook written
#   leaks      the secret is only on stdin of security, wrangler and gh; the body has the URL and event

load ../../helpers/common
load helpers

@test "github-webhook creates a webhook in each org and stores the secret everywhere" {
  # Given
  fake_returns npx --stdout "authenticated"
  fake_reads_stdin npx
  # When
  run --separate-stderr kings ci-secret github-webhook
  # Then
  assert_success
  assert_equal "$(cat "$KEYCHAIN/svc-webhook")" "$WEBHOOK_SECRET"
  fake_assert_called npx "--no-install wrangler secret put GITHUB_WEBHOOK_SECRET"
  assert_equal "$(fake_stdin npx 2)" "$WEBHOOK_SECRET"
  fake_assert_called gh "api -X POST orgs/org-one/hooks --input -"
  fake_assert_called gh "api -X POST orgs/org-two/hooks --input -"
  grep -q '"events":\["workflow_run"\]' "$FAKE_LOG"/gh.stdin.*
  grep -q '"url":"https://worker.example.com/github"' "$FAKE_LOG"/gh.stdin.*
  grep -q "\"secret\":\"$WEBHOOK_SECRET\"" "$FAKE_LOG"/gh.stdin.*
  assert_not_leaked "$WEBHOOK_SECRET"
}

@test "github-webhook updates the webhook an org already has" {
  # Given
  printf '41\n' > "$FAKE_LOG/hooks.org-one"
  # When
  run kings ci-secret github-webhook
  # Then
  assert_success
  fake_assert_called gh "api -X PATCH orgs/org-one/hooks/41 --input -"
  fake_assert_called gh "api -X POST orgs/org-two/hooks --input -"
}

@test "github-webhook without the admin:org_hook scope tells the command and generates nothing" {
  # Given
  export GH_SCOPES="repo, admin:org"
  # When
  run --separate-stderr kings ci-secret github-webhook
  # Then
  assert_failure 1
  [[ "$stderr" == *"gh auth refresh -h github.com -s admin:org_hook"* ]]
  fake_assert_not_called openssl
  fake_assert_not_called npx
}

@test "github-webhook logs in to wrangler when it is not authenticated" {
  # Given
  fake_returns npx --stdout "You are not authenticated"
  fake_reads_stdin npx
  # When
  run kings ci-secret github-webhook
  # Then
  assert_success
  fake_assert_called npx "--no-install wrangler login"
}

@test "github-webhook does not log in when wrangler is authenticated" {
  # Given
  fake_returns npx --stdout "authenticated as someone"
  # When
  run kings ci-secret github-webhook
  # Then
  assert_success
  ! grep -qx -- "--no-install wrangler login" "$FAKE_LOG/npx.calls"
}

@test "github-webhook with a missing worker folder exits 1" {
  # Given
  rmdir "$BATS_TEST_TMPDIR/worker"
  # When
  run --separate-stderr kings ci-secret github-webhook
  # Then
  assert_failure 1
  [[ "$stderr" == *"Worker folder not found"* ]]
  fake_assert_not_called openssl
}

@test "github-webhook stops before the webhooks when Cloudflare refuses the secret" {
  # Given
  fake_returns npx --exit 1
  # When
  run --separate-stderr kings ci-secret github-webhook
  # Then
  assert_failure 1
  ! grep -q -- "api -X" "$FAKE_LOG/gh.calls"
}
