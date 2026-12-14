#!/bin/bash
# ============================================================
#  KOK SSH MANAGER v4  -  main menu program
#  Clean rewrite from scratch for KOK (v4, 2026-12-08).
#  Installed as: /usr/local/kok-manager/kok-menu.sh
#  Run with: menu
#
#  Layout:
#    1. Paths, colours, pinned upstream versions
#    2. Verification helpers (sha256 / ELF)
#    3. Serial-key activation (local only, never phones home)
#    4. Small helpers (random, validation, prompts)
#    5. File locking + users.db / bandwidth state access
#    6. System helpers (IP, SSH port/service, users, dates, status)
#    7. Banner / header / account display
#    8. Account actions (create / renew / delete / lock / edit / list / config)
#    9. DNSTT (SlowDNS)
#   10. DT Proxy (second, direct DNSTT endpoint)
#   11. Protocol & panel management (badvpn, udp-custom, stunnel, wsproxy,
#       nginx, ZiVPN, X-UI)
#   12. Traffic monitor, torrent block, CloudFlare, SSH banner, auto-reboot
#   13. Cleanup / backup / restore / uninstall
#   14. Main menu
# ============================================================

# ---------- 1. Paths, colours, pinned upstream versions ----------
BASE_DIR="/usr/local/kok-manager"
CONF_DIR="/etc/kok-manager"
DB="$CONF_DIR/users.db"
KEYS_FILE="$CONF_DIR/keys.txt"
ACT_FILE="$CONF_DIR/.activated"
LOG_FILE="/var/log/kok-manager.log"
BANNER_FILE="$CONF_DIR/banner.txt"
BANNER_LIVE_MARKER="$CONF_DIR/banner.live"
BANNER_LIVE_CRON="/etc/cron.d/kok-livebanner"

DNSTT_DIR="$CONF_DIR/dnstt"
DNSTT_BIN="/usr/local/bin/dnstt-server"
DTP_DIR="$CONF_DIR/dtproxy"
CF_TOKEN_FILE="$CONF_DIR/cf_token"
REBOOT_CRON="/etc/cron.d/kok-autoreboot"
BW_STATE="$CONF_DIR/bw.state"
BW_LOCKED="$CONF_DIR/bw.locked"
DB_LOCK="$CONF_DIR/users.db.lock"
BW_LOCK="$CONF_DIR/bw.state.lock"

# Our own release mirror (dnstt-server + falconproxy binaries) and the
# repo the menu downloads wsproxy.go from when it has to build it.
DNSTT_REL="https://github.com/KOKOWNER/kok-ssh-manager/releases/download/tools-v1"
KOK_RAW="https://raw.githubusercontent.com/KOKOWNER/kok-ssh-manager/main"

# ---------- colours ----------
R='\033[1;31m'; G='\033[1;32m'; Y='\033[1;33m'; B='\033[1;34m'
M='\033[1;35m'; C='\033[1;36m'; W='\033[1;37m'; N='\033[0m'

# Menu theme (user picked Vivid 4 variant B on 2026-12-14, superseding
# pink+blue): bright cyan + bright green + orange.
TH_USER='\033[38;5;51m'   # USER MANAGEMENT labels/bars (bright cyan)
TH_VPN='\033[38;5;46m'    # VPN & PROTOCOLS labels/bars (bright green)
TH_SYS='\033[38;5;208m'   # SYSTEM SETTINGS labels/bars (orange)

mkdir -p "$CONF_DIR"
touch "$DB" 2>/dev/null
chmod 600 "$DB" 2>/dev/null

log() { echo "[$(date '+%F %T')] $*" >> "$LOG_FILE" 2>/dev/null; }

# Most binaries/installers fetched from the internet are pinned to a fixed
# release tag or commit and verified (sha256 / commit id) before they are used.
# Exceptions, at the user's explicit choice (2026-12-09): the alireza0 x-ui
# installer (latest, no checksum, downloads with --no-check-certificate)
# and the official ZiVPN zi.sh/ziun.sh (no checksum, amd64 binary only).
# Values recorded 2026-12-08 from the upstream releases themselves:
#  * udp-custom amd64 binary was downloaded at the pinned commit and hashed
#    (ELF verified). No arm64 binary is published at that commit.
#  * Go 1.22.12 digests are from the official go.dev/dl/?mode=json&include=all.
#  * badvpn tag 1.999.130 -> commit below (git ls-remote, 2026-12-08).
#  * dnstt commit is the latest Mygod/dnstt commit (2025-12-31).
# To move to a newer upstream version, update the tag/commit AND the hash
# together; never change one without the other.
KOK_GO_VERSION="1.22.12"
KOK_GO_SHA256_AMD64="4fa4f869b0f7fc6bb1eb2660e74657fbf04cdd290b5aef905585c86051b34d43"
KOK_GO_SHA256_ARM64="fd017e647ec28525e86ae8203236e0653242722a7436929b1f775744e26278e7"
DNSTT_SRC_COMMIT="17aa1fed864cd5493e3d09a14df1b8b5cc1df123"
BADVPN_TAG="1.999.130"
BADVPN_COMMIT="752c6b492bc6866e8af8313a6e348d5e0370fe1f"
UDPCUSTOM_COMMIT="c76058cd37c1516b1c869e8ef45cdc952441b962"
UDPCUSTOM_SHA256_AMD64="2a1b5584c7947feb5a02e847e09795751024f63ce7137a353c2b9c2a4282d636"

# ---------- 2. Verification helpers ----------
verify_sha256() { # verify_sha256 <file> <expected-hex> ; deletes the file on mismatch
    local file="$1" expected="$2" actual
    [ -f "$file" ] || return 1
    actual="$(sha256sum "$file" 2>/dev/null | awk '{print $1}')"
    if [ "$actual" = "$expected" ]; then return 0; fi
    echo -e "${R}Checksum mismatch for $(basename "$file"): expected $expected, got ${actual:-none}.${N}" >&2
    rm -f "$file"
    return 1
}

verify_elf() { # verify_elf <file> : non-empty + ELF magic (binaries with no published checksum)
    local file="$1" magic
    [ -s "$file" ] || return 1
    magic="$(head -c 4 "$file" 2>/dev/null | od -An -tx1 | tr -d ' \n')"
    [ "$magic" = "7f454c46" ]
}

# ---------- 3. Serial-key activation ----------
# Teacher-style online key database (user asked 2026-12-15): keys-db.txt
# in the GitHub repo, one KEY|EXPIRY_DATE|ALLOWED_IP per line (IP empty
# = any). Removing a line revokes that key; past EXPIRY blocks it.
# Owner local keys.txt (existing installs) still activates offline.
KEY_DB_URL="${KOK_KEY_DB_URL:-https://raw.githubusercontent.com/KOKOWNER/kok-ssh-manager/main/keys-db.txt}"
key_hash() { printf '%s' "$1" | sha256sum | awk '{print $1}'; }

# valid_key <key> : true when the key is listed in keys.txt.
# Only the return status leaves this function; the key value itself is
# never written to a log or a file.
valid_key() {
    local k="$1" line
    [ -f "$KEYS_FILE" ] || return 1
    while IFS= read -r line; do
        line="$(printf '%s' "$line" | tr -d ' \r')"
        [ -z "$line" ] && continue
        case "$line" in \#*) continue;; esac
        [ "$line" = "$k" ] && return 0
    done < "$KEYS_FILE"
    return 1
}

# remote_key_ok <key>: 0 = valid, 1 = invalid/expired/wrong IP,
# 2 = key database unreachable (offline grace).
remote_key_ok() {
    local db line exp ip myip today
    db="$(curl -fsSL --max-time 10 "$KEY_DB_URL" 2>/dev/null)" || return 2
    [ -z "$db" ] && return 2
    line="$(printf '%s\n' "$db" | grep -F "$1|" | head -1)"
    [ -z "$line" ] && return 1
    exp="$(printf '%s' "$line" | cut -d'|' -f2 | tr -d ' \r')"
    ip="$(printf '%s' "$line" | cut -d'|' -f3 | tr -d ' \r')"
    today="$(date +%F)"
    if [ -n "$exp" ] && [[ "$today" > "$exp" ]]; then return 1; fi
    if [ -n "$ip" ]; then
        myip="$(curl -fsSL --max-time 10 https://api.ipify.org 2>/dev/null)"
        [ "$myip" = "$ip" ] || return 1
    fi
    return 0
}

check_activation() {
    local saved=""
    [ -f "$ACT_FILE" ] && saved="$(cat "$ACT_FILE" 2>/dev/null)"
    if [ -n "$saved" ]; then
        # Owner local key, or legacy stored hash of one.
        if valid_key "$saved"; then return 0; fi
        local line
        if [ -f "$KEYS_FILE" ]; then
            while IFS= read -r line; do
                line="$(printf '%s' "$line" | tr -d ' \r')"
                [ -z "$line" ] && continue
                case "$line" in \#*) continue;; esac
                [ "$(key_hash "$line")" = "$saved" ] && return 0
            done < "$KEYS_FILE"
        fi
        remote_key_ok "$saved"
        case $? in
            0) return 0 ;;
            2) echo -e "${Y}Key server unreachable - offline grace, continuing.${N}"; return 0 ;;
            *) echo -e "${R}Your serial key expired or was revoked. Ask KOK for a new key.${N}"
               rm -f "$ACT_FILE" ;;
        esac
    fi
    echo -e "${Y}This server is not activated yet.${N}"
    local k
    read -rp "Enter your KOK Serial Key: " k
    k="$(printf '%s' "$k" | tr -d ' ')"
    if valid_key "$k"; then
        printf '%s' "$k" > "$ACT_FILE"; chmod 600 "$ACT_FILE"
        echo -e "${G}Activated successfully. Thank you!${N}"
        sleep 1
        return 0
    fi
    remote_key_ok "$k"
    case $? in
        0) printf '%s' "$k" > "$ACT_FILE"; chmod 600 "$ACT_FILE"
           echo -e "${G}Activated successfully. Thank you!${N}"; sleep 1 ;;
        2) echo -e "${R}Cannot reach the key server. Check internet and try again.${N}"; exit 1 ;;
        *) echo -e "${R}Invalid or expired serial key. Ask KOK for a valid key.${N}"; exit 1 ;;
    esac
}

# ---------- 4. Small helpers ----------
rand_str() { tr -dc 'a-z0-9' </dev/urandom | head -c "$1"; }
rand_pass() { tr -dc 'A-Za-z0-9' </dev/urandom | head -c "$1"; }

valid_username() { [[ "$1" =~ ^[a-zA-Z_][a-zA-Z0-9_-]{2,31}$ ]]; }

confirm_yn() { # confirm_yn <prompt> ; 0 on y/Y
    local ans
    read -rp "$1" ans
    [ "$ans" = "y" ] || [ "$ans" = "Y" ]
}

# ask_account_params: prompts password / days / limit / bandwidth and sets
# the globals ACCT_PASS ACCT_DAYS ACCT_LIMIT ACCT_BW. Returns 1 on bad input.
ask_account_params() {
    read -rp "🔑 Enter password (or press Enter for auto-generated): " ACCT_PASS
    [ -z "$ACCT_PASS" ] && ACCT_PASS="$(rand_pass 10)"
    read -rp "📅 Enter account duration (in days): " ACCT_DAYS
    [[ "$ACCT_DAYS" =~ ^[0-9]+$ ]] && [ "$ACCT_DAYS" -gt 0 ] || { echo -e "${R}Invalid days.${N}"; return 1; }
    read -rp "📊 Enter simultaneous connection limit [1]: " ACCT_LIMIT; ACCT_LIMIT="${ACCT_LIMIT:-1}"
    [[ "$ACCT_LIMIT" =~ ^[0-9]+$ ]] || { echo -e "${R}Invalid limit.${N}"; return 1; }
    read -rp "📦 Enter bandwidth limit in GB (0 = unlimited) [0]: " ACCT_BW; ACCT_BW="${ACCT_BW:-0}"
    [[ "$ACCT_BW" =~ ^[0-9]+$ ]] || { echo -e "${R}Invalid bandwidth limit.${N}"; return 1; }
    return 0
}

# ---------- 5. File locking + users.db / bandwidth state ----------
# users.db is written by the menu and by kok-expire.sh (hourly) and read by
# kok-limit.sh (every minute). A plain append + expire's read-rewrite could
# silently drop a just-created user. All writers take the exclusive lock on
# $DB_LOCK; readers rely on the atomic mv/append (never a torn file).
# bw.state / bw.locked have their own lock ($BW_LOCK), held by kok-limit.sh
# for its whole run and by kok-expire.sh / bw_state_clean for their edits.
# Lock order is always DB first, then BW - and the two are never nested
# the other way round. DB lock = fd 9, BW lock = fd 8.
lock_acquire() { # lock_acquire <lockfile> <fd> [x|s] ; best-effort if flock is missing
    local lockfile="$1" fd="$2" mode="${3:-x}"
    mkdir -p "$(dirname "$lockfile")" 2>/dev/null
    eval "exec $fd>\"$lockfile\"" 2>/dev/null || return 1
    if command -v flock >/dev/null 2>&1; then
        # wait up to 60s: kok-expire.sh can hold the lock while deleting
        # expired users; a lock wedged longer than that is a real problem
        if [ "$mode" = "s" ]; then flock -w 60 -s "$fd" 2>/dev/null || return 1
        else flock -w 60 -x "$fd" 2>/dev/null || return 1; fi
    fi
    return 0
}

lock_release() { # lock_release <fd>
    local fd="$1"
    if command -v flock >/dev/null 2>&1; then flock -u "$fd" 2>/dev/null; fi
    eval "exec $fd>&-" 2>/dev/null
    return 0
}

# DB lookups match the username in field 1 exactly (awk $1==u). The old
# `grep -F "user|"` could also match a longer name containing the searched
# name as a substring (searching "alice" matched "malice" too).
db_get() { awk -F'|' -v u="$1" '$1==u{print; exit}' "$DB" 2>/dev/null; }

_db_remove() { # unlocked: callers must hold the DB lock
    awk -F'|' -v u="$1" '$1!=u' "$DB" > "$DB.tmp" 2>/dev/null || true
    mv "$DB.tmp" "$DB"; chmod 600 "$DB"
}

_db_add() { # unlocked: callers must hold the DB lock
    echo "$1|$2|$3|$4|$5|$6|${7:-0}" >> "$DB"; chmod 600 "$DB"
}

db_remove() {
    lock_acquire "$DB_LOCK" 9 x || return 1
    _db_remove "$1"
    lock_release 9
}

db_add() {
    lock_acquire "$DB_LOCK" 9 x || return 1
    _db_add "$@"
    lock_release 9
}

db_append_line() { # db_append_line <full-db-line> : locked raw append (restore)
    lock_acquire "$DB_LOCK" 9 x || return 1
    printf '%s\n' "$1" >> "$DB"; chmod 600 "$DB"
    lock_release 9
}

db_update() { # db_update <user> <pass> <created> <expiry> <limit> <type> [bw_gb]
    lock_acquire "$DB_LOCK" 9 x || return 1
    _db_remove "$1"; _db_add "$1" "$2" "$3" "$4" "$5" "$6" "${7:-0}"
    lock_release 9
}

# db_fields <user> <field-numbers...> : prints the requested fields of a
# user's DB line, one per line, in the requested order.
db_fields() {
    local u="$1"; shift
    local row f
    row="$(db_get "$u")"
    for f in "$@"; do echo "$row" | cut -d'|' -f"$f"; done
}

bw_rule_add() {
    local uid; uid="$(id -u "$1" 2>/dev/null)" || return 0
    iptables -C OUTPUT -m owner --uid-owner "$uid" -m comment --comment "kokbw:$1" -j ACCEPT 2>/dev/null \
        || iptables -A OUTPUT -m owner --uid-owner "$uid" -m comment --comment "kokbw:$1" -j ACCEPT 2>/dev/null
    return 0
}

bw_rule_del() {
    local uid; uid="$(id -u "$1" 2>/dev/null)" || return 0
    iptables -D OUTPUT -m owner --uid-owner "$uid" -m comment --comment "kokbw:$1" -j ACCEPT 2>/dev/null
    return 0
}

bw_state_clean() {
    lock_acquire "$BW_LOCK" 8 x || return 0
    [ -f "$BW_STATE" ] && sed -i "/^$1|/d" "$BW_STATE"
    [ -f "$BW_LOCKED" ] && sed -i "/^$1$/d" "$BW_LOCKED"
    lock_release 8
    return 0
}

bw_used_display() { # $1 user  $2 quota GB (0/empty = unlimited)
    local total gb
    total="$(awk -F'|' -v u="$1" '$1==u{print $3}' "$BW_STATE" 2>/dev/null | head -1)"
    [ -z "$total" ] && total=0
    gb="$(awk -v b="$total" 'BEGIN{printf "%.1f", b/1073741824}')"
    if [ -z "$2" ] || [ "$2" = "0" ]; then echo "${gb}/Unlimited"; else echo "${gb}/${2} GB"; fi
}

# ---------- 6. System helpers ----------
days_left() {
    local now exp d
    now=$(date +%s); exp="$1"
    d=$(( (exp - now) / 86400 ))
    if [ $(( (exp - now) % 86400 )) -gt 0 ] && [ "$exp" -gt "$now" ]; then d=$((d+1)); fi
    echo "$d"
}

acct_status() {
    local u="$1" exp="$2" st
    if ! id "$u" >/dev/null 2>&1; then echo "MISSING"; return; fi
    if [ "$(date +%s)" -ge "$exp" ]; then echo "EXPIRED"; return; fi
    st="$(passwd -S "$u" 2>/dev/null | awk '{print $2}')"
    if [ "$st" = "L" ]; then echo "LOCKED"; else echo "ACTIVE"; fi
}

pub_ip() {
    # Prefer IPv4: phones and injectors often cannot reach the VPS over IPv6,
    # and ifconfig.me returns whichever family the server's outbound route uses.
    local ip
    ip="$(curl -4 -s --max-time 4 https://ifconfig.me 2>/dev/null)"
    if [ -z "$ip" ]; then ip="$(curl -s --max-time 4 https://ifconfig.me 2>/dev/null)"; fi
    if [ -z "$ip" ]; then ip="$(hostname -I 2>/dev/null | tr ' ' '\n' | grep -m1 -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$')"; fi
    if [ -z "$ip" ]; then ip="$(hostname -I 2>/dev/null | awk '{print $1}')"; fi
    echo "${ip:-unknown}"
}

ssh_port() {
    local p
    p="$(sshd -T 2>/dev/null | awk '/^port /{print $2}' | head -1)"
    [ -z "$p" ] && p="$(grep -E '^[[:space:]]*Port[[:space:]]' /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' | head -1)"
    echo "${p:-22}"
}

ssh_service() {
    if systemctl list-unit-files 2>/dev/null | grep -q '^sshd\.service'; then echo "sshd";
    elif systemctl list-unit-files 2>/dev/null | grep -q '^ssh\.service'; then echo "ssh";
    elif [ -f /etc/init.d/sshd ]; then echo "sshd"; else echo "ssh"; fi
}

managed_users() { cut -d'|' -f1 "$DB" 2>/dev/null | grep -v '^$'; }

online_users() {
    local mu; mu="$(managed_users | sort -u)"
    [ -z "$mu" ] && return
    who 2>/dev/null | awk '{print $1}' | sort -u | while read -r wu; do
        if printf '%s\n' "$mu" | grep -qx "$wu"; then echo "$wu"; fi
    done
}

press_enter() { echo; read -rp "Press ENTER to return to menu..." _; }

# ---------- 7. Banner / header / account display ----------
# MOTD-style header (figlet "small" font, like the Contabo login banner):
# KOK blends gold -> orange -> pink, MANAGER blends cyan -> blue -> violet.
# One 256-colour code per column; rows are centred in min(terminal width, 60).
KOK_ROWS=(
    ' _  _____  _  __'
    '| |/ / _ \| |/ /'
    "| ' < (_) | ' <"
    '|_|\_\___/|_|\_\'
)
KOK_COLS=(221 221 215 215 215 208 208 208 202 209 209 210 211 211 176 177)
MANAGER_ROWS=(
    ' __  __   _   _  _   _   ___ ___ ___'
    '|  \/  | /_\ | \| | /_\ / __| __| _ \'
    '| |\/| |/ _ \| .` |/ _ \ (_ | _||   /'
    '|_|  |_/_/ \_\_|\_/_/ \_\___|___|_|_\'
)
MANAGER_COLS=(45 45 45 45 39 39 39 39 39 39 75 75 75 69 69 69 69 69 69 69 69 69 69 69 63 63 63 63 99 99 99 99 99 99 135 135 135)

# Print one figlet row with a per-column 256-colour gradient, centred.
# $1 = row text (padded to the word width), $2 = leading spaces,
# $3.. = one 256-colour code per column.
grad_row() {
    local row="$1" pad="$2"; shift 2
    local -a cols=("$@")
    local out="" i ch
    for (( i=0; i<${#row}; i++ )); do
        ch="${row:i:1}"
        out+=$'\033[38;5;'"${cols[$i]:-7}"'m'"$ch"
    done
    printf '%*s%s\033[0m\n' "$pad" '' "$out"
}

# Print a line centred in the header width. $1 = text (may hold colour
# codes), $2 = its visible length, $3 = header width.
center_line() {
    local pad=$(( ($3 - $2) / 2 )); [ "$pad" -lt 0 ] && pad=0
    printf '%*s%b\n' "$pad" '' "$1"
}

header() {
    clear
    local osname up mem users sessions load tw bar r pad
    osname="$(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d'"' -f2)"
    up="$(uptime -p 2>/dev/null | sed 's/^up //')"
    mem="$(free -m 2>/dev/null | awk '/Mem:/{printf "%.2f%% Used", $3/$2*100}')"
    users="$(managed_users | wc -l)"
    sessions="$(who 2>/dev/null | wc -l)"
    load="$(awk '{print $1}' /proc/loadavg 2>/dev/null)"
    # Header width: terminal width, capped at 60 so it stays tidy on wide
    # screens and fits on narrow phone terminals.
    tw=$(tput cols 2>/dev/null || echo 60)
    [ "$tw" -gt 60 ] && tw=60
    [ "$tw" -lt 40 ] && tw=40
    # KOK centred over MANAGER as one straight block (user asked
    # 2026-12-14: header text straight/aligned like his teacher's).
    # MANAGER is 37 wide, KOK 16, so KOK sits 10 columns further right
    # at any terminal width instead of each word centring on its own.
    pad=$(( (tw - 37) / 2 )); [ "$pad" -lt 0 ] && pad=0
    for r in "${KOK_ROWS[@]}"; do
        printf -v r '%-16s' "$r"
        grad_row "$r" "$((pad + 10))" "${KOK_COLS[@]}"
    done
    for r in "${MANAGER_ROWS[@]}"; do
        printf -v r '%-37s' "$r"
        grad_row "$r" "$pad" "${MANAGER_COLS[@]}"
    done
    echo
    center_line "${Y}✦ PREMIUM SSH & VPN SERVICES ✦${N}" 34 "$tw"
    center_line "${W}Developed by: KOK 🇲🇲${N}" 21 "$tw"
    center_line "${Y}System License Expiry : ${TH_SYS}Lifetime (Verified)${N}" 45 "$tw"
    printf -v bar '%*s' "$tw" ''; bar="${bar// /─}"
    echo -e "${B}${bar}${N}"
    echo -e " ${B}▌${N} ${W}🖥  SYSTEM INFO${N}"
    echo -e "${B}${bar}${N}"
    printf " ${B}▌${N} ${W}%-10s${N} ${TH_SYS}%s${N}\n" "OS" "$osname"
    printf " ${B}▌${N} ${W}%-10s${N} ${TH_SYS}%s${N}\n" "Uptime" "$up"
    printf " ${B}▌${N} ${W}%-10s${N} ${TH_SYS}%s${N}\n" "Memory" "$mem"
    printf " ${B}▌${N} ${W}%-10s${N} ${TH_SYS}%s${N}\n" "Sessions" "$sessions online"
    printf " ${B}▌${N} ${W}%-10s${N} ${TH_SYS}%s${N}\n" "Users" "$users managed accounts"
    printf " ${B}▌${N} ${W}%-10s${N} ${TH_SYS}%s${N}\n" "Load (1m)" "$load"
    echo -e "${B}${bar}${N}"
}

# Print a full-width (60) section divider. $1 = title, $2 = colour,
# $3 = title's visible cell width (emoji count as 2 cells).
section() {
    local title="$1" col="$2" vw="$3" tw=60
    local inner=$(( vw + 6 )) left right dl dr
    left=$(( (tw - inner) / 2 )); right=$(( tw - inner - left ))
    printf -v dl '%*s' "$left" ''; dl="${dl// /═}"
    printf -v dr '%*s' "$right" ''; dr="${dr// /═}"
    printf '%b%s ✦ %b%s%b ✦ %s%b\n' "$col" "$dl" "$W" "$title" "$col" "$dr" "$N"
}

# Print one two-option menu row. $1 = bar colour, $2 = label colour,
# $3/$4 = left number/label, $5/$6 = right number/label.
menu_row() {
    printf " %b▌%b %b[%2s]%b %b%-28s%b  %b[%2s]%b %b%s%b\n" \
        "$1" "$N" "$Y" "$3" "$N" "$2" "$4" "$N" "$Y" "$5" "$N" "$2" "$6" "$N"
}

show_account_info() {
    echo -e "${C}----------------------------------------${N}"
    echo -e "${W}        SSH ACCOUNT DETAILS${N}"
    echo -e "${C}----------------------------------------${N}"
    echo -e " Host/IP   : ${G}$(pub_ip)${N}"
    echo -e " Port      : ${G}$(ssh_port)${N}"
    echo -e " Username  : ${G}$1${N}"
    echo -e " Password  : ${G}$2${N}"
    echo -e " Expires   : ${G}$(date -d "@$3" '+%Y-%m-%d %H:%M')${N}"
    echo -e " Days left : ${G}$(days_left "$3")${N}"
    echo -e " Limit     : ${G}$([ "$4" = "0" ] && echo 'Unlimited logins' || echo "$4 login(s)")${N}"
    echo -e "${C}----------------------------------------${N}"
}

# ---------- 8. Account actions ----------
# Shared by create_account and reregister_account: set the Linux password
# and expiry, register the user in users.db and add the bandwidth rule.
# $1 user, $2 password, $3 days, $4 limit, $5 bw_gb
register_account() {
    local u="$1" p="$2" d="$3" lim="$4" bw="$5" now exp expdate
    now=$(date +%s); exp=$(( now + d*86400 )); expdate="$(date -d "@$exp" '+%Y-%m-%d')"
    echo "$u:$p" | chpasswd
    chage -E "$expdate" -m 0 -M 99999 -I -1 "$u"
    db_add "$u" "$p" "$now" "$exp" "$lim" "premium" "$bw"
    bw_rule_add "$u"
    echo "$expdate"
}

create_system_user() { # $1 username ; 0 when the Linux user now exists
    local u="$1"
    if [[ "$u" =~ [A-Z] ]]; then
        # Uppercase names (allowed, like the original) need a tolerant
        # creator: useradd --badnames where supported, adduser
        # --force-badname otherwise.
        if useradd --badnames -M -s /bin/false "$u" 2>/dev/null; then return 0; fi
        if command -v adduser >/dev/null 2>&1 && adduser --force-badname --disabled-password --gecos "" --shell /bin/false --no-create-home "$u" >/dev/null 2>&1; then return 0; fi
        return 1
    fi
    useradd -M -s /bin/false "$u" 2>/dev/null
}

reregister_account() { # $1 = username that exists in Linux but not in users.db
    # Teacher v1.0.5 behaviour: re-register an orphan account under KOK
    # management with a fresh password / expiry / limit / bandwidth.
    # All user-facing output goes to stderr: pick_user captures this
    # function's stdout, so nothing but the exit status may reach stdout.
    local u="$1" expdate
    [ -n "$u" ] || return 1
    id "$u" >/dev/null 2>&1 || return 1
    [ -z "$(db_get "$u")" ] || return 1
    ask_account_params >&2 || return 1
    expdate="$(register_account "$u" "$ACCT_PASS" "$ACCT_DAYS" "$ACCT_LIMIT" "$ACCT_BW")"
    log "RE-REGISTER user=$u days=$ACCT_DAYS limit=$ACCT_LIMIT bw=${ACCT_BW}GB"
    echo -e "${G}✅ User '$u' re-registered under KOK management!${N}" >&2
    echo -e " - 👤 Username: ${G}$u${N}  🔑 Password: ${G}$ACCT_PASS${N}  📅 Expires: ${G}$expdate${N}" >&2
    return 0
}

offer_client_config() { # $1 user
    local yn
    echo
    read -rp "👉 Do you want to generate a client connection config for this user? (y/n): " yn
    if [ "$yn" = "y" ] || [ "$yn" = "Y" ]; then print_client_config "$1"; fi
}

create_account() {
    echo -e "${M}--- ✨ Create New SSH User ---${N}"
    local u expdate
    read -rp "👉 Enter username (or '0' to cancel): " u
    if [ -z "$u" ] || [ "$u" = "0" ]; then echo "Cancelled."; press_enter; return; fi
    if ! valid_username "$u"; then echo -e "${R}Invalid username (3-32 chars, start with a letter or _, then letters 0-9 _ -).${N}"; press_enter; return; fi
    if id "$u" >/dev/null 2>&1; then
        if [ -n "$(db_get "$u")" ]; then
            echo -e "${R}User '$u' already exists (managed).${N}"; press_enter; return
        fi
        echo -e "${Y}User '$u' already exists on this server but is not in the managed list (orphan).${N}"
        if confirm_yn "Re-register this user under KOK management? (y/n): "; then
            if reregister_account "$u"; then offer_client_config "$u"; fi
            press_enter; return
        else
            echo "Left untouched."; press_enter; return
        fi
    fi
    ask_account_params || { press_enter; return; }
    create_system_user "$u" || { echo -e "${R}Could not create the system user.${N}"; press_enter; return; }
    expdate="$(register_account "$u" "$ACCT_PASS" "$ACCT_DAYS" "$ACCT_LIMIT" "$ACCT_BW")"
    log "CREATE user=$u days=$ACCT_DAYS limit=$ACCT_LIMIT bw=${ACCT_BW}GB"
    echo -e "${G}✅ User '$u' created successfully!${N}"
    echo -e " - 👤 Username:         ${G}$u${N}"
    echo -e " - 🔑 Password:         ${G}$ACCT_PASS${N}"
    echo -e " - 📅 Expires on:       ${G}$expdate${N}"
    echo -e " - 📊 Connection Limit: ${G}$ACCT_LIMIT${N}"
    if [ "$ACCT_BW" = "0" ]; then
        echo -e " - 📦 Bandwidth Limit:  ${G}Unlimited${N}"
    else
        echo -e " - 📦 Bandwidth Limit:  ${G}$ACCT_BW GB${N}"
    fi
    echo -e "   ${C}(Active monitoring service will enforce these limits)${N}"
    offer_client_config "$u"
    press_enter
}

pick_user() {
    # prints chosen username to stdout (prompts on stderr); empty when cancelled
    local sel i u
    local users=()
    while IFS= read -r line; do [ -n "$line" ] && users+=("$line"); done < <(managed_users)
    if [ "${#users[@]}" -eq 0 ]; then echo -e "${R}No managed accounts yet.${N}" >&2; echo ""; return; fi
    echo -e "${Y}Managed accounts:${N}" >&2
    i=1
    for u in "${users[@]}"; do echo "  [$i] $u" >&2; i=$((i+1)); done
    read -rp "Choose number (or type username): " sel
    if [[ "$sel" =~ ^[0-9]+$ ]] && [ "$sel" -ge 1 ] && [ "$sel" -le "${#users[@]}" ]; then
        echo "${users[$((sel-1))]}"
    elif [ -n "$(db_get "$sel")" ]; then
        echo "$sel"
    elif id "$sel" >/dev/null 2>&1; then
        # Linux account exists but is not managed yet (orphan): offer to
        # re-register it first, so renew / edit / lock / delete can use it.
        echo -e "${Y}User '$sel' exists on this server but is not in the managed list.${N}" >&2
        if confirm_yn "Re-register '$sel' under KOK management? (y/n): "; then
            if reregister_account "$sel"; then
                echo "$sel"
            else
                echo ""
            fi
        else
            echo -e "Left untouched." >&2
            echo ""
        fi
    else
        echo ""
    fi
}

renew_account() {
    echo -e "${Y}--- RENEW USER ACCOUNT ---${N}"
    local u row exp d now newexp p c l t bw
    u="$(pick_user)"; [ -z "$u" ] && { echo -e "${R}Cancelled / not found.${N}"; press_enter; return; }
    row="$(db_get "$u")"; exp="$(echo "$row" | cut -d'|' -f4)"
    read -rp "Add how many days? [30]: " d; d="${d:-30}"
    [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -gt 0 ] || { echo -e "${R}Invalid days.${N}"; press_enter; return; }
    now=$(date +%s)
    if [ "$exp" -gt "$now" ]; then newexp=$(( exp + d*86400 )); else newexp=$(( now + d*86400 )); fi
    chage -E "$(date -d "@$newexp" '+%Y-%m-%d')" "$u"
    p="$(echo "$row" | cut -d'|' -f2)"; c="$(echo "$row" | cut -d'|' -f3)"
    l="$(echo "$row" | cut -d'|' -f5)"; t="$(echo "$row" | cut -d'|' -f6)"; bw="$(echo "$row" | cut -d'|' -f7)"
    db_update "$u" "$p" "$c" "$newexp" "$l" "$t" "$bw"
    log "RENEW user=$u add_days=$d new_expiry=$newexp"
    echo -e "${G}'$u' renewed. New expiry: $(date -d "@$newexp" '+%Y-%m-%d') (${d} days added).${N}"
    press_enter
}

delete_account() {
    echo -e "${Y}--- DELETE USER ---${N}"
    local u
    u="$(pick_user)"; [ -z "$u" ] && { echo -e "${R}Cancelled / not found.${N}"; press_enter; return; }
    if confirm_yn "Really delete '$u'? [y/N]: "; then
        bw_rule_del "$u"
        pkill -u "$u" 2>/dev/null
        userdel -r "$u" 2>/dev/null || userdel "$u" 2>/dev/null
        db_remove "$u"
        bw_state_clean "$u"
        log "DELETE user=$u"
        echo -e "${G}'$u' deleted.${N}"
    else
        echo "Cancelled."
    fi
    press_enter
}

list_accounts() {
    echo -e "${Y}--- LIST MANAGED USERS ---${N}"
    printf "%-4s %-16s %-12s %-7s %-6s %-17s %-9s %s\n" "No" "Username" "Password" "Left" "Limit" "Bandwidth used" "Status" "Type"
    echo "-----------------------------------------------------------------------------------"
    local i=0
    while IFS='|' read -r u p _c e l t bw; do
        [ -z "$u" ] && continue
        i=$((i+1))
        printf "%-4s %-16s %-12s %-7s %-6s %-17s %-9s %s\n" "$i" "$u" "$p" "$(days_left "$e")d" "$l" "$(bw_used_display "$u" "$bw")" "$(acct_status "$u" "$e")" "$t"
    done < "$DB"
    [ "$i" -eq 0 ] && echo "(no accounts)"
    local list count
    list="$(online_users)"; count="$(printf '%s' "$list" | grep -c . )"
    if [ -n "$list" ]; then
        echo -e "${Y}Online now:${N}"
        echo "$list" | while read -r ou; do echo -e " ${G}●${N} $ou"; done
        read -rp "Kick a user off? Type username (ENTER = back): " ku
        if [ -n "$ku" ] && [ -n "$(db_get "$ku")" ]; then
            pkill -u "$ku" && echo -e "${G}Sessions of '$ku' closed.${N}"; log "KICK user=$ku"
        fi
    fi
    press_enter
}

lock_unlock() { # $1 = lock | unlock
    local mode="$1" u st
    echo -e "${Y}--- ${mode^^} USER ACCOUNT ---${N}"
    u="$(pick_user)"; [ -z "$u" ] && { echo -e "${R}Cancelled / not found.${N}"; press_enter; return; }
    st="$(passwd -S "$u" 2>/dev/null | awk '{print $2}')"
    if [ "$mode" = "lock" ]; then
        if [ "$st" = "L" ]; then echo -e "${Y}'$u' is already locked.${N}"; else
            pkill -u "$u" 2>/dev/null; usermod -L "$u" && echo -e "${G}'$u' locked.${N}"; log "LOCK user=$u"
        fi
    else
        if [ "$st" != "L" ]; then echo -e "${Y}'$u' is not locked.${N}"; else
            usermod -U "$u" && echo -e "${G}'$u' unlocked.${N}"; log "UNLOCK user=$u"
        fi
    fi
    press_enter
}

edit_user() {
    echo -e "${Y}--- EDIT USER DETAILS ---${N}"
    local u row p c e l t bw
    u="$(pick_user)"; [ -z "$u" ] && { echo -e "${R}Cancelled / not found.${N}"; press_enter; return; }
    row="$(db_get "$u")"
    p="$(echo "$row" | cut -d'|' -f2)"; c="$(echo "$row" | cut -d'|' -f3)"
    e="$(echo "$row" | cut -d'|' -f4)"; l="$(echo "$row" | cut -d'|' -f5)"; t="$(echo "$row" | cut -d'|' -f6)"; bw="$(echo "$row" | cut -d'|' -f7)"
    echo -e " User    : ${W}$u${N}"
    echo -e " Password: ${W}$p${N}   Limit: ${W}$l${N}   Expires: ${W}$(date -d "@$e" '+%Y-%m-%d')${N} ($(days_left "$e") days left)"
    echo -e " Bandwidth: ${W}$(bw_used_display "$u" "$bw")${N}"
    echo "  [1] Change password"
    echo "  [2] Set expiry (days from today)"
    echo "  [3] Change multi-login limit"
    echo "  [4] Change bandwidth limit (GB)"
    echo "  [0] Back"
    read -rp " Choose: " ec
    case "$ec" in
        1)
            read -rp "New password (ENTER = auto-generate): " np
            [ -z "$np" ] && np="$(rand_pass 10)"
            echo "$u:$np" | chpasswd && p="$np" && echo -e "${G}Password changed: ${W}$p${N}"
            ;;
        2)
            read -rp "Valid for how many days from today? " dd
            if [[ "$dd" =~ ^[0-9]+$ ]] && [ "$dd" -gt 0 ]; then
                e=$(( $(date +%s) + dd*86400 ))
                chage -E "$(date -d "@$e" '+%Y-%m-%d')" "$u"
                echo -e "${G}New expiry: $(date -d "@$e" '+%Y-%m-%d')${N}"
            else echo -e "${R}Invalid days.${N}"; fi
            ;;
        3)
            read -rp "New limit (0 = unlimited): " nl
            if [[ "$nl" =~ ^[0-9]+$ ]]; then l="$nl"; echo -e "${G}Limit set to $l.${N}"; else echo -e "${R}Invalid limit.${N}"; fi
            ;;
        4)
            read -rp "New bandwidth limit in GB (0 = unlimited): " nb
            if [[ "$nb" =~ ^[0-9]+$ ]]; then bw="$nb"; echo -e "${G}Bandwidth limit set to $bw GB. The monitor unlocks the account within a minute if usage is below the new limit.${N}"; else echo -e "${R}Invalid bandwidth limit.${N}"; fi
            ;;
        *) echo "Back."; press_enter; return ;;
    esac
    db_update "$u" "$p" "$c" "$e" "$l" "$t" "$bw"
    log "EDIT user=$u"
    press_enter
}

print_client_config() {
    local u="$1" row p ip
    row="$(db_get "$u")"; [ -z "$row" ] && return 1
    p="$(echo "$row" | cut -d'|' -f2)"
    ip="$(pub_ip)"
    echo -e "${M}--- 📱 Client Connection Configuration ---${N}"
    echo -e "${C}Copy the details below to your clipboard:${N}"
    echo
    echo -e "${Y}==========================================${N}"
    echo -e "${W}👤 User Details${N}"
    echo -e " • Username: ${G}$u${N}"
    echo -e " • Password: ${G}$p${N}"
    echo -e " • Host/IP : ${G}$ip${N}"
    echo -e "${Y}==========================================${N}"
    echo -e "${W}• SSH Direct:${N}"
    echo -e " • Host: ${G}$ip${N}"
    echo -e " • Port: ${G}$(ssh_port)${N}"
    echo -e " • payload: (Standard SSH)"
    if [ -f /etc/stunnel/kok.conf ]; then
        echo -e "${W}• SSL Tunnel:${N}"
        echo -e " • Host: ${G}$ip${N}"
        echo -e " • Port: ${G}444${N}"
        echo -e " • payload: (SSL / Stunnel)"
    fi
    if [ -f /etc/falconproxy/ports ]; then
        echo -e "${W}• Websocket Proxy:${N}"
        echo -e " • Host: ${G}$ip${N}"
        echo -e " • Port: ${G}$(awk '{print $1}' /etc/falconproxy/ports)${N}"
        echo -e " • payload: (Websocket)"
    fi
    if [ -f "$CONF_DIR/dnstt/domain.txt" ]; then
        echo -e "${W}• DNSTT (SlowDNS):${N}"
        echo -e " • Nameserver: ${G}$(cat "$CONF_DIR/dnstt/domain.txt")${N}"
        echo -e " • PubKey: ${G}$(cat "$CONF_DIR/dnstt/server.pub" 2>/dev/null)${N}"
        echo -e " • DNS IP: ${G}1.1.1.1 / 8.8.8.8${N}"
    fi
    if [ -f "$CONF_DIR/dtproxy/domain.txt" ]; then
        echo -e "${W}• DT Proxy (SlowDNS direct):${N}"
        echo -e " • Nameserver: ${G}$(cat "$CONF_DIR/dtproxy/domain.txt")${N}"
        echo -e " • PubKey: ${G}$(cat "$CONF_DIR/dtproxy/server.pub" 2>/dev/null)${N}"
        echo -e " • Port: ${G}UDP $(cat "$CONF_DIR/dtproxy/port.txt" 2>/dev/null)${N}"
    fi
    echo -e "${Y}==========================================${N}"
}

generate_config() {
    echo -e "${Y}--- GENERATE CLIENT CONFIG ---${N}"
    local u
    u="$(pick_user)"; [ -z "$u" ] && { echo -e "${R}Cancelled / not found.${N}"; press_enter; return; }
    print_client_config "$u"
    press_enter
}

# ---------- 9. DNSTT (SlowDNS) ----------
dnstt_derive_pub() {
    # X25519 public key (hex) for a 64-hex-char private key, via openssl.
    local hex="$1" der pub i
    command -v openssl >/dev/null 2>&1 || return 1
    der="$(mktemp)"
    { printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x6e\x04\x22\x04\x20'
      for ((i=0;i<64;i+=2)); do printf "\x${hex:i:2}"; done } > "$der"
    openssl pkey -in "$der" -inform DER -pubout -outform DER -out "$der.pub" 2>/dev/null \
        || { rm -f "$der" "$der.pub"; return 1; }
    pub="$(tail -c 32 "$der.pub" 2>/dev/null | od -An -tx1 | tr -d ' \n')"
    rm -f "$der" "$der.pub"
    [[ "$pub" =~ ^[0-9a-f]{64}$ ]] && { echo "$pub"; return 0; }
    return 1
}

dnstt_pub_from_run() {
    # fallback: start the server briefly with a privkey file and read the pubkey it logs
    [ -x "$DNSTT_BIN" ] || return 1
    timeout 2 "$DNSTT_BIN" -udp 127.0.0.1:15399 -privkey-file "$1" probe.invalid 127.0.0.1:22 2>&1 \
        | grep -o 'pubkey [0-9a-f]\{64\}' | awk '{print $2}' | head -1
}

dnstt_install_go() {
    export PATH="$PATH:/usr/local/go/bin"
    command -v go >/dev/null 2>&1 && return 0
    echo "Installing Go (needed once to build dnstt-server)..."
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq >/dev/null 2>&1
        apt-get install -y -qq golang-go git >/dev/null 2>&1
    fi
    command -v go >/dev/null 2>&1 && return 0
    local arch tb expect url ok=0
    case "$(uname -m)" in
        x86_64) arch="amd64"; expect="$KOK_GO_SHA256_AMD64" ;;
        aarch64|arm64) arch="arm64"; expect="$KOK_GO_SHA256_ARM64" ;;
        *) arch="amd64"; expect="$KOK_GO_SHA256_AMD64" ;;
    esac
    tb="$(mktemp -d)/go.tar.gz"
    for url in "https://go.dev/dl/go${KOK_GO_VERSION}.linux-$arch.tar.gz" \
               "https://dl.google.com/go/go${KOK_GO_VERSION}.linux-$arch.tar.gz"; do
        rm -f "$tb"
        if curl -fsSL --max-time 300 "$url" -o "$tb" 2>/dev/null && verify_sha256 "$tb" "$expect"; then
            ok=1; break
        fi
        echo -e "${Y}Go download from $url failed or checksum mismatch - trying the next mirror...${N}"
    done
    [ "$ok" = "1" ] || return 1
    rm -rf /usr/local/go
    tar -C /usr/local -xzf "$tb" 2>/dev/null || return 1
    ln -sf /usr/local/go/bin/go /usr/local/bin/go 2>/dev/null
    export PATH="$PATH:/usr/local/go/bin"
    command -v go >/dev/null 2>&1 || return 1
    # functional check: the extracted toolchain must report the pinned version
    go version 2>/dev/null | grep -q "go${KOK_GO_VERSION}" \
        || { echo -e "${R}Go version mismatch (expected go${KOK_GO_VERSION}).${N}"; return 1; }
    return 0
}

dnstt_binary_ok() { # smoke test: ELF + the binary must run -gen-key and emit 64-hex keys
    [ -x "$DNSTT_BIN" ] || return 1
    verify_elf "$DNSTT_BIN" || return 1
    local tmp k p
    tmp="$(mktemp -d)"
    "$DNSTT_BIN" -gen-key -privkey-file "$tmp/k" -pubkey-file "$tmp/p" >/dev/null 2>&1
    k="$(cat "$tmp/k" 2>/dev/null)"; p="$(cat "$tmp/p" 2>/dev/null)"
    rm -rf "$tmp"
    [[ "$k" =~ ^[0-9a-f]{64}$ ]] && [[ "$p" =~ ^[0-9a-f]{64}$ ]]
}

dnstt_clone_pinned() { # $1 = dest dir; clone Mygod/dnstt (fallback gharib-uk) at DNSTT_SRC_COMMIT
    local dest="$1" repo
    for repo in https://github.com/Mygod/dnstt.git https://github.com/gharib-uk/dnstt.git; do
        rm -rf "$dest"
        git clone -q "$repo" "$dest" 2>/dev/null || continue
        ( cd "$dest" && git checkout -q "$DNSTT_SRC_COMMIT" 2>/dev/null ) || continue
        [ "$(cd "$dest" && git rev-parse HEAD 2>/dev/null)" = "$DNSTT_SRC_COMMIT" ] && return 0
    done
    return 1
}

dnstt_ensure_binary() {
    [ -x "$DNSTT_BIN" ] && dnstt_binary_ok && return 0
    rm -f "$DNSTT_BIN"
    local arch=""
    case "$(uname -m)" in x86_64) arch="amd64";; aarch64|arm64) arch="arm64";; esac
    echo -e "${C}📥 Downloading pre-compiled DNSTT server binary...${N}"
    echo -e "${C}ℹ Detected $(uname -m) (${arch:-unknown}) architecture.${N}"
    if [ -n "$arch" ]; then
        if curl -fsSL --max-time 180 "$DNSTT_REL/dnstt-server-linux-$arch" -o "$DNSTT_BIN" 2>/tmp/kok-dnstt-curl.err; then
            chmod +x "$DNSTT_BIN"
        else
            echo -e "${R}Download failed: $DNSTT_REL/dnstt-server-linux-$arch${N}"
            head -2 /tmp/kok-dnstt-curl.err 2>/dev/null || true
            dnstt_log "ABORT binary download failed: $DNSTT_REL/dnstt-server-linux-$arch"
        fi
    fi
    # The tools-v1 mirror publishes no checksum, so the binary is verified by
    # a functional smoke test instead (ELF + real -gen-key run).
    if [ -x "$DNSTT_BIN" ] && dnstt_binary_ok; then
        echo -e "${G}DNSTT server binary ready.${N}"; return 0
    fi
    rm -f "$DNSTT_BIN"
    echo -e "${Y}Pre-compiled binary is not available - building from source instead (one-time, a few minutes)...${N}"
    if command -v apt-get >/dev/null 2>&1 && ! command -v git >/dev/null 2>&1; then
        apt-get update -qq >/dev/null 2>&1; apt-get install -y -qq git >/dev/null 2>&1
    fi
    dnstt_install_go || { echo -e "${R}Could not install Go. Check the network and try again.${N}"; return 1; }
    local tmp; tmp="$(mktemp -d)"
    dnstt_clone_pinned "$tmp/dnstt" \
        || { rm -rf "$tmp"; echo -e "${R}Could not download the dnstt source at the pinned commit ${DNSTT_SRC_COMMIT}.${N}"; return 1; }
    ( cd "$tmp/dnstt/dnstt-server" && go build -o "$DNSTT_BIN" . ) >/dev/null 2>&1
    rm -rf "$tmp"
    [ -x "$DNSTT_BIN" ] || { echo -e "${R}dnstt-server build failed.${N}"; return 1; }
    dnstt_binary_ok || { echo -e "${R}Built dnstt-server failed its smoke test.${N}"; rm -f "$DNSTT_BIN"; return 1; }
    echo -e "${G}dnstt-server built and ready.${N}"
    return 0
}

dnstt_fw_add() {
    iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null \
        || iptables -t nat -A PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null
    ip6tables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null \
        || ip6tables -t nat -A PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null
    return 0
}

dnstt_fw_del() {
    while iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null; do
        iptables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null
    done
    while ip6tables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null; do
        ip6tables -t nat -D PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null
    done
    return 0
}

fw_note() {
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi '^Status: active'; then
        echo -e "${Y}⚠ UFW firewall is active - make sure the port is allowed.${N}"
    elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        echo -e "${Y}⚠ firewalld is active - make sure the port is allowed.${N}"
    else
        echo -e "${C}ℹ No active firewall (UFW or firewalld) detected. Assuming ports are open.${N}"
    fi
}

dnstt_restore_resolved() {
    # undo the systemd-resolved stop done by dnstt_setup (only if WE stopped it)
    [ -f "$DNSTT_DIR/.resolved_stopped" ] || return 0
    local target
    target="$(cat "$DNSTT_DIR/resolv.target" 2>/dev/null)"
    [ -z "$target" ] && target="/run/systemd/resolve/stub-resolv.conf"
    rm -f /etc/resolv.conf
    ln -s "$target" /etc/resolv.conf 2>/dev/null
    systemctl enable systemd-resolved >/dev/null 2>&1
    systemctl start systemd-resolved 2>/dev/null
    rm -f "$DNSTT_DIR/.resolved_stopped" "$DNSTT_DIR/resolv.target"
    return 0
}

dnstt_details() {
    local domain pub fwd ns
    domain="$(cat "$DNSTT_DIR/domain.txt" 2>/dev/null)"
    pub="$(cat "$DNSTT_DIR/server.pub" 2>/dev/null)"
    fwd="$(cat "$DNSTT_DIR/forward.txt" 2>/dev/null)"
    ns="$(cat "$DNSTT_DIR/ns.txt" 2>/dev/null)"
    echo -e "${C}==================================================${N}"
    echo -e "${W}        📡 DNSTT Connection Details${N}"
    echo -e "${C}==================================================${N}"
    echo
    echo -e "${W}Your connection details:${N}"
    echo -e " ${C}-${N} Tunnel Domain: ${G}$domain${N}"
    echo -e " ${C}-${N} Public Key: ${G}$pub${N}"
    echo -e " ${C}-${N} Forwarding To: ${G}$fwd${N}"
    echo -e " ${C}-${N} NS Record: ${G}$domain${N}"
    echo -e " ${C}-${N} Action Required: ${Y}Ensure your SSH client is configured to use the DNS tunnel.${N}"
    echo
    echo -e "${W}Use these details in your client configuration.${N}"
    echo -e "${C}ℹ One-time DNS records (DNS only / grey cloud):  ${W}A${N} ${G}$ns${N} -> ${G}$(pub_ip)${N}   |   ${W}NS${N} ${G}$domain${N} -> ${G}$ns${N}"
}

dnstt_write_unit() { # $1 domain  $2 upstream  $3 mtu (may be empty)
    local domain="$1" upstream="$2" mtu="$3" mtuopt=""
    [ -n "$mtu" ] && mtuopt="-mtu $mtu"
    cat > /etc/systemd/system/dnstt.service <<EOF
[Unit]
Description=DNSTT (DNS Tunnel) server - KOK Manager
After=network.target

[Service]
ExecStart=$DNSTT_BIN -udp :53 -privkey-file $DNSTT_DIR/server.key $mtuopt $domain $upstream
Restart=always
RestartSec=3
User=root

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload 2>/dev/null
}

valid_domain() { # $1 domain (lowercase, dotted, valid chars)
    [[ "$1" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] && [[ "$1" == *.* ]]
}

# Log DNSTT setup steps so a failed run leaves a readable trail.
dnstt_log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$CONF_DIR/dnstt-setup.log" 2>/dev/null; }

dnstt_setup() { # $1 = preset tunnel domain (optional, from CloudFlare flow)
    echo -e "${M}--- 📡 DNSTT (DNS Tunnel) Management ---${N}"
    mkdir -p "$DNSTT_DIR"; chmod 700 "$DNSTT_DIR"
    dnstt_log "setup start"
    local preset="${1:-}" fchoice upstream fwdlabel mode ns_domain domain mtu parent rand vport
    local dnstt_ok=0 upstream_port=0 key_changed=0 backend_pending=0
    # If setup aborts after stopping systemd-resolved, put resolved back -
    # unless DNSTT itself is (still) running and needs :53. The trap runs on
    # every return from this function; the success path sets dnstt_ok=1.
    trap 'if [ "${dnstt_ok:-0}" = "0" ] && [ -f "$DNSTT_DIR/.resolved_stopped" ] && ! systemctl is-active --quiet dnstt.service 2>/dev/null; then dnstt_restore_resolved; dnstt_log "resolved restored after abort"; fi' RETURN
    # migrate the legacy v2 units (kok-dnstt + iptables redirect), if present
    if [ -f /etc/systemd/system/kok-dnstt.service ]; then
        systemctl disable --now kok-dnstt.service kok-dnstt-fw.service >/dev/null 2>&1
        rm -f /etc/systemd/system/kok-dnstt.service /etc/systemd/system/kok-dnstt-fw.service
        systemctl daemon-reload 2>/dev/null
        dnstt_fw_del
    fi
    # NOTE: the running DNSTT service is deliberately NOT stopped here. The
    # old code stopped it first, so every abort after that point (port held,
    # bad domain, bad key, cancelled confirm) left DNSTT dead even though
    # setup never completed. The port check below ignores dnstt-server
    # itself, and the service is (re)started only at the end, once.
    echo -e "${C}⚙ Forcing release of Port 53 (stopping systemd-resolved)...${N}"
    if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        systemctl stop systemd-resolved 2>/dev/null
        systemctl disable systemd-resolved >/dev/null 2>&1
        if [ -L /etc/resolv.conf ]; then
            readlink /etc/resolv.conf > "$DNSTT_DIR/resolv.target" 2>/dev/null
            rm -f /etc/resolv.conf
            printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf
        fi
        touch "$DNSTT_DIR/.resolved_stopped"
    fi
    echo
    echo -e "${C}🔍 Checking if port 53 (UDP) is available...${N}"
    # ss layout note: real ss output has NO Netid column (State Recv-Q
    # Send-Q Local Peer), so $4 is the local address and $5 the peer.
    # Printing both fields also works if a Netid column IS present
    # ($5 is local there); the peer never ends in the checked port
    # for a listening socket.
    # The check ignores dnstt-server itself: re-running setup while DNSTT is
    # already up must not claim the port is taken by "another process".
    if ss -ulnp 2>/dev/null | grep -v 'dnstt-server' | awk '{print $4; print $5}' | grep -qE ':53$'; then
        echo -e "${R}❌ Port 53 (UDP) is still in use by another process. Setup stopped.${N}"
        echo -e "${Y}Holding processes:${N}"
        ss -ulnp 2>/dev/null | grep ':53' | grep -v 'dnstt-server' || true
        dnstt_log "ABORT port 53 still held: $(ss -ulnp 2>/dev/null | grep ':53' | grep -v 'dnstt-server' | tr '\n' ';')"
        press_enter; return
    fi
    echo -e "${G}✅ Port 53 (UDP) is free to use.${N}"
    fw_note
    echo
    echo -e "${W}Please choose where DNSTT should forward traffic:${N}"
    echo -e "  ${C}[ 1]${N} ➡ Forward to local SSH service (port $(ssh_port))"
    echo -e "  ${C}[ 2]${N} ➡ Forward to local V2Ray backend (any port, default 8787)"
    read -rp "👉 Enter your choice [2]: " fchoice; fchoice="${fchoice:-2}"
    if [ "$fchoice" = "1" ]; then
        upstream="127.0.0.1:$(ssh_port)"; upstream_port="$(ssh_port)"; fwdlabel="SSH (port $(ssh_port))"
        echo -e "${C}ℹ DNSTT will forward to SSH on 127.0.0.1:$(ssh_port).${N}"
    else
        # Teacher-parity (2026-12-14): any backend port can be typed in,
        # not just 8787 - DNSTT forwards to the port given.
        read -rp "👉 Enter V2Ray backend port [8787]: " vport; vport="${vport:-8787}"
        if ! [[ "$vport" =~ ^[0-9]+$ ]] || [ "$vport" -lt 1 ] || [ "$vport" -gt 65535 ]; then
            echo -e "${Y}Invalid port - using 8787.${N}"; vport=8787
        fi
        upstream="127.0.0.1:$vport"; upstream_port="$vport"; fwdlabel="V2Ray (port $vport)"
        echo -e "${C}ℹ DNSTT will forward to the V2Ray backend on 127.0.0.1:$vport.${N}"
    fi
    # Teacher-parity (2026-12-14): choosing the V2Ray backend proceeds even
    # when nothing listens on 8787 yet - DNSTT forwards there regardless and
    # starts passing traffic once X-UI is installed and inbound 8787 opened.
    # Warn honestly instead of forcing the SSH forward. The SSH choice still
    # stops when sshd is dead: forwarding to a dead SSH is never intended.
    if [ "$fchoice" = "2" ] && ! port_busy "$upstream_port"; then
        backend_pending=1
        echo -e "${Y}⚠ Nothing is listening on port $upstream_port yet - no V2Ray backend is running.${N}"
        echo -e "${Y}DNSTT will still forward to 127.0.0.1:$upstream_port. Install X-UI (Protocol menu -> 12) and open inbound $upstream_port afterwards - it will start working then.${N}"
        dnstt_log "WARN v2ray backend $upstream_port not listening yet, forwarding anyway"
    fi
    if [ "$fchoice" = "1" ] && ! port_busy "$upstream_port"; then
        echo -e "${R}SSH is not listening on port $upstream_port - setup stopped.${N}"; press_enter; return
    fi
    if [ -n "$preset" ]; then
        domain="$(printf '%s' "$preset" | tr -d ' ' | tr 'A-Z' 'a-z')"
        ns_domain="ns.$(echo "$domain" | cut -d. -f2-)"
        echo -e "${C}ℹ Using the domain from your CloudFlare setup: ${G}$domain${N} (nameserver host: $ns_domain)"
    else
        read -rp "👉 Auto-generate DNS records or use custom ones? (auto/custom) [auto]: " mode; mode="${mode:-auto}"
        if [ "$mode" = "custom" ]; then
            read -rp "👉 Enter your full nameserver domain (e.g., ns1.yourdomain.com): " ns_domain
            read -rp "👉 Enter your full tunnel domain (e.g., tun.yourdomain.com): " domain
        else
            read -rp "👉 Enter your parent domain (e.g., yourdomain.com): " parent
            parent="$(printf '%s' "$parent" | tr -d ' ' | tr 'A-Z' 'a-z')"
            if ! valid_domain "$parent"; then
                echo -e "${R}Invalid parent domain.${N}"; press_enter; return
            fi
            rand="$(tr -dc 'a-z0-9' < /dev/urandom 2>/dev/null | head -c 6)"
            ns_domain="ns$rand.$parent"
            domain="tun$rand.$parent"
            echo -e "${C}ℹ Auto-generated nameserver: ${G}$ns_domain${N}"
            echo -e "${C}ℹ Auto-generated tunnel domain: ${G}$domain${N}"
        fi
        ns_domain="$(printf '%s' "$ns_domain" | tr -d ' ' | tr 'A-Z' 'a-z')"
        domain="$(printf '%s' "$domain" | tr -d ' ' | tr 'A-Z' 'a-z')"
        if ! valid_domain "$domain" || ! valid_domain "$ns_domain"; then
            echo -e "${R}Invalid domain.${N}"; press_enter; return
        fi
    fi
    read -rp "👉 Enter MTU value (e.g., 512, 1200) or press [Enter] for default: " mtu
    if [ -z "$mtu" ]; then
        echo -e "${C}ℹ Using default MTU.${N}"
    elif [[ "$mtu" =~ ^[0-9]+$ ]] && [ "$mtu" -ge 100 ] && [ "$mtu" -le 9000 ]; then
        echo -e "${C}ℹ Using MTU $mtu.${N}"
    else
        echo -e "${Y}Invalid MTU - using default.${N}"; mtu=""
    fi
    echo
    dnstt_ensure_binary || { echo -e "${R}DNSTT server binary is not ready. Setup stopped.${N}"; dnstt_log "ABORT binary not ready"; press_enter; return; }
    dnstt_log "binary ready"
    echo
    echo -e "${W}DNSTT keys - the public key is what your customers enter in SlowDNS.${N}"
    echo -e "  ${C}[ 1]${N} Generate a new key"
    echo -e "  ${C}[ 2]${N} Use my own private key (paste it - the public key is derived from it)"
    if [ -s "$DNSTT_DIR/server.key" ] && [ -s "$DNSTT_DIR/server.pub" ]; then
        echo -e "  ${C}[ 3]${N} Keep the current key (public key stays the same)"
    fi
    local keychoice custom_priv pub
    read -rp "👉 Enter your choice [1]: " keychoice; keychoice="${keychoice:-1}"
    if [ "$keychoice" = "2" ]; then
        echo -e "${Y}Paste the PRIVATE key (the one in server.key) - NOT the public key shown in the details.${N}"
        read -rp "👉 Paste your DNSTT private key (64 hex characters): " custom_priv
        custom_priv="$(printf '%s' "$custom_priv" | tr -d ' \t\r\n' | tr 'A-Z' 'a-z')"
        if ! [[ "$custom_priv" =~ ^[0-9a-f]{64}$ ]]; then echo -e "${R}Invalid private key - it must be exactly 64 hex characters.${N}"; press_enter; return; fi
        local tmpkey
        tmpkey="$(mktemp)"
        printf '%s' "$custom_priv" > "$tmpkey"; chmod 600 "$tmpkey"
        pub="$(dnstt_derive_pub "$custom_priv")"
        if [ -z "$pub" ]; then pub="$(dnstt_pub_from_run "$tmpkey")"; fi
        rm -f "$tmpkey"
        [ -z "$pub" ] && { echo -e "${R}Could not derive the public key from that private key.${N}"; press_enter; return; }
        echo -e "${C}That private key gives public key: ${G}$pub${N}"
        confirm_yn "Use this key? [y/N]: " || { echo "Cancelled - key NOT changed."; press_enter; return; }
        printf '%s' "$custom_priv" > "$DNSTT_DIR/server.key"
        printf '%s' "$pub" > "$DNSTT_DIR/server.pub"
        key_changed=1
        dnstt_log "keys custom"
    elif [ "$keychoice" = "3" ] && [ -s "$DNSTT_DIR/server.key" ] && [ -s "$DNSTT_DIR/server.pub" ]; then
        echo -e "${G}Keeping the current key (public key unchanged).${N}"
        dnstt_log "keys kept"
    else
        echo -e "${C}🔐 Generating cryptographic keys...${N}"
        "$DNSTT_BIN" -gen-key -privkey-file "$DNSTT_DIR/server.key" -pubkey-file "$DNSTT_DIR/server.pub" 2>/dev/null
        if [ ! -s "$DNSTT_DIR/server.key" ] || [ ! -s "$DNSTT_DIR/server.pub" ]; then
            # fallback: parse the printed keys and write the files ourselves
            local out priv pub2
            out="$("$DNSTT_BIN" -gen-key 2>/dev/null)"
            priv="$(printf '%s' "$out" | awk '/privkey/{print $2}' | head -1)"
            pub2="$(printf '%s' "$out" | awk '/pubkey/{print $2}' | head -1)"
            [ -z "$priv" ] || [ -z "$pub2" ] && { echo -e "${R}Key generation failed.${N}"; press_enter; return; }
            printf '%s' "$priv" > "$DNSTT_DIR/server.key"
            printf '%s' "$pub2" > "$DNSTT_DIR/server.pub"
            echo "privkey written to $DNSTT_DIR/server.key"
            echo "pubkey written to $DNSTT_DIR/server.pub"
        fi
        dnstt_log "keys generated"
        key_changed=1
    fi
    chmod 600 "$DNSTT_DIR/server.key"; chmod 644 "$DNSTT_DIR/server.pub"
    # If DT Proxy exists, it reuses the DNSTT private key: a regenerated or
    # custom key here must be copied over, or DT Proxy clients would keep
    # using the old public key while DNSTT moved on.
    if [ "$key_changed" = "1" ] && [ -s "$DTP_DIR/server.key" ]; then
        cp "$DNSTT_DIR/server.key" "$DTP_DIR/server.key"; chmod 600 "$DTP_DIR/server.key"
        cp "$DNSTT_DIR/server.pub" "$DTP_DIR/server.pub"; chmod 644 "$DTP_DIR/server.pub"
        if systemctl is-active --quiet kok-dtproxy.service 2>/dev/null; then
            systemctl restart kok-dtproxy.service 2>/dev/null
        fi
        dnstt_log "dtproxy key re-synced"
        echo -e "${C}DT Proxy key re-synced to the new DNSTT key.${N}"
    fi
    echo
    echo -e "${C}📝 Creating systemd service...${N}"
    dnstt_write_unit "$domain" "$upstream" "$mtu"
    echo -e "${C}💾 Saving configuration and starting service...${N}"
    printf '%s' "$domain" > "$DNSTT_DIR/domain.txt"
    printf '%s' "$ns_domain" > "$DNSTT_DIR/ns.txt"
    printf '%s' "$fwdlabel" > "$DNSTT_DIR/forward.txt"
    printf '%s' "$mtu" > "$DNSTT_DIR/mtu.txt"
    # Hard-stop first: an orphan dnstt-server (unit deleted, process alive)
    # would keep :53 and make the fresh service fail to bind. The pattern
    # matches only the DNSTT key path, never the DT Proxy key.
    stop_service_hard dnstt.service "dnstt/server.key" >/dev/null 2>&1 || true
    systemctl enable dnstt.service 2>&1 | grep -i 'created symlink' || true
    systemctl restart dnstt.service 2>/dev/null
    sleep 1
    log "DNSTT setup domain=$domain forward=$fwdlabel mtu=${mtu:-default}"
    echo
    # Success needs the service active AND UDP :53 actually listening:
    # Restart=always can show (Active) while the process crash-loops.
    if systemctl is-active --quiet dnstt.service 2>/dev/null && ss -uln 2>/dev/null | awk '{print $4; print $5}' | grep -qE ':53$'; then
        dnstt_ok=1
        echo -e "${G}✅ SUCCESS: DNSTT has been installed and started!${N}"
        if [ "$backend_pending" = "1" ]; then
            echo -e "${Y}⚠ V2Ray backend ($upstream_port) is not up yet - DNSTT is forwarding there; open inbound $upstream_port in X-UI and it will work.${N}"
        fi
        dnstt_log "SUCCESS domain=$domain forward=$fwdlabel"
        echo
        dnstt_details
    else
        echo -e "${R}❌ DNSTT service did not start:${N}"
        systemctl status dnstt.service --no-pager 2>/dev/null | head -20 || true
        journalctl -u dnstt.service --no-pager -n 15 2>/dev/null | tail -15 || true
        dnstt_log "ABORT service did not start domain=$domain"
    fi
    press_enter
}

dnstt_info() {
    echo -e "${M}--- 📡 DNSTT (DNS Tunnel) Management ---${N}"
    if [ ! -f "$DNSTT_DIR/domain.txt" ]; then
        echo "DNSTT is not set up yet. Use Setup first."; press_enter; return
    fi
    local st
    st="$(systemctl is-active dnstt.service 2>/dev/null || echo unknown)"
    echo -e " Status : ${G}$st${N}"
    echo
    dnstt_details
    press_enter
}

dnstt_restart() {
    systemctl restart dnstt.service 2>/dev/null && echo -e "${G}DNSTT restarted.${N}" || echo -e "${R}Restart failed (not set up?).${N}"
    press_enter
}

stop_service_hard() { # stop_service_hard <unit> [process-pattern]
    # Stops a service for real and verifies it. A plain `disable --now` can
    # silently fail (unit file deleted, process ignoring SIGTERM) and leave an
    # orphan process running while the menu still shows (Active).
    # Returns 0 only when the unit is inactive AND no process matches.
    local unit="$1" pat="${2:-$1}"
    systemctl stop "$unit" >/dev/null 2>&1 || true
    sleep 1
    if systemctl is-active --quiet "$unit" 2>/dev/null; then
        systemctl kill --signal=SIGKILL "$unit" >/dev/null 2>&1 || true
        sleep 1
    fi
    if systemctl is-active --quiet "$unit" 2>/dev/null || pgrep -f "$pat" >/dev/null 2>&1; then
        pkill -KILL -f "$pat" >/dev/null 2>&1 || true
        sleep 1
    fi
    systemctl disable "$unit" >/dev/null 2>&1 || true
    ! systemctl is-active --quiet "$unit" 2>/dev/null && ! pgrep -f "$pat" >/dev/null 2>&1
}

dnstt_remove() {
    confirm_yn "Remove DNSTT completely? [y/N]: " || { echo "Cancelled."; press_enter; return; }
    local stopped=1
    stop_service_hard dnstt.service "dnstt/server.key" || stopped=0
    stop_service_hard kok-dnstt.service "dnstt/server.key" || stopped=0
    systemctl disable --now kok-dnstt-fw.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/dnstt.service
    rm -f /etc/systemd/system/kok-dnstt.service /etc/systemd/system/kok-dnstt-fw.service
    systemctl daemon-reload 2>/dev/null
    dnstt_fw_del
    dnstt_restore_resolved
    rm -rf "$DNSTT_DIR"
    rm -f "$DNSTT_BIN"
    log "DNSTT removed"
    if [ "$stopped" = "1" ]; then
        echo -e "${G}DNSTT removed (systemd-resolved restored if it was stopped).${N}"
    else
        echo -e "${R}DNSTT files removed but the service process is still running - check: systemctl status dnstt.service ; pgrep -af dnstt-server${N}"
    fi
    press_enter
}

dnstt_menu() {
    while true; do
        echo -e "${M}--- 📡 DNSTT (DNS Tunnel) Management ---${N}"
        if [ -f "$DNSTT_DIR/domain.txt" ]; then
            echo -e " Domain : ${G}$(cat "$DNSTT_DIR/domain.txt")${N}   Status: ${G}$(systemctl is-active dnstt.service 2>/dev/null || echo unknown)${N}"
        else
            echo -e " Status : ${R}not set up${N}"
        fi
        echo -e " ${W}[1]${N} Setup / Re-setup DNSTT"
        echo -e " ${W}[2]${N} View Connection Details"
        echo -e " ${W}[3]${N} Restart DNSTT"
        echo -e " ${W}[4]${N} Remove DNSTT"
        echo -e " ${W}[0]${N} Back"
        read -rp " Choose: " dc
        case "$dc" in
            1) dnstt_setup ;;
            2) dnstt_info ;;
            3) dnstt_restart ;;
            4) dnstt_remove ;;
            0) return ;;
            *) echo -e "${R}Invalid choice.${N}"; sleep 1 ;;
        esac
    done
}

# ---------- 10. DT Proxy Manager (second, direct DNSTT endpoint) ----------
dtproxy_write_unit() {
    local domain="$1" port="$2"
    cat > /etc/systemd/system/kok-dtproxy.service <<EOF
[Unit]
Description=KOK DT Proxy (direct DNSTT endpoint)
After=network.target

[Service]
ExecStart=$DNSTT_BIN -udp :$port -privkey-file $DTP_DIR/server.key $domain 127.0.0.1:$(ssh_port)
Restart=always
RestartSec=3
User=root

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload 2>/dev/null
    systemctl enable kok-dtproxy.service >/dev/null 2>&1
}

dnstt_choose_key() {
    # Prints a DNSTT private key (64-hex) to stdout, or nothing on cancel/fail.
    # The caller captures stdout (priv="$(dnstt_choose_key)"), so every prompt
    # and progress message here MUST go to stderr, never stdout.
    # Order: reuse the DNSTT key if one exists, else offer to generate a fresh
    # one with the same -gen-key flow dnstt_setup uses. The existing fallback
    # (DT Proxy reusing the DNSTT key) is untouched - this only fixes the
    # standalone path where no DNSTT key exists yet. (Audit B1: this function
    # was called but never defined in v3.)
    if [ -f "$DNSTT_DIR/server.key" ]; then
        cat "$DNSTT_DIR/server.key" 2>/dev/null
        return 0
    fi
    echo -e "${Y}No DNSTT private key exists yet.${N}" >&2
    local ans
    read -rp "Generate a new DNSTT key for DT Proxy? (y/n): " ans
    if [ "$ans" != "y" ] && [ "$ans" != "Y" ]; then return 1; fi
    dnstt_ensure_binary >&2 || { echo -e "${R}dnstt-server is not available, cannot generate a key.${N}" >&2; return 1; }
    local tmp priv out
    tmp="$(mktemp -d)"
    "$DNSTT_BIN" -gen-key -privkey-file "$tmp/server.key" -pubkey-file "$tmp/server.pub" >/dev/null 2>&1
    if [ -s "$tmp/server.key" ]; then
        priv="$(cat "$tmp/server.key")"
    else
        # fallback: parse the keys the binary prints without file args
        out="$("$DNSTT_BIN" -gen-key 2>/dev/null)"
        priv="$(printf '%s' "$out" | awk '/privkey/{print $2}' | head -1)"
    fi
    rm -rf "$tmp"
    if [[ "$priv" =~ ^[0-9a-f]{64}$ ]]; then
        printf '%s' "$priv"
        return 0
    fi
    echo -e "${R}Key generation failed.${N}" >&2
    return 1
}

dtproxy_setup() {
    echo -e "${Y}--- DT PROXY SETUP (direct DNSTT endpoint) ---${N}"
    echo -e "${W}This runs a SECOND dnstt endpoint on its own UDP port, for clients${N}"
    echo -e "${W}that connect directly to SERVER-IP:PORT (no DNS delegation needed).${N}"
    mkdir -p "$DTP_DIR"; chmod 700 "$DTP_DIR"
    local domain port priv pub
    read -rp "Domain label for this endpoint (e.g. dt.yourdomain.com): " domain
    domain="$(printf '%s' "$domain" | tr -d ' ' | tr 'A-Z' 'a-z')"
    if ! valid_domain "$domain"; then
        echo -e "${R}Invalid domain.${N}"; press_enter; return
    fi
    read -rp "UDP port [5500]: " port; port="${port:-5500}"
    [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || { echo -e "${R}Invalid port.${N}"; press_enter; return; }
    # Re-setup: the running DT Proxy itself holds the port, so stop it first
    # or the availability check below would refuse the re-install. The unit
    # stays enabled, so the watchdog revives it within 5 minutes if setup
    # then fails.
    if systemctl is-active --quiet kok-dtproxy.service 2>/dev/null; then
        systemctl stop kok-dtproxy.service 2>/dev/null
    fi
    if ss -uln 2>/dev/null | awk '{print $4; print $5}' | grep -qE ":$port\$"; then
        echo -e "${R}UDP port $port is already in use - choose another.${N}"; press_enter; return
    fi
    if [ -f "$DNSTT_DIR/server.key" ]; then
        priv="$(cat "$DNSTT_DIR/server.key")"
        echo -e "${G}Reusing your DNSTT private key (same public key for customers).${N}"
    else
        priv="$(dnstt_choose_key)"
        [ -z "$priv" ] && { echo -e "${R}Cancelled.${N}"; press_enter; return; }
    fi
    printf '%s' "$priv" > "$DTP_DIR/server.key"; chmod 600 "$DTP_DIR/server.key"
    pub="$(dnstt_derive_pub "$priv")"
    if [ -z "$pub" ]; then pub="$(dnstt_pub_from_run "$DTP_DIR/server.key")"; fi
    [ -z "$pub" ] && { echo -e "${R}Could not derive the public key.${N}"; press_enter; return; }
    printf '%s' "$pub" > "$DTP_DIR/server.pub"; chmod 644 "$DTP_DIR/server.pub"
    printf '%s' "$domain" > "$DTP_DIR/domain.txt"
    printf '%s' "$port" > "$DTP_DIR/port.txt"
    dnstt_ensure_binary || { echo -e "${R}Config saved, but dnstt-server is not installed yet.${N}"; press_enter; return; }
    dtproxy_write_unit "$domain" "$port"
    # Enable so the endpoint survives a reboot (and so the watchdog, which
    # only restarts enabled services, will revive it if it dies).
    systemctl enable kok-dtproxy.service 2>/dev/null
    systemctl restart kok-dtproxy.service 2>/dev/null
    sleep 1
    log "DTPROXY setup domain=$domain port=$port"
    # Print the details only if the endpoint is really up: a busy port (or a
    # start failure) must not look like a working setup.
    if systemctl is-active --quiet kok-dtproxy.service 2>/dev/null && ss -uln 2>/dev/null | awk '{print $4; print $5}' | grep -qE ":$port\$"; then
        echo -e "${C}----------------------------------------${N}"
        echo -e "${W}        DT PROXY DETAILS${N}"
        echo -e "${C}----------------------------------------${N}"
        echo -e " Resolver   : ${G}$(pub_ip) : $port (UDP, direct)${N}"
        echo -e " Domain     : ${G}$domain${N}"
        echo -e " Public Key : ${G}$pub${N}"
        echo -e " Status     : ${G}$(systemctl is-active kok-dtproxy.service 2>/dev/null || echo unknown)${N}"
        echo -e "${C}----------------------------------------${N}"
    else
        echo -e "${R}DT Proxy did not start - check: systemctl status kok-dtproxy${N}"
    fi
    press_enter
}

dtproxy_menu() {
    while true; do
        echo -e "${Y}--- DT PROXY MANAGER ---${N}"
        if [ -f "$DTP_DIR/domain.txt" ]; then
            echo -e " Domain : ${G}$(cat "$DTP_DIR/domain.txt")${N}   Port: ${G}$(cat "$DTP_DIR/port.txt" 2>/dev/null)${N}   Status: ${G}$(systemctl is-active kok-dtproxy.service 2>/dev/null || echo unknown)${N}"
        else
            echo -e " Status : ${R}not set up${N}"
        fi
        echo -e " ${W}[1]${N} Setup / Re-setup DT Proxy"
        echo -e " ${W}[2]${N} Restart DT Proxy"
        echo -e " ${W}[3]${N} Remove DT Proxy"
        echo -e " ${W}[0]${N} Back"
        read -rp " Choose: " dc
        case "$dc" in
            1) dtproxy_setup ;;
            2) systemctl restart kok-dtproxy.service 2>/dev/null && echo -e "${G}Restarted.${N}" || echo -e "${R}Restart failed.${N}"; press_enter ;;
            3)
                if confirm_yn "Remove DT Proxy? [y/N]: "; then
                    local dtstopped=1
                    stop_service_hard kok-dtproxy.service "dtproxy/server.key" || dtstopped=0
                    rm -f /etc/systemd/system/kok-dtproxy.service
                    systemctl daemon-reload 2>/dev/null
                    rm -rf "$DTP_DIR"
                    if [ "$dtstopped" = "1" ]; then echo -e "${G}DT Proxy removed.${N}"; else echo -e "${R}DT Proxy files removed but its process is still running - check: pgrep -af dnstt-server${N}"; fi
                else echo "Cancelled."; fi
                press_enter ;;
            0) return ;;
            *) echo -e "${R}Invalid choice.${N}"; sleep 1 ;;
        esac
    done
}

# ---------- 11. Protocol & Panel Management ----------
svc_tag() { # unit -> (Active)/(Inactive)
    if systemctl is-active --quiet "$1" 2>/dev/null; then echo -e "${G}(Active)${N}"; else echo -e "${R}(Inactive)${N}"; fi
}

inst_tag() { # $1 = 0/1 installed
    if [ "$1" = "1" ]; then echo -e "${G}(Installed)${N}"; else echo -e "${R}(Not Installed)${N}"; fi
}

port_busy() { ss -tulnp 2>/dev/null | grep -q ":$1 "; }

apt_install() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq >/dev/null 2>&1
    apt-get install -y -qq "$@" >/dev/null 2>&1
}

watchdog_ensure_only() { # best-effort Restart=always drop-ins (audit: always-run)
    if [ -x "$BASE_DIR/kok-watchdog.sh" ]; then bash "$BASE_DIR/kok-watchdog.sh" --ensure-only >/dev/null 2>&1; fi
}

# --- badvpn (UDP gateway, port 7300) ---
badvpn_write_unit() { # (re)write the badvpn systemd unit + reload
    cat > /etc/systemd/system/badvpn-udpgw.service <<'EOF'
[Unit]
Description=BadVPN UDP Gateway
After=network.target

[Service]
ExecStart=/usr/local/bin/badvpn-udpgw --listen-addr 127.0.0.1:7300 --max-clients 1000 --max-connections-for-client 100
Restart=always
RestartSec=3
User=root

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload 2>/dev/null
}

badvpn_install() {
    echo -e "${Y}--- Installing badvpn (UDP 7300) ---${N}"
    if [ -x /usr/local/bin/badvpn-udpgw ]; then
        # Repair: the binary may exist with no systemd unit (or no enable
        # link), e.g. after a manual install - then it cannot be managed and
        # will not survive a reboot. Same repair pattern as ZiVPN.
        if [ ! -f /etc/systemd/system/badvpn-udpgw.service ] || ! systemctl is-enabled --quiet badvpn-udpgw.service 2>/dev/null; then
            echo -e "${Y}badvpn binary exists but its systemd unit is missing - repairing...${N}"
            badvpn_write_unit
            systemctl enable --now badvpn-udpgw.service >/dev/null 2>&1
            sleep 1
        fi
        echo -e "${G}badvpn-udpgw is already installed.${N}"
        echo -e " Status: $(systemctl is-active badvpn-udpgw.service 2>/dev/null || echo unknown)"
        if systemctl is-active --quiet badvpn-udpgw.service; then
            echo -e "${G}badvpn-udpgw is running on 127.0.0.1:7300 (UDP).${N}"
        else
            echo -e "${R}badvpn-udpgw is NOT running - check: systemctl status badvpn-udpgw${N}"
        fi
        press_enter; return
    fi
    echo "Installing build tools and compiling badvpn $BADVPN_TAG (pinned, one-time, a few minutes)..."
    apt_install build-essential cmake git pkg-config libnspr4-dev libnss3-dev
    local tmp; tmp="$(mktemp -d)"
    # No prebuilt badvpn mirror exists, so the source is pinned to a fixed
    # tag + commit and verified after checkout. To build a different commit,
    # set BADVPN_COMMIT_OVERRIDE=<full-40-hex-sha> before running the menu.
    local want="${BADVPN_COMMIT_OVERRIDE:-$BADVPN_COMMIT}" got=""
    if [ -n "${BADVPN_COMMIT_OVERRIDE:-}" ]; then
        git clone -q https://github.com/ambrop72/badvpn.git "$tmp/badvpn" 2>/dev/null \
            || { rm -rf "$tmp"; echo -e "${R}Download failed.${N}"; press_enter; return; }
        ( cd "$tmp/badvpn" && git checkout -q "$want" 2>/dev/null ) \
            || { rm -rf "$tmp"; echo -e "${R}Cannot check out badvpn commit $want.${N}"; press_enter; return; }
    else
        git clone -q --depth 1 --branch "$BADVPN_TAG" https://github.com/ambrop72/badvpn.git "$tmp/badvpn" 2>/dev/null \
            || { rm -rf "$tmp"; echo -e "${R}Download failed.${N}"; press_enter; return; }
    fi
    got="$(cd "$tmp/badvpn" && git rev-parse HEAD 2>/dev/null)"
    if [ "$got" != "$want" ]; then
        rm -rf "$tmp"; echo -e "${R}badvpn source is not the pinned commit (got ${got:-none}, want $want) - refusing to build.${N}"; press_enter; return
    fi
    mkdir -p "$tmp/badvpn/build"
    ( cd "$tmp/badvpn/build" && cmake .. -DCMAKE_BUILD_TYPE=Release -DBUILD_TUN2SOCKS=OFF -DBUILD_CLIENT=OFF -DBUILD_FLOODER=OFF >/dev/null 2>&1 \
        && make -j"$(nproc)" badvpn-udpgw >/dev/null 2>&1 )
    if [ ! -f "$tmp/badvpn/build/udpgw/badvpn-udpgw" ]; then
        rm -rf "$tmp"; echo -e "${R}Build failed.${N}"; press_enter; return
    fi
    verify_elf "$tmp/badvpn/build/udpgw/badvpn-udpgw" \
        || { rm -rf "$tmp"; echo -e "${R}Built badvpn-udpgw is not a valid binary.${N}"; press_enter; return; }
    cp "$tmp/badvpn/build/udpgw/badvpn-udpgw" /usr/local/bin/badvpn-udpgw
    printf '%s\n' "$got" > "$CONF_DIR/badvpn.commit"; chmod 600 "$CONF_DIR/badvpn.commit" 2>/dev/null
    rm -rf "$tmp"
    badvpn_write_unit
    systemctl enable --now badvpn-udpgw.service >/dev/null 2>&1
    sleep 1
    if systemctl is-active --quiet badvpn-udpgw.service; then
        echo -e "${G}SUCCESS: badvpn-udpgw is active on 127.0.0.1:7300 (UDP).${N}"; log "BADVPN install"
    else echo -e "${R}Service did not start - check: systemctl status badvpn-udpgw${N}"; fi
    press_enter
}

badvpn_uninstall() {
    local stopped=1
    stop_service_hard badvpn-udpgw.service "badvpn-udpgw" || stopped=0
    rm -f /etc/systemd/system/badvpn-udpgw.service /usr/local/bin/badvpn-udpgw
    systemctl daemon-reload 2>/dev/null
    log "BADVPN uninstall"
    if [ "$stopped" = "1" ]; then echo -e "${G}badvpn removed.${N}"; else echo -e "${R}badvpn files removed but its process is still running - check: pgrep -af badvpn-udpgw${N}"; fi
    press_enter
}

# --- udp-custom (HTTP Custom UDP tunnel) ---
udpcustom_write_config() { # (re)write /root/udp/config.json
    mkdir -p /root/udp
    cat > /root/udp/config.json <<'EOF'
{
  "listen": ":36712",
  "stream_buffer": 33554432,
  "receive_buffer": 83886080,
  "auth": {
    "mode": "passwords"
  }
}
EOF
}

udpcustom_write_unit() { # (re)write the udp-custom systemd unit + reload
    cat > /etc/systemd/system/udp-custom.service <<'EOF'
[Unit]
Description=UDP Custom by ePro Dev. Team
After=network.target

[Service]
User=root
Type=simple
ExecStart=/root/udp/udp-custom server
WorkingDirectory=/root/udp/
Restart=always
RestartSec=2s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload 2>/dev/null
}

udpcustom_install() {
    echo -e "${Y}--- Installing udp-custom ---${N}"
    if [ -x /root/udp/udp-custom ]; then
        # Repair: the binary may exist with no systemd unit (or no enable
        # link) - then it cannot be managed and will not survive a reboot.
        # Same repair pattern as ZiVPN.
        if [ ! -f /etc/systemd/system/udp-custom.service ] || ! systemctl is-enabled --quiet udp-custom.service 2>/dev/null; then
            echo -e "${Y}udp-custom binary exists but its systemd unit is missing - repairing...${N}"
            [ -f /root/udp/config.json ] || udpcustom_write_config
            udpcustom_write_unit
            systemctl enable --now udp-custom.service >/dev/null 2>&1
            sleep 1
        fi
        echo -e "${G}udp-custom is already installed.${N}"
        echo -e " Status: $(systemctl is-active udp-custom.service 2>/dev/null || echo unknown)"
        if systemctl is-active --quiet udp-custom.service; then
            echo -e "${G}udp-custom is running (UDP :36712).${N}"
        else
            echo -e "${R}udp-custom is NOT running - check: systemctl status udp-custom${N}"
        fi
        press_enter; return
    fi
    if [ "$(uname -m)" != "x86_64" ]; then
        echo -e "${R}Upstream udp-custom only publishes an amd64 binary (no arm64 binary at the pinned commit) - this server is $(uname -m).${N}"; press_enter; return
    fi
    mkdir -p /root/udp
    echo "Downloading udp-custom binary (pinned commit ${UDPCUSTOM_COMMIT:0:12}, upstream: github.com/http-custom/udp-custom)..."
    curl -fsSL --max-time 120 "https://raw.githubusercontent.com/http-custom/udp-custom/${UDPCUSTOM_COMMIT}/bin/udp-custom-linux-amd64" -o /root/udp/udp-custom \
        || { echo -e "${R}Download failed.${N}"; press_enter; return; }
    verify_sha256 /root/udp/udp-custom "$UDPCUSTOM_SHA256_AMD64" \
        || { echo -e "${R}udp-custom checksum mismatch - refusing to install.${N}"; press_enter; return; }
    chmod +x /root/udp/udp-custom
    udpcustom_write_config
    udpcustom_write_unit
    sysctl -w net.core.rmem_max=83886080 >/dev/null 2>&1
    sysctl -w net.core.wmem_max=83886080 >/dev/null 2>&1
    systemctl enable --now udp-custom.service >/dev/null 2>&1
    sleep 1
    if systemctl is-active --quiet udp-custom.service; then
        echo -e "${G}SUCCESS: udp-custom is active (UDP :36712).${N}"; log "UDPCUSTOM install"
    else echo -e "${R}Service did not start - check: systemctl status udp-custom${N}"; fi
    press_enter
}

udpcustom_uninstall() {
    local stopped=1
    stop_service_hard udp-custom.service "udp-custom" || stopped=0
    rm -f /etc/systemd/system/udp-custom.service
    systemctl daemon-reload 2>/dev/null
    rm -rf /root/udp
    log "UDPCUSTOM uninstall"
    if [ "$stopped" = "1" ]; then echo -e "${G}udp-custom removed.${N}"; else echo -e "${R}udp-custom files removed but its process is still running - check: pgrep -af udp-custom${N}"; fi
    press_enter
}

# --- SSL Tunnel (stunnel, port 444 -> SSH) ---
ssltunnel_install() {
    echo -e "${Y}--- Installing SSL Tunnel (Port 444) ---${N}"
    if [ -f /etc/stunnel/kok.conf ]; then echo -e "${G}SSL Tunnel is already configured.${N}"; press_enter; return; fi
    apt_install stunnel4
    mkdir -p /etc/stunnel
    if [ ! -f /etc/stunnel/kok.pem ]; then
        openssl req -new -newkey rsa:2048 -days 3650 -nodes -x509 \
            -subj "/C=MM/ST=Yangon/L=Yangon/O=KOK/CN=localhost" \
            -keyout /etc/stunnel/kok.key -out /etc/stunnel/kok.crt 2>/dev/null
        cat /etc/stunnel/kok.key /etc/stunnel/kok.crt > /etc/stunnel/kok.pem
        chmod 600 /etc/stunnel/kok.pem /etc/stunnel/kok.key
    fi
    cat > /etc/stunnel/kok.conf <<EOF
pid = /var/run/stunnel-kok.pid
foreground = no
[ssh]
accept = 444
connect = 127.0.0.1:$(ssh_port)
cert = /etc/stunnel/kok.pem
EOF
    if [ -f /etc/default/stunnel4 ]; then
        sed -i 's/^ENABLED=.*/ENABLED=1/' /etc/default/stunnel4
        grep -q '^ENABLED=' /etc/default/stunnel4 || echo 'ENABLED=1' >> /etc/default/stunnel4
    fi
    systemctl enable stunnel4 2>/dev/null || true
    # Restart=always override (kok-watchdog.sh --ensure-only, best-effort)
    watchdog_ensure_only
    systemctl restart stunnel4 2>/dev/null || service stunnel4 restart 2>/dev/null
    sleep 1
    if port_busy 444; then
        echo -e "${G}SUCCESS: SSL Tunnel is listening on port 444 -> SSH (127.0.0.1:$(ssh_port)).${N}"; log "SSLTUNNEL install"
    else echo -e "${R}Port 444 is not listening - check: systemctl status stunnel4${N}"; fi
    press_enter
}

ssltunnel_uninstall() {
    # v4 fix: v3 removed only kok.conf + kok.pem and left kok.key / kok.crt behind
    rm -f /etc/stunnel/kok.conf /etc/stunnel/kok.pem /etc/stunnel/kok.key /etc/stunnel/kok.crt
    systemctl restart stunnel4 2>/dev/null
    echo -e "${G}SSL Tunnel removed.${N}"; log "SSLTUNNEL uninstall"; press_enter
}

# --- Websockets Proxy (falconproxy profiles) ---
wsproxy_install() {
    echo -e "${M}--- 🦅 Installing Websockets Proxy ---${N}"
    echo -e "${C}Choose a Websockets Proxy profile (built-in versions):${N}"
    echo
    echo "Select a version to install:"
    echo -e "  ${C}[ 1]${N} v1.2-RustFast"
    echo -e "  ${C}[ 2]${N} v1-vodafoneIE"
    echo -e "  ${C}[ 3]${N} v0-WebSockets  (default)"
    echo -e "  ${C}[ 0]${N} ↩️ Cancel"
    local ver vername profile ports p
    read -rp "👉 Enter version number [3]: " ver; ver="${ver:-3}"
    case "$ver" in
        1) profile="rustfast"; vername="v1.2-RustFast" ;;
        2) profile="vodafone"; vername="v1-vodafoneIE" ;;
        3) profile="v0"; vername="v0-WebSockets" ;;
        0) echo "Cancelled."; press_enter; return ;;
        *) echo -e "${R}Invalid version.${N}"; press_enter; return ;;
    esac
    read -rp "👉 Enter port(s) for Websockets Proxy (e.g., 80 or 8080 8888) [80]: " ports; ports="${ports:-80}"
    # Re-install: the running proxy itself holds the port, so stop it first
    # or the availability check below would refuse the re-install. The unit
    # stays enabled, so the watchdog revives it within 5 minutes if the
    # install then fails.
    if systemctl is-active --quiet falconproxy.service 2>/dev/null; then
        echo -e "${C}Stopping the running Websockets Proxy first (re-install)...${N}"
        systemctl stop falconproxy.service 2>/dev/null
    fi
    for p in $ports; do
        if ! [[ "$p" =~ ^[0-9]+$ ]] || [ "$p" -lt 1 ] || [ "$p" -gt 65535 ]; then
            echo -e "${R}Invalid port: $p${N}"; press_enter; return
        fi
        echo -e "${C}🔍 Checking if port $p is available...${N}"
        if port_busy "$p"; then
            echo -e "${R}Port $p is already in use - choose another.${N}"; press_enter; return
        fi
        echo -e "${G}✅ Port $p is free to use.${N}"
    done
    fw_note
    echo -e "${C}⚙ Detecting system architecture...${N}"
    local archlbl="amd64" archname="x86_64 (amd64)"
    case "$(uname -m)" in aarch64|arm64) archlbl="arm64"; archname="aarch64 (arm64)";; esac
    echo -e "${C}ℹ Detected $archname architecture.${N}"
    echo -e "${C}📥 Downloading Websockets Proxy $vername (falconproxy)...${N}"
    mkdir -p /etc/falconproxy
    curl -fsSL --max-time 120 "$DNSTT_REL/falconproxy-linux-$archlbl" -o /usr/local/bin/falconproxy 2>/dev/null && chmod +x /usr/local/bin/falconproxy
    if [ ! -x /usr/local/bin/falconproxy ]; then
        echo -e "${Y}Pre-compiled binary is not published yet - building from source instead (one-time)...${N}"
        local srcdir; srcdir="$(mktemp -d)"
        curl -fsSL --max-time 60 "$KOK_RAW/wsproxy.go" -o "$srcdir/wsproxy.go" \
            || { rm -rf "$srcdir"; echo -e "${R}Could not fetch the proxy source from GitHub.${N}"; press_enter; return; }
        dnstt_install_go || { rm -rf "$srcdir"; echo -e "${R}Go is required to build the proxy.${N}"; press_enter; return; }
        ( cd "$srcdir" && go build -o /usr/local/bin/falconproxy wsproxy.go ) >/dev/null 2>&1
        rm -rf "$srcdir"
    fi
    [ -x /usr/local/bin/falconproxy ] || { echo -e "${R}Install failed.${N}"; press_enter; return; }
    printf '%s' "$profile" > /etc/falconproxy/profile
    printf '%s' "$ports" > /etc/falconproxy/ports
    echo -e "${C}📝 Creating systemd service file...${N}"
    cat > /etc/systemd/system/falconproxy.service <<EOF
[Unit]
Description=Falcon Websockets Proxy (KOK)
After=network.target

[Service]
ExecStart=/usr/local/bin/falconproxy -ports "$ports" -backend 127.0.0.1:$(ssh_port) -profile $profile
Restart=always
RestartSec=3
User=root

[Install]
WantedBy=multi-user.target
EOF
    echo -e "${C}💾 Saving configuration...${N}"
    systemctl daemon-reload 2>/dev/null
    echo -e "${C}▶ Enabling and starting Websockets Proxy service...${N}"
    systemctl enable --now falconproxy.service >/dev/null 2>&1
    sleep 1
    if systemctl is-active --quiet falconproxy.service; then
        echo -e "${G}✅ SUCCESS: Websockets Proxy $vername is installed and active.${N}"
        echo -e "   Listening on port(s): ${G}$ports${N}  ->  SSH 127.0.0.1:$(ssh_port)"
        log "WSPROXY install profile=$profile ports=$ports"
    else echo -e "${R}Service did not start - check: systemctl status falconproxy${N}"; fi
    press_enter
}

wsproxy_uninstall() {
    local stopped=1
    stop_service_hard falconproxy.service "falconproxy" || stopped=0
    rm -f /etc/systemd/system/falconproxy.service /usr/local/bin/falconproxy
    systemctl daemon-reload 2>/dev/null
    rm -rf /etc/falconproxy
    log "WSPROXY uninstall"
    if [ "$stopped" = "1" ]; then echo -e "${G}Websockets Proxy removed.${N}"; else echo -e "${R}Websockets Proxy files removed but its process is still running - check: pgrep -af falconproxy${N}"; fi
    press_enter
}

# --- Nginx Proxy (80/443) ---
nginx_install_manage() {
    if ! command -v nginx >/dev/null 2>&1; then
        echo -e "${Y}--- Installing Nginx Proxy (80/443) ---${N}"
        local wsport="8080"
        [ -f /etc/falconproxy/ports ] && wsport="$(awk '{print $1}' /etc/falconproxy/ports)"
        # Nginx cannot share port 80 with the Websockets Proxy: it would
        # listen on 80 and proxy to 127.0.0.1:80 (itself). Refuse rather than
        # break the working WS path; move the proxy to another port first.
        # Checked BEFORE apt_install, so a refused install never downloads.
        if [ "$wsport" = "80" ]; then
            echo -e "${R}Websockets Proxy already uses port 80 - Nginx cannot also listen on 80 (it would proxy to itself).${N}"
            echo -e "${Y}Reinstall the Websockets Proxy on another port (e.g. 8080) first, then install Nginx.${N}"
            press_enter; return
        fi
        apt_install nginx openssl
        if [ ! -f /etc/nginx/kok.crt ]; then
            openssl req -new -newkey rsa:2048 -days 3650 -nodes -x509 \
                -subj "/C=MM/ST=Yangon/L=Yangon/O=KOK/CN=localhost" \
                -keyout /etc/nginx/kok.key -out /etc/nginx/kok.crt 2>/dev/null
        fi
        cat > /etc/nginx/conf.d/kok-ws-proxy.conf <<EOF
server {
    listen 80 default_server;
    server_name _;
    location / {
        proxy_pass http://127.0.0.1:$wsport;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
server {
    listen 443 ssl default_server;
    server_name _;
    ssl_certificate /etc/nginx/kok.crt;
    ssl_certificate_key /etc/nginx/kok.key;
    location / {
        proxy_pass http://127.0.0.1:$wsport;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
EOF
        if nginx -t 2>/dev/null; then
            systemctl enable --now nginx >/dev/null 2>&1; systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null
            # Restart=always override (kok-watchdog.sh --ensure-only, best-effort)
            watchdog_ensure_only
            sleep 1
            if systemctl is-active --quiet nginx.service 2>/dev/null; then
                echo -e "${G}SUCCESS: Nginx Proxy is active on 80/443 -> Websockets Proxy port $wsport.${N}"
                log "NGINX install backend=$wsport"
            else
                echo -e "${R}Nginx config is valid but the service did not start - check: systemctl status nginx${N}"
            fi
        else echo -e "${R}nginx config test failed - run: nginx -t${N}"; fi
        press_enter
        return
    fi
    while true; do
        echo -e "${Y}--- MANAGE NGINX PROXY ---${N}"
        echo -e " Status: $(svc_tag nginx.service)   Config: /etc/nginx/conf.d/kok-ws-proxy.conf"
        echo -e " ${W}[1]${N} Restart Nginx"
        echo -e " ${W}[2]${N} View proxy config"
        echo -e " ${W}[3]${N} Uninstall KOK Nginx Proxy config"
        echo -e " ${W}[0]${N} Back"
        read -rp " Choose: " nc
        case "$nc" in
            1) systemctl restart nginx 2>/dev/null && echo -e "${G}Restarted.${N}" || echo -e "${R}Failed.${N}"; press_enter ;;
            2) cat /etc/nginx/conf.d/kok-ws-proxy.conf 2>/dev/null; press_enter ;;
            3) rm -f /etc/nginx/conf.d/kok-ws-proxy.conf; nginx -t 2>/dev/null && systemctl reload nginx 2>/dev/null; echo -e "${G}KOK Nginx Proxy config removed (nginx package kept).${N}"; log "NGINX config removed"; press_enter; return ;;
            0) return ;;
            *) echo -e "${R}Invalid choice.${N}"; sleep 1 ;;
        esac
    done
}

# --- ZiVPN (UDP 5667) ---
zivpn_write_unit() { # (re)write the zivpn systemd unit + reload
    cat > /etc/systemd/system/zivpn.service <<'ZUNIT'
[Unit]
Description=zivpn VPN Server
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=/etc/zivpn
ExecStart=/usr/local/bin/zivpn server -c /etc/zivpn/config.json
Restart=always
RestartSec=3
Environment=ZIVPN_LOG_LEVEL=info
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
ZUNIT
    systemctl daemon-reload 2>/dev/null
}

zivpn_install() {
    echo -e "${Y}--- Installing ZiVPN (UDP 5667) ---${N}"
    if [ -x /usr/local/bin/zivpn ]; then
        # Repair: an earlier install may have left the binary running with no
        # systemd unit file (systemctl shows "not-found") and no enable link,
        # so it cannot be managed and will not survive a reboot.
        if [ ! -f /etc/systemd/system/zivpn.service ] || ! systemctl is-enabled --quiet zivpn.service 2>/dev/null; then
            echo -e "${Y}ZiVPN binary exists but its systemd unit is missing - repairing...${N}"
            zivpn_write_unit
            systemctl enable --now zivpn.service >/dev/null 2>&1
            sleep 1
        fi
        local curpw
        curpw="$(grep -o '"config": \[[^]]*\]' /etc/zivpn/config.json 2>/dev/null || echo '?')"
        echo -e "${G}ZiVPN is already installed.${N}"
        echo -e " Listening: UDP 5667 | Server: $(pub_ip) | Passwords: $curpw | obfs: zivpn"
        echo -e " Status: $(systemctl is-active zivpn.service 2>/dev/null || echo unknown)"
        if systemctl is-active --quiet zivpn.service; then
            echo -e "${G}ZiVPN is running. Client must use the same password(s), server IPv4, port 5667, obfs zivpn.${N}"
        else
            echo -e "${R}ZiVPN is NOT running - check: systemctl status zivpn${N}"
        fi
        press_enter; return
    fi
    # The official installer ships an amd64 binary only.
    if [ "$(uname -m)" != "x86_64" ]; then
        echo -e "${R}ZiVPN official installer ships an amd64 binary only - cannot install on $(uname -m).${N}"
        press_enter; return
    fi
    echo -e "${W}This runs the OFFICIAL ZiVPN installer (zahidbd2/udp-zivpn zi.sh).${N}"
    echo -e "${W}It asks for the UDP password(s) itself, runs a full apt upgrade, and adds its own firewall rules.${N}"
    local zi_tmp; zi_tmp="$(mktemp)"
    if ! curl -fsSL --max-time 120 "https://raw.githubusercontent.com/zahidbd2/udp-zivpn/main/zi.sh" -o "$zi_tmp"; then
        echo -e "${R}Could not download the ZiVPN installer.${N}"
        rm -f "$zi_tmp"; press_enter; return
    fi
    bash "$zi_tmp"
    rm -f "$zi_tmp"
    sleep 1
    if systemctl is-active --quiet zivpn.service; then
        local curpw
        curpw="$(grep -o '"config": \[[^]]*\]' /etc/zivpn/config.json 2>/dev/null || echo '?')"
        echo -e "${G}SUCCESS: ZiVPN is active (UDP :5667).${N}"
        echo -e " Listening: UDP 5667 | Server: $(pub_ip) | Passwords: $curpw | obfs: zivpn"
        echo -e " Status: $(systemctl is-active zivpn.service 2>/dev/null || echo unknown)"
        echo -e "${G}ZiVPN is running. Client must use the same password(s), server IPv4, port 5667, obfs zivpn.${N}"
        log "ZIVPN install"
    else echo -e "${R}Service did not start - check: systemctl status zivpn${N}"; fi
    press_enter
}

zivpn_uninstall() {
    # Official uninstaller first (stops/disables the service, removes the
    # unit + binary + /etc/zivpn, cache/swap cleanup), then our own hard-stop
    # verification below makes sure nothing is left running.
    local ziun_tmp; ziun_tmp="$(mktemp)"
    if curl -fsSL --max-time 120 "https://raw.githubusercontent.com/zahidbd2/udp-zivpn/main/uninstall.sh" -o "$ziun_tmp"; then
        bash "$ziun_tmp"
    else
        echo -e "${R}Could not download the official ZiVPN uninstaller - removing locally instead.${N}"
    fi
    rm -f "$ziun_tmp"
    local stopped=1
    stop_service_hard zivpn.service "zivpn" || stopped=0
    rm -f /etc/systemd/system/zivpn.service /usr/local/bin/zivpn
    systemctl daemon-reload 2>/dev/null
    rm -rf /etc/zivpn
    log "ZIVPN uninstall"
    if [ "$stopped" = "1" ]; then echo -e "${G}ZiVPN removed.${N}"; else echo -e "${R}ZiVPN files removed but its process is still running - check: pgrep -af zivpn${N}"; fi
    press_enter
}

# --- X-UI Panel ---
xui_install() {
    echo -e "${Y}--- Installing X-UI Panel ---${N}"
    if systemctl list-unit-files 2>/dev/null | grep -q '^x-ui\.service' || [ -d /usr/local/x-ui ]; then
        echo -e "${G}X-UI Panel is already installed.${N}"; press_enter; return
    fi
    echo -e "${W}This downloads and runs the OFFICIAL x-ui installer (alireza0 - latest version, NOT 3x-ui).${N}"
    echo -e "${W}Note: the installer is NOT checksum-verified and downloads with --no-check-certificate.${N}"
    echo -e "${W}It will ask you for a port / username / password - answer on screen.${N}"
    confirm_yn "Continue? [y/N]: " || { echo "Cancelled."; press_enter; return; }
    local xui_tmp; xui_tmp="$(mktemp)"
    if ! curl -fsSL --max-time 120 "https://x-ui.alireza0.dev/install.sh" -o "$xui_tmp"; then
        echo -e "${R}Could not download the X-UI installer.${N}"
        rm -f "$xui_tmp"; press_enter; return
    fi
    bash "$xui_tmp"
    rm -f "$xui_tmp"
    # The panel unit belongs to the upstream installer: give it Restart=always
    # via a drop-in (kok-watchdog.sh) and apply it now.
    watchdog_ensure_only
    if systemctl is-active --quiet x-ui 2>/dev/null; then systemctl restart x-ui 2>/dev/null; fi
    sleep 1
    # Active is not enough: the panel must also be listening (its port is
    # chosen inside the upstream installer, so check for any x-ui listener).
    if systemctl is-active --quiet x-ui 2>/dev/null && ss -tlnp 2>/dev/null | grep -q 'x-ui'; then
        echo -e "${G}SUCCESS: X-UI Panel is active.${N}"
    else
        echo -e "${R}X-UI Panel did not start - check: systemctl status x-ui${N}"
    fi
    log "XUI install attempted (alireza0 latest)"
    press_enter
}

xui_uninstall() {
    confirm_yn "Remove X-UI Panel completely? [y/N]: " || { echo "Cancelled."; press_enter; return; }
    local stopped=1
    stop_service_hard x-ui "/usr/local/x-ui/x-ui" || stopped=0
    rm -f /etc/systemd/system/x-ui.service
    systemctl daemon-reload 2>/dev/null
    rm -rf /usr/local/x-ui /etc/x-ui
    log "XUI uninstall"
    if [ "$stopped" = "1" ]; then echo -e "${G}X-UI Panel removed.${N}"; else echo -e "${R}X-UI files removed but its process is still running - check: pgrep -af x-ui${N}"; fi
    press_enter
}

protocol_manager() {
    while true; do
        local t_badvpn t_udp t_ssl t_dnstt t_ws t_nginx t_zivpn t_xui
        t_badvpn="$(svc_tag badvpn-udpgw.service)"
        t_udp="$(svc_tag udp-custom.service)"
        if [ -f /etc/stunnel/kok.conf ]; then t_ssl="$(svc_tag stunnel4.service)"; else t_ssl="$(echo -e "${R}(Inactive)${N}")"; fi
        t_dnstt="$(svc_tag dnstt.service)"
        t_ws="$(svc_tag falconproxy.service)"
        t_nginx="$(svc_tag nginx.service)"
        t_zivpn="$(svc_tag zivpn.service)"
        if systemctl list-unit-files 2>/dev/null | grep -q '^x-ui\.service' || [ -d /usr/local/x-ui ]; then t_xui="$(inst_tag 1)"; else t_xui="$(inst_tag 0)"; fi
        echo -e "${M}==========[ PROTOCOL & PANEL MANAGEMENT ]==========${N}"
        echo -e "${Y}--- TUNNELLING PROTOCOLS ---${N}"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "1" "Install badvpn (UDP 7300)" "$t_badvpn"
        printf "  ${C}[%2s]${N} ${G}%-48s${N}\n" "2" "Uninstall badvpn"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "3" "Install udp-custom" "$t_udp"
        printf "  ${C}[%2s]${N} ${G}%-48s${N}\n" "4" "Uninstall udp-custom"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "5" "Install SSL Tunnel (Port 444)" "$t_ssl"
        printf "  ${C}[%2s]${N} ${G}%-48s${N}\n" "6" "Uninstall SSL Tunnel"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "7" "Install/View DNSTT (Port 53)" "$t_dnstt"
        printf "  ${C}[%2s]${N} ${G}%-48s${N}\n" "8" "Uninstall DNSTT"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "9" "Install Websockets Proxy (Select Version)" "$t_ws"
        printf "  ${C}[%2s]${N} ${G}%-48s${N}\n" "10" "Uninstall Websockets Proxy"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "11" "Install/Manage Nginx Proxy (80/443)" "$t_nginx"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "16" "Install ZiVPN (UDP 5667)" "$t_zivpn"
        printf "  ${C}[%2s]${N} ${G}%-48s${N}\n" "17" "Uninstall ZiVPN"
        echo -e "${Y}--- MANAGEMENT PANELS ---${N}"
        printf "  ${C}[%2s]${N} ${G}%-48s${N} %s\n" "12" "Install X-UI Panel" "$t_xui"
        printf "  ${C}[%2s]${N} ${G}%-48s${N}\n" "13" "Uninstall X-UI Panel"
        echo -e "${C}----------------------------------------------------------------------${N}"
        printf "  ${C}[%2s]${N} ${G}%s${N}\n" "0" "Return to Main Menu"
        echo
        read -rp "Select an option: " pc
        case "$pc" in
            1) badvpn_install ;;
            2) badvpn_uninstall ;;
            3) udpcustom_install ;;
            4) udpcustom_uninstall ;;
            5) ssltunnel_install ;;
            6) ssltunnel_uninstall ;;
            7) dnstt_menu ;;
            8) dnstt_remove ;;
            9) wsproxy_install ;;
            10) wsproxy_uninstall ;;
            11) nginx_install_manage ;;
            16) zivpn_install ;;
            17) zivpn_uninstall ;;
            12) xui_install ;;
            13) xui_uninstall ;;
            0) return ;;
            *) echo -e "${R}Invalid choice.${N}"; sleep 1 ;;
        esac
    done
}

# ---------- 12. Traffic Monitor (Lite) ----------
traffic_monitor() {
    echo -e "${Y}--- TRAFFIC MONITOR (LITE) ---${N}"
    local iface rx tx
    iface="$(ip route 2>/dev/null | awk '/^default/{print $5; exit}')"
    [ -z "$iface" ] && iface="$(ls /sys/class/net 2>/dev/null | grep -v '^lo$' | head -1)"
    echo -e " Interface : ${G}$iface${N}"
    if [ -n "$iface" ] && [ -f "/sys/class/net/$iface/statistics/rx_bytes" ]; then
        rx="$(cat "/sys/class/net/$iface/statistics/rx_bytes")"
        tx="$(cat "/sys/class/net/$iface/statistics/tx_bytes")"
        awk -v r="$rx" -v t="$tx" 'BEGIN{
            printf " Since boot:  RX %.2f GB   TX %.2f GB   Total %.2f GB\n", r/1073741824, t/1073741824, (r+t)/1073741824 }'
    fi
    if command -v vnstat >/dev/null 2>&1; then
        echo -e "${W}vnstat (daily / monthly):${N}"
        vnstat -d 2>/dev/null | head -12
        vnstat -m 2>/dev/null | head -8
    else
        echo -e "${W}Tip: install 'vnstat' to keep daily/monthly history across reboots.${N}"
    fi
    echo
    echo -e " ${W}[1]${N} Run speed test now"
    echo -e " ${W}[0]${N} Back"
    read -rp " Choose: " tc
    if [ "$tc" = "1" ]; then
        echo "Ping 1.1.1.1:"; ping -c 4 -q 1.1.1.1 2>/dev/null | tail -2
        echo "Download test (25 MB from Cloudflare):"
        local sp
        sp="$(curl -s -o /dev/null -w '%{speed_download}' --max-time 30 'https://speed.cloudflare.com/__down?bytes=25000000' 2>/dev/null)"
        if [ -n "$sp" ] && [ "$sp" != "0" ]; then
            awk -v b="$sp" 'BEGIN{printf " ~ %.2f Mbps (%.2f MB/s)\n", b*8/1000000, b/1048576}'
        else echo " Download test failed (network?)."; fi
    fi
    press_enter
}

# ---------- Block Torrent (Anti-P2P) ----------
# NOTE: keep in sync with TORRENT_STRINGS in kok-watchdog.sh (the watchdog
# re-applies these same rules after a reboot).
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

torrent_off() {
    local s chain
    for chain in FORWARD OUTPUT; do
        for s in "${TORRENT_STRINGS[@]}"; do
            while iptables -C "$chain" -p tcp -m string --string "$s" --algo bm -j DROP 2>/dev/null; do
                iptables -D "$chain" -p tcp -m string --string "$s" --algo bm -j DROP 2>/dev/null
            done
            while iptables -C "$chain" -p udp -m string --string "$s" --algo bm -j DROP 2>/dev/null; do
                iptables -D "$chain" -p udp -m string --string "$s" --algo bm -j DROP 2>/dev/null
            done
        done
    done
}

torrent_status() {
    if iptables -C FORWARD -p tcp -m string --string "BitTorrent" --algo bm -j DROP 2>/dev/null; then echo "ON"; else echo "OFF"; fi
}

block_torrent() {
    echo -e "${Y}--- BLOCK TORRENT (ANTI-P2P) ---${N}"
    echo -e " Current status: ${G}$(torrent_status)${N}"
    echo -e " ${W}[1]${N} Enable torrent blocking"
    echo -e " ${W}[2]${N} Disable torrent blocking"
    echo -e " ${W}[0]${N} Back"
    read -rp " Choose: " bc
    case "$bc" in
        1) torrent_on
           if [ "$(torrent_status)" = "ON" ]; then
               # remember the intent: iptables rules vanish on reboot, the
               # watchdog (kok-watchdog.sh) re-applies them from this file
               touch "$CONF_DIR/torrent_block" 2>/dev/null
               log "TORRENT block on"
               echo -e "${G}Torrent blocking enabled (BitTorrent string rules in FORWARD/OUTPUT).${N}"
           else
               rm -f "$CONF_DIR/torrent_block"
               echo -e "${R}Rules could not be added - iptables is not available/permitted on this server.${N}"
           fi ;;
        2) torrent_off; rm -f "$CONF_DIR/torrent_block"; log "TORRENT block off"
           if [ "$(torrent_status)" = "OFF" ]; then
               echo -e "${G}Torrent blocking disabled.${N}"
           else
               echo -e "${R}Some rules could not be removed - check iptables manually.${N}"
           fi ;;
        *) echo "Back." ;;
    esac
    press_enter
}

# ---------- CloudFlare Free Domain (automates DNS records on YOUR domain) ----------
cf_api() { # method path [json]
    local method="$1" path="$2" data="$3" token
    token="$(cat "$CF_TOKEN_FILE" 2>/dev/null)"
    [ -z "$token" ] && return 1
    if [ -n "$data" ]; then
        curl -s --max-time 30 -X "$method" "https://api.cloudflare.com/client/v4$path" \
            -H "Authorization: Bearer $token" -H "Content-Type: application/json" --data "$data"
    else
        curl -s --max-time 30 -X "$method" "https://api.cloudflare.com/client/v4$path" \
            -H "Authorization: Bearer $token" -H "Content-Type: application/json"
    fi
}

cf_first_id() { grep -o '"id":"[a-f0-9]\{32\}"' | head -1 | cut -d'"' -f4; }

cf_upsert_record() { # zone_id type name content
    local zid="$1" type="$2" name="$3" content="$4" existing resp
    existing="$(cf_api GET "/zones/$zid/dns_records?type=$type&name=$name" | cf_first_id)"
    if [ -n "$existing" ]; then
        resp="$(cf_api PATCH "/zones/$zid/dns_records/$existing" "{\"type\":\"$type\",\"name\":\"$name\",\"content\":\"$content\",\"proxied\":false,\"ttl\":120}")"
    else
        resp="$(cf_api POST "/zones/$zid/dns_records" "{\"type\":\"$type\",\"name\":\"$name\",\"content\":\"$content\",\"proxied\":false,\"ttl\":120}")"
    fi
    case "$resp" in *'"success":true'*) return 0 ;; *) echo "$resp" | head -c 300; return 1 ;; esac
}

cloudflare_menu() {
    while true; do
        echo -e "${Y}--- CLOUDFLARE FREE DOMAIN ---${N}"
        echo -e "${W}Automates the DNS records for your tunnel on a domain that YOU own${N}"
        echo -e "${W}in Cloudflare (any cheap domain works - the records are free).${N}"
        if [ -f "$CF_TOKEN_FILE" ]; then echo -e " CF API token: ${G}saved${N}"; else echo -e " CF API token: ${R}not set${N}"; fi
        echo -e " ${W}[1]${N} Set / Change Cloudflare API token"
        echo -e " ${W}[2]${N} Create tunnel domain records automatically (A + NS)"
        echo -e " ${W}[3]${N} Delete saved token"
        echo -e " ${W}[0]${N} Back"
        read -rp " Choose: " cc
        case "$cc" in
            1)
                echo -e "${W}Create the token in Cloudflare: My Profile -> API Tokens ->${N}"
                echo -e "${W}'Edit zone DNS' template for your zone. Paste it here:${N}"
                read -rp "CF API Token: " tk
                tk="$(printf '%s' "$tk" | tr -d ' ')"
                [ -z "$tk" ] && { echo "Cancelled."; press_enter; continue; }
                printf '%s' "$tk" > "$CF_TOKEN_FILE"; chmod 600 "$CF_TOKEN_FILE"
                if cf_api GET "/user/tokens/verify" | grep -q '"success":true'; then
                    echo -e "${G}Token saved and verified with Cloudflare.${N}"
                else
                    echo -e "${Y}Token saved, but Cloudflare did not confirm it (wrong token or no network).${N}"
                fi
                press_enter ;;
            2)
                [ -f "$CF_TOKEN_FILE" ] || { echo -e "${R}Set the API token first (option 1).${N}"; press_enter; continue; }
                local zone label nshost fqdn zid ip
                read -rp "Your domain in Cloudflare (e.g. mydomain.com): " zone
                zone="$(printf '%s' "$zone" | tr -d ' ' | tr 'A-Z' 'a-z')"
                read -rp "Tunnel subdomain label [t]: " label; label="${label:-t}"
                label="$(printf '%s' "$label" | tr -d ' ' | tr 'A-Z' 'a-z')"
                fqdn="$label.$zone"; nshost="ns.$zone"; ip="$(pub_ip)"
                zid="$(cf_api GET "/zones?name=$zone" | cf_first_id)"
                [ -z "$zid" ] && { echo -e "${R}Zone '$zone' not found in this Cloudflare account.${N}"; press_enter; continue; }
                echo "Creating records:  A  $nshost -> $ip   |   NS  $fqdn -> $nshost"
                if cf_upsert_record "$zid" "A" "$nshost" "$ip" && cf_upsert_record "$zid" "NS" "$fqdn" "$nshost"; then
                    echo -e "${G}Records created in Cloudflare.${N}"
                    log "CF records zone=$zone fqdn=$fqdn"
                    read -rp "Run DNSTT setup now with domain $fqdn? [Y/n]: " go
                    if [ "$go" != "n" ] && [ "$go" != "N" ]; then dnstt_setup "$fqdn"; fi
                else
                    echo -e "${R}Cloudflare rejected a record (see message above). Check the token's zone permission.${N}"
                fi
                press_enter ;;
            3) rm -f "$CF_TOKEN_FILE"; echo -e "${G}Token deleted.${N}"; press_enter ;;
            0) return ;;
            *) echo -e "${R}Invalid choice.${N}"; sleep 1 ;;
        esac
    done
}

# ---------- SSH Banner Config ----------
# Regenerate $BANNER_FILE with live values (KOK CHANNEL + Traffic + online
# users). Plain text only -- sshd shows the banner raw before login, so never
# put ANSI colour codes in it. Non-interactive: safe to run from cron.
banner_update_live() {
    local iface rx tx line2 line3 ol n names
    mkdir -p "$CONF_DIR" 2>/dev/null
    iface="$(ip route 2>/dev/null | awk '/^default/{print $5; exit}')"
    [ -z "$iface" ] && iface="$(ls /sys/class/net 2>/dev/null | grep -v '^lo$' | head -1)"
    if [ -n "$iface" ] && [ -f "/sys/class/net/$iface/statistics/rx_bytes" ] && [ -f "/sys/class/net/$iface/statistics/tx_bytes" ]; then
        rx="$(cat "/sys/class/net/$iface/statistics/rx_bytes")"
        tx="$(cat "/sys/class/net/$iface/statistics/tx_bytes")"
        line2="$(awk -v r="$rx" -v t="$tx" 'BEGIN{printf "Traffic: RX %.2f GB | TX %.2f GB | Total %.2f GB", r/1073741824, t/1073741824, (r+t)/1073741824}')"
    else
        line2="Traffic: n/a"
    fi
    ol="$(online_users)"
    if [ -z "$ol" ]; then
        line3="Online users: 0"
    else
        n="$(printf '%s\n' "$ol" | grep -c .)"
        names="$(printf '%s\n' "$ol" | paste -sd ',' - | sed 's/,/, /g')"
        line3="Online users: $n ($names)"
    fi
    {
        printf '%s\n' "KOK CHANNEL"
        printf '%s\n' "$line2"
        printf '%s\n' "$line3"
    } > "$BANNER_FILE"
    chmod 644 "$BANNER_FILE"
}

# Turn the live banner off: remove the marker + the updater cron file.
banner_live_off() {
    rm -f "$BANNER_LIVE_MARKER" "$BANNER_LIVE_CRON"
}

# Point sshd at the banner file and restart SSH (shared by all banner
# options so the config edit lives in exactly one place).
banner_apply() {
    [ -f /etc/ssh/sshd_config.kokbak ] || cp /etc/ssh/sshd_config /etc/ssh/sshd_config.kokbak 2>/dev/null
    if grep -qE '^[[:space:]]*Banner[[:space:]]' /etc/ssh/sshd_config; then
        sed -i "s|^[[:space:]]*Banner[[:space:]].*|Banner $BANNER_FILE|" /etc/ssh/sshd_config
    else
        echo "Banner $BANNER_FILE" >> /etc/ssh/sshd_config
    fi
    systemctl restart "$(ssh_service)" 2>/dev/null || service "$(ssh_service)" restart 2>/dev/null
}

# KOK Premium colour banner (user's own HTML design 2026-12-14).
# Basic ANSI codes only: NetMod renders basic colours (teacher's
# yellow ACCOUNT STATUS, screenshot 2026-12-15) but shows 256-colour
# codes as literal text. Lines centred; HTML sizes dropped.
banner_colour_kok() {
    # $1 = plain | colour | html
    # html = user's own HTML design verbatim (he asked 2026-12-15:
    # colour via HTML <font> tags, which NetMod/HTTP Custom render).
    if [ "${1:-colour}" = "html" ]; then
        cat > "$BANNER_FILE" <<'EOF'
<b><font color="#E60026" size="7">『 𝐊Ø.𝐊 』</font></b><br>
<b><font color="#D4AF37" size="6">PREMIUM VPN SERVICE</font></b><br>
<b><font color="#D4AF37" size="5">━━━━━━━━━━━━━━━━━━</font></b><br><br>
<b><font color="#00C878" size="7">THANK YOU</font></b><br>
<b><font color="#00C878" size="6">FOR USING OUR SERVICE</font></b><br><br>
<b><font color="#00C878" size="5">We Appreciate Your Support</font></b><br>
<b><font color="#00C878" size="5">Enjoy Your Premium Experience</font></b><br><br>
<b><font color="#D4AF37" size="6">OFFICIAL TELEGRAM</font></b><br>
<b><font color="#E60026" size="7">@K0K241120</font></b><br><br>
<b><font color="#D4AF37" size="5">━━━━━━━━━━━━━━━━━━</font></b><br>
<b><font color="#00C878" size="6">THANK YOU FOR YOUR TRUST</font></b><br>
<b><font color="#D4AF37" size="5">KØ.K — PREMIUM EXPERIENCE</font></b>
EOF
        chmod 644 "$BANNER_FILE"
        return 0
    fi
    local esc=$'\033' c1 c2 c3 c4 c5 rst
    if [ "${1:-colour}" = "plain" ]; then
        c1=""; c2=""; c3=""; c4=""; c5=""; rst=""
    else
        c1="${esc}[1;31m"; c2="${esc}[1;32m"; c3="${esc}[1;33m"
        c4="${esc}[1;36m"; c5="${esc}[1;35m"; rst="${esc}[0m"
    fi
    {
        printf '%s\n' "                ${c1}『 𝐊Ø.𝐊 』${rst}"
        printf '%s\n' "               ${c2}PREMIUM VPN${rst}"
        printf '%s\n' "           ${c3}✦ BEST VPN SERVICE ✦${rst}"
        printf '\n'
        printf '%s\n' "                 ${c4}Telegram${rst}"
        printf '%s\n' "                ${c5}@K0K241120${rst}"
    } > "$BANNER_FILE"
    chmod 644 "$BANNER_FILE"
}

# Write-your-own colour banner (user asked 2026-12-14): type a line,
# then pick its colour by number (he chooses colours himself; single
# digit so phone-terminal typing stays light). Empty line finishes.
banner_custom_colour() {
    # $1 = plain | colour (plain skips the colour picker entirely)
    # Paste-safe (2026-12-14 live failure): pasting a whole multi-line
    # banner into colour mode fed each pasted line into the Colour
    # prompt and ate it. Now a Colour answer that is not a single
    # digit 0-8 is treated as the NEXT banner line (auto colour for
    # the current one), so copy-paste works in both modes. Leading
    # spaces are kept (centred designs survive the paste).
    local esc=$'\033' line pick pick_t pending="" have_pending=0 i=0 code style="${1:-colour}"
    # Basic ANSI only - NetMod renders these; 256-colour codes show as text.
    local cols=("1;33" "1;36" "1;32" "1;35" "1;36" "1;34")
    # Plain/HTML: lines written verbatim (HTML paste keeps its tags);
    # two empty lines finish, one empty line is a blank banner line.
    if [ "$style" = "plain" ] || [ "$style" = "html" ]; then
        local blanks=0
        echo -e "${W}Type or paste your banner. Two empty lines = finish.${N}"
        : > "$BANNER_FILE.tmp"
        while IFS= read -rp "> " line; do
            if [ -z "$line" ]; then
                blanks=$((blanks + 1))
                [ "$blanks" -ge 2 ] && break
                continue
            fi
            if [ "$blanks" = "1" ] && [ "$i" -gt 0 ]; then
                printf '\n' >> "$BANNER_FILE.tmp"
            fi
            blanks=0
            printf '%s\n' "$line" >> "$BANNER_FILE.tmp"
            i=$((i + 1))
        done
        if [ "$i" -eq 0 ]; then
            rm -f "$BANNER_FILE.tmp"
            echo "Cancelled."
            return 1
        fi
        mv "$BANNER_FILE.tmp" "$BANNER_FILE"
        chmod 644 "$BANNER_FILE"
        return 0
    fi
    echo -e "${W}Type or paste your banner lines. Empty line = finish.${N}"
    echo -e "${W}Colour per line: 1=Red 2=Yellow 3=Green 4=Cyan 5=Pink 6=Blue 7=White 0=Auto (paste = auto)${N}"
    : > "$BANNER_FILE.tmp"
    while :; do
        if [ "$have_pending" = "1" ]; then
            line="$pending"; pending=""; have_pending=0
        else
            IFS= read -rp "> " line || break
        fi
        [ -z "$line" ] && break
        if [ "$style" = "plain" ]; then
            printf '%s\n' "$line" >> "$BANNER_FILE.tmp"
            i=$((i + 1))
            continue
        fi
        IFS= read -rp "  Colour [0-7]: " pick || pick=""
        pick_t="${pick#"${pick%%[![:space:]]*}"}"
        pick_t="${pick_t%"${pick_t##*[![:space:]]}"}"
        case "$pick_t" in
            [0-7]) ;;
            "") pick_t="0" ;;
            *) pending="$pick"; have_pending=1; pick_t="0" ;;
        esac
        case "$pick_t" in
            1) code="1;31" ;;
            2) code="1;33" ;;
            3) code="1;32" ;;
            4) code="1;36" ;;
            5) code="1;35" ;;
            6) code="1;34" ;;
            7) code="1;37" ;;
            *) code="${cols[$((i % ${#cols[@]}))]}" ;;
        esac
        printf '%s\n' "${esc}[${code}m${line}${esc}[0m" >> "$BANNER_FILE.tmp"
        i=$((i + 1))
    done
    if [ "$i" -eq 0 ]; then
        rm -f "$BANNER_FILE.tmp"
        echo "Cancelled."
        return 1
    fi
    mv "$BANNER_FILE.tmp" "$BANNER_FILE"
    chmod 644 "$BANNER_FILE"
}

# Ask banner style; echoes plain | colour | html. Colour = basic ANSI
# codes; html = <font color> tags (user's preferred format 2026-12-15).
banner_style_prompt() {
    local bs
    echo -e "${W}Banner style:${N}" >&2
    echo -e " ${W}[1]${N} Plain text (no colour)" >&2
    echo -e " ${W}[2]${N} Colour (ANSI codes)" >&2
    echo -e " ${W}[3]${N} HTML Colour (<font color> tags, NetMod / HTTP Custom)" >&2
    read -rp " Choose [3]: " bs
    case "$bs" in
        1) echo "plain" ;;
        2) echo "colour" ;;
        *) echo "html" ;;
    esac
}

# Account Status banner (user asked 2026-12-15, like his teacher's):
# shown at login via PAM (pam_exec stdout), per-user info, NO password.
# HTML colour header (user's preferred format); rest plain like teacher.
pam_account_banner() {
    local u="${PAM_USER:-}" row e l bw now left d h sess bwdisp
    [ -z "$u" ] && return 0
    row="$(db_get "$u" 2>/dev/null)"
    [ -z "$row" ] && return 0
    e="$(echo "$row" | cut -d'|' -f4)"
    l="$(echo "$row" | cut -d'|' -f5)"
    bw="$(echo "$row" | cut -d'|' -f7)"
    now=$(date +%s); left=$(( e - now ))
    # <br> on every line: NetMod renders the message as HTML and
    # collapses plain newlines into one wrapped paragraph (live
    # screenshot 2026-12-15); teacher's rows come from <br> breaks.
    printf '%s\n' '<b><font color="#00A651">✨ ACCOUNT STATUS ✨</font></b><br><br>'
    printf '%s\n' "👤 Username : $u<br>"
    if [ "$left" -gt 0 ]; then
        d=$(( left / 86400 )); h=$(( (left % 86400) / 3600 ))
        printf '%s\n' "📅 Expiration : $(date -d "@$e" '+%Y-%m-%d') (${d}d ${h}h)<br>"
    else
        printf '%s\n' "📅 Expiration : $(date -d "@$e" '+%Y-%m-%d') (Expired)<br>"
    fi
    if [ -z "$bw" ] || [ "$bw" = "0" ]; then bwdisp="Unlimited"; else bwdisp="$(bw_used_display "$u" "$bw")"; fi
    printf '%s\n' "📊 Bandwidth : $bwdisp<br>"
    sess="$(who 2>/dev/null | awk -v u="$u" '$1==u' | wc -l)"
    printf '%s\n' "🔕 Sessions : ${sess}/$([ "$l" = "0" ] && echo "∞" || echo "$l")<br>"
    return 0
}

# Toggle the PAM account banner line in /etc/pam.d/sshd. optional +
# always-exit-0 script, so a failure can never block login.
banner_account_toggle() {
    local pam=/etc/pam.d/sshd
    local line='auth optional pam_exec.so stdout /usr/local/kok-manager/kok-menu.sh --pam-banner'
    if grep -q 'kok-menu.sh --pam-banner' "$pam" 2>/dev/null; then
        sed -i '\|kok-menu.sh --pam-banner|d' "$pam"
        log "BANNER account off"
        echo -e "${G}Account Status banner OFF.${N}"
    else
        [ -f "$pam.kokbak" ] || cp "$pam" "$pam.kokbak" 2>/dev/null
        echo "$line" >> "$pam"
        log "BANNER account on"
        echo -e "${G}Account Status banner ON - at login users see username, expiry, bandwidth, sessions (no password).${N}"
    fi
}

# Idempotent ON for one-shot CLI setup (menu --account-on).
banner_account_on() {
    local pam=/etc/pam.d/sshd
    local line='auth optional pam_exec.so stdout /usr/local/kok-manager/kok-menu.sh --pam-banner'
    if grep -q 'kok-menu.sh --pam-banner' "$pam" 2>/dev/null; then
        echo -e "${G}Account Status banner already ON.${N}"
    else
        [ -f "$pam.kokbak" ] || cp "$pam" "$pam.kokbak" 2>/dev/null
        echo "$line" >> "$pam"
        log "BANNER account on"
        echo -e "${G}Account Status banner ON.${N}"
    fi
}

ssh_banner() {
    echo -e "${Y}--- SSH BANNER CONFIG ---${N}"
    if [ -f "$BANNER_FILE" ]; then echo -e " Current banner: ${G}$(cat "$BANNER_FILE")${N}"; else echo -e " Current banner: ${R}(none)${N}"; fi
    if [ -f "$BANNER_LIVE_MARKER" ]; then echo -e " Live banner: ${G}ON (updates every minute)${N}"; fi
    if grep -q 'kok-menu.sh --pam-banner' /etc/pam.d/sshd 2>/dev/null; then echo -e " Account Status banner: ${G}ON${N}"; fi
    echo -e " ${W}[1]${N} Set banner text (shown in apps before login)"
    echo -e " ${W}[2]${N} Remove banner"
    echo -e " ${W}[3]${N} Live banner (KOK CHANNEL + Traffic + Online users, auto-updates every minute)"
    echo -e " ${W}[4]${N} KOK Premium Banner (colour design)"
    echo -e " ${W}[5]${N} Write your own banner (pick colour per line)"
    echo -e " ${W}[6]${N} Account Status banner ON/OFF (username, expiry, bandwidth, sessions)"
    echo -e " ${W}[0]${N} Back"
    read -rp " Choose: " bc
    case "$bc" in
        1)
            banner_live_off
            read -rp "Banner text: " bt
            [ -z "$bt" ] && { echo "Cancelled."; press_enter; return; }
            printf '%s\n' "$bt" > "$BANNER_FILE"; chmod 644 "$BANNER_FILE"
            banner_apply
            log "BANNER set"
            echo -e "${G}Banner set and SSH restarted.${N}" ;;
        2)
            banner_live_off
            sed -i "\|^[[:space:]]*Banner[[:space:]]\+$BANNER_FILE|d" /etc/ssh/sshd_config 2>/dev/null
            rm -f "$BANNER_FILE"
            systemctl restart "$(ssh_service)" 2>/dev/null || service "$(ssh_service)" restart 2>/dev/null
            echo -e "${G}Banner removed.${N}" ;;
        3)
            touch "$BANNER_LIVE_MARKER"
            printf '%s\n' "* * * * * root /usr/local/kok-manager/kok-menu.sh --update-banner >/dev/null 2>&1" > "$BANNER_LIVE_CRON"
            chmod 644 "$BANNER_LIVE_CRON"
            banner_update_live
            log "BANNER live on"
            echo -e "${G}Live banner ON - updates every minute.${N}"
            echo -e "${W}Current banner:${N}"
            cat "$BANNER_FILE"
            banner_apply
            echo -e "${G}Banner line set in sshd_config, SSH restarted.${N}" ;;
        4)
            banner_live_off
            banner_colour_kok "$(banner_style_prompt)"
            banner_apply
            log "BANNER colour set"
            echo -e "${G}KOK Colour Banner set and SSH restarted.${N}"
            echo -e "${W}Preview:${N}"
            cat "$BANNER_FILE" ;;
        5)
            if banner_custom_colour "$(banner_style_prompt)"; then
                banner_live_off
                banner_apply
                log "BANNER custom colour set"
                echo -e "${G}Your colour banner set and SSH restarted.${N}"
                echo -e "${W}Preview:${N}"
                cat "$BANNER_FILE"
            fi ;;
        6)
            banner_account_toggle ;;
        *) echo "Back." ;;
    esac
    press_enter
}

# ---------- Auto-Reboot Task ----------
auto_reboot() {
    while true; do
        echo -e "${Y}--- AUTO-REBOOT TASK ---${N}"
        if [ -f "$REBOOT_CRON" ]; then echo -e " Schedule: ${G}$(grep -v '^#' "$REBOOT_CRON" | head -1)${N}"; else echo -e " Schedule: ${R}not set${N}"; fi
        echo -e " ${W}[1]${N} Set daily reboot time"
        echo -e " ${W}[2]${N} Set weekly reboot (Sunday)"
        echo -e " ${W}[3]${N} Disable auto-reboot"
        echo -e " ${W}[4]${N} Reboot server NOW"
        echo -e " ${W}[0]${N} Back"
        read -rp " Choose: " rc
        case "$rc" in
            1|2)
                read -rp "Time (HH:MM, 24h) [04:00]: " tm; tm="${tm:-04:00}"
                if [[ "$tm" =~ ^([0-9]{1,2}):([0-9]{2})$ ]] && [ "${BASH_REMATCH[1]}" -le 23 ] && [ "${BASH_REMATCH[2]}" -le 59 ]; then
                    local dow="*"
                    [ "$rc" = "2" ] && dow="0"
                    printf '# KOK SSH Manager auto-reboot\n%s %s * * %s root /sbin/reboot\n' "${BASH_REMATCH[2]}" "${BASH_REMATCH[1]}" "$dow" > "$REBOOT_CRON"
                    chmod 644 "$REBOOT_CRON"
                    log "AUTOREBOOT set $tm dow=$dow"
                    echo -e "${G}Auto-reboot set for $tm $([ "$rc" = "2" ] && echo '(weekly, Sunday)' || echo '(daily)').${N}"
                else echo -e "${R}Invalid time format.${N}"; fi
                press_enter ;;
            3) rm -f "$REBOOT_CRON"; echo -e "${G}Auto-reboot disabled.${N}"; press_enter ;;
            4)
                if confirm_yn "Reboot the server now? [y/N]: "; then echo "Rebooting..."; sleep 1; reboot; fi
                press_enter ;;
            0) return ;;
            *) echo -e "${R}Invalid choice.${N}"; sleep 1 ;;
        esac
    done
}

# ---------- 13. Cleanup / Backup / Restore / Uninstall ----------
cleanup_expired() {
    echo -e "${Y}--- CLEANUP EXPIRED USERS ---${N}"
    if [ -f "$BASE_DIR/kok-expire.sh" ]; then
        bash "$BASE_DIR/kok-expire.sh"
        echo -e "${G}Cleanup finished (expired accounts were removed).${N}"
    else
        echo -e "${R}kok-expire.sh not found.${N}"
    fi
    log "CLEANUP manual"
    press_enter
}

backup_accounts() {
    local f="/root/kok-manager-backup-$(date '+%Y%m%d-%H%M').tar.gz"
    # Include the DNSTT / DT Proxy key dirs when they exist, so a lost key
    # (e.g. after an uninstall) can be restored with the same public key.
    local items="etc/kok-manager/users.db etc/kok-manager/keys.txt"
    [ -d "$DNSTT_DIR" ] && items="$items etc/kok-manager/dnstt"
    [ -d "$DTP_DIR" ] && items="$items etc/kok-manager/dtproxy"
    tar -czf "$f" -C / $items 2>/dev/null \
        && { chmod 600 "$f"; echo -e "${G}Backup saved: $f${N}"; } || echo -e "${R}Backup failed.${N}"
    log "BACKUP file=$f"
    press_enter
}

restore_accounts() {
    read -rp "Backup file path: " f
    if [ ! -f "$f" ]; then echo -e "${R}File not found.${N}"; press_enter; return; fi
    local tmp; tmp="$(mktemp -d)"
    tar -xzf "$f" -C "$tmp" 2>/dev/null || { echo -e "${R}Cannot read backup.${N}"; rm -rf "$tmp"; press_enter; return; }
    local rdb="$tmp/etc/kok-manager/users.db"
    [ -f "$rdb" ] || { echo -e "${R}No users.db in backup.${N}"; rm -rf "$tmp"; press_enter; return; }
    # Restore DNSTT / DT Proxy keys when the backup has them, so the public
    # key goes back to the backup's. Services restart so the key takes effect.
    local keys_restored=""
    if [ -f "$tmp/etc/kok-manager/dnstt/server.key" ] || [ -f "$tmp/etc/kok-manager/dtproxy/server.key" ]; then
        if confirm_yn "This backup also has DNSTT keys. Restore them too (public key goes back to the backup's)? [y/N]: "; then
            if [ -f "$tmp/etc/kok-manager/dnstt/server.key" ]; then
                mkdir -p "$DNSTT_DIR"; chmod 700 "$DNSTT_DIR"
                cp -a "$tmp/etc/kok-manager/dnstt/." "$DNSTT_DIR/"
                chmod 700 "$DNSTT_DIR"; chmod 600 "$DNSTT_DIR/server.key" 2>/dev/null; chmod 644 "$DNSTT_DIR/server.pub" 2>/dev/null
                keys_restored="DNSTT"
                systemctl enable dnstt.service 2>/dev/null || true
                systemctl restart dnstt.service 2>/dev/null || true
            fi
            if [ -f "$tmp/etc/kok-manager/dtproxy/server.key" ]; then
                mkdir -p "$DTP_DIR"; chmod 700 "$DTP_DIR"
                cp -a "$tmp/etc/kok-manager/dtproxy/." "$DTP_DIR/"
                chmod 700 "$DTP_DIR"; chmod 600 "$DTP_DIR/server.key" 2>/dev/null; chmod 644 "$DTP_DIR/server.pub" 2>/dev/null
                keys_restored="$keys_restored DT Proxy"
                systemctl enable kok-dtproxy.service 2>/dev/null || true
                systemctl restart kok-dtproxy.service 2>/dev/null || true
            fi
        fi
    fi
    local restored=0 skipped=0 rereg=0
    # The backup is read on fd 3 so the re-register prompts below can still
    # read the operator's answers from the terminal (stdin).
    lock_acquire "$DB_LOCK" 9 x || { echo -e "${R}Could not lock the user database.${N}"; rm -rf "$tmp"; press_enter; return; }
    while IFS='|' read -r u p _c e l _t <&3; do
        [ -z "$u" ] && continue
        if id "$u" >/dev/null 2>&1; then
            if [ -n "$(db_get "$u")" ]; then skipped=$((skipped+1)); continue; fi
            # orphan Linux account: offer to re-register it from the backup
            echo -e "${Y}User '$u' exists on this server but is not in the managed list.${N}"
            if confirm_yn "Re-register '$u' from this backup (password/expiry from backup)? (y/n): "; then
                echo "$u:$p" | chpasswd
                chage -E "$(date -d "@$e" '+%Y-%m-%d')" -m 0 -M 99999 -I -1 "$u"
                # append the full backup line (bandwidth included) while
                # holding the lock - db_append_line would re-lock (deadlock).
                # Exact-field match: a backup with both "alice" and "malice"
                # must not append the wrong line. Drop a stale line for this
                # user first, or a DB entry left by a manually deleted Linux
                # account would be duplicated by the append.
                _db_remove "$u"
                awk -F'|' -v u="$u" '$1==u' "$rdb" >> "$DB"
                bw_rule_add "$u"
                rereg=$((rereg+1))
                log "RESTORE-REREGISTER user=$u"
            else
                echo "Left untouched."
                skipped=$((skipped+1))
            fi
            continue
        fi
        useradd -M -s /bin/false "$u" 2>/dev/null || { skipped=$((skipped+1)); continue; }
        echo "$u:$p" | chpasswd
        chage -E "$(date -d "@$e" '+%Y-%m-%d')" -m 0 -M 99999 -I -1 "$u"
        # Drop a stale DB line first (see the orphan path above): without it
        # a user whose Linux account was deleted outside the menu would end
        # up with two lines, and lookups would read the stale first one.
        _db_remove "$u"
        awk -F'|' -v u="$u" '$1==u' "$rdb" >> "$DB"
        bw_rule_add "$u"
        restored=$((restored+1))
    done 3< "$rdb"
    lock_release 9
    chmod 600 "$DB"
    rm -rf "$tmp"
    log "RESTORE file=$f restored=$restored reregistered=$rereg skipped=$skipped keys=$keys_restored"
    echo -e "${G}Restore done: $restored account(s) restored, $rereg re-registered, $skipped skipped.${N}"
    [ -n "$keys_restored" ] && echo -e "${G}Keys restored:$keys_restored (services restarted).${N}"
    press_enter
}

uninstall() {
    echo -e "${R}--- UNINSTALL SCRIPT ---${N}"
    confirm_yn "Remove the manager? [y/N]: " || { echo "Cancelled."; press_enter; return; }
    local delete_accts=0
    if confirm_yn "Also DELETE all managed SSH accounts? [y/N]: "; then delete_accts=1; fi
    if [ "$delete_accts" = "1" ]; then
        managed_users | while read -r u; do
            bw_rule_del "$u" 2>/dev/null; bw_state_clean "$u" 2>/dev/null
            pkill -u "$u" 2>/dev/null; userdel -r "$u" 2>/dev/null || userdel "$u" 2>/dev/null
        done
    else
        # Keep the Linux accounts AND the data that describes them. Deleting
        # users.db while keeping the accounts used to strand them as orphans
        # with no way back; now a reinstall finds the same users.db/keys.txt
        # and the kept accounts can be managed (or re-registered) again.
        echo -e "${Y}Keeping the Linux accounts. users.db and keys.txt are KEPT in $CONF_DIR,${N}"
        echo -e "${Y}so after a reinstall the kept accounts are managed again (or can be${N}"
        echo -e "${Y}re-registered from the menu: Create User -> type the name -> Re-register).${N}"
        managed_users | while read -r u; do bw_rule_del "$u" 2>/dev/null; bw_state_clean "$u" 2>/dev/null; done
    fi
    stop_service_hard dnstt.service "dnstt/server.key" >/dev/null 2>&1 || true
    stop_service_hard kok-dtproxy.service "dtproxy/server.key" >/dev/null 2>&1 || true
    stop_service_hard badvpn-udpgw.service "badvpn-udpgw" >/dev/null 2>&1 || true
    stop_service_hard udp-custom.service "udp-custom" >/dev/null 2>&1 || true
    stop_service_hard falconproxy.service "falconproxy" >/dev/null 2>&1 || true
    stop_service_hard zivpn.service "zivpn" >/dev/null 2>&1 || true
    stop_service_hard kok-dnstt.service "dnstt/server.key" >/dev/null 2>&1 || true
    systemctl disable --now kok-dnstt-fw.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/dnstt.service /etc/systemd/system/kok-dtproxy.service /etc/systemd/system/badvpn-udpgw.service /etc/systemd/system/udp-custom.service /etc/systemd/system/falconproxy.service /etc/systemd/system/zivpn.service /etc/systemd/system/kok-dnstt.service /etc/systemd/system/kok-dnstt-fw.service
    systemctl daemon-reload 2>/dev/null
    dnstt_restore_resolved 2>/dev/null
    rm -f /usr/local/bin/badvpn-udpgw /usr/local/bin/falconproxy /usr/local/bin/zivpn /usr/local/bin/dnstt-server /etc/stunnel/kok.conf /etc/stunnel/kok.pem /etc/stunnel/kok.key /etc/stunnel/kok.crt /etc/nginx/conf.d/kok-ws-proxy.conf
    rm -rf /root/udp /etc/zivpn /etc/falconproxy
    dnstt_fw_del 2>/dev/null
    torrent_off 2>/dev/null
    rm -f "$CONF_DIR/torrent_block"
    # drop the Restart=always overrides the watchdog installed
    rm -f /etc/systemd/system/stunnel4.service.d/10-kok-restart.conf \
          /etc/systemd/system/nginx.service.d/10-kok-restart.conf \
          /etc/systemd/system/x-ui.service.d/10-kok-restart.conf \
          /etc/systemd/system/ssh.service.d/10-kok-restart.conf \
          /etc/systemd/system/sshd.service.d/10-kok-restart.conf
    systemctl daemon-reload 2>/dev/null
    sed -i "\|^[[:space:]]*Banner[[:space:]]\+$BANNER_FILE|d" /etc/ssh/sshd_config 2>/dev/null
    rm -f /etc/cron.d/kok-manager /etc/cron.d/kok-autoreboot /usr/local/bin/menu /usr/local/bin/kok-genkey /etc/cron.d/kok-livebanner
    rm -f "$CONF_DIR/banner.live"
    rm -rf "$BASE_DIR"
    if [ "$delete_accts" = "1" ]; then
        rm -rf "$CONF_DIR"
    else
        echo -e "${G}Kept: $CONF_DIR/users.db and $CONF_DIR/keys.txt (accounts stay known to a later reinstall).${N}"
    fi
    rm -f "$LOG_FILE"
    echo -e "${G}KOK SSH Manager removed. Goodbye!${N}"
    exit 0
}

# Print the main menu (header + sections). Label colour follows MENU_STYLE:
# "clean" = white labels, "colour" = labels in the section colour.
print_main_menu() {
    local l1 l2 l3 ld1 ld2
    if [ "${MENU_STYLE:-colour}" = "colour" ]; then
        l1="$TH_USER"; l2="$TH_VPN"; l3="$TH_SYS"; ld1="$R"; ld2="$G"
    else
        l1="$W"; l2="$W"; l3="$W"; ld1="$W"; ld2="$W"
    fi
    header
    section "👤  USER MANAGEMENT" "$TH_USER" 19
    menu_row "$TH_USER" "$l1" "1" "Create New User" "5" "Unlock User Account"
    menu_row "$TH_USER" "$l1" "2" "Delete User" "6" "Edit User Details"
    menu_row "$TH_USER" "$l1" "3" "Renew User Account" "7" "List Managed Users"
    menu_row "$TH_USER" "$l1" "4" "Lock User Account" "8" "Generate Client Config"
    echo
    section "🌐  VPN & PROTOCOLS" "$TH_VPN" 19
    menu_row "$TH_VPN" "$l2" "9" "Protocol Manager" "11" "Traffic Monitor (Lite)"
    menu_row "$TH_VPN" "$l2" "10" "DT Proxy Manager" "12" "Block Torrent (Anti-P2P)"
    echo
    section "⚙️   SYSTEM SETTINGS" "$TH_SYS" 20
    menu_row "$TH_SYS" "$l3" "13" "CloudFlare Free Domain" "16" "Backup User Data"
    menu_row "$TH_SYS" "$l3" "14" "SSH Banner Config" "17" "Restore User Data"
    menu_row "$TH_SYS" "$l3" "15" "Auto-Reboot Task" "18" "Cleanup Expired Users"
    echo
    section "🔥  DANGER ZONE" "$R" 15
    printf " %b▌%b %b[%2s]%b %b%-28s%b  %b[%2s]%b %b%s%b\n" \
        "$R" "$N" "$R" "99" "$N" "$ld1" "Uninstall Script" "$N" "$G" "0" "$N" "$ld2" "Exit" "$N"
    echo
}

# ---------- 14. Main menu ----------
# Cron entry point for the live banner (no root check, no activation gate:
# the updater only rewrites the banner file). See banner_update_live.
if [ "${1:-}" = "--update-banner" ]; then banner_update_live; exit 0; fi
if [ "${1:-}" = "--pam-banner" ]; then pam_account_banner; exit 0; fi
# One-shot CLI setup (user copy-pastes a single block on the VPS):
#   menu --banner-html   set the HTML colour banner
#   menu --account-on    turn the Account Status banner on
if [ "${1:-}" = "--banner-html" ]; then
    [ "$(id -u)" = "0" ] || { echo "Run as root."; exit 1; }
    banner_live_off; banner_colour_kok html; banner_apply
    log "BANNER html set (cli)"
    echo "HTML colour banner set and SSH restarted."
    exit 0
fi
if [ "${1:-}" = "--account-on" ]; then
    [ "$(id -u)" = "0" ] || { echo "Run as root."; exit 1; }
    banner_account_on
    exit 0
fi
[ "$(id -u)" = "0" ] || { echo -e "${R}Please run as root (sudo menu).${N}"; exit 1; }
check_activation

while true; do
    print_main_menu
    printf "${Y}➤${N} ${W}Select an option:${N} "; read -r choice
    case "$choice" in
        1) create_account ;;
        2) delete_account ;;
        3) renew_account ;;
        4) lock_unlock lock ;;
        5) lock_unlock unlock ;;
        6) edit_user ;;
        7) list_accounts ;;
        8) generate_config ;;
        9) protocol_manager ;;
        10) dtproxy_menu ;;
        11) traffic_monitor ;;
        12) block_torrent ;;
        13) cloudflare_menu ;;
        14) ssh_banner ;;
        15) auto_reboot ;;
        16) backup_accounts ;;
        17) restore_accounts ;;
        18) cleanup_expired ;;
        99) uninstall ;;
        0) echo "Bye!"; exit 0 ;;
        *) echo -e "${R}Invalid choice.${N}"; sleep 1 ;;
    esac
done
