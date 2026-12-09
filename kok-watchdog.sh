#!/bin/bash
# KOK SSH MANAGER v4 - watchdog: keeps managed services alive.
# Runs every 5 minutes from cron (installed by install.sh) and once at boot.
#  - applies Restart=always overrides for stunnel4 / nginx / sshd|ssh / x-ui
#    (units the manager does not own - done via drop-ins, never by editing
#    the unit file itself, so an upstream update cannot wipe the override)
#  - restarts any managed service that is enabled but not active
#  - re-applies the torrent-block rules if blocking is enabled (iptables
#    rules vanish on reboot; the intent lives in $CONF_DIR/torrent_block)
#  - logs a hint when DNSTT is down because UDP :53 is held by something else
#
# Usage: kok-watchdog.sh [--ensure-only]   (only the overrides, no restarts)
#
# The admin's escape hatch: `systemctl disable <service>` - a disabled
# service is left alone by design; the watchdog only restarts enabled ones.
#
# Test seams (env overrides, only used by the stub test suite):
#   KOK_CONF_DIR, KOK_LOG_FILE, KOK_SYSTEMD_DIR

CONF_DIR="${KOK_CONF_DIR:-/etc/kok-manager}"
LOG_FILE="${KOK_LOG_FILE:-/var/log/kok-manager.log}"
SYSTEMD_DIR="${KOK_SYSTEMD_DIR:-/etc/systemd/system}"

log() { echo "[$(date '+%F %T')] WATCHDOG $*" >> "$LOG_FILE" 2>/dev/null; }
CHANGED=0

ssh_unit() { # prints sshd or ssh, whichever unit exists
    if systemctl list-unit-files 2>/dev/null | grep -q '^sshd\.service'; then echo "sshd";
    elif systemctl list-unit-files 2>/dev/null | grep -q '^ssh\.service'; then echo "ssh";
    else echo "ssh"; fi
}

unit_exists() { # $1 = unit name
    [ -f "$SYSTEMD_DIR/$1" ] || systemctl list-unit-files 2>/dev/null | grep -q "^$1"
}

ensure_restart() { # $1 = unit ; $2 = required config file (may be empty)
    local unit="$1" need="$2"
    # NB: dropdir/drop must be assigned in a SEPARATE statement: in one
    # `local a=.. b=$a..` bash expands every RHS before any assignment,
    # so $unit would still be empty here (that bug put the drop-in in .d/).
    local dropdir="$SYSTEMD_DIR/$unit.d"
    local drop="$SYSTEMD_DIR/$unit.d/10-kok-restart.conf"
    [ -n "$need" ] && [ ! -f "$need" ] && return 0
    unit_exists "$unit" || return 0
    mkdir -p "$dropdir" 2>/dev/null
    local want='[Service]
Restart=always
RestartSec=5'
    if [ ! -f "$drop" ] || [ "$(cat "$drop" 2>/dev/null)" != "$want" ]; then
        printf '%s\n' "$want" > "$drop" 2>/dev/null || return 0
        CHANGED=1
    fi
    systemctl enable "$unit" >/dev/null 2>&1 || true
    return 0
}

ensure_all() {
    # stunnel4 only when the KOK config exists; nginx only when the KOK
    # proxy config exists; sshd/ssh always (core remote access); x-ui
    # whenever its unit exists (the unit belongs to the upstream x-ui installer).
    ensure_restart "stunnel4.service" "/etc/stunnel/kok.conf"
    ensure_restart "nginx.service" "/etc/nginx/conf.d/kok-ws-proxy.conf"
    ensure_restart "$(ssh_unit).service" ""
    ensure_restart "x-ui.service" ""
    if [ "$CHANGED" = "1" ]; then systemctl daemon-reload 2>/dev/null; fi
}

# NOTE: keep in sync with TORRENT_STRINGS in kok-menu.sh
TORRENT_STRINGS=("BitTorrent" "BitTorrent protocol" "peer_id=" ".torrent" "announce.php?passkey=" "info_hash" "get_peers" "find_node" "announce_peer" "torrent")

torrent_on() {
    local s chain
    for chain in FORWARD OUTPUT; do
        for s in "${TORRENT_STRINGS[@]}"; do
            iptables -C "$chain" -p tcp -m string --string "$s" --algo bm -j DROP 2>/dev/null \
                || iptables -A "$chain" -p tcp -m string --string "$s" --algo bm -j DROP 2>/dev/null
            iptables -C "$chain" -p udp -m string --string "$s" --algo bm -j DROP 2>/dev/null \
                || iptables -A "$chain" -p udp -m string --string "$s" --algo bm -j DROP 2>/dev/null
        done
    done
}

torrent_status() {
    if iptables -C FORWARD -p tcp -m string --string "BitTorrent" --algo bm -j DROP 2>/dev/null; then echo "ON"; else echo "OFF"; fi
}

torrent_ensure() {
    [ -f "$CONF_DIR/torrent_block" ] || return 0
    if [ "$(torrent_status)" = "OFF" ]; then
        torrent_on
        if [ "$(torrent_status)" = "ON" ]; then log "torrent rules re-applied (were missing after reboot/flush)"; fi
    fi
}

check_service() { # $1 = unit ; $2 = required config file (may be empty)
    local unit="$1" need="$2"
    [ -n "$need" ] && [ ! -f "$need" ] && return 0
    unit_exists "$unit" || return 0
    systemctl is-enabled --quiet "$unit" 2>/dev/null || return 0
    if ! systemctl is-active --quiet "$unit" 2>/dev/null; then
        log "restarting $unit (enabled but not active)"
        systemctl restart "$unit" 2>/dev/null
        sleep 1
        if systemctl is-active --quiet "$unit" 2>/dev/null; then
            log "$unit is active again"
        else
            log "$unit still not active after restart - check: systemctl status $unit"
        fi
    fi
}

check_all() {
    check_service "dnstt.service" "$CONF_DIR/dnstt/domain.txt"
    check_service "kok-dtproxy.service" "$CONF_DIR/dtproxy/domain.txt"
    check_service "badvpn-udpgw.service" "/usr/local/bin/badvpn-udpgw"
    check_service "udp-custom.service" "/root/udp/config.json"
    check_service "falconproxy.service" "/etc/falconproxy/ports"
    check_service "zivpn.service" "/etc/zivpn/config.json"
    check_service "stunnel4.service" "/etc/stunnel/kok.conf"
    check_service "nginx.service" "/etc/nginx/conf.d/kok-ws-proxy.conf"
    check_service "$(ssh_unit).service" ""
    check_service "x-ui.service" ""
    # DNSTT port-53 hint: Restart=always cannot help if something else
    # (e.g. systemd-resolved re-enabled) already holds UDP :53 at boot.
    # ss has no Netid column: $4 is local, $5 peer (see kok-menu.sh).
    if [ -f "$CONF_DIR/dnstt/domain.txt" ] && ! systemctl is-active --quiet dnstt.service 2>/dev/null; then
        if ss -lun 2>/dev/null | awk '{print $4; print $5}' | grep -qE ':53$'; then
            log "dnstt is down and UDP :53 is held by another process (systemd-resolved?) - restart alone will not fix it"
        fi
    fi
}

# ---------- main ----------
command -v systemctl >/dev/null 2>&1 || exit 0
case "${1:-}" in
    --ensure-only) ensure_all ;;
    *) ensure_all; check_all; torrent_ensure ;;
esac
exit 0
