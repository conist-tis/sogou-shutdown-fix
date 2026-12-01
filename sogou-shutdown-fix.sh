#!/usr/bin/env bash
# Install a per-user Sogou logout cleanup hook. No root privileges required.
set -euo pipefail

SERVICE=sogou-shutdown-cleanup.service
HELPER=sogou-shutdown-cleanup.py
MARKER='# Managed by sogou-shutdown-fix.sh'
PYTHON=/usr/bin/python3
ACTION=${1:-install}

usage() {
    cat <<'EOF'
Usage: bash sogou-shutdown-fix.sh [install|status|uninstall|--help]

install    Install and enable for the current desktop user (default).
status     Show service state and preview the matching Sogou processes.
uninstall  Remove safely without stopping the running input method.

Run in your desktop terminal as your normal user, WITHOUT sudo.
EOF
}

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

if [[ "$ACTION" == --help || "$ACTION" == -h ]]; then usage; exit 0; fi
[[ $# -le 1 ]] || { usage >&2; exit 2; }
case "$ACTION" in install|status|uninstall) ;; *) usage >&2; exit 2 ;; esac
[[ $(uname -s) == Linux ]] || die 'This script requires Linux.'
[[ $EUID -ne 0 ]] || die 'Run as your desktop user, without sudo.'
[[ -x "$PYTHON" ]] || die '/usr/bin/python3 is required.'
command -v systemctl >/dev/null || die 'systemd/systemctl is required.'
[[ -n ${HOME:-} ]] || die 'HOME is not set.'
CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
[[ "$CONFIG_HOME" == /* ]] || die 'XDG_CONFIG_HOME must be an absolute path.'
UNIT_DIR="$CONFIG_HOME/systemd/user"
UNIT_PATH="$UNIT_DIR/$SERVICE"
HELPER_PATH="$UNIT_DIR/$HELPER"

# Do not manufacture a bus address: use the current user's actual session.
systemctl --user show-environment >/dev/null 2>&1 ||
    die 'Cannot reach your systemd user manager. Run from your desktop terminal.'

assert_owned() {
    "$PYTHON" - "$1" "$MARKER" "$2" <<'PY'
import hashlib
from pathlib import Path
import sys
p, marker, legacy_hash = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
if p.is_symlink():
    sys.exit(f'ERROR: Refusing to overwrite/remove a symbolic link: {p}')
if not p.exists():
    sys.exit(0)
data = p.read_bytes()
managed = marker in data.decode(errors='replace').splitlines()[:3]
legacy = hashlib.sha256(data).hexdigest() == legacy_hash
if not (managed or legacy):
    sys.exit(f'ERROR: Unrecognized existing file; leaving it untouched: {p}')
PY
}

# Exact hashes allow migration from the earlier manually installed version.
assert_owned "$UNIT_PATH" bd6ddb9235fa72febc96ecc3a742b0a917a1c3aab8281da4ebd63d1d411137ac
assert_owned "$HELPER_PATH" 73189ef1677a02392e42fbeb7c9718d55cd08308aac6b2b8d83f37dca9e5cd65

if [[ "$ACTION" == status ]]; then
    if [[ ! -f "$UNIT_PATH" ]]; then printf 'Not installed for this user.\n'; exit 0; fi
    systemctl --user show "$SERVICE" \
        -p LoadState -p ActiveState -p SubState -p MainPID -p PartOf
    systemctl --user is-enabled "$SERVICE" || true
    printf '\nMatching processes (preview only; no signals sent):\n'
    if [[ -f "$HELPER_PATH" ]]; then "$PYTHON" "$HELPER_PATH" --dry-run; fi
    exit 0
fi

if [[ "$ACTION" == uninstall ]]; then
    if [[ -f "$UNIT_PATH" ]]; then
        # Clear ExecStop before stopping: uninstall must not kill the input method.
        "$PYTHON" - "$UNIT_PATH" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
p.write_text('\n'.join(line for line in p.read_text().split('\n')
                       if not line.startswith('ExecStop=')))
PY
        systemctl --user daemon-reload
        systemctl --user disable --now "$SERVICE"
    elif systemctl --user is-active --quiet "$SERVICE"; then
        die 'The unit is active but its file is missing; refusing an unsafe stop.'
    fi
    rm -f -- "$UNIT_PATH" "$HELPER_PATH"
    systemctl --user daemon-reload
    printf 'Uninstalled. Running Sogou processes were not stopped.\n'
    exit 0
fi

command -v systemd-analyze >/dev/null || die 'systemd-analyze is required.'
systemctl --user is-active --quiet graphical-session.target ||
    die 'graphical-session.target is inactive. This desktop session is not supported.'
[[ -x /opt/sogoupinyin/files/bin/sogoupinyin-service &&
   -x /opt/sogoupinyin/files/bin/sogoupinyin-watchdog ]] ||
    die 'Expected Sogou executables were not found under /opt/sogoupinyin/files/bin/.'
"$PYTHON" - <<'PY'
import os
import signal
import sys
if not (hasattr(os, 'pidfd_open') and hasattr(signal, 'pidfd_send_signal')):
    sys.exit('ERROR: Python 3.9+ with pidfd support is required.')
try:
    fd = os.pidfd_open(os.getpid())
    signal.pidfd_send_signal(fd, 0)  # Permission/feature check; sends no signal.
    os.close(fd)
except OSError as e:
    sys.exit(f'ERROR: Kernel/security policy does not support pidfd operations: {e}')
PY

STAGE=$(mktemp -d)
trap 'rm -rf -- "$STAGE"' EXIT
cat > "$STAGE/$HELPER" <<'PY'
#!/usr/bin/python3
# Managed by sogou-shutdown-fix.sh
"""Clean up only this user's Sogou helpers when the graphical session ends."""
import os
from pathlib import Path
import signal
import sys
import time

EXECUTABLES = {
    '/opt/sogoupinyin/files/bin/sogoupinyin-watchdog',
    '/opt/sogoupinyin/files/bin/sogoupinyin-service',
}


def targets():
    for entry in Path('/proc').iterdir():
        if not entry.name.isdecimal():
            continue
        fd = None
        try:
            fd = os.pidfd_open(int(entry.name))
            if entry.stat().st_uid == os.getuid():
                executable = os.readlink(entry / 'exe')
                if executable in EXECUTABLES:
                    yield int(entry.name), fd, executable
        except OSError:
            pass
        finally:
            if fd is not None:
                os.close(fd)


def send(sig):
    count = 0
    for pid, fd, executable in targets():
        try:
            signal.pidfd_send_signal(fd, sig)
            print(f'{signal.Signals(sig).name}: pid={pid} {executable}', flush=True)
            count += 1
        except ProcessLookupError:
            pass
    return count


if __name__ == '__main__':
    if sys.argv[1:] == ['--dry-run']:
        for pid, fd, executable in targets():
            print(f'would stop pid={pid} {executable}')
    elif sys.argv[1:]:
        sys.exit('usage: sogou-shutdown-cleanup.py [--dry-run]')
    elif send(signal.SIGTERM):
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if not list(targets()):
                break
            time.sleep(0.2)
        send(signal.SIGKILL)
PY

cat > "$STAGE/$SERVICE" <<'UNIT'
# Managed by sogou-shutdown-fix.sh
[Unit]
Description=Clean up Sogou helpers when the graphical session ends
PartOf=graphical-session.target
After=graphical-session.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/true
ExecStop=/usr/bin/python3 "%E/systemd/user/sogou-shutdown-cleanup.py"
TimeoutStopSec=10s

[Install]
WantedBy=graphical-session.target
UNIT

# Verify before touching installed files. Do not execute the cleanup action here.
"$PYTHON" - "$STAGE/$HELPER" <<'PY'
import ast
from pathlib import Path
import sys
ast.parse(Path(sys.argv[1]).read_text())
PY
systemd-analyze --user verify "$STAGE/$SERVICE"
mkdir -p -- "$UNIT_DIR"
install -m 644 -- "$STAGE/$HELPER" "$HELPER_PATH"
install -m 644 -- "$STAGE/$SERVICE" "$UNIT_PATH"
systemctl --user daemon-reload
systemctl --user enable --now "$SERVICE"
printf '\nInstalled for user %s. No input method was stopped.\n' "$(id -un)"
systemctl --user show "$SERVICE" -p ActiveState -p SubState -p MainPID
printf '\nNext normal logout/shutdown will use the cleanup hook.\n'
