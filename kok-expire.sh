#!/bin/bash
# KOK SSH MANAGER v4 - removes expired accounts. Run hourly by cron.
CONF_DIR="/etc/kok-manager"
DB="$CONF_DIR/users.db"
LOG_FILE="/var/log/kok-manager.log"
[ -f "$DB" ] || exit 0

# --- locking (audit B2): hold the users.db lock (exclusive) for the whole
# run, and the bw.state lock while touching bw.state / bw.locked, so the
# menu cannot append a user that this run then overwrites with its mv.
# A lock that cannot be taken within 2 minutes means something is wedged;
# this run is skipped (the next hour retries) instead of hanging forever.
# Lock order is always DB first, then BW.
lock_acquire() { # lock_acquire <lockfile> <fd>
    local lockfile="$1" fd="$2"
    mkdir -p "$(dirname "$lockfile")" 2>/dev/null
    eval "exec $fd>\"$lockfile\"" 2>/dev/null || return 1
    if command -v flock >/dev/null 2>&1; then
        flock -w 120 -x "$fd" 2>/dev/null || return 1
    fi
    return 0
}
lock_release() { # lock_release <fd>
    local fd="$1"
    if command -v flock >/dev/null 2>&1; then flock -u "$fd" 2>/dev/null; fi
    eval "exec $fd>&-" 2>/dev/null
    return 0
}

# Exact-field lookup: match the username in field 1 only. (The old
# `grep -F "user|"` could also match a longer name containing it, e.g.
# searching "alice" matched "malice" too.)
db_line() { awk -F'|' -v u="$1" '$1==u{print; exit}' "$DB" 2>/dev/null; }

lock_acquire "$CONF_DIR/users.db.lock" 9 || exit 0
lock_acquire "$CONF_DIR/bw.state.lock" 8 || { lock_release 9; exit 0; }

now=$(date +%s)
tmp="$(mktemp)"
removed=0
while IFS='|' read -r u _p _c exp _l _t _bw; do
    if [ -z "$u" ]; then continue; fi
    if [ "$exp" -le "$now" ] 2>/dev/null; then
        uid="$(id -u "$u" 2>/dev/null)"
        [ -n "$uid" ] && iptables -D OUTPUT -m owner --uid-owner "$uid" -m comment --comment "kokbw:$u" -j ACCEPT 2>/dev/null
        [ -f "$CONF_DIR/bw.state" ] && sed -i "/^$u|/d" "$CONF_DIR/bw.state"
        [ -f "$CONF_DIR/bw.locked" ] && sed -i "/^$u$/d" "$CONF_DIR/bw.locked"
        pkill -u "$u" 2>/dev/null
        userdel -r "$u" 2>/dev/null || userdel "$u" 2>/dev/null
        echo "[$(date '+%F %T')] EXPIRED-REMOVED user=$u" >> "$LOG_FILE" 2>/dev/null
        removed=$((removed+1))
    else
        db_line "$u" >> "$tmp"
    fi
done < "$DB"
mv "$tmp" "$DB"
chmod 600 "$DB"
lock_release 8
lock_release 9
exit 0
