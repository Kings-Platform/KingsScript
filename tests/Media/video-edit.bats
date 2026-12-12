# Scripts/Media/Video/video-edit.sh: `kings video-edit ...`, the entry that checks ffmpeg, prepares the venv
# and hands over to video_edit.py. ffmpeg, python3, pip and the venv's python are fakes.
#
# Scenario map:
#   ffmpeg      missing -> exit 1 with the install hint, nothing else runs
#   happy       runs video_edit.py from the venv with every argument, in order
#   venv        up to date -> reused; none yet -> created and requirements installed; pip failing -> exit 1
#   exit code   the python script's exit code is the command's

load ../helpers/common

setup() {
  common_setup
  VENV="$KINGS_HOME/venvs/video"
  fake_install ffmpeg
  fake_install python3
  fake_install_at "$VENV/bin/python"
  fake_install_at "$VENV/bin/pip"
  cp "$SCRIPTS_DIR/Media/Video/requirements.txt" "$VENV/.requirements"
}

@test "video-edit without ffmpeg exits 1 with the install hint" {
  # Given
  rm "$FAKE_BIN/ffmpeg"
  path_without ffmpeg
  # When
  run -1 --separate-stderr kings video-edit clip.mov --name demo
  # Then
  [[ "$stderr" == *"ffmpeg is required: brew install ffmpeg"* ]] || false
  fake_assert_not_called python
  fake_assert_not_called pip
}

@test "video-edit runs video_edit.py from the venv with every argument" {
  # Given
  # When
  run kings video-edit a.mov "my folder" --name demo --speed 1.5
  # Then
  assert_success
  fake_assert_called python "$SCRIPTS_DIR/Media/Video/video_edit.py a.mov my folder --name demo --speed 1.5"
  fake_assert_not_called pip
}

@test "video-edit returns the exit code of video_edit.py" {
  # Given
  fake_returns python --exit 2
  # When
  run kings video-edit a.mov --name demo
  # Then
  assert_failure 2
}

@test "video-edit creates the venv and installs the requirements when there is none" {
  # Given no stamp
  rm "$VENV/.requirements"
  # When
  run kings video-edit a.mov --name demo
  # Then
  assert_success
  fake_assert_called python3 "-m venv $VENV"
  fake_assert_called pip "install --quiet --upgrade -r $SCRIPTS_DIR/Media/Video/requirements.txt"
}

@test "video-edit exits 1 and does not run video_edit.py when the install fails" {
  # Given
  rm "$VENV/.requirements"
  fake_returns pip --exit 1
  # When
  run -1 --separate-stderr kings video-edit a.mov --name demo
  # Then
  [[ "$stderr" == *"Could not install the video dependencies"* ]] || false
  fake_assert_not_called python
}
