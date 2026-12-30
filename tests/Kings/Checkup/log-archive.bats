# Scripts/Kings/Checkup/Tasks/log-archive.sh: monthly archive of the daily logs.
# Runs in a throwaway $KINGS_HOME/logs; zip is the real tool except in the failure case.
#
# Scenario map:
#   nothing      no logs folder -> exit 0; empty folder -> exit 0, no zip
#   archive      a past month's daily logs go into logs/YYYY-MM.zip and the .log files are removed;
#                the log says so
#   current      the current month's logs stay as they are
#   catch up     several pending months -> one zip each, in a single run
#   ignored      files that are not YYYY-MM-DD.log (zips, notes, backups) are left alone
#   existing     a month already zipped gets the new logs added, the old entries stay
#   failure      zip fails -> exit 1, the logs stay, later months are not touched

load ../../helpers/common

LOG_ARCHIVE="$SCRIPTS_DIR/Kings/Checkup/Tasks/log-archive.sh"

mklog() {
  mkdir -p "$KINGS_HOME/logs"
  printf '%s\n' "$1" > "$KINGS_HOME/logs/$1.log"
}

@test "log-archive without a logs folder exits 0" {
  # Given
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_success
  assert_not_exist "$KINGS_HOME/logs"
}

@test "log-archive with an empty logs folder creates no zip" {
  # Given
  mkdir -p "$KINGS_HOME/logs"
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_success
  [ -z "$(ls "$KINGS_HOME/logs")" ]
}

@test "log-archive zips a past month's logs and removes them" {
  # Given
  mklog 2001-03-01
  mklog 2001-03-15
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_success
  assert_exist "$KINGS_HOME/logs/2001-03.zip"
  assert_not_exist "$KINGS_HOME/logs/2001-03-01.log"
  assert_not_exist "$KINGS_HOME/logs/2001-03-15.log"
  run unzip -Z1 "$KINGS_HOME/logs/2001-03.zip"
  assert_output "$(printf '2001-03-01.log\n2001-03-15.log')"
  run grep -c "Archived 2001-03 logs into 2001-03.zip" "$(today_log)"
  assert_output "1"
}

@test "log-archive leaves the current month's logs alone" {
  # Given
  mklog "$(date +%Y-%m)-01"
  mklog 2001-03-01
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_success
  assert_exist "$KINGS_HOME/logs/$(date +%Y-%m)-01.log"
  assert_not_exist "$KINGS_HOME/logs/$(date +%Y-%m).zip"
}

@test "log-archive catches up several pending months in one run" {
  # Given
  mklog 2000-12-31
  mklog 2001-01-01
  mklog 2001-02-10
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_success
  assert_exist "$KINGS_HOME/logs/2000-12.zip"
  assert_exist "$KINGS_HOME/logs/2001-01.zip"
  assert_exist "$KINGS_HOME/logs/2001-02.zip"
  [ -z "$(ls "$KINGS_HOME/logs" | grep '^2001-0[12]-')" ]
}

@test "log-archive ignores files that are not daily logs" {
  # Given
  mklog 2001-03-01
  printf 'x\n' > "$KINGS_HOME/logs/notes.txt"
  printf 'x\n' > "$KINGS_HOME/logs/2001-03-02.log.bak"
  printf 'x\n' > "$KINGS_HOME/logs/2001-04.log"
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_success
  assert_exist "$KINGS_HOME/logs/notes.txt"
  assert_exist "$KINGS_HOME/logs/2001-03-02.log.bak"
  assert_exist "$KINGS_HOME/logs/2001-04.log"
  assert_not_exist "$KINGS_HOME/logs/2001-04.zip"
  run unzip -Z1 "$KINGS_HOME/logs/2001-03.zip"
  assert_output "2001-03-01.log"
}

@test "log-archive adds to a month's zip that already exists" {
  # Given
  mklog 2001-03-01
  "$LOG_ARCHIVE"
  mklog 2001-03-20
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_success
  run unzip -Z1 "$KINGS_HOME/logs/2001-03.zip"
  assert_output "$(printf '2001-03-01.log\n2001-03-20.log')"
  assert_not_exist "$KINGS_HOME/logs/2001-03-20.log"
}

@test "log-archive exits 1 when zip fails and keeps the logs" {
  # Given
  mklog 2001-03-01
  mklog 2001-04-01
  fake_returns zip --exit 1
  # When
  run "$LOG_ARCHIVE"
  # Then
  assert_failure 1
  assert_exist "$KINGS_HOME/logs/2001-03-01.log"
  assert_exist "$KINGS_HOME/logs/2001-04-01.log"
  [ "$(fake_calls zip | wc -l | tr -d ' ')" = "1" ]
}
