# Raspberry Pi network stack

One script that turns a Raspberry Pi into a private DNS server for a whole home. It blocks ads and trackers on every device, looks names up without relying on Google or Cloudflare, and keeps working away from home through a VPN.

[![Checks](https://github.com/Nabeelfarooqi/pi-home-network/actions/workflows/checks.yml/badge.svg)](https://github.com/Nabeelfarooqi/pi-home-network/actions/workflows/checks.yml)

I run this on a Raspberry Pi Zero 2 W.

```mermaid
flowchart LR
    home[Phones, laptops, TVs] -->|DNS| pihole
    away[Phone away from home] -->|Tailscale VPN| pihole
    subgraph Raspberry Pi
        ufw{{UFW firewall}} --- pihole[Pi-hole: blocks ads]
        pihole -->|port 5335| unbound[Unbound: checks DNSSEC]
    end
    unbound --> root[Root and authoritative servers]
```

| Part | Job |
| --- | --- |
| [Pi-hole](https://pi-hole.net) | Answers DNS for the network and refuses ad and tracker domains |
| [Unbound](https://nlnetlabs.nl/projects/unbound/about/) | Finds the real answers itself and rejects forged ones with DNSSEC |
| [Tailscale](https://tailscale.com) | Encrypted access from anywhere, with no ports opened on the router |
| [UFW](https://help.ubuntu.com/community/UFW) | Blocks everything except the home network and Tailscale |

## Before you start

1. Flash Raspberry Pi OS Lite with [Raspberry Pi Imager](https://www.raspberrypi.com/software/). In its settings, choose a username and hostname, turn on SSH and enter your Wi-Fi details.
2. In your router's settings, reserve a fixed IP address for the Pi.
3. Connect with `ssh username@hostname.local`.

## Install

```bash
sudo apt install -y git
git clone https://github.com/Nabeelfarooqi/pi-home-network.git
cd pi-home-network
./setup.sh --dry-run   # see every command first
./setup.sh
```

Pi-hole's installer asks a few questions. Any upstream DNS choice is fine, because the script then points Pi-hole at Unbound. Tailscale prints a link for signing in. It is safe to run the script again.

## Finish up

1. **Use it at home.** Set your router's DNS server to the Pi's address.
2. **Use it away from home.** In the [Tailscale DNS settings](https://login.tailscale.com/admin/dns), add the Pi's Tailscale address as a nameserver and turn on **Override DNS servers**.
3. **Set the admin password** with `sudo pihole setpassword`, then open `http://YOUR_PI_IP/admin`.
4. **Test everything:**

```bash
./setup.sh --check
```

It confirms that lookups work, DNSSEC rejects a forged domain, Pi-hole blocks an ad domain through Unbound, the VPN is connected and the firewall is on.

## Design choices

- **DNS is never public.** The firewall accepts DNS, SSH and the admin page only from the home network and Tailscale. An open DNS server can be abused to attack other people.
- **SSH attempts are rate limited**, and SSH is allowed before the firewall turns on, so the script can't lock you out.
- **Installers are downloaded completely before they run**, so a dropped connection can't run half a script. They still come from Pi-hole and Tailscale, so you are trusting those projects.
- **Home addresses are filtered from public DNS answers**, which stops websites from using DNS rebinding to reach devices inside the home.

If your Pi joins several networks, name the right one: `HOME_NETWORK=192.168.1.0/24 ./setup.sh`.

## Automated tests

On every push, GitHub lints the scripts, checks that no firewall rule is open to everyone, then runs Unbound with this configuration and tests real DNSSEC lookups. Pi-hole, Tailscale and the firewall need a real Pi, so `--check` covers those.
