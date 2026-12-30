# Scripts/Git/PRReview/pr-review.sh: `kings git-prreview <PR>`, the review comments as a markdown table.
# gh is a stub (the real one never runs): `gh repo view` answers the repository, `gh api` applies
# the script's own --jq filter with the real jq to a JSON fixture of the comments, so the filter
# (newline collapse, 80 character cut, columns) is tested for real. Skipped when jq is missing.
#
# Scenario map:
#   usage        no PR number -> exit 1, usage on stderr, gh not called
#   gh missing   exit 1 with the install hint
#   repo         `gh repo view` fails -> exit 1, comments not requested
#   table        header, then one row per comment: sequence, GitHub id, body, reviewer, blank
#                difficulty, "pending"; the API path has the repo and the PR number
#   body         line breaks become spaces; cut at 80 characters
#   empty        a PR with no comments -> header only, exit 0
#   pages        every page of comments is requested (--paginate)
#   api failure  gh api fails (PR does not exist, no access) -> exit 1 and no table

load ../helpers/common
load helpers

install_gh_stub() {
  cat > "$FAKE_BIN/gh" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/gh.calls"
case "\$1 \$2" in
  "repo view")
    [ -f "$BATS_TEST_TMPDIR/gh-repo-fail" ] && { echo "no repo" >&2; exit 1; }
    echo "acme/widgets" ;;
  api*)
    [ -f "$BATS_TEST_TMPDIR/gh-api-fail" ] && { echo "HTTP 404" >&2; exit 1; }
    jq=""
    while [ \$# -gt 0 ]; do [ "\$1" = "--jq" ] && jq="\$2"; shift; done
    jq -r "\$jq" "$BATS_TEST_TMPDIR/comments.json" ;;
esac
STUB
  chmod +x "$FAKE_BIN/gh"
  mkdir -p "$FAKE_LOG"
}

comments() {
  printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/comments.json"
}

@test "git-prreview without a PR number exits 1 with usage" {
  # Given
  install_gh_stub
  # When
  run --separate-stderr kings git-prreview
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage: kings git-prreview <PR number>"* ]] || false
  fake_assert_not_called gh
}

@test "git-prreview without gh exits 1 with the install hint" {
  # Given a PATH where gh does not exist (CI runners ship gh in /usr/bin, so link everything but it)
  local bin="$BATS_TEST_TMPDIR/no-gh" dir tool
  mkdir -p "$bin"
  for dir in /usr/bin /bin; do
    for tool in "$dir"/*; do
      # -fn and no failure: /bin and /usr/bin overlap, and some entries are dangling or directory links.
      [ "${tool##*/}" = gh ] || ln -sfn "$tool" "$bin/${tool##*/}" 2> /dev/null || true
    done
  done
  PATH="$FAKE_BIN:$bin"
  # When
  run kings git-prreview 12
  # Then
  assert_failure 1
  assert_output --partial "GitHub CLI not found. Install it with: brew install gh"
}

@test "git-prreview exits 1 when the repository can't be read" {
  # Given
  install_gh_stub
  touch "$BATS_TEST_TMPDIR/gh-repo-fail"
  # When
  run --separate-stderr kings git-prreview 12
  # Then
  assert_failure 1
  assert_output ""
  [ "$(fake_calls gh | wc -l | tr -d ' ')" = "1" ]
}

@test "git-prreview prints one table row per comment" {
  # Given
  command -v jq > /dev/null || skip "jq is required"
  install_gh_stub
  comments '[{"id":111,"body":"Rename this","user":{"login":"ana"}},{"id":222,"body":"Why?","user":{"login":"bob"}}]'
  # When
  run kings git-prreview 12
  # Then
  assert_success
  assert_output "$(printf '| ID | GitHub ID | Comment | Reviewer | Difficulty | Status |\n|---|---|---|---|---|---|\n| 1 | 111 | Rename this | ana | | pending |\n| 2 | 222 | Why? | bob | | pending |')"
  fake_assert_called gh "repo view --json nameWithOwner --jq .nameWithOwner"
  grep -q '^api repos/acme/widgets/pulls/12/comments ' "$FAKE_LOG/gh.calls"
}

@test "git-prreview collapses line breaks and cuts the body at 80 characters" {
  # Given
  command -v jq > /dev/null || skip "jq is required"
  install_gh_stub
  long="$(printf 'x%.0s' $(seq 1 100))"
  comments "[{\"id\":1,\"body\":\"line one\\r\\nline two\\nline three\",\"user\":{\"login\":\"ana\"}},{\"id\":2,\"body\":\"$long\",\"user\":{\"login\":\"bob\"}}]"
  # When
  run kings git-prreview 12
  # Then
  assert_success
  assert_line "| 1 | 1 | line one line two line three | ana | | pending |"
  assert_line "| 2 | 2 | $(printf 'x%.0s' $(seq 1 80)) | bob | | pending |"
}

@test "git-prreview with no comments prints only the header" {
  # Given
  command -v jq > /dev/null || skip "jq is required"
  install_gh_stub
  comments '[]'
  # When
  run kings git-prreview 12
  # Then
  assert_success
  assert_output "$(printf '| ID | GitHub ID | Comment | Reviewer | Difficulty | Status |\n|---|---|---|---|---|---|')"
}

@test "git-prreview asks for every page of comments" {
  # Given
  command -v jq > /dev/null || skip "jq is required"
  install_gh_stub
  comments '[]'
  # When
  run kings git-prreview 12
  # Then
  assert_success
  grep -q -- '--paginate' "$FAKE_LOG/gh.calls"
}

@test "git-prreview exits 1 without a table when the comments can't be read" {
  # Given a PR that does not exist
  install_gh_stub
  touch "$BATS_TEST_TMPDIR/gh-api-fail"
  # When
  run --separate-stderr kings git-prreview 999
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Couldn't read the comments of PR 999"* ]] || false
}
