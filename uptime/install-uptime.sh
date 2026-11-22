#!/bin/sh
# Installs the uptime scripts on an OCI instance and starts them. Run as root from the repo's ops/ folder:
#   sudo ./install-uptime.sh
# Safe to run again. Does not install the backend or the reverse proxy.

set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "run as root (sudo ./install-uptime.sh)" >&2
  exit 1
fi
if ! command -v node >/dev/null 2>&1; then
  echo "node is not installed; install Node first" >&2
  exit 1
fi

src="$(cd "$(dirname "$0")" && pwd)"
dest=/opt/potatoflow/ops

mkdir -p "$dest"
install -m 0755 "$src/guard.mjs" "$src/health-check.sh" "$dest/"
install -m 0644 "$src"/systemd/potatoflow-*.service "$src"/systemd/potatoflow-*.timer /etc/systemd/system/

systemctl daemon-reload
systemctl enable --now potatoflow-guard-memory.service
systemctl enable --now potatoflow-guard-cpu.timer
systemctl enable --now potatoflow-health.timer

echo "installed. Check with: systemctl list-timers 'potatoflow-*' && node $dest/guard.mjs status"
