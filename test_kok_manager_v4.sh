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
# stub ss: if $STUB_SS53 exists, pretend UDP :53 is held by another process
if [ -f "$STUB_SS53" ]; then echo "udp UNCONN 0 0 127.0.0.1:53 0.0.0.0:*"; fi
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
   && grep -qF "$(printf '\033[38;5;196mCreate New User')" "$TDIR/t23.out" \
   && grep -qF "$(printf '\033[1;34mProtocol Manager')" "$TDIR/t23.out" \
   && grep -qF "$(printf '\033[38;5;39mCloudFlare Free Domain')" "$TDIR/t23.out"; then
  ok "T23 print_main_menu: red+blue theme (red user, blue VPN, sky system)"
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

echo "RESULT: $PASS passed, $FAIL failed"
echo "============================================================"
[ "$FAIL" -eq 0 ]
