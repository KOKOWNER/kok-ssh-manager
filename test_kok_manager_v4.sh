#!/bin/bash
# KOK SSH Manager v4 - stub test suite (no root, no network, no real users).
# Tests the v4 rewrite with stubbed system commands.
# Run: bash test_kok_manager_v4.sh
set -u
cd "$(dirname "$0")"

TDIR="$(mktemp -d)"
# The function extraction below sources kok-menu.sh's header, which touches
# /etc/kok-manager/users.db with the compiled-in defaults (same as v3).
# Remember whether it existed, so the trap only removes what the test made.
ETC_KOK_PREEXIST=0
[ -d /etc/kok-manager ] && ETC_KOK_PREEXIST=1
trap 'rm -rf "$TDIR"; if [ "$ETC_KOK_PREEXIST" = "0" ]; then rm -f /etc/kok-manager/users.db /etc/kok-manager/users.db.lock /etc/kok-manager/bw.state.lock; rmdir /etc/kok-manager 2>/dev/null; fi' EXIT
PASS=0; FAIL=0
ok()    { PASS=$((PASS+1)); echo "PASS: $1"; }
notok() { FAIL=$((FAIL+1)); echo "FAIL: $1"; }

# ---------- stub system commands ----------
STUBBIN="$TDIR/stubbin"; mkdir -p "$STUBBIN"
export STUB_USERS="$TDIR/stubusers" STUB_CALLS="$TDIR/calls.log"
export STUB_IPTABLES="$TDIR/iptables.state" STUB_SS53="$TDIR/ss53"
export STUB_SS22="$TDIR/ss22" STUB_SS8787="$TDIR/ss8787" STUB_SS53OFF="$TDIR/ss53off"
export STUB_SSXUIOFF="$TDIR/ssxuioff" STUB_SSUDP="$TDIR/ssudp" STUB_DTPORT=""
export STUB_ACTIVE="$TDIR/svc_active" STUB_ENABLED="$TDIR/svc_enabled" STUB_UNITS="$TDIR/svc_units" STUB_RESTART_FAIL="$TDIR/svc_restart_fail"
export STUB_PGREP_PIDS="$TDIR/pgrep_pids"
export STUB_WHO="$TDIR/who.txt" STUB_IP_ROUTE=""
: > "$STUB_USERS"; : > "$STUB_CALLS"; : > "$STUB_IPTABLES"
: > "$STUB_ACTIVE"; : > "$STUB_ENABLED"; : > "$STUB_UNITS"; : > "$STUB_RESTART_FAIL"
: > "$STUB_PGREP_PIDS"

cat > "$STUBBIN/id" <<'EOF'
#!/bin/bash
# stub id: users listed in $STUB_USERS "exist"; uid 5000 for them, 1000 for self
if [ "${1:-}" = "-u" ] && [ -z "${2:-}" ]; then echo 1000; exit 0; fi
if [ "${1:-}" = "-u" ]; then
  grep -qx "$2" "$STUB_USERS" 2>/dev/null && { echo 5000; exit 0; } || exit 1
fi
grep -qx "${1:-}" "$STUB_USERS" 2>/dev/null
EOF
cat > "$STUBBIN/useradd" <<'EOF'
#!/bin/bash
# stub useradd: last arg is the username
u="${@: -1}"
grep -qx "$u" "$STUB_USERS" 2>/dev/null || echo "$u" >> "$STUB_USERS"
echo "useradd $*" >> "$STUB_CALLS"
exit 0
EOF
cat > "$STUBBIN/userdel" <<'EOF'
#!/bin/bash
u="${@: -1}"
grep -vx "$u" "$STUB_USERS" 2>/dev/null > "$STUB_USERS.tmp" && mv "$STUB_USERS.tmp" "$STUB_USERS"
echo "userdel $*" >> "$STUB_CALLS"
exit 0
EOF
cat > "$STUBBIN/chpasswd" <<'EOF'
#!/bin/bash
while IFS= read -r l; do echo "chpasswd: $l" >> "$STUB_CALLS"; done
exit 0
EOF
cat > "$STUBBIN/chage" <<'EOF'
#!/bin/bash
echo "chage $*" >> "$STUB_CALLS"
exit 0
EOF
cat > "$STUBBIN/passwd" <<'EOF'
#!/bin/bash
echo "passwd $*" >> "$STUB_CALLS"
if [ "${1:-}" = "-S" ]; then echo "$2 P 01/01/2026 0 99999 7 -1"; fi
exit 0
EOF
cat > "$STUBBIN/pkill" <<'EOF'
#!/bin/bash
echo "pkill $*" >> "$STUB_CALLS"
exit 0
EOF
cat > "$STUBBIN/usermod" <<'EOF'
#!/bin/bash
echo "usermod $*" >> "$STUB_CALLS"
exit 0
EOF
cat > "$STUBBIN/pgrep" <<'EOF'
#!/bin/bash
# stub pgrep: $STUB_PGREP_PIDS holds "user pid1 pid2 ..." lines
u=""
prev=""
for a in "$@"; do [ "$prev" = "-u" ] && u="$a"; prev="$a"; done
n="$(awk -v u="$u" '$1==u{for(i=2;i<=NF;i++) print $i}' "$STUB_PGREP_PIDS" 2>/dev/null)"
[ -n "$n" ] && { printf '%s\n' "$n"; exit 0; }
exit 1
EOF
cat > "$STUBBIN/kill" <<'EOF'
#!/bin/bash
echo "kill $*" >> "$STUB_CALLS"
exit 0
EOF
cat > "$STUBBIN/iptables" <<'EOF'
#!/bin/bash
# stub iptables: state file holds one rule per line (args joined, minus the verb)
touch "$STUB_IPTABLES"
op="$1"; shift
rule="$*"
case "$op" in
  -C) grep -qxF -- "$rule" "$STUB_IPTABLES" ;;
  -A) grep -qxF -- "$rule" "$STUB_IPTABLES" || echo "$rule" >> "$STUB_IPTABLES"; exit 0 ;;
  -D) grep -vxF -- "$rule" "$STUB_IPTABLES" > "$STUB_IPTABLES.tmp" && mv "$STUB_IPTABLES.tmp" "$STUB_IPTABLES"; exit 0 ;;
  -L) while IFS= read -r r; do echo "    0    0 ACCEPT     all  --  *      *       0.0.0.0/0            0.0.0.0/0            /* $r */"; done < "$STUB_IPTABLES"; exit 0 ;;
  *) exit 0 ;;
esac
EOF
cp "$STUBBIN/iptables" "$STUBBIN/ip6tables"
cat > "$STUBBIN/systemctl" <<'EOF'
#!/bin/bash
# stub systemctl: enabled/active state in $STUB_ENABLED / $STUB_ACTIVE
cmd="$1"; shift
case "$cmd" in
  is-active)
    u="${@: -1}"; grep -qx "$u" "$STUB_ACTIVE" 2>/dev/null ;;
  is-enabled)
    u="${@: -1}"; grep -qx "$u" "$STUB_ENABLED" 2>/dev/null ;;
  list-unit-files)
    while IFS= read -r u; do
      if grep -qx "$u" "$STUB_ENABLED" 2>/dev/null; then echo "$u enabled"; else echo "$u disabled"; fi
    done < "$STUB_UNITS"; exit 0 ;;
  enable)
    # real `enable --now` also starts the unit; honour that (skip on restart-fail)
    now=0; for u in "$@"; do [ "$u" = "--now" ] && now=1; done
    for u in "$@"; do
      [ "$u" = "--now" ] && continue
      grep -qx "$u" "$STUB_ENABLED" 2>/dev/null || echo "$u" >> "$STUB_ENABLED"
      if [ "$now" = "1" ]; then grep -qx "$u" "$STUB_RESTART_FAIL" 2>/dev/null || { grep -qx "$u" "$STUB_ACTIVE" 2>/dev/null || echo "$u" >> "$STUB_ACTIVE"; }; fi
    done; exit 0 ;;
  disable)
    for u in "$@"; do [ "$u" = "--now" ] && continue; grep -vx "$u" "$STUB_ENABLED" 2>/dev/null > "$STUB_ENABLED.tmp" && mv "$STUB_ENABLED.tmp" "$STUB_ENABLED"; done; exit 0 ;;
  restart|start)
    for u in "$@"; do [ "$u" = "--now" ] && continue; grep -qx "$u" "$STUB_RESTART_FAIL" 2>/dev/null && continue; grep -qx "$u" "$STUB_ACTIVE" 2>/dev/null || echo "$u" >> "$STUB_ACTIVE"; done
    echo "systemctl $cmd $*" >> "$STUB_CALLS"; exit 0 ;;
  stop)
    for u in "$@"; do [ "$u" = "--now" ] && continue; grep -vx "$u" "$STUB_ACTIVE" 2>/dev/null > "$STUB_ACTIVE.tmp" && mv "$STUB_ACTIVE.tmp" "$STUB_ACTIVE"; done; exit 0 ;;
  daemon-reload) echo "systemctl daemon-reload" >> "$STUB_CALLS"; exit 0 ;;
  *) echo "systemctl $cmd $*" >> "$STUB_CALLS"; exit 0 ;;
esac
EOF
cat > "$STUBBIN/ss" <<'EOF'
#!/bin/bash
# stub ss: REALISTIC layout - real ss output has NO Netid column
# (State Recv-Q Send-Q Local Peer), so data lines start with the state.
# if $STUB_SS53 exists, pretend UDP :53 is held by another process
if [ -f "$STUB_SS53" ]; then echo "UNCONN 0 0 127.0.0.1:53 0.0.0.0:*"; fi
# if falconproxy is (stub-)active, pretend it holds TCP :80
if grep -qx "falconproxy.service" "$STUB_ACTIVE" 2>/dev/null; then echo "LISTEN 0 4096 *:80 *:* users:((\"falconproxy\",pid=123,fd=3))"; fi
# if dnstt is (stub-)active, pretend it listens on UDP :53 (unless suppressed:
# STUB_SS53OFF simulates a crash loop - active but nothing listening)
if grep -qx "dnstt.service" "$STUB_ACTIVE" 2>/dev/null && [ ! -f "$STUB_SS53OFF" ]; then echo "UNCONN 0 0 *:53 *:* users:((\"dnstt-server\",pid=456,fd=3))"; fi
# SSH (22) / V2Ray (8787) listeners, controlled by flag files
if [ -f "$STUB_SS22" ]; then echo "LISTEN 0 4096 *:22 *:* users:((\"sshd\",pid=111,fd=3))"; fi
if [ -f "$STUB_SS8787" ]; then echo "LISTEN 0 4096 *:8787 *:* users:((\"xray\",pid=222,fd=3))"; fi
# x-ui panel listener, when the x-ui process is (stub-)active (unless suppressed)
if grep -qx "x-ui" "$STUB_ACTIVE" 2>/dev/null && [ ! -f "$STUB_SSXUIOFF" ]; then echo "LISTEN 0 4096 *:2053 *:* users:((\"x-ui\",pid=999,fd=3))"; fi
# DT Proxy listener on its configured port, when active
if grep -qx "kok-dtproxy.service" "$STUB_ACTIVE" 2>/dev/null && [ -n "${STUB_DTPORT:-}" ]; then echo "UNCONN 0 0 *:$STUB_DTPORT *:* users:((\"dnstt-server\",pid=789,fd=3))"; fi
# arbitrary extra ss lines from a test (one per line)
if [ -s "$STUB_SSUDP" ]; then cat "$STUB_SSUDP"; fi
exit 0
EOF
cat > "$STUBBIN/who" <<'EOF'
#!/bin/bash
# stub who: print $STUB_WHO if it names an existing file, else nothing
[ -n "${STUB_WHO:-}" ] && [ -f "$STUB_WHO" ] && cat "$STUB_WHO"
exit 0
EOF
cat > "$STUBBIN/ip" <<'EOF'
#!/bin/bash
# stub ip: if $STUB_IP_ROUTE is set, answer `ip route` with it; else real ip
if [ "${1:-}" = "route" ] && [ -n "${STUB_IP_ROUTE:-}" ]; then printf '%s\n' "$STUB_IP_ROUTE"; exit 0; fi
exec /usr/sbin/ip "$@"
EOF
cat > "$STUBBIN/curl" <<'EOF'
#!/bin/bash
# stub curl: logs calls; -o <file> writes a fake installer that logs its run
# and simulates the upstream installer's observable effects (zi.sh/ziun.sh).
# Plain https://ifconfig.me prints a fixed IP (pub_ip).
echo "curl $*" >> "$STUB_CALLS"
out=""; url=""; prev=""
for a in "$@"; do
  [ "$prev" = "-o" ] && out="$a"
  case "$a" in http*) url="$a" ;; esac
  prev="$a"
done
if [ -n "$out" ]; then
  {
    echo '#!/bin/bash'
    echo "echo \"fake-installer-ran url=$url args: \$*\" >> \"\$STUB_CALLS\""
    case "$url" in
      *udp-zivpn/main/zi.sh*)
        echo 'mkdir -p /etc/zivpn'
        echo 'printf "%s\n" "{\"listen\": \":5667\", \"auth\": {\"mode\": \"passwords\", \"config\": [\"zi\"]}}" > /etc/zivpn/config.json'
        echo 'grep -qx "zivpn.service" "$STUB_ACTIVE" 2>/dev/null || echo "zivpn.service" >> "$STUB_ACTIVE"'
        ;;
      *udp-zivpn/main/uninstall.sh*)
        echo 'rm -rf /etc/zivpn'
        echo 'grep -vx "zivpn.service" "$STUB_ACTIVE" 2>/dev/null > "$STUB_ACTIVE.tmp" && mv "$STUB_ACTIVE.tmp" "$STUB_ACTIVE"'
        echo 'grep -vx "zivpn.service" "$STUB_ENABLED" 2>/dev/null > "$STUB_ENABLED.tmp" && mv "$STUB_ENABLED.tmp" "$STUB_ENABLED"'
        ;;
    esac
  } > "$out"
fi
case "$url" in
  *ifconfig.me*) echo "203.0.113.7" ;;
esac
exit 0
EOF
cat > "$STUBBIN/uname" <<'EOF'
#!/bin/bash
# stub uname: STUB_UNAME_M overrides `uname -m` for arch-guard tests
if [ "${1:-}" = "-m" ] && [ -n "${STUB_UNAME_M:-}" ]; then echo "$STUB_UNAME_M"; exit 0; fi
exec /usr/bin/uname "$@"
EOF
chmod +x "$STUBBIN"/*
export PATH="$STUBBIN:$PATH"

# ---------- extract the functions (everything before the main menu) ----------
MAIN_LINE="$(grep -n '^# ---------- 14\. Main menu ----------' kok-menu.sh | cut -d: -f1)"
sed -n "1,$((MAIN_LINE-1))p" kok-menu.sh > "$TDIR/kok-functions.sh"
# shellcheck disable=SC1090
source "$TDIR/kok-functions.sh" 2>/dev/null
# point all state at the temp dir (functions read these variables dynamically)
CONF_DIR="$TDIR/conf"; DB="$CONF_DIR/users.db"; BW_STATE="$CONF_DIR/bw.state"; BW_LOCKED="$CONF_DIR/bw.locked"
BANNER_FILE="$CONF_DIR/banner.txt"; BANNER_LIVE_MARKER="$CONF_DIR/banner.live"
DB_LOCK="$CONF_DIR/users.db.lock"; BW_LOCK="$CONF_DIR/bw.state.lock"
DNSTT_DIR="$CONF_DIR/dnstt"; DTP_DIR="$CONF_DIR/dtproxy"
LOG_FILE="$TDIR/kok-manager.log"
mkdir -p "$CONF_DIR"; touch "$DB"; chmod 600 "$DB"

# ---------- T1: reregister_account (orphan -> managed) ----------
printf 'alice\n' > "$STUB_USERS"
printf 'bob\n' >> "$STUB_USERS"
printf 'bob|bobpass|1700000000|1900000000|1|premium|0\n' > "$DB"
printf '\n30\n1\n0\n' | reregister_account alice > "$TDIR/t1.out" 2> "$TDIR/t1.err"
if grep -q '^alice|' "$DB" && grep -q 'chpasswd: alice:' "$STUB_CALLS" && grep -q '^chage ' "$STUB_CALLS" \
   && [ ! -s "$TDIR/t1.out" ] && grep -q 'RE-REGISTER user=alice' "$LOG_FILE"; then
  ok "T1 reregister_account: orphan alice re-registered, stdout clean, logged"
else
  notok "T1 reregister_account (DB: $(grep -c . "$DB" 2>/dev/null), out: $(cat "$TDIR/t1.out" 2>/dev/null), err: $(head -3 "$TDIR/t1.err" 2>/dev/null))"
fi

# ---------- T2: pick_user orphan flow ----------
printf 'carol\n' >> "$STUB_USERS"
printf 'carol\ny\n\n30\n1\n0\n' | pick_user > "$TDIR/t2.out" 2> "$TDIR/t2.err"
if [ "$(cat "$TDIR/t2.out")" = "carol" ] && grep -q '^carol|' "$DB"; then
  ok "T2 pick_user: typed orphan carol re-registered and returned"
else
  notok "T2 pick_user (out: '$(cat "$TDIR/t2.out")', DB has carol: $(grep -c '^carol|' "$DB"))"
fi

# ---------- T3: pick_user managed user (no re-register prompt) ----------
printf 'bob\n' | pick_user > "$TDIR/t3.out" 2> "$TDIR/t3.err"
if [ "$(cat "$TDIR/t3.out")" = "bob" ] && ! grep -q 'Re-register' "$TDIR/t3.err"; then
  ok "T3 pick_user: managed bob returned without re-register prompt"
else
  notok "T3 pick_user (out: '$(cat "$TDIR/t3.out")')"
fi

# ---------- T4: create_account orphan path ----------
printf 'dave\n' >> "$STUB_USERS"
printf 'dave\ny\n\n30\n2\n5\nn\n\n' | create_account > "$TDIR/t4.out" 2> "$TDIR/t4.err"
if grep -q '^dave|[^|]*|[^|]*|[^|]*|2|premium|5$' "$DB"; then
  ok "T4 create_account: orphan dave re-registered (limit 2, bw 5GB)"
else
  notok "T4 create_account (dave line: $(grep '^dave|' "$DB" 2>/dev/null || echo MISSING))"
fi

# ---------- T5: locking - concurrent db_add vs expire-style rewrite ----------
cat > "$TDIR/worker.sh" <<'WEOF'
#!/bin/bash
export PATH="$STUBBIN:$PATH"
source "$TEST_FUNCS" 2>/dev/null
CONF_DIR="$TEST_CONF"; DB="$CONF_DIR/users.db"; BW_STATE="$CONF_DIR/bw.state"; BW_LOCKED="$CONF_DIR/bw.locked"
DB_LOCK="$CONF_DIR/users.db.lock"; BW_LOCK="$CONF_DIR/bw.state.lock"
LOG_FILE="$TEST_CONF/w.log"
mode="$1"; n="$2"
if [ "$mode" = add ]; then
  for i in $(seq 1 "$n"); do db_add "wA$i" "p$i" "1700000000" "1900000000" "1" "premium" "0" || echo "add failed $i" >> "$TEST_CONF/worker.log"; done
elif [ "$mode" = rewrite-locked ]; then
  for i in $(seq 1 "$n"); do
    lock_acquire "$DB_LOCK" 9 x || continue
    cp "$DB" "$DB.tmpR" 2>/dev/null; sleep 0.01; mv "$DB.tmpR" "$DB" 2>/dev/null
    lock_release 9
  done
else # rewrite-unlocked: the old, buggy expire behaviour (control)
  for i in $(seq 1 "$n"); do
    cp "$DB" "$DB.tmpR" 2>/dev/null; sleep 0.01; mv "$DB.tmpR" "$DB" 2>/dev/null
  done
fi
WEOF
chmod +x "$TDIR/worker.sh"
export TEST_FUNCS="$TDIR/kok-functions.sh" TEST_CONF="$TDIR/conf5" STUBBIN="$STUBBIN"
mkdir -p "$TEST_CONF"
run_lock_test() {
  local rewrite_mode="$1" expect="$2" label="$3" want_loss="${4:-0}"
  : > "$TEST_CONF/users.db"
  for i in 1 2 3 4 5; do printf 'seed%s|p|1700000000|1900000000|1|premium|0\n' "$i" >> "$TEST_CONF/users.db"; done
  rm -f "$TEST_CONF/users.db.lock"
  "$TDIR/worker.sh" add 40 & local p1=$!
  "$TDIR/worker.sh" "$rewrite_mode" 40 & local p2=$!
  wait $p1 $p2
  local count; count="$(grep -c . "$TEST_CONF/users.db")"
  if [ "$want_loss" = "1" ]; then
    # control: the unlocked rewrite MUST lose lines (proves the race is real
    # and the test can see it); the locked run below must lose none
    if [ "$count" -lt "$expect" ] && ! grep -q '^wA40|' "$TEST_CONF/users.db"; then
      ok "T5 $label: $count lines (expected $expect) - race reproduced, lines lost as expected"
    else
      notok "T5 $label: $count lines (expected loss below $expect, wA40 present: $(grep -c '^wA40|' "$TEST_CONF/users.db"))"
    fi
  elif [ "$count" -eq "$expect" ] && grep -q '^wA40|' "$TEST_CONF/users.db"; then
    ok "T5 $label: $count lines (expected $expect), wA40 present"
  else
    notok "T5 $label: $count lines (expected $expect), wA40 present: $(grep -c '^wA40|' "$TEST_CONF/users.db")"
  fi
}
run_lock_test rewrite-unlocked 45 "control (unlocked rewrite - must lose lines)" 1
run_lock_test rewrite-locked 45 "locked rewrite - no lost lines"

# ---------- T6: watchdog (stubbed systemctl/iptables) ----------
WCONF="$TDIR/wconf"; mkdir -p "$WCONF/dnstt"
printf 'tun.example.com' > "$WCONF/dnstt/domain.txt"
touch "$WCONF/torrent_block"
WSYS="$TDIR/systemd"; mkdir -p "$WSYS"
for u in dnstt.service nginx.service x-ui.service sshd.service; do touch "$WSYS/$u"; echo "$u" >> "$STUB_UNITS"; done
printf 'dnstt.service\nnginx.service\nx-ui.service\nsshd.service\n' > "$STUB_ENABLED"
printf 'nginx.service\nx-ui.service\nsshd.service\n' > "$STUB_ACTIVE"
: > "$STUB_CALLS"; : > "$STUB_IPTABLES"
KOK_CONF_DIR="$WCONF" KOK_LOG_FILE="$TDIR/w.log" KOK_SYSTEMD_DIR="$WSYS" bash kok-watchdog.sh --ensure-only
# expected: sshd + x-ui drop-ins (units exist); stunnel4 + nginx skipped
# (no KOK config for them); dnstt skipped (its own unit already restarts)
if [ -f "$WSYS/sshd.service.d/10-kok-restart.conf" ] && [ -f "$WSYS/x-ui.service.d/10-kok-restart.conf" ] \
   && grep -q 'Restart=always' "$WSYS/sshd.service.d/10-kok-restart.conf" \
   && grep -q 'Restart=always' "$WSYS/x-ui.service.d/10-kok-restart.conf" \
   && [ ! -f "$WSYS/stunnel4.service.d/10-kok-restart.conf" ] \
   && [ ! -f "$WSYS/nginx.service.d/10-kok-restart.conf" ] \
   && [ ! -f "$WSYS/dnstt.service.d/10-kok-restart.conf" ] \
   && [ ! -f "$WSYS/.d/10-kok-restart.conf" ] \
   && ! grep -q 'restart dnstt' "$STUB_CALLS"; then
  ok "T6a watchdog --ensure-only: sshd+x-ui drop-ins created, others correctly skipped, no restarts"
else
  notok "T6a watchdog --ensure-only (drop-ins: $(find "$WSYS" -name '10-kok-restart.conf' | tr '\n' ' '), calls: $(cat "$STUB_CALLS" 2>/dev/null))"
fi
KOK_CONF_DIR="$WCONF" KOK_LOG_FILE="$TDIR/w.log" KOK_SYSTEMD_DIR="$WSYS" bash kok-watchdog.sh
if grep -q 'systemctl restart dnstt.service' "$STUB_CALLS" \
   && grep -q 'BitTorrent' "$STUB_IPTABLES" && grep -q 'torrent rules re-applied' "$TDIR/w.log"; then
  ok "T6b watchdog full run: dead dnstt restarted, torrent rules re-applied"
else
  notok "T6b watchdog full run (calls: $(cat "$STUB_CALLS" 2>/dev/null | tr '\n' ';'), iptables rules: $(grep -c . "$STUB_IPTABLES"), log: $(cat "$TDIR/w.log" 2>/dev/null | tr '\n' ';'))"
fi
# T6c: DNSTT port-53 hint (restart must FAIL so dnstt stays down)
: > "$STUB_CALLS"; touch "$STUB_SS53"
printf 'dnstt.service\n' > "$STUB_RESTART_FAIL"
printf 'dnstt.service\nnginx.service\nx-ui.service\nsshd.service\n' > "$STUB_ENABLED"
printf 'nginx.service\nx-ui.service\nsshd.service\n' > "$STUB_ACTIVE"
: > "$TDIR/w.log"
KOK_CONF_DIR="$WCONF" KOK_LOG_FILE="$TDIR/w.log" KOK_SYSTEMD_DIR="$WSYS" bash kok-watchdog.sh
if grep -q 'UDP :53 is held' "$TDIR/w.log"; then
  ok "T6c watchdog: DNSTT-down + port 53 held hint logged"
else
  notok "T6c watchdog port-53 hint (log: $(cat "$TDIR/w.log" 2>/dev/null | tr '\n' ';'))"
fi
rm -f "$STUB_SS53"
: > "$STUB_RESTART_FAIL"

# ---------- T7: wsproxy.go structural checks (no Go toolchain in sandbox) ----------
if grep -q 'const maxFrameSize = 1 << 20' wsproxy.go \
   && grep -q 'if length > maxFrameSize {' wsproxy.go \
   && grep -q 'SetReadDeadline(time.Now().Add(idleTimeout))' wsproxy.go \
   && grep -q 'SetWriteDeadline(time.Now().Add(30 \* time.Second))' wsproxy.go \
   && grep -q 'const idleTimeout = 10 \* time.Minute' wsproxy.go \
   && grep -q 'SetReadDeadline(time.Now().Add(30 \* time.Second))' wsproxy.go; then
  ok "T7 wsproxy.go: frame cap + read/write deadlines present"
else
  notok "T7 wsproxy.go structural checks"
fi

# ---------- T8: dnstt_choose_key ----------
mkdir -p "$DNSTT_DIR"
printf '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef' > "$DNSTT_DIR/server.key"
got="$(dnstt_choose_key 2>/dev/null)"
if [ "$got" = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" ]; then
  ok "T8a dnstt_choose_key: reuses the existing DNSTT key"
else
  notok "T8a dnstt_choose_key reuse (got: '$got')"
fi
rm -f "$DNSTT_DIR/server.key"
# fake dnstt-server binary implementing -gen-key; dnstt_ensure_binary stubbed to OK
cat > "$TDIR/fake-dnstt" <<'FEOF'
#!/bin/bash
while [ $# -gt 0 ]; do
  case "$1" in
    -privkey-file) priv="$2"; shift 2 ;;
    -pubkey-file) pub="$2"; shift 2 ;;
    *) shift ;;
  esac
done
printf 'a%.0s' {1..64} > "$priv"
printf 'b%.0s' {1..64} > "$pub"
exit 0
FEOF
chmod +x "$TDIR/fake-dnstt"
dnstt_ensure_binary() { return 0; }
DNSTT_BIN="$TDIR/fake-dnstt"
printf 'y\n' | dnstt_choose_key > "$TDIR/t8b.out" 2> "$TDIR/t8b.err"
if [ "$(cat "$TDIR/t8b.out")" = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ]; then
  ok "T8b dnstt_choose_key: generates a fresh key when none exists (stdout is the key only)"
else
  notok "T8b dnstt_choose_key generate (out: '$(cat "$TDIR/t8b.out")', err: '$(cat "$TDIR/t8b.err")')"
fi
if printf 'n\n' | dnstt_choose_key > "$TDIR/t8c.out" 2>/dev/null; then
  notok "T8c dnstt_choose_key decline should fail"
else
  [ ! -s "$TDIR/t8c.out" ] && ok "T8c dnstt_choose_key: declining prints nothing, exits non-zero" || notok "T8c dnstt_choose_key decline (out not empty)"
fi

# ---------- T9: verify_sha256 / verify_elf ----------
printf 'hello' > "$TDIR/hello.txt"
if verify_sha256 "$TDIR/hello.txt" "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824" \
   && ! verify_sha256 "$TDIR/hello.txt" "0000000000000000000000000000000000000000000000000000000000000000" \
   && [ ! -f "$TDIR/hello.txt" ] && verify_elf /bin/true && ! verify_elf "$TDIR/kok-functions.sh"; then
  ok "T9 verify_sha256 (accept good / reject bad + delete) and verify_elf (ELF ok, text rejected)"
else
  notok "T9 verify_sha256 / verify_elf"
fi

# ---------- T10: restore_accounts orphan flow ----------
BK="$TDIR/bk"; mkdir -p "$BK/etc/kok-manager"
printf 'eve|evepass|1700000000|1900000000|1|premium|0\nfrank|frankpass|1700000000|1900000000|1|premium|0\n' > "$BK/etc/kok-manager/users.db"
tar -czf "$TDIR/backup.tar.gz" -C "$BK" etc/kok-manager/users.db
printf 'frank\n' >> "$STUB_USERS"
: > "$STUB_CALLS"
printf '%s\ny\n\n' "$TDIR/backup.tar.gz" | restore_accounts > "$TDIR/t10.out" 2> "$TDIR/t10.err"
if grep -q '^eve|' "$DB" && grep -q '^frank|' "$DB" && grep -q 'chpasswd: frank:' "$STUB_CALLS" \
   && grep -q 'RESTORE-REREGISTER user=frank' "$LOG_FILE"; then
  ok "T10 restore_accounts: fresh eve created, orphan frank re-registered from backup"
else
  notok "T10 restore_accounts (eve: $(grep -c '^eve|' "$DB"), frank: $(grep -c '^frank|' "$DB"), log: $(grep -c RESTORE "$LOG_FILE"))"
fi

# ---------- T11: pick_user unknown name returns empty ----------
# (pick_user prints an empty LINE; command substitution strips it, so the
# caller sees an empty string - check that, not the raw byte count)
printf 'ghostuser\n' | pick_user > "$TDIR/t11.out" 2>/dev/null
if [ -z "$(cat "$TDIR/t11.out")" ]; then
  ok "T11 pick_user: unknown name returns empty"
else
  notok "T11 pick_user unknown (out: '$(cat "$TDIR/t11.out")')"
fi

# ---------- T12: kok-expire.sh removes only expired users ----------
ECONF="$TDIR/econf"; mkdir -p "$ECONF"
sed 's|^CONF_DIR="/etc/kok-manager"|CONF_DIR="'"$ECONF"'"|' kok-expire.sh > "$TDIR/kok-expire-test.sh"
printf 'old1|p|1700000000|1000000000|1|premium|0\nlive1|p|1700000000|2999999999|1|premium|0\n' > "$ECONF/users.db"
printf 'old1\nlive1\n' > "$STUB_USERS"
: > "$STUB_CALLS"; : > "$ECONF/bw.state"; : > "$ECONF/bw.locked"
bash "$TDIR/kok-expire-test.sh"
if grep -q '^live1|' "$ECONF/users.db" && ! grep -q '^old1|' "$ECONF/users.db" \
   && grep -q 'userdel.*old1' "$STUB_CALLS" && ! grep -q 'userdel.*live1' "$STUB_CALLS"; then
  ok "T12 kok-expire.sh: expired old1 removed, live1 kept, userdel only for old1"
else
  notok "T12 kok-expire.sh (DB: $(cat "$ECONF/users.db" 2>/dev/null | tr '\n' ';'), calls: $(cat "$STUB_CALLS" 2>/dev/null | tr '\n' ';'))"
fi

# ---------- T13: kok-limit.sh multi-login kill + bandwidth lock ----------
LCONF="$TDIR/lconf"; mkdir -p "$LCONF"
sed 's|^CONF_DIR="/etc/kok-manager"|CONF_DIR="'"$LCONF"'"|' kok-limit.sh > "$TDIR/kok-limit-test.sh"
printf 'bw1|p|1700000000|2999999999|1|premium|0\nbw2|p|1700000000|2999999999|1|premium|1\n' > "$LCONF/users.db"
printf 'bw2|0|2000000000\n' > "$LCONF/bw.state"
: > "$LCONF/bw.locked"
printf 'bw1\nbw2\n' > "$STUB_USERS"
printf 'bw1 101 102 103\n' > "$STUB_PGREP_PIDS"
# NOTE: `kill` is a shell builtin, so a PATH stub cannot intercept it.
# Export a kill function instead - child bash inherits exported functions.
kill() { echo "kill $*" >> "$STUB_CALLS"; return 0; }
export -f kill
: > "$STUB_CALLS"; : > "$STUB_IPTABLES"
bash "$TDIR/kok-limit-test.sh"
unset -f kill 2>/dev/null || true
if grep -q 'kill 102' "$STUB_CALLS" && grep -q 'kill 103' "$STUB_CALLS" && ! grep -q 'kill 101' "$STUB_CALLS" \
   && grep -q 'usermod -L bw2' "$STUB_CALLS" && grep -qx 'bw2' "$LCONF/bw.locked" \
   && grep -q '^bw2|0|2000000000$' "$LCONF/bw.state"; then
  ok "T13 kok-limit.sh: newest 2 of bw1's 3 sessions killed, over-quota bw2 locked (bw.state kept)"
else
  notok "T13 kok-limit.sh (calls: $(cat "$STUB_CALLS" 2>/dev/null | tr '\n' ';'), bw.locked: $(cat "$LCONF/bw.locked" 2>/dev/null), bw.state: $(cat "$LCONF/bw.state" 2>/dev/null | tr '\n' ';'))"
fi

# ---------- T14: db_get / db_remove exact-field match (v4 fix) ----------
printf 'alice|alicepass|1700000000|1900000000|1|premium|0\nmalice|malicepass|1700000000|1900000000|1|premium|0\n' > "$DB"
if [ "$(db_get alice)" = "alice|alicepass|1700000000|1900000000|1|premium|0" ] \
   && [ "$(db_get malice | cut -d'|' -f1)" = "malice" ]; then
  db_remove alice
  if ! grep -q '^alice|' "$DB" && grep -q '^malice|' "$DB"; then
    ok "T14 db_get/db_remove: exact-field match (alice removed, malice untouched)"
  else
    notok "T14 db_remove (DB after: $(cat "$DB" | tr '\n' ';'))"
  fi
else
  notok "T14 db_get exact match (alice: '$(db_get alice)')"
fi

# ---------- T15: valid_domain + confirm_yn helpers ----------
if valid_domain "tun.example.com" && valid_domain "ns1.my-domain.co.uk" \
   && ! valid_domain "not a domain" && ! valid_domain "nodot" && ! valid_domain "-bad.example.com" \
   && printf 'y\n' | confirm_yn "ok? " && ! printf 'n\n' | confirm_yn "ok? "; then
  ok "T15 valid_domain (accept good / reject bad) and confirm_yn (y yes, n no)"
else
  notok "T15 valid_domain / confirm_yn"
fi

# ---------- T21: restore_accounts restores DNSTT/DT Proxy keys ----------
BK21="$TDIR/bk21"; mkdir -p "$BK21/etc/kok-manager/dnstt" "$BK21/etc/kok-manager/dtproxy"
printf 'gina|ginapass|1700000000|1900000000|1|premium|0\nhenry|henrypass|1700000000|1900000000|1|premium|0\n' > "$BK21/etc/kok-manager/users.db"
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' > "$BK21/etc/kok-manager/dnstt/server.key"
printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' > "$BK21/etc/kok-manager/dnstt/server.pub"
printf 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc' > "$BK21/etc/kok-manager/dtproxy/server.key"
printf 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd' > "$BK21/etc/kok-manager/dtproxy/server.pub"
tar -czf "$TDIR/backup21.tar.gz" -C "$BK21" etc/kok-manager/users.db etc/kok-manager/dnstt etc/kok-manager/dtproxy
printf 'henry\n' >> "$STUB_USERS"
rm -rf "$DNSTT_DIR" "$DTP_DIR"
: > "$STUB_CALLS"
printf '%s\ny\ny\n\n' "$TDIR/backup21.tar.gz" | restore_accounts > "$TDIR/t21.out" 2> "$TDIR/t21.err"
if [ "$(cat "$DNSTT_DIR/server.key" 2>/dev/null)" = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ] \
   && [ "$(cat "$DNSTT_DIR/server.pub" 2>/dev/null)" = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" ] \
   && [ "$(cat "$DTP_DIR/server.key" 2>/dev/null)" = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" ] \
   && grep -q '^gina|' "$DB" && grep -q '^henry|' "$DB" \
   && grep -q 'Keys restored:DNSTT DT Proxy' "$TDIR/t21.out"; then
  ok "T21 restore_accounts: DNSTT + DT Proxy keys restored, accounts restored"
else
  notok "T21 restore keys (dnstt.key: '$(cat "$DNSTT_DIR/server.key" 2>/dev/null)', dtp.key: '$(cat "$DTP_DIR/server.key" 2>/dev/null)', out: '$(tail -3 "$TDIR/t21.out" | tr '\n' ';')')"
fi

# ---------- T22: header renders the MOTD-style gradient banner ----------
TERM=dumb header > "$TDIR/t22.out" 2> "$TDIR/t22.err"
sed 's/\x1b\[[0-9;]*m//g' "$TDIR/t22.out" > "$TDIR/t22.plain"
if grep -qF ' _  _____  _  __' "$TDIR/t22.plain" \
   && grep -qF '|  \/  | /_\ | \| | /_\ / __| __| _ \' "$TDIR/t22.plain" \
   && grep -q 'PREMIUM SSH & VPN SERVICES' "$TDIR/t22.plain" \
   && grep -q 'SYSTEM INFO' "$TDIR/t22.plain" \
   && grep -q '▌ OS' "$TDIR/t22.plain"; then
  ok "T22 header: MOTD-style gradient banner + tagline + single-column system info"
else
  notok "T22 header (plain: $(head -20 "$TDIR/t22.plain" | tr '\n' ';'))"
fi

# ---------- T23: print_main_menu colour style (default) ----------
MENU_STYLE=colour print_main_menu > "$TDIR/t23.out" 2> "$TDIR/t23.err"
sed 's/\x1b\[[0-9;]*m//g' "$TDIR/t23.out" > "$TDIR/t23.plain"
if grep -q 'Create New User' "$TDIR/t23.plain" && grep -q 'Protocol Manager' "$TDIR/t23.plain" \
   && grep -q 'DANGER ZONE' "$TDIR/t23.plain" && grep -q 'Uninstall Script' "$TDIR/t23.plain" \
   && grep -qF "$(printf '\033[38;5;51mCreate New User')" "$TDIR/t23.out" \
   && grep -qF "$(printf '\033[38;5;46mProtocol Manager')" "$TDIR/t23.out" \
   && grep -qF "$(printf '\033[38;5;208mCloudFlare Free Domain')" "$TDIR/t23.out"; then
  ok "T23 print_main_menu: Vivid 4B theme (bright cyan user, bright green VPN, orange system)"
else
  notok "T23 print_main_menu (plain: $(grep -c . "$TDIR/t23.plain") lines)"
fi

# ---------- T24: xui_install runs the alireza0 installer, no version arg ----------
# T6 left x-ui.service in the stub unit lists; clear it so the panel counts
# as not installed for this test.
sed -i '/^x-ui.service$/d' "$STUB_UNITS" "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
: > "$STUB_CALLS"
printf 'y\n\n' | xui_install > "$TDIR/t24.out" 2> "$TDIR/t24.err"
if grep -q 'curl -fsSL --max-time 120 https://x-ui.alireza0.dev/install.sh' "$STUB_CALLS" \
   && grep -q 'fake-installer-ran url=https://x-ui.alireza0.dev/install.sh args: $' "$STUB_CALLS" \
   && grep -q 'NOT 3x-ui' "$TDIR/t24.out" \
   && ! grep -q 'MHSanaei\|v3.12.0' "$TDIR/t24.out" \
   && grep -q 'XUI install attempted (alireza0 latest)' "$LOG_FILE"; then
  ok "T24 xui_install: downloads alireza0 installer, runs it with no version arg"
else
  notok "T24 xui_install (calls: $(cat "$STUB_CALLS" | tr '\n' ';'), out: $(tail -3 "$TDIR/t24.out" | tr '\n' ';'))"
fi

# ---------- T25: zivpn_install - arm64 refusal, amd64 official zi.sh ----------
rm -rf /etc/zivpn
: > "$STUB_CALLS"
export STUB_UNAME_M=aarch64
printf '\n' | zivpn_install > "$TDIR/t25a.out" 2> "$TDIR/t25a.err"
unset STUB_UNAME_M
if grep -q 'amd64 binary only' "$TDIR/t25a.out" && ! grep -q 'zi.sh' "$STUB_CALLS"; then
  ok "T25a zivpn_install: refuses on arm64, never downloads zi.sh"
else
  notok "T25a zivpn_install arm64 (out: $(tail -2 "$TDIR/t25a.out" | tr '\n' ';'), calls: $(cat "$STUB_CALLS" | tr '\n' ';'))"
fi
: > "$STUB_CALLS"
rm -rf /etc/zivpn; sed -i '/^zivpn.service$/d' "$STUB_ACTIVE" 2>/dev/null || true
printf '\n' | zivpn_install > "$TDIR/t25b.out" 2> "$TDIR/t25b.err"
if grep -q 'curl -fsSL --max-time 120 https://raw.githubusercontent.com/zahidbd2/udp-zivpn/main/zi.sh' "$STUB_CALLS" \
   && grep -q 'fake-installer-ran url=https://raw.githubusercontent.com/zahidbd2/udp-zivpn/main/zi.sh args: $' "$STUB_CALLS" \
   && grep -q 'SUCCESS: ZiVPN is active' "$TDIR/t25b.out" \
   && grep -q '203.0.113.7' "$TDIR/t25b.out" \
   && grep -q '"config": \["zi"\]' "$TDIR/t25b.out" \
   && grep -q 'ZIVPN install' "$LOG_FILE"; then
  ok "T25b zivpn_install: amd64 runs official zi.sh, service active, live details shown"
else
  notok "T25b zivpn_install amd64 (out: $(tail -5 "$TDIR/t25b.out" | tr '\n' ';'), calls: $(cat "$STUB_CALLS" | tr '\n' ';'))"
fi
rm -rf /etc/zivpn

# ---------- T26: zivpn_uninstall runs official ziun.sh, hard-stop verifies gone ----------
rm -rf /etc/zivpn; mkdir -p /etc/zivpn
printf '{"listen": ":5667"}' > /etc/zivpn/config.json
sed -i '/^zivpn.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
echo "zivpn.service" >> "$STUB_ACTIVE"; echo "zivpn.service" >> "$STUB_ENABLED"
: > "$STUB_CALLS"
printf '\n' | zivpn_uninstall > "$TDIR/t26.out" 2> "$TDIR/t26.err"
if grep -q 'curl -fsSL --max-time 120 https://raw.githubusercontent.com/zahidbd2/udp-zivpn/main/uninstall.sh' "$STUB_CALLS" \
   && grep -q 'fake-installer-ran url=https://raw.githubusercontent.com/zahidbd2/udp-zivpn/main/uninstall.sh args: $' "$STUB_CALLS" \
   && grep -q 'ZiVPN removed\.' "$TDIR/t26.out" \
   && [ ! -d /etc/zivpn ] \
   && ! grep -qx "zivpn.service" "$STUB_ACTIVE"; then
  ok "T26 zivpn_uninstall: official ziun.sh ran, hard-stop verified process gone"
else
  notok "T26 zivpn_uninstall (out: $(tail -3 "$TDIR/t26.out" | tr '\n' ';'), calls: $(cat "$STUB_CALLS" | tr '\n' ';'), active: $(cat "$STUB_ACTIVE" | tr '\n' ';'))"
fi
rm -rf /etc/zivpn

echo
echo "============================================================"
# ---------- T27: wsproxy_install defaults to v0 + port 80 (teacher's) ----------
rm -rf /etc/falconproxy /usr/local/bin/falconproxy /etc/systemd/system/falconproxy.service
sed -i '/^falconproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
: > "$STUB_CALLS"
printf '\n\n' | wsproxy_install > "$TDIR/t27.out" 2> "$TDIR/t27.err"
if [ "$(cat /etc/falconproxy/profile 2>/dev/null)" = "v0" ] \
   && [ "$(cat /etc/falconproxy/ports 2>/dev/null)" = "80" ] \
   && grep -q 'curl -fsSL --max-time 120 https://github.com/KOKOWNER/kok-ssh-manager/releases/download/tools-v1/falconproxy-linux-amd64' "$STUB_CALLS" \
   && grep -q 'SUCCESS: Websockets Proxy v0-WebSockets is installed and active' "$TDIR/t27.out" \
   && grep -q 'WSPROXY install profile=v0 ports=80' "$LOG_FILE"; then
  ok "T27 wsproxy_install: Enter/Enter defaults to v0 profile + port 80 (teacher's)"
else
  notok "T27 wsproxy_install defaults (profile: $(cat /etc/falconproxy/profile 2>/dev/null), ports: $(cat /etc/falconproxy/ports 2>/dev/null), out: $(tail -3 "$TDIR/t27.out" | tr '\n' ';'))"
fi
rm -rf /etc/falconproxy /usr/local/bin/falconproxy /etc/systemd/system/falconproxy.service
sed -i '/^falconproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T28: banner_update_live writes the exact 3-line live banner ----------
# managed users alice+bob already in $DB (T1); mallory is in `who` but NOT
# managed, so she must be filtered out of the online list.
printf 'alice|alicepass|1700000000|1900000000|1|premium|0\nbob|bobpass|1700000000|1900000000|1|premium|0\n' >> "$DB"
printf 'alice pts/0 2026-12-09 09:00 (192.168.1.1)\nbob pts/1 2026-12-09 09:01 (192.168.1.2)\nmallory pts/2 2026-12-09 09:02 (192.168.1.3)\n' > "$STUB_WHO"
iface28="$(ip route 2>/dev/null | awk '/^default/{print $5; exit}')"
rx028="$(cat "/sys/class/net/$iface28/statistics/rx_bytes")"
tx028="$(cat "/sys/class/net/$iface28/statistics/tx_bytes")"
banner_update_live
rxe28="$(awk -v r="$rx028" 'BEGIN{printf "%.2f", r/1073741824}')"
txe28="$(awk -v t="$tx028" 'BEGIN{printf "%.2f", t/1073741824}')"
tote28="$(awk -v r="$rx028" -v t="$tx028" 'BEGIN{printf "%.2f", (r+t)/1073741824}')"
l1_28="$(sed -n 1p "$BANNER_FILE")"; l2_28="$(sed -n 2p "$BANNER_FILE")"; l3_28="$(sed -n 3p "$BANNER_FILE")"
rxg28="$(printf '%s' "$l2_28" | sed -n 's/^Traffic: RX \([0-9.]*\) GB | TX \([0-9.]*\) GB | Total \([0-9.]*\) GB$/\1/p')"
txg28="$(printf '%s' "$l2_28" | sed -n 's/^Traffic: RX \([0-9.]*\) GB | TX \([0-9.]*\) GB | Total \([0-9.]*\) GB$/\2/p')"
totg28="$(printf '%s' "$l2_28" | sed -n 's/^Traffic: RX \([0-9.]*\) GB | TX \([0-9.]*\) GB | Total \([0-9.]*\) GB$/\3/p')"
# counters only grow: banner values must be >= the before-reads (allow +0.01 GB)
if [ "$l1_28" = "KOK CHANNEL" ] \
   && [ "$l3_28" = "Online users: 2 (alice, bob)" ] \
   && [ "$(wc -l < "$BANNER_FILE")" = "3" ] \
   && [ -n "$rxg28" ] && [ -n "$txg28" ] && [ -n "$totg28" ] \
   && awk -v rx="$rxg28" -v e="$rxe28" -v tx="$txg28" -v te="$txe28" -v tot="$totg28" -v toe="$tote28" \
        'BEGIN{exit !(rx+0>=e+0 && rx+0<=e+0.01 && tx+0>=te+0 && tx+0<=te+0.01 && tot+0>=toe+0 && tot+0<=toe+0.01)}'; then
  ok "T28 banner_update_live: KOK CHANNEL + Traffic RX/TX/Total + Online users: 2 (alice, bob), mallory filtered"
else
  notok "T28 banner_update_live (banner: $(tr '\n' ';' < "$BANNER_FILE"), expected RX>=$rxe28 TX>=$txe28 Total>=$tote28)"
fi

# ---------- T28b: banner_update_live with no readable stats -> Traffic: n/a ----------
export STUB_IP_ROUTE="default via 10.0.0.1 dev fake0"
banner_update_live
if [ "$(sed -n 1p "$BANNER_FILE")" = "KOK CHANNEL" ] \
   && [ "$(sed -n 2p "$BANNER_FILE")" = "Traffic: n/a" ] \
   && [ "$(sed -n 3p "$BANNER_FILE")" = "Online users: 2 (alice, bob)" ]; then
  ok "T28b banner_update_live: unreadable iface stats -> Traffic: n/a, other lines intact"
else
  notok "T28b banner_update_live n/a (banner: $(tr '\n' ';' < "$BANNER_FILE"))"
fi
export STUB_IP_ROUTE=""

# ---------- T29: ssh_banner option [3] enables the live banner + sets Banner directive ----------
# Option [3] edits the real /etc/ssh/sshd_config: back it up first, restore after.
sshd29_pre=0; [ -f /etc/ssh/sshd_config ] && { sshd29_pre=1; cp /etc/ssh/sshd_config "$TDIR/sshd_config.bak"; }
[ -f /etc/ssh/sshd_config.kokbak ] && cp /etc/ssh/sshd_config.kokbak "$TDIR/sshd_config.kokbak.bak"
rm -f /etc/cron.d/kok-livebanner "$CONF_DIR/banner.live"
: > "$STUB_CALLS"
printf '3\n\n' | ssh_banner > "$TDIR/t29.out" 2> "$TDIR/t29.err"
if [ -f /etc/cron.d/kok-livebanner ] \
   && grep -qxF '* * * * * root /usr/local/kok-manager/kok-menu.sh --update-banner >/dev/null 2>&1' /etc/cron.d/kok-livebanner \
   && [ -f "$CONF_DIR/banner.live" ] \
   && [ "$(sed -n 1p "$BANNER_FILE")" = "KOK CHANNEL" ] \
   && [ "$(sed -n 3p "$BANNER_FILE")" = "Online users: 2 (alice, bob)" ] \
   && grep -q 'Live banner ON' "$TDIR/t29.out" \
   && grep -q 'BANNER live on' "$LOG_FILE" \
   && grep -qE "^Banner $BANNER_FILE$" /etc/ssh/sshd_config; then
  ok "T29 ssh_banner [3]: cron + marker installed, banner generated, Banner directive set"
else
  notok "T29 ssh_banner [3] (cron: $([ -f /etc/cron.d/kok-livebanner ] && echo yes || echo no), marker: $([ -f "$CONF_DIR/banner.live" ] && echo yes || echo no), banner-line: $(grep -cE "^Banner $BANNER_FILE$" /etc/ssh/sshd_config 2>/dev/null), out: $(tail -3 "$TDIR/t29.out" | tr '\n' ';'))"
fi
rm -f /etc/cron.d/kok-livebanner "$CONF_DIR/banner.live"
if [ "$sshd29_pre" = "1" ]; then cp "$TDIR/sshd_config.bak" /etc/ssh/sshd_config; else rm -f /etc/ssh/sshd_config; fi
if [ -f "$TDIR/sshd_config.kokbak.bak" ]; then cp "$TDIR/sshd_config.kokbak.bak" /etc/ssh/sshd_config.kokbak; else rm -f /etc/ssh/sshd_config.kokbak; fi

# ---------- T30: banner_live_off removes marker + cron file, keeps banner file ----------
touch "$CONF_DIR/banner.live"
printf '%s\n' "* * * * * root /usr/local/kok-manager/kok-menu.sh --update-banner >/dev/null 2>&1" > /etc/cron.d/kok-livebanner
banner_live_off
if [ ! -f "$CONF_DIR/banner.live" ] && [ ! -f /etc/cron.d/kok-livebanner ] && [ -f "$BANNER_FILE" ]; then
  ok "T30 banner_live_off: marker + cron file removed, banner file kept"
else
  notok "T30 banner_live_off (marker: $([ -f "$CONF_DIR/banner.live" ] && echo yes || echo no), cron: $([ -f /etc/cron.d/kok-livebanner ] && echo yes || echo no))"
fi
rm -f /etc/cron.d/kok-livebanner "$CONF_DIR/banner.live" "$STUB_WHO"


# ---------- T31: dtproxy_setup enables the service (survives reboot) ----------
rm -rf "$DTP_DIR"
mkdir -p "$DNSTT_DIR"
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' > "$DNSTT_DIR/server.key"
sed -i '/^kok-dtproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
: > "$STUB_CALLS"
export STUB_DTPORT=5500
printf 'dt.example.com\n\n' | dtproxy_setup > "$TDIR/t31.out" 2> "$TDIR/t31.err"
if grep -qx 'kok-dtproxy.service' "$STUB_ENABLED" \
   && grep -qx 'kok-dtproxy.service' "$STUB_ACTIVE" \
   && [ "$(cat "$DTP_DIR/domain.txt" 2>/dev/null)" = "dt.example.com" ] \
   && [ "$(cat "$DTP_DIR/port.txt" 2>/dev/null)" = "5500" ] \
   && grep -q 'DTPROXY setup domain=dt.example.com port=5500' "$LOG_FILE"; then
  ok "T31 dtproxy_setup: service enabled (survives reboot) + active + config saved"
else
  notok "T31 dtproxy_setup (enabled: $(grep -c '^kok-dtproxy.service$' "$STUB_ENABLED"), active: $(grep -c '^kok-dtproxy.service$' "$STUB_ACTIVE"), out: $(tail -3 "$TDIR/t31.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/kok-dtproxy.service
export STUB_DTPORT=""
sed -i '/^kok-dtproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T32: dnstt_setup abort leaves a running DNSTT running ----------
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
printf 'dnstt.service\n' >> "$STUB_ENABLED"
printf 'dnstt.service\n' >> "$STUB_ACTIVE"
rm -f "$STUB_SS53"
touch "$STUB_SS8787"
printf '\n\n\nbad domain!!!\n' | dnstt_setup "" > "$TDIR/t32.out" 2> "$TDIR/t32.err"
if grep -qx 'dnstt.service' "$STUB_ACTIVE" \
   && grep -qx 'dnstt.service' "$STUB_ENABLED" \
   && grep -q 'Invalid parent domain' "$TDIR/t32.out"; then
  ok "T32 dnstt_setup abort (bad domain): previously-running DNSTT still active + enabled"
else
  notok "T32 dnstt_setup abort (active: $(grep -c '^dnstt.service$' "$STUB_ACTIVE"), out: $(tail -2 "$TDIR/t32.out" | tr '\n' ';'))"
fi
# T32b: port 53 held by another process still aborts - and still leaves DNSTT running
touch "$STUB_SS53"
printf '\n' | dnstt_setup > "$TDIR/t32b.out" 2> "$TDIR/t32b.err"
if grep -qx 'dnstt.service' "$STUB_ACTIVE" \
   && grep -q 'Port 53 (UDP) is still in use' "$TDIR/t32b.out"; then
  ok "T32b dnstt_setup abort (port 53 held): refuses, previously-running DNSTT still active"
else
  notok "T32b dnstt_setup port-held (active: $(grep -c '^dnstt.service$' "$STUB_ACTIVE"), out: $(tail -2 "$TDIR/t32b.out" | tr '\n' ';'))"
fi
rm -f "$STUB_SS53" "$STUB_SS8787"
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T33: wsproxy_install re-installs while the proxy is running ----------
rm -rf /etc/falconproxy /usr/local/bin/falconproxy /etc/systemd/system/falconproxy.service
sed -i '/^falconproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
printf 'falconproxy.service\n' >> "$STUB_ACTIVE"
printf 'falconproxy.service\n' >> "$STUB_ENABLED"
: > "$STUB_CALLS"
printf '\n\n' | wsproxy_install > "$TDIR/t33.out" 2> "$TDIR/t33.err"
if [ "$(cat /etc/falconproxy/profile 2>/dev/null)" = "v0" ] \
   && [ "$(cat /etc/falconproxy/ports 2>/dev/null)" = "80" ] \
   && grep -q 'SUCCESS: Websockets Proxy v0-WebSockets is installed and active' "$TDIR/t33.out" \
   && grep -qx 'falconproxy.service' "$STUB_ACTIVE"; then
  ok "T33 wsproxy_install: re-install while running stops the old proxy, installs v0/:80, active"
else
  notok "T33 wsproxy_install reinstall (profile: $(cat /etc/falconproxy/profile 2>/dev/null), out: $(tail -3 "$TDIR/t33.out" | tr '\n' ';'))"
fi
rm -rf /etc/falconproxy /usr/local/bin/falconproxy /etc/systemd/system/falconproxy.service
sed -i '/^falconproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T34: restore_accounts does not duplicate a stale DB line ----------
BK34="$TDIR/bk34"; mkdir -p "$BK34/etc/kok-manager"
printf 'ghost|ghostpass|1700000000|1900000000|1|premium|0\n' > "$BK34/etc/kok-manager/users.db"
tar -czf "$TDIR/backup34.tar.gz" -C "$BK34" etc/kok-manager/users.db
printf 'ghost|oldpass|1700000000|1800000000|1|premium|0\n' >> "$DB"
sed -i '/^ghost$/d' "$STUB_USERS" 2>/dev/null || true
printf '%s\n' "$TDIR/backup34.tar.gz" | restore_accounts > "$TDIR/t34.out" 2> "$TDIR/t34.err"
if [ "$(grep -c '^ghost|' "$DB")" = "1" ] \
   && grep -q '^ghost|ghostpass|1700000000|1900000000|1|premium|0$' "$DB"; then
  ok "T34 restore_accounts: stale line replaced, exactly one line for the restored user"
else
  notok "T34 restore dup (ghost lines: $(grep -c '^ghost|' "$DB"), out: $(tail -2 "$TDIR/t34.out" | tr '\n' ';'))"
fi
sed -i '/^ghost$/d' "$STUB_USERS" 2>/dev/null || true

# ---------- T35: restore_accounts enables DNSTT/DT Proxy services with the keys ----------
BK35="$TDIR/bk35"; mkdir -p "$BK35/etc/kok-manager/dnstt" "$BK35/etc/kok-manager/dtproxy"
printf 'iris|irispass|1700000000|1900000000|1|premium|0\n' > "$BK35/etc/kok-manager/users.db"
printf 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee' > "$BK35/etc/kok-manager/dnstt/server.key"
printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff' > "$BK35/etc/kok-manager/dnstt/server.pub"
printf 'gggggggggggggggggggggggggggggggggggggggggggggggggggggggggggggggg' > "$BK35/etc/kok-manager/dtproxy/server.key"
printf 'hhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhh' > "$BK35/etc/kok-manager/dtproxy/server.pub"
tar -czf "$TDIR/backup35.tar.gz" -C "$BK35" etc/kok-manager/users.db etc/kok-manager/dnstt etc/kok-manager/dtproxy
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
sed -i '/^kok-dtproxy.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
rm -rf "$DNSTT_DIR" "$DTP_DIR"
printf '%s\ny\n\n' "$TDIR/backup35.tar.gz" | restore_accounts > "$TDIR/t35.out" 2> "$TDIR/t35.err"
if grep -qx 'dnstt.service' "$STUB_ENABLED" \
   && grep -qx 'dnstt.service' "$STUB_ACTIVE" \
   && grep -qx 'kok-dtproxy.service' "$STUB_ENABLED" \
   && grep -qx 'kok-dtproxy.service' "$STUB_ACTIVE" \
   && grep -q 'Keys restored:DNSTT DT Proxy' "$TDIR/t35.out"; then
  ok "T35 restore_accounts: DNSTT + DT Proxy keys restored AND services enabled + active"
else
  notok "T35 restore enable (dnstt enabled: $(grep -c '^dnstt.service$' "$STUB_ENABLED") active: $(grep -c '^dnstt.service$' "$STUB_ACTIVE"), dtproxy enabled: $(grep -c '^kok-dtproxy.service$' "$STUB_ENABLED") active: $(grep -c '^kok-dtproxy.service$' "$STUB_ACTIVE"), out: $(tail -2 "$TDIR/t35.out" | tr '\n' ';'))"
fi
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
sed -i '/^kok-dtproxy.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T36: protocol menu option 7 opens the DNSTT submenu ----------
printf '7\n0\n0\n' | protocol_manager > "$TDIR/t36.out" 2> "$TDIR/t36.err"
if grep -q 'Setup / Re-setup DNSTT' "$TDIR/t36.out" \
   && grep -q 'Restart DNSTT' "$TDIR/t36.out"; then
  ok "T36 protocol menu [7]: opens the DNSTT submenu (setup/details/restart/remove reachable)"
else
  notok "T36 protocol [7] submenu (out: $(tail -5 "$TDIR/t36.out" | tr '\n' ';'))"
fi

# ---------- T37: badvpn_install repairs a missing unit when the binary exists ----------
rm -f /etc/systemd/system/badvpn-udpgw.service /usr/local/bin/badvpn-udpgw
printf '#!/bin/bash\nexit 0\n' > /usr/local/bin/badvpn-udpgw; chmod +x /usr/local/bin/badvpn-udpgw
sed -i '/^badvpn-udpgw.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
printf '\n' | badvpn_install > "$TDIR/t37.out" 2> "$TDIR/t37.err"
if [ -f /etc/systemd/system/badvpn-udpgw.service ] \
   && grep -qx 'badvpn-udpgw.service' "$STUB_ENABLED" \
   && grep -qx 'badvpn-udpgw.service' "$STUB_ACTIVE" \
   && grep -q 'badvpn-udpgw is running' "$TDIR/t37.out"; then
  ok "T37 badvpn_install: binary present + unit missing -> unit repaired, enabled, running"
else
  notok "T37 badvpn repair (unit: $([ -f /etc/systemd/system/badvpn-udpgw.service ] && echo yes || echo no), out: $(tail -3 "$TDIR/t37.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/badvpn-udpgw.service /usr/local/bin/badvpn-udpgw
sed -i '/^badvpn-udpgw.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T38: udpcustom_install repairs a missing unit when the binary exists ----------
rm -rf /root/udp /etc/systemd/system/udp-custom.service
mkdir -p /root/udp
printf '#!/bin/bash\nexit 0\n' > /root/udp/udp-custom; chmod +x /root/udp/udp-custom
sed -i '/^udp-custom.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
printf '\n' | udpcustom_install > "$TDIR/t38.out" 2> "$TDIR/t38.err"
if [ -f /etc/systemd/system/udp-custom.service ] \
   && [ -f /root/udp/config.json ] \
   && grep -qx 'udp-custom.service' "$STUB_ENABLED" \
   && grep -qx 'udp-custom.service' "$STUB_ACTIVE" \
   && grep -q 'udp-custom is running' "$TDIR/t38.out"; then
  ok "T38 udpcustom_install: binary present + unit missing -> unit + config repaired, enabled, running"
else
  notok "T38 udpcustom repair (unit: $([ -f /etc/systemd/system/udp-custom.service ] && echo yes || echo no), out: $(tail -3 "$TDIR/t38.out" | tr '\n' ';'))"
fi
rm -rf /root/udp /etc/systemd/system/udp-custom.service
sed -i '/^udp-custom.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T39: xui_install reports honestly whether the panel started ----------
sed -i '/^x-ui.service$/d' "$STUB_UNITS" "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
sed -i '/^x-ui$/d' "$STUB_ACTIVE" 2>/dev/null || true
: > "$STUB_CALLS"
printf 'y\n\n' | xui_install > "$TDIR/t39.out" 2> "$TDIR/t39.err"
if grep -q 'X-UI Panel did not start' "$TDIR/t39.out"; then
  ok "T39a xui_install: installer ran but panel not active -> honest failure, not false success"
else
  notok "T39a xui_install failure path (out: $(tail -3 "$TDIR/t39.out" | tr '\n' ';'))"
fi
# positive branch: panel active after the installer
sed -i '/^x-ui.service$/d' "$STUB_UNITS" 2>/dev/null || true
printf 'x-ui\n' >> "$STUB_ACTIVE"
: > "$STUB_CALLS"
printf 'y\n\n' | xui_install > "$TDIR/t39b.out" 2> "$TDIR/t39b.err"
if grep -q 'SUCCESS: X-UI Panel is active' "$TDIR/t39b.out"; then
  ok "T39b xui_install: panel active after install -> SUCCESS reported"
else
  notok "T39b xui_install success path (out: $(tail -3 "$TDIR/t39b.out" | tr '\n' ';'))"
fi
sed -i '/^x-ui$/d' "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T40: nginx install reports SUCCESS only when the service is active ----------
mkdir -p /etc/nginx/conf.d
# negative branch: installer runs, config valid, but nginx never becomes active
rm -f "$STUBBIN/nginx"; sed -i '/^nginx.service$/d' "$STUB_ACTIVE" 2>/dev/null || true
( apt_install() { mkdir -p "$STUBBIN"; printf '#!/bin/bash\nexit 0\n' > "$STUBBIN/nginx"; chmod +x "$STUBBIN/nginx"; return 0; }
  printf '\n' | nginx_install_manage > "$TDIR/t40a.out" 2> "$TDIR/t40.err" )
if grep -q 'Nginx config is valid but the service did not start' "$TDIR/t40a.out"; then
  ok "T40a nginx_install: config OK but service not active -> honest failure, not false SUCCESS"
else
  notok "T40a nginx_install failure path (out: $(tail -3 "$TDIR/t40a.out" | tr '\n' ';'))"
fi
# positive branch: nginx active after the installer
rm -f "$STUBBIN/nginx"; printf 'nginx.service\n' >> "$STUB_ACTIVE"
( apt_install() { mkdir -p "$STUBBIN"; printf '#!/bin/bash\nexit 0\n' > "$STUBBIN/nginx"; chmod +x "$STUBBIN/nginx"; return 0; }
  printf '\n' | nginx_install_manage > "$TDIR/t40b.out" 2> "$TDIR/t40.err" )
if grep -q 'SUCCESS: Nginx Proxy is active on 80/443' "$TDIR/t40b.out"; then
  ok "T40b nginx_install: service active after install -> SUCCESS reported"
else
  notok "T40b nginx_install success path (out: $(tail -3 "$TDIR/t40b.out" | tr '\n' ';'))"
fi
rm -f "$STUBBIN/nginx" /etc/nginx/conf.d/kok-ws-proxy.conf /etc/nginx/kok.crt /etc/nginx/kok.key
sed -i '/^nginx.service$/d' "$STUB_ACTIVE" 2>/dev/null || true


# ---------- T39c: x-ui active but not listening -> honest failure ----------
sed -i '/^x-ui.service$/d' "$STUB_UNITS" 2>/dev/null || true
printf 'x-ui\n' >> "$STUB_ACTIVE"
touch "$STUB_SSXUIOFF"
: > "$STUB_CALLS"
printf 'y\n\n' | xui_install > "$TDIR/t39c.out" 2> "$TDIR/t39c.err"
if grep -q 'X-UI Panel did not start' "$TDIR/t39c.out" \
   && ! grep -q 'SUCCESS: X-UI Panel is active' "$TDIR/t39c.out"; then
  ok "T39c xui_install: service active but nothing listening -> honest failure, not false SUCCESS"
else
  notok "T39c xui_install no-listener path (out: $(tail -3 "$TDIR/t39c.out" | tr '\n' ';'))"
fi
rm -f "$STUB_SSXUIOFF"
sed -i '/^x-ui$/d' "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T41: nginx install refuses while the WS proxy holds port 80 ----------
mkdir -p /etc/falconproxy
printf 'v0' > /etc/falconproxy/profile
printf '80' > /etc/falconproxy/ports
rm -f /etc/nginx/conf.d/kok-ws-proxy.conf
printf '\n' | nginx_install_manage > "$TDIR/t41.out" 2> "$TDIR/t41.err"
if grep -q 'already uses port 80' "$TDIR/t41.out" \
   && ! grep -q 'SUCCESS: Nginx Proxy is active' "$TDIR/t41.out" \
   && [ ! -f /etc/nginx/conf.d/kok-ws-proxy.conf ]; then
  ok "T41 nginx_install: WS proxy on :80 -> install refused, no self-proxy loop, no false SUCCESS"
else
  notok "T41 nginx_install :80 refusal (config written: $([ -f /etc/nginx/conf.d/kok-ws-proxy.conf ] && echo yes || echo no), out: $(tail -3 "$TDIR/t41.out" | tr '\n' ';'))"
fi
rm -rf /etc/falconproxy

# ---------- T42: dnstt_setup teacher parity - dead V2Ray still forwards to 8787 ----------
rm -rf "$DTP_DIR" "$DNSTT_DIR"
mkdir -p "$DNSTT_DIR"
rm -f "$STUB_SS8787"; touch "$STUB_SS22"
rm -f /etc/systemd/system/dnstt.service
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
printf '\n\n\nexample.com\n\n\n' | dnstt_setup "" > "$TDIR/t42.out" 2> "$TDIR/t42.err"
if grep -q 'Nothing is listening on port 8787 yet' "$TDIR/t42.out" \
   && grep -q 'SUCCESS: DNSTT has been installed and started' "$TDIR/t42.out" \
   && [ "$(cat "$DNSTT_DIR/forward.txt" 2>/dev/null)" = "V2Ray (port 8787)" ] \
   && grep -qx 'dnstt.service' "$STUB_ACTIVE"; then
  ok "T42 dnstt_setup: dead V2Ray 8787 -> warned, still forwards to V2Ray, SUCCESS (teacher parity)"
else
  notok "T42 dnstt_setup teacher-parity forward (forward: $(cat "$DNSTT_DIR/forward.txt" 2>/dev/null), out: $(tail -4 "$TDIR/t42.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/dnstt.service "$STUB_SS22"
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T42b: dnstt_setup crash loop - active but :53 not listening -> failure ----------
rm -rf "$DNSTT_DIR"; mkdir -p "$DNSTT_DIR"
touch "$STUB_SS8787"
printf 'dnstt.service\n' >> "$STUB_ACTIVE"
touch "$STUB_SS53OFF"
rm -f /etc/systemd/system/dnstt.service
printf '\n\n\nexample.com\n\n\n' | dnstt_setup "" > "$TDIR/t42b.out" 2> "$TDIR/t42b.err"
if grep -q 'did not start' "$TDIR/t42b.out" \
   && ! grep -q 'SUCCESS: DNSTT has been installed' "$TDIR/t42b.out"; then
  ok "T42b dnstt_setup: service active but UDP :53 not listening -> honest failure, not false SUCCESS"
else
  notok "T42b dnstt_setup crash-loop path (out: $(tail -3 "$TDIR/t42b.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/dnstt.service "$STUB_SS8787" "$STUB_SS53OFF"
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T42c: dnstt_setup aborts when SSH choice + SSH dead ----------
rm -rf "$DNSTT_DIR"; mkdir -p "$DNSTT_DIR"
rm -f "$STUB_SS22" "$STUB_SS8787" "$DNSTT_DIR/domain.txt"
printf '1\n' | dnstt_setup "" > "$TDIR/t42c.out" 2> "$TDIR/t42c.err"
if grep -q 'SSH is not listening on port 22' "$TDIR/t42c.out" \
   && ! grep -q 'parent domain' "$TDIR/t42c.out" \
   && [ ! -f "$DNSTT_DIR/domain.txt" ]; then
  ok "T42c dnstt_setup: SSH choice + SSH dead -> setup stopped before any domain/key work"
else
  notok "T42c dnstt_setup ssh-dead path (out: $(tail -3 "$TDIR/t42c.out" | tr '\n' ';'))"
fi

# ---------- T42d: dnstt_setup custom V2Ray backend port (teacher parity) ----------
rm -rf "$DNSTT_DIR"; mkdir -p "$DNSTT_DIR"
rm -f "$STUB_SS8787"
rm -f /etc/systemd/system/dnstt.service
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
printf '2\n9999\n\nexample.com\n\n\n' | dnstt_setup "" > "$TDIR/t42d.out" 2> "$TDIR/t42d.err"
if grep -q 'Nothing is listening on port 9999 yet' "$TDIR/t42d.out" \
   && grep -q 'SUCCESS: DNSTT has been installed and started' "$TDIR/t42d.out" \
   && [ "$(cat "$DNSTT_DIR/forward.txt" 2>/dev/null)" = "V2Ray (port 9999)" ] \
   && grep -q '127.0.0.1:9999' /etc/systemd/system/dnstt.service \
   && grep -qx 'dnstt.service' "$STUB_ACTIVE"; then
  ok "T42d dnstt_setup: custom backend port 9999 typed in -> forwards there, SUCCESS (teacher parity)"
else
  notok "T42d dnstt_setup custom port (forward: $(cat "$DNSTT_DIR/forward.txt" 2>/dev/null), out: $(tail -4 "$TDIR/t42d.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/dnstt.service
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T43: dnstt_setup key regeneration re-syncs the DT Proxy key ----------
rm -rf "$DNSTT_DIR" "$DTP_DIR"
mkdir -p "$DNSTT_DIR" "$DTP_DIR"
printf 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee' > "$DNSTT_DIR/server.key"
printf 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff' > "$DNSTT_DIR/server.pub"
printf 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc' > "$DTP_DIR/server.key"
printf 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd' > "$DTP_DIR/server.pub"
printf 'dt.example.com' > "$DTP_DIR/domain.txt"
printf '5500' > "$DTP_DIR/port.txt"
touch "$STUB_SS8787"
printf 'kok-dtproxy.service\n' >> "$STUB_ACTIVE"
rm -f /etc/systemd/system/dnstt.service
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
printf '\n\n\nexample.com\n\n1\n' | dnstt_setup "" > "$TDIR/t43.out" 2> "$TDIR/t43.err"
if [ "$(cat "$DTP_DIR/server.key" 2>/dev/null)" = "$(cat "$DNSTT_DIR/server.key" 2>/dev/null)" ] \
   && [ "$(cat "$DTP_DIR/server.pub" 2>/dev/null)" = "$(cat "$DNSTT_DIR/server.pub" 2>/dev/null)" ] \
   && [ "$(cat "$DTP_DIR/server.key" 2>/dev/null)" != "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" ] \
   && grep -qx 'kok-dtproxy.service' "$STUB_ACTIVE" \
   && grep -q 'dtproxy key re-synced' "$CONF_DIR/dnstt-setup.log"; then
  ok "T43 dnstt_setup: key regenerated -> DT Proxy key re-synced (same pubkey), service still active"
else
  notok "T43 dnstt key re-sync (dtp.key: $(cat "$DTP_DIR/server.key" 2>/dev/null | head -c 8), dnstt.key: $(cat "$DNSTT_DIR/server.key" 2>/dev/null | head -c 8), out: $(tail -3 "$TDIR/t43.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/dnstt.service "$STUB_SS8787"
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
sed -i '/^kok-dtproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T44a: dtproxy_setup refuses a busy UDP port ----------
rm -rf "$DTP_DIR"; mkdir -p "$DNSTT_DIR"
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' > "$DNSTT_DIR/server.key"
rm -f /etc/systemd/system/kok-dtproxy.service
sed -i '/^kok-dtproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
printf 'UNCONN 0 0 *:5500 *:* users:(("other",pid=1,fd=3))\n' > "$STUB_SSUDP"
printf 'dt.example.com\n5500\n' | dtproxy_setup > "$TDIR/t44a.out" 2> "$TDIR/t44a.err"
if grep -q 'UDP port 5500 is already in use' "$TDIR/t44a.out" \
   && ! grep -qx 'kok-dtproxy.service' "$STUB_ACTIVE" \
   && [ ! -f /etc/systemd/system/kok-dtproxy.service ]; then
  ok "T44a dtproxy_setup: busy UDP port 5500 -> refused, service not started, no unit written"
else
  notok "T44a dtproxy_setup busy-port refusal (out: $(tail -3 "$TDIR/t44a.out" | tr '\n' ';'))"
fi
: > "$STUB_SSUDP"

# ---------- T44b: dtproxy_setup prints details only when the endpoint is up ----------
export STUB_DTPORT=5500
printf 'dt.example.com\n5500\n' | dtproxy_setup > "$TDIR/t44b.out" 2> "$TDIR/t44b.err"
if grep -q 'DT PROXY DETAILS' "$TDIR/t44b.out" \
   && grep -qx 'kok-dtproxy.service' "$STUB_ENABLED" \
   && grep -qx 'kok-dtproxy.service' "$STUB_ACTIVE" \
   && [ "$(cat "$DTP_DIR/domain.txt" 2>/dev/null)" = "dt.example.com" ]; then
  ok "T44b dtproxy_setup: port free -> details printed, service enabled + active"
else
  notok "T44b dtproxy_setup success path (out: $(tail -3 "$TDIR/t44b.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/kok-dtproxy.service
export STUB_DTPORT=""
sed -i '/^kok-dtproxy.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T45a: aborted dnstt_setup restores systemd-resolved ----------
rm -rf "$DNSTT_DIR"; mkdir -p "$DNSTT_DIR"
touch "$STUB_SS8787"
printf 'systemd-resolved\n' >> "$STUB_ACTIVE"
printf 'systemd-resolved\n' >> "$STUB_ENABLED"
rm -f "$DNSTT_DIR/.resolved_stopped"
printf '\n\n\nbad domain!!!\n' | dnstt_setup "" > "$TDIR/t45a.out" 2> "$TDIR/t45a.err"
if grep -qx 'systemd-resolved' "$STUB_ACTIVE" \
   && [ ! -f "$DNSTT_DIR/.resolved_stopped" ] \
   && grep -q 'Invalid parent domain' "$TDIR/t45a.out"; then
  ok "T45a dnstt_setup abort: systemd-resolved restored (service back, marker gone)"
else
  notok "T45a resolved restore (resolved active: $(grep -c '^systemd-resolved$' "$STUB_ACTIVE"), marker: $([ -f "$DNSTT_DIR/.resolved_stopped" ] && echo yes || echo no), out: $(tail -2 "$TDIR/t45a.out" | tr '\n' ';'))"
fi
sed -i '/^systemd-resolved$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T45b: abort does NOT restore resolved while DNSTT is still running ----------
rm -rf "$DNSTT_DIR"; mkdir -p "$DNSTT_DIR"
printf 'systemd-resolved\n' >> "$STUB_ACTIVE"
printf 'dnstt.service\n' >> "$STUB_ACTIVE"
printf 'dnstt.service\n' >> "$STUB_ENABLED"
rm -f "$DNSTT_DIR/.resolved_stopped"
printf '\n\n\nbad domain!!!\n' | dnstt_setup "" > "$TDIR/t45b.out" 2> "$TDIR/t45b.err"
if ! grep -qx 'systemd-resolved' "$STUB_ACTIVE" \
   && [ -f "$DNSTT_DIR/.resolved_stopped" ] \
   && grep -qx 'dnstt.service' "$STUB_ACTIVE"; then
  ok "T45b dnstt_setup abort: resolved NOT restored while DNSTT still runs (marker kept)"
else
  notok "T45b resolved kept stopped (resolved active: $(grep -c '^systemd-resolved$' "$STUB_ACTIVE"), marker: $([ -f "$DNSTT_DIR/.resolved_stopped" ] && echo yes || echo no))"
fi
rm -f "$DNSTT_DIR/.resolved_stopped"
sed -i '/^systemd-resolved$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true
sed -i '/^dnstt.service$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T45c: successful dnstt_setup keeps resolved stopped (DNSTT needs :53) ----------
rm -rf "$DNSTT_DIR"; mkdir -p "$DNSTT_DIR"
printf 'systemd-resolved\n' >> "$STUB_ACTIVE"
printf 'systemd-resolved\n' >> "$STUB_ENABLED"
rm -f /etc/systemd/system/dnstt.service
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
printf '\n\n\nexample.com\n\n\n' | dnstt_setup "" > "$TDIR/t45c.out" 2> "$TDIR/t45c.err"
if ! grep -qx 'systemd-resolved' "$STUB_ACTIVE" \
   && grep -q 'SUCCESS: DNSTT has been installed and started' "$TDIR/t45c.out" \
   && grep -qx 'dnstt.service' "$STUB_ACTIVE"; then
  ok "T45c dnstt_setup success: resolved stays stopped (DNSTT owns :53), DNSTT active"
else
  notok "T45c dnstt_setup success path (resolved active: $(grep -c '^systemd-resolved$' "$STUB_ACTIVE"), out: $(tail -3 "$TDIR/t45c.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/dnstt.service "$STUB_SS8787" "$DNSTT_DIR/.resolved_stopped"
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
sed -i '/^systemd-resolved$/d' "$STUB_ACTIVE" "$STUB_ENABLED" 2>/dev/null || true

# ---------- T46: real ss layout (no Netid column) - DNSTT SUCCESS, not false "did not start" ----------
# Regression for the Dec 9 live failure: the server's dnstt.service was
# active (running) and UDP :53 was listening, yet setup printed
# "DNSTT service did not start" because the check read $5 (the peer
# column) instead of the local address. With the stub emitting the real
# layout, the old code fails this test and the fixed code passes it.
rm -rf "$DNSTT_DIR"; mkdir -p "$DNSTT_DIR"
touch "$STUB_SS22"
rm -f /etc/systemd/system/dnstt.service
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true
printf '1\n\nexample.com\n\n\n' | dnstt_setup "" > "$TDIR/t46.out" 2> "$TDIR/t46.err"
if grep -q 'SUCCESS: DNSTT has been installed and started' "$TDIR/t46.out" \
   && ! grep -q 'did not start' "$TDIR/t46.out" \
   && grep -qx 'dnstt.service' "$STUB_ACTIVE"; then
  ok "T46 dnstt_setup: real ss layout (no Netid) - listening :53 seen, SUCCESS (no false 'did not start')"
else
  notok "T46 real ss layout (out: $(tail -3 "$TDIR/t46.out" | tr '\n' ';'))"
fi
rm -f /etc/systemd/system/dnstt.service "$STUB_SS22"
sed -i '/^dnstt.service$/d' "$STUB_ENABLED" "$STUB_ACTIVE" 2>/dev/null || true

# ---------- T47: custom banner paste survives colour mode ----------
# Regression for 2026-12-14 live failure: pasting a multi-line banner
# into colour mode fed each line into the Colour prompt and ate it.
printf '                KOK\n               PREMIUM VPN\n           BEST VPN SERVICE\n\n' \
  | banner_custom_colour colour > "$TDIR/t47.out" 2> "$TDIR/t47.err"
plain47="$(sed 's/\x1b\[[0-9;]*m//g' "$BANNER_FILE")"
if [ "$(printf '%s\n' "$plain47" | wc -l)" = "3" ] \
   && printf '%s\n' "$plain47" | sed -n '1p' | grep -qxF '                KOK' \
   && printf '%s\n' "$plain47" | sed -n '2p' | grep -qxF '               PREMIUM VPN' \
   && printf '%s\n' "$plain47" | sed -n '3p' | grep -qxF '           BEST VPN SERVICE' \
   && grep -q "$(printf '\033')" "$BANNER_FILE"; then
  ok "T47 banner_custom_colour: multi-line paste kept whole (auto colours, leading spaces kept)"
else
  notok "T47 banner paste (banner: $(printf '%s' "$plain47" | tr '\n' ';'))"
fi
# Single-digit colour picks still work line by line.
printf 'HELLO\n1\nWORLD\n3\n\n' | banner_custom_colour colour > "$TDIR/t47b.out" 2> "$TDIR/t47b.err"
if grep -qF "$(printf '\033[1;31mHELLO\033[0m')" "$BANNER_FILE" \
   && grep -qF "$(printf '\033[1;32mWORLD\033[0m')" "$BANNER_FILE"; then
  ok "T47b banner_custom_colour: typed colour picks 1/3 still honoured"
else
  notok "T47b banner colour picks (banner: $(cat -v "$BANNER_FILE" | tr '\n' ';'))"
fi

echo "RESULT: $PASS passed, $FAIL failed"
echo "============================================================"
[ "$FAIL" -eq 0 ]
