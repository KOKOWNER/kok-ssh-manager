#!/bin/bash
# KOK SSH MANAGER - mint a buyer serial key (owner only, run as root).
# Prints a line for keys-db.txt in the GitHub repo; the key activates
# only after that line is added there. Format: KEY|EXPIRY|ALLOWED_IP
# Remove the line from keys-db.txt to revoke the key.
[ "$(id -u)" = "0" ] || { echo "Run as root."; exit 1; }
part() { tr -dc 'A-Z0-9' </dev/urandom | head -c 6; }
key="KOK-$(part)-$(part)"
read -rp "Valid days [30]: " days
case "$days" in ''|*[!0-9]*) days=30 ;; esac
exp="$(date -d "+$days days" +%F)"
read -rp "Buyer VPS IP (empty = any IP): " ip
echo
echo "Serial key (give to buyer): $key"
echo "Add this line to keys-db.txt in GitHub:"
echo "$key|$exp|$ip"
