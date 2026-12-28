#!/usr/bin/env bash
# Checks the plan that setup.sh prints, without changing this computer.
set -euo pipefail
cd "$(dirname "$0")/.."

plan="$(HOME_NETWORK=192.168.1.0/24 ./setup.sh --dry-run)"
expect() { grep -qF -- "$1" <<<"$plan" || { echo "Missing from the plan: $1"; exit 1; }; }
line() { grep -nF -- "$1" <<<"$plan" | head -1 | cut -d: -f1; }

expect 'ufw default deny incoming'
expect 'ufw limit from 192.168.1.0/24 to any port 22'
expect 'ufw allow from 192.168.1.0/24 to any port 53'
expect 'dns.upstreams'

# Turning the firewall on before allowing SSH would lock you out of the Pi.
[ "$(line 'port 22')" -lt "$(line 'ufw --force enable')" ] || { echo 'SSH must be allowed first'; exit 1; }

# No rule may open a port to every network.
if grep -E 'ufw (allow|limit)' <<<"$plan" | grep -vE 'from 192\.168\.1\.0/24|on tailscale0'; then
  echo 'A firewall rule is open to everyone'; exit 1
fi

if ./setup.sh --unknown >/dev/null; then echo 'Unknown options must fail'; exit 1; fi
echo 'Plan looks right'
