#!/usr/bin/env bash
# Sets up Pi-hole, Unbound, Tailscale and UFW on a Raspberry Pi.
#
#   ./setup.sh             install everything (safe to run again)
#   ./setup.sh --dry-run   show each command without running it
#   ./setup.sh --check     test a finished install
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dry_run=false

say() { printf '\n== %s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

run() {
  if $dry_run; then
    printf '  '; printf '%q ' "$@"; printf '\n'
  else
    "$@"
  fi
}

# Save the installer to a file before running it, so a dropped download can't run half a script.
run_installer() {
  local url="$1" shell="$2"
  if $dry_run; then
    printf '  download %s and run it with %s\n' "$url" "$shell"
    return
  fi
  local file
  file="$(mktemp)"
  curl -fsSL --proto '=https' "$url" -o "$file" || { rm -f "$file"; fail "Couldn't download $url"; }
  "$shell" "$file" || { rm -f "$file"; fail "The installer from $url failed"; }
  rm -f "$file"
}

# The home network this Pi is on, such as 192.168.1.0/24.
home_network() {
  local interface
  interface="$(ip -4 route show default | awk '{print $5; exit}')"
  [ -n "$interface" ] || return 1
  ip -4 route show dev "$interface" scope link | awk '$1 ~ /\// {print $1; exit}'
}

install_all() {
  local network
  network="${HOME_NETWORK:-$(home_network || true)}"
  [ -n "$network" ] || fail "Couldn't find your home network. Run: HOME_NETWORK=192.168.1.0/24 ./setup.sh"

  say "1/5 Updating the system"
  run sudo apt-get update
  run sudo apt-get upgrade -y
  run sudo apt-get install -y curl dnsutils unbound ufw

  say "2/5 Unbound, the private DNS resolver"
  run sudo install -m 0644 "$here/config/unbound-pi-hole.conf" /etc/unbound/unbound.conf.d/pi-hole.conf
  run sudo unbound-checkconf
  run sudo systemctl enable unbound
  run sudo systemctl restart unbound

  say "3/5 Pi-hole, the ad blocker (answer its questions on screen; any upstream DNS is fine)"
  if command -v pihole >/dev/null 2>&1; then
    echo "  Already installed. Run 'sudo pihole -up' to update it."
  else
    run_installer https://install.pi-hole.net bash
  fi
  # Replace whichever upstream was picked with the local Unbound.
  run sudo pihole-FTL --config dns.upstreams '["127.0.0.1#5335"]'

  say "4/5 Tailscale, the VPN (open the link it prints to sign in)"
  if ! command -v tailscale >/dev/null 2>&1; then
    run_installer https://tailscale.com/install.sh sh
  fi
  # The Pi keeps its own DNS. Otherwise it would try to ask itself through the VPN.
  run sudo tailscale up --accept-dns=false

  say "5/5 UFW, the firewall (home network: $network)"
  run sudo ufw default deny incoming
  run sudo ufw default allow outgoing
  run sudo ufw limit from "$network" to any port 22 proto tcp comment 'SSH from home'
  run sudo ufw allow from "$network" to any port 53 comment 'DNS from home'
  run sudo ufw allow from "$network" to any port 80,443 proto tcp comment 'Pi-hole page from home'
  run sudo ufw allow in on tailscale0 comment 'Tailscale devices'
  run sudo ufw --force enable

  say "Done"
  echo "Next: set your router's DNS server to this Pi, then run ./setup.sh --check"
}

failures=0
check() { # description, then the command that must succeed
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    printf 'ok    %s\n' "$name"
  else
    printf 'FAIL  %s\n' "$name"
    failures=$((failures + 1))
  fi
}

unbound_answers() { [ -n "$(dig +short +time=5 +tries=2 example.com @127.0.0.1 -p 5335)" ]; }
dnssec_passes_good_names() { grep -q 'flags:.* ad' <<<"$(dig +ad +time=5 dnssec.works @127.0.0.1 -p 5335)"; }
dnssec_blocks_forged_names() { grep -q SERVFAIL <<<"$(dig +time=5 fail01.dnssec.works @127.0.0.1 -p 5335)"; }
pihole_answers() { [ -n "$(dig +short +time=5 +tries=2 example.com @127.0.0.1)" ]; }
pihole_blocks_ads() { [ "$(dig +short +time=5 +tries=2 doubleclick.net @127.0.0.1)" = 0.0.0.0 ]; }
pihole_uses_unbound() { grep -qF '127.0.0.1#5335' <<<"$(sudo pihole-FTL --config dns.upstreams)"; }
tailscale_connected() { tailscale status --peers=false; }
firewall_on() { grep -q 'Status: active' <<<"$(sudo ufw status)"; }

check_resolver() {
  check "Unbound answers lookups" unbound_answers
  check "DNSSEC accepts a properly signed name" dnssec_passes_good_names
  check "DNSSEC rejects a forged name" dnssec_blocks_forged_names
}

check_all() {
  check_resolver
  check "Pi-hole answers lookups" pihole_answers
  check "Pi-hole sends its lookups to Unbound" pihole_uses_unbound
  check "Pi-hole blocks an ad domain" pihole_blocks_ads
  check "Tailscale is connected" tailscale_connected
  check "The firewall is on" firewall_on
}

case "${1:-}" in
  "") [ "$(uname -s)" = Linux ] || fail "Run this on the Raspberry Pi, not on your computer"
      install_all ;;
  --dry-run) dry_run=true; install_all ;;
  --check) check_all; [ "$failures" -eq 0 ] || exit 1 ;;
  --check-resolver) check_resolver; [ "$failures" -eq 0 ] || exit 1 ;; # used by the automated test
  *) sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
