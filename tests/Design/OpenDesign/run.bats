# Scripts/Design/OpenDesign/open-design.sh: `kings open-design run`, after the arguments pass
# (run-args.bats). Scenario map: see usage.bats. The daemon is the curl fake with the routes of
# run_world; successive answers use route_seq. Nothing waits: sleep is a fake that counts.

load ../../helpers/common
load helpers

@test "run prints status, ids, the reply and only the files written since it started" {
  # Given a daemon that has the project and a conversation
  run_world
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_output "Status: succeeded
Project: p1
Conversation: c1

Reply:
Done

Files:
  new.html  /work/new.html"
  [[ "$stderr" == *"Run r1 started; polling every 5s"* ]]
}

@test "run sends the prompt text with the agent, project, conversation and design mode" {
  # Given
  run_world
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  body="$(request_body 'POST /api/runs')"
  assert_equal "$(jq -r '.agentId' <<< "$body")" "claude"
  assert_equal "$(jq -r '.message' <<< "$body")" "Make a landing page"
  assert_equal "$(jq -r '.currentPrompt' <<< "$body")" "Make a landing page"
  assert_equal "$(jq -r '.projectId' <<< "$body")" "p1"
  assert_equal "$(jq -r '.conversationId' <<< "$body")" "c1"
  assert_equal "$(jq -r '.sessionMode' <<< "$body")" "design"
  assert_equal "$(request_count 'POST /api/projects/p1/conversations')" "0"
}

@test "run finds the project by id as well as by name" {
  # Given
  run_world
  # When
  run kings open-design run --project p1 --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_output --partial "Project: p1"
  assert_equal "$(request_count 'POST /api/projects')" "0"
}

@test "run creates the project with a lowercase uuid when the name is new" {
  # Given an empty project list
  run_world
  route GET /api/projects '{"projects":[]}'
  newid="abcdef12-3456-7890-abcd-ef1234567890"
  route POST /api/projects "{\"project\":{\"id\":\"$newid\"}}"
  route POST "/api/projects/$newid/conversations" '{"conversation":{"id":"c9"}}'
  route GET "/api/projects/$newid/conversations/c9/messages" '{"messages":[{"role":"assistant","content":"ok","runStatus":"succeeded"}]}'
  route GET "/api/projects/$newid/files" '{"files":[]}'
  # When
  run --separate-stderr kings open-design run --project fresh --prompt "$PROMPT"
  # Then
  assert_success
  [[ "$stderr" == *"Created project 'fresh' ($newid)"* ]]
  assert_equal "$(request_body 'POST /api/projects')" "{\"id\":\"$newid\",\"name\":\"fresh\",\"skipDiscoveryBrief\":true}"
  assert_output --partial "Project: $newid"
}

@test "run exits 1 when the project cannot be created" {
  # Given the list works but the creation is refused
  run_world
  route GET /api/projects '{"projects":[]}'
  # When
  run --separate-stderr kings open-design run --project fresh --prompt "$PROMPT"
  # Then
  assert_failure 1
  [[ "$stderr" == *"Could not create project 'fresh'"* ]]
  assert_equal "$(request_count 'POST /api/runs')" "0"
}

@test "run exits 1 without creating a project when the project list cannot be read" {
  # Given a daemon that answers health but fails the list
  run_world
  rm "$OD_STATE/routes/GET__api_projects"
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT"
  # Then
  assert_failure 1
  [[ "$stderr" == *"Could not list the projects"* ]]
  assert_equal "$(request_count 'POST /api/projects')" "0"
  assert_equal "$(request_count 'POST /api/runs')" "0"
}

@test "run creates a conversation titled after the prompt file by default" {
  # Given
  run_world
  # When
  run kings open-design run --project demo --prompt "$PROMPT"
  # Then
  assert_success
  assert_equal "$(request_body 'POST /api/projects/p1/conversations')" '{"title":"design-brief"}'
  assert_output --partial "Conversation: c1"
}

@test "run --new-conversation titles the conversation as asked" {
  # Given
  run_world
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --new-conversation "Landing v2"
  # Then
  assert_success
  assert_equal "$(request_body 'POST /api/projects/p1/conversations')" '{"title":"Landing v2"}'
}

@test "run exits 1 when the conversation cannot be created" {
  # Given an answer without a conversation id
  run_world
  route POST /api/projects/p1/conversations '{}'
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT"
  # Then
  assert_failure 1
  [[ "$stderr" == *"Could not create the conversation"* ]]
  assert_equal "$(request_count 'POST /api/runs')" "0"
}

@test "run exits 1 when the daemon refuses the run" {
  # Given an answer without a run id
  run_world
  route POST /api/runs '{"error":"busy"}'
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_failure 1
  [[ "$stderr" == *"The daemon refused the run"* ]]
  assert_equal "$(request_count 'GET /api/runs/r1')" "0"
}

@test "run exits 1 when the daemon fails the run request" {
  # Given
  run_world
  rm "$OD_STATE/routes/POST__api_runs"
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_failure 1
  [[ "$stderr" == *"The daemon refused the run"* ]]
}

@test "run polls every 5 seconds while the run is queued or running" {
  # Given a run that is queued, then running, then done
  run_world
  route_seq GET /api/runs/r1 '{"status":"queued"}' '{"status":"running"}' '{"status":"succeeded"}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_equal "$(request_count 'GET /api/runs/r1')" "3"
  fake_assert_called sleep "5"
  assert_output --partial "Status: succeeded"
}

@test "run exits 124 when the run is still going after --timeout" {
  # Given a run that never ends
  run_world
  route GET /api/runs/r1 '{"status":"running"}'
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1 --timeout 10
  # Then
  assert_failure 124
  [[ "$stderr" == *"Run r1 still running after 10s"* ]]
  assert_equal "$output" ""
  assert_equal "$(request_count 'GET /api/runs/r1')" "3"
  assert_equal "$(request_count 'GET /api/projects/p1/conversations/c1/messages')" "0"
}

@test "run with --timeout 0 gives up at the first poll of a running run" {
  # Given
  run_world
  route GET /api/runs/r1 '{"status":"running"}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1 --timeout 0
  # Then
  assert_failure 124
  assert_equal "$(request_count 'GET /api/runs/r1')" "1"
}

@test "run exits 1 when the run status cannot be read" {
  # Given a daemon that fails the status request
  run_world
  rm "$OD_STATE/routes/GET__api_runs_r1"
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_failure 1
  [[ "$stderr" == *"Could not read run r1"* ]]
}

@test "run waits for a follow-up run the daemon chained after the posted one" {
  # Given the message count grows on the second poll and the new assistant message is still running
  run_world
  route_seq GET /api/projects/p1/conversations/c1/messages \
    '{"messages":[{"role":"assistant","content":"plan","runStatus":"succeeded"}]}' \
    '{"messages":[{"role":"assistant","content":"plan","runStatus":"succeeded"},{"role":"assistant","content":"","runStatus":"running"}]}' \
    '{"messages":[{"role":"assistant","content":"plan","runStatus":"succeeded"},{"role":"assistant","content":"built it","runStatus":"succeeded"}]}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_equal "$(request_count 'GET /api/projects/p1/conversations/c1/messages')" "3"
  assert_output --partial "Reply:
built it"
}

@test "run keeps polling while an assistant message is still queued even if the count is stable" {
  # Given
  run_world
  route_seq GET /api/projects/p1/conversations/c1/messages \
    '{"messages":[{"role":"assistant","content":"","runStatus":"queued"}]}' \
    '{"messages":[{"role":"assistant","content":"","runStatus":"queued"}]}' \
    '{"messages":[{"role":"assistant","content":"late","runStatus":"succeeded"}]}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_equal "$(request_count 'GET /api/projects/p1/conversations/c1/messages')" "3"
  assert_output --partial "late"
}

@test "run exits 1 instead of looping when the conversation cannot be read" {
  # Given a daemon that fails the messages request
  run_world
  rm "$OD_STATE/routes/GET__api_projects_p1_conversations_c1_messages"
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_failure 1
  [[ "$stderr" == *"Could not read the conversation"* ]]
}

@test "run builds the reply from text events when the message content is empty" {
  # Given an assistant message streamed as events
  run_world
  route GET /api/projects/p1/conversations/c1/messages \
    '{"messages":[{"role":"assistant","content":"","runStatus":"succeeded","events":[{"kind":"tool","text":"x"},{"kind":"text","text":"Hello "},{"kind":"text","text":"world"}]}]}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_output --partial "Reply:
Hello world"
}

@test "run strips od-done markers and leading blank lines from the reply" {
  # Given
  run_world
  route GET /api/projects/p1/conversations/c1/messages \
    '{"messages":[{"role":"assistant","content":"\n\nAll set <od-done status=\"ok\"> now","runStatus":"succeeded"}]}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_output --partial "Reply:
All set  now"
  refute_output --partial "od-done"
}

@test "run replies with the last assistant message" {
  # Given two assistant messages
  run_world
  route GET /api/projects/p1/conversations/c1/messages \
    '{"messages":[{"role":"assistant","content":"first","runStatus":"succeeded"},{"role":"user","content":"u","runStatus":"succeeded"},{"role":"assistant","content":"second","runStatus":"succeeded"}]}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_output --partial "Reply:
second"
  refute_output --partial "first"
}

@test "run lists no files when none was written since it started" {
  # Given
  run_world
  route GET /api/projects/p1/files '{"files":[{"name":"old.html","localPath":"/work/old.html","mtime":1000}]}'
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  assert_output --regexp 'Files:$'
  refute_output --partial "old.html"
}

@test "run that ends failed still prints the result, then exits 1" {
  # Given
  run_world
  route GET /api/runs/r1 '{"status":"failed"}'
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_failure 1
  assert_output --partial "Status: failed"
  assert_output --partial "new.html  /work/new.html"
  [[ "$stderr" == *"Run ended as failed"* ]]
}

@test "run that ends canceled exits 1" {
  # Given
  run_world
  route GET /api/runs/r1 '{"status":"canceled"}'
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_failure 1
  [[ "$stderr" == *"Run ended as canceled"* ]]
}

@test "run starts the daemon first when it is not running" {
  # Given the daemon comes up once node is launched
  run_world
  rm "$OD_STATE/listener"
  touch "$OD_STATE/health.when-started"
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  [[ "$stderr" == *"OpenDesign started (v1.2.3)"* ]]
  fake_assert_called node "apps/daemon/bin/od.mjs --no-open"
  assert_output --partial "Status: succeeded"
}

@test "run with only a web launcher alive cannot reach the default port and exits 1" {
  # Given the launcher is up but nothing answers on the port
  run_world
  rm "$OD_STATE/listener"
  touch "$OD_STATE/health.when-started"
  rm "$OD_STATE/routes/GET__api_projects"
  launcher_up
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_failure 1
  [[ "$stderr" == *"OpenDesign web UI is already running"* ]]
  [[ "$stderr" == *"Could not list the projects"* ]]
  fake_assert_not_called node
}

@test "run on a custom port talks to that port" {
  # Given
  export KINGS_OD_PORT=9123
  run_world
  # When
  run kings open-design run --project demo --prompt "$PROMPT" --conversation c1
  # Then
  assert_success
  grep -q "http://127.0.0.1:9123/api/runs" "$FAKE_LOG/curl.calls"
  run ! grep -q "7456" "$FAKE_LOG/curl.calls"
}
