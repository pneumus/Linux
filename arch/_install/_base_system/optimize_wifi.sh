#!/usr/bin/env bash
set -euo pipefail

# Ensure the script is run as root
if [[ $EUID -ne 0 ]]; then
    echo "Error: Please run this script with sudo (e.g., sudo $0)" >&2
    exit 1
fi

echo "==> Installing iwd if not already present..."
pacman -S --needed --noconfirm iwd

echo "==> Configuring NetworkManager to use iwd backend..."
mkdir -p /etc/NetworkManager/conf.d
cat <<'EOF' > /etc/NetworkManager/conf.d/wifi_backend.conf
[device]
wifi.backend=iwd
EOF

echo "==> Permanently disabling Wi-Fi power saving in NetworkManager..."
cat <<'EOF' > /etc/NetworkManager/conf.d/wifi_powersave_off.conf
[connection]
wifi.powersave=2
EOF

echo "==> Permanently disabling Intel iwlwifi driver power saving..."
mkdir -p /etc/modprobe.d
cat <<'EOF' > /etc/modprobe.d/iwlwifi.conf
options iwlwifi power_save=0
EOF

echo "==> Ensuring iwd does not manage DHCP/IP configuration independently..."
mkdir -p /etc/iwd
cat <<'EOF' > /etc/iwd/main.conf
[General]
EnableNetworkConfiguration=false
EOF

echo "==> Benchmarking top DNS resolvers (latency check)..."
for ip in 1.1.1.1 9.9.9.9 8.8.8.8; do
    avg=$(ping -c 3 -W 1 "$ip" 2>/dev/null | awk -F'/' 'END{print ($5 ? $5 " ms" : "unreachable")}')
    echo "    $ip -> $avg"
done

echo "==> Configuring systemd-resolved with Cloudflare + Quad9 (DNS-over-TLS)..."
mkdir -p /etc/systemd/resolved.conf.d
cat <<'EOF' > /etc/systemd/resolved.conf.d/fast_encrypted_dns.conf
[Resolve]
DNS=1.1.1.1#cloudflare-dns.com 9.9.9.9#dns.quad9.net 2606:4700:4700::1111#cloudflare-dns.com 2620:fe::fe#dns.quad9.net
FallbackDNS=1.0.0.1#cloudflare-dns.com 149.112.112.112#dns.quad9.net
DNSOverTLS=opportunistic
Domains=~.
EOF

ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

echo "==> Disabling wpa_supplicant and enabling iwd, systemd-resolved, and NetworkManager..."
systemctl disable --now wpa_supplicant.service 2>/dev/null || true
systemctl enable --now systemd-resolved.service
systemctl enable --now iwd.service
systemctl restart systemd-resolved.service
systemctl restart NetworkManager.service

echo "==> Done! Verifying DNS, power-save, and device status..."
nmcli device status
iw dev wlan0 get power_save 2>/dev/null || true
resolvectl status | head -n 15
