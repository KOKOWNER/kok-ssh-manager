#!/bin/bash
# KOK SSH MANAGER - Go binary installer (protected build).
#   bash <(curl -Ls https://raw.githubusercontent.com/KOKOWNER/kok-ssh-manager/main/install-go.sh)
# Existing bash installs keep accounts/keys/banner (same formats).
set -u
[ "$(id -u)" = "0" ] || { echo "ERROR: run as root (sudo)."; exit 1; }

case "$(uname -m)" in
    x86_64|amd64) ARCH=amd64 ;;
    aarch64|arm64) ARCH=arm64 ;;
    *) echo "ERROR: unsupported architecture $(uname -m)"; exit 1 ;;
esac

REL="https://github.com/KOKOWNER/kok-ssh-manager/releases/download/go-v1"
echo "Downloading KOK MANAGER binary ($ARCH) ..."
curl -fsSL -o /usr/local/bin/menu.new "$REL/menu-linux-$ARCH" || { echo "ERROR: download failed"; exit 1; }
chmod +x /usr/local/bin/menu.new
mv /usr/local/bin/menu.new /usr/local/bin/menu

printf '#!/bin/sh\nexec /usr/local/bin/menu --genkey "$@"\n' > /usr/local/bin/kok-genkey
chmod +x /usr/local/bin/kok-genkey

mkdir -p /usr/local/kok-manager /etc/kok-manager
touch /etc/kok-manager/users.db
chmod 600 /etc/kok-manager/users.db
[ -f /etc/kok-manager/keys.txt ] && chmod 600 /etc/kok-manager/keys.txt

cat > /etc/cron.d/kok-manager <<'EOF'
7 * * * * root /usr/local/bin/menu --expire >/dev/null 2>&1
* * * * * root /usr/local/bin/menu --limit >/dev/null 2>&1
*/5 * * * * root /usr/local/bin/menu --watchdog >/dev/null 2>&1
@reboot root /usr/local/bin/menu --watchdog >/dev/null 2>&1
EOF
chmod 644 /etc/cron.d/kok-manager

if command -v systemctl >/dev/null 2>&1; then
    systemctl enable --now ssh 2>/dev/null || systemctl enable --now sshd 2>/dev/null || true
fi
/usr/local/bin/menu --watchdog --ensure-only >/dev/null 2>&1 || true

echo "============================================================"
echo " KOK SSH MANAGER (Go) installed successfully."
echo " Start it any time with:   menu"
echo " Activation: enter the serial key from KOK (Telegram @K0K241120)"
echo "============================================================"
if [ ! -f /etc/kok-manager/.activated ] && [ -t 0 ]; then
    exec /usr/local/bin/menu </dev/tty
fi
