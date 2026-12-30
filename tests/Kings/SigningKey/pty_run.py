# pty_run.py <input> <command> [args...]: runs the command with a pseudo-terminal as stdin and
# stdout, types <input> (a line) to it, prints what it showed and exits with its status. bats has
# no terminal, so this is how the tests reach the paths that need one (prompts, backup).
import os
import pty
import sys

typed = sys.argv[1]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])
os.write(fd, (typed + "\n").encode())
chunks = []
while True:
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    chunks.append(data)
_, status = os.waitpid(pid, 0)
sys.stdout.write(b"".join(chunks).decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(status))
