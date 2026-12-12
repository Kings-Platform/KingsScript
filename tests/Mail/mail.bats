# Scripts/Mail/Gmail/mail.sh: `kings mail send|attachments|auth|status`, the entry that prepares the venv
# and hands over to gmail.py. python3, pip and the venv's python are fakes: no mail is read or sent,
# no network is reached, the Keychain is never touched.
#
# Scenario map:
#   usage       no subcommand, unknown subcommand -> exit 1, usage on stderr, no venv created
#   each action send, attachments, auth, status run gmail.py from the venv with every argument, in order
#   venv        up to date -> reused without pip; no venv yet -> created and requirements installed;
#               pip failing -> exit 1 with the message and gmail.py never runs
#   exit code   the python script's exit code is the command's

load ../helpers/common

setup() {
  common_setup
  VENV="$KINGS_HOME/venvs/mail"
  fake_install python3
  fake_install_at "$VENV/bin/python"
  fake_install_at "$VENV/bin/pip"
  # The venv is current: same requirements as the stamp.
  cp "$SCRIPTS_DIR/Mail/Gmail/requirements.txt" "$VENV/.requirements"
}

@test "mail without a subcommand exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings mail
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings mail send|attachments|auth|status"* ]] || false
  fake_assert_not_called python
  fake_assert_not_called python3
}

@test "mail unknown subcommand exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings mail forward --to a@b.c
  # Then
  [[ "$stderr" == *"Usage: kings mail send|attachments|auth|status"* ]] || false
  fake_assert_not_called python
}

@test "mail runs gmail.py from the venv with every argument" {
  # Given
  local action
  for action in send attachments auth status; do
    # When
    run kings mail "$action" --to "a@b.c" --subject "Hi there"
    # Then
    assert_success
  done
  [ "$(fake_calls python | wc -l | tr -d ' ')" = "4" ]
  fake_assert_called python "$SCRIPTS_DIR/Mail/Gmail/gmail.py send --to a@b.c --subject Hi there"
  fake_assert_called python "$SCRIPTS_DIR/Mail/Gmail/gmail.py status --to a@b.c --subject Hi there"
  fake_assert_not_called pip
}

@test "mail returns the exit code of gmail.py" {
  # Given
  fake_returns python --exit 4
  # When
  run kings mail status
  # Then
  assert_failure 4
}

@test "mail creates the venv and installs the requirements when there is none" {
  # Given no stamp
  rm "$VENV/.requirements"
  # When
  run kings mail status
  # Then
  assert_success
  fake_assert_called python3 "-m venv $VENV"
  fake_assert_called pip "install --quiet --upgrade -r $SCRIPTS_DIR/Mail/Gmail/requirements.txt"
  fake_assert_called python "$SCRIPTS_DIR/Mail/Gmail/gmail.py status"
}

@test "mail exits 1 and does not run gmail.py when the install fails" {
  # Given
  rm "$VENV/.requirements"
  fake_returns pip --exit 1
  # When
  run -1 --separate-stderr kings mail send
  # Then
  [[ "$stderr" == *"Could not install the mail dependencies"* ]] || false
  fake_assert_not_called python
}
