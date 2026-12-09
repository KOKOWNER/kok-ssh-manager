# KOK SSH Manager v4 — Feature Checklist

Extracted from the audit-fixed v3 code in `~/workspace/kok-manager/` (the spec).
Every item below must have a matching implementation in the v4 rewrite and,
where testable in the sandbox, a test in `test_kok_manager_v4.sh`.

Source files read end to end: `kok-menu.sh` (2,080 lines), `install.sh`,
`kok-expire.sh`, `kok-limit.sh`, `kok-genkey.sh`, `kok-watchdog.sh`,
`wsproxy.go`, `README.md`, `AUDIT.md`, `test_kok_manager.sh`.

## 0. Identity / distribution

- [ ] v4 lives in a NEW directory `~/workspace/kok-manager-v4/`; old `~/workspace/kok-manager/` untouched.
- [ ] Same file layout and names: `install.sh`, `kok-menu.sh`, `kok-expire.sh`,
      `kok-limit.sh`, `kok-genkey.sh`, `kok-watchdog.sh`, `wsproxy.go`, `README.md`.
- [ ] GitHub repo: **KOKOWNER/kok-ssh-manager** (decided 2026-12-08). `install.sh`
      `RAW_BASE=https://raw.githubusercontent.com/KOKOWNER/kok-ssh-manager/main`.
      The repo does NOT exist yet — do not create it. Old `KOKOWNER/kok-manager`
      is deleted only AFTER v4 is published to the new repo and verified.
- [ ] `gh_publish.py` / `gh_update.py` are NOT carried over (publish tooling, and
      they referenced the teacher's repo — out of scope for the clean rewrite).
- [ ] No `@master` / `@main` / unpinned downloads anywhere.

## 1. On-disk compatibility (do not break a live upgrade)

- [ ] `users.db` line format: `user|password|created_epoch|expiry_epoch|limit|type|bw_gb`
      (`type` is `premium`; field 7 defaults to `0` = unlimited bandwidth).
- [ ] `bw.state` line format: `user|last_counter|total_bytes`.
- [ ] `bw.locked` : one username per line.
- [ ] `keys.txt` : one `KOK-XXXXXX-XXXXXX` serial key per line, `#` comments skipped.
- [ ] `.activated` : sha256 hex of the activated serial key, mode 600.
- [ ] `/etc/kok-manager/torrent_block` marker file = torrent blocking intent.
- [ ] Config paths: `/etc/kok-manager/` (`users.db`, `keys.txt`, `banner.txt`,
      `cf_token`, `dnstt/`, `dtproxy/`, `badvpn.commit`, `torrent_block`),
      `/usr/local/kok-manager/` (program files), `/var/log/kok-manager.log`.
- [ ] systemd unit names: `dnstt.service`, `kok-dtproxy.service`,
      `badvpn-udpgw.service`, `udp-custom.service`, `falconproxy.service`,
      `zivpn.service`, plus distro units `stunnel4`, `nginx`, `ssh`/`sshd`, `x-ui`.
- [ ] Ports: SSH 22 (detected, not assumed), DNSTT UDP 53, badvpn UDP 7300
      (listen 127.0.0.1:7300), SSL tunnel 444, udp-custom 36712, ZiVPN UDP 5667,
      nginx 80/443, DNSTT forward targets SSH or V2Ray 8787, DT Proxy default UDP 5500.
- [ ] Commands: `menu` -> kok-menu.sh, `kok-genkey` -> kok-genkey.sh.
- [ ] Menu layout: 4 sections (USER MANAGEMENT / VPN & PROTOCOLS / SYSTEM SETTINGS /
      DANGER ZONE), two buttons per row, same option numbers (1-18, 99, 0).

## 2. install.sh

- [ ] Root check; Debian/Ubuntu warning for other distros.
- [ ] `apt-get install openssh-server curl` (skippable via `SKIP_APT=1`).
- [ ] Copies local files when present, else downloads from `RAW_BASE`.
- [ ] `chmod +x` all scripts; symlinks `/usr/local/bin/menu` and `/usr/local/bin/kok-genkey`.
- [ ] Serial keys: keep existing `keys.txt`; else copy local one; else generate
      3 fresh `KOK-XXXXXX-XXXXXX` keys ON THIS SERVER (never shipped in a repo).
      Prints generated keys once. Mode 600.
- [ ] Creates `users.db` (600).
- [ ] Cron file `/etc/cron.d/kok-manager`: expire hourly at :07, limit every minute,
      watchdog every 5 minutes, watchdog `@reboot`.
- [ ] `systemctl enable --now ssh` (fallback `sshd`).
- [ ] Runs `kok-watchdog.sh --ensure-only` (best-effort) to install Restart=always
      drop-ins for already-installed services.
- [ ] First-run activation: if `.activated` missing and a TTY exists, exec the menu
      on `/dev/tty`; if piped (no TTY), print "run 'menu'" instead of failing.

## 3. Activation (kok-menu.sh)

- [ ] `check_activation` on every menu start; root check first.
- [ ] Local-only check: `.activated` hash must match the sha256 of a key in
      `keys.txt`. Never phones home; never reads/records any key value.
- [ ] Unactivated: prompt for a serial key, strip spaces, `valid_key` against
      `keys.txt` (blank lines and `#` comments skipped), store only the sha256
      hash in `.activated` (600). Invalid key -> exit 1.
- [ ] Edge case (known, kept): if `keys.txt` is lost, the saved hash matches
      nothing and re-activation is requested.

## 4. Locking (audit B2)

- [ ] `lock_acquire <lockfile> <fd> [x|s]` / `lock_release <fd>` helpers;
      best-effort if `flock` is missing; 60 s wait in the menu.
- [ ] DB lock = fd 9 on `users.db.lock`; BW lock = fd 8 on `bw.state.lock`.
      Lock order is always DB first, then BW; the two are never nested the
      other way round.
- [ ] All `users.db` writers go through locked `db_add` / `db_remove` /
      `db_update` / `db_append_line`; `bw_state_clean` takes the BW lock.
- [ ] `kok-expire.sh`: DB lock (fd 9, 120 s wait) then BW lock (fd 8); skip the
      run (exit 0) if a lock cannot be taken.
- [ ] `kok-limit.sh`: BW lock (fd 8, 30 s wait) for the whole run; `users.db`
      only read (atomic mv makes a torn read impossible); skip the minute if
      the lock cannot be taken.

## 5. Account management (menu options 1-8)

- [ ] Username validation: `^[a-zA-Z_][a-zA-Z0-9_-]{2,31}$` (3-32 chars).
- [ ] `create_account`: prompts username (0 = cancel), password (Enter = 10-char
      auto), days, connection limit [1], bandwidth GB [0 = unlimited].
      Creates with `useradd -M -s /bin/false` (+ `--badnames` / `adduser
      --force-badname` fallback for uppercase names), `chpasswd`,
      `chage -E <date> -m 0 -M 99999 -I -1`, `db_add`, `bw_rule_add`, log line.
      Offers client config afterwards.
- [ ] **Orphan re-register (audit G1, teacher v1.0.5)**: if the Linux user exists
      but is not in `users.db`, ask "Re-register this user under KOK management?
      (y/n)". `reregister_account` prompts password / days / limit / bandwidth,
      sets password + expiry, adds to DB, adds bw rule, logs `RE-REGISTER`.
      All its output goes to stderr (stdout is captured by `pick_user`).
- [ ] `pick_user`: lists managed users numbered, accepts number or typed name.
      Typed orphan name -> offers re-register, returns the name on success,
      empty on decline/failure. Unknown name -> empty. Managed name -> no prompt.
- [ ] `renew_account`: add days (default 30) to expiry (or from now if expired),
      updates `chage` + DB, logs.
- [ ] `delete_account`: confirm `[y/N]`; `bw_rule_del`, `pkill -u`, `userdel -r`
      (fallback `userdel`), `db_remove`, `bw_state_clean`, log.
- [ ] `list_accounts`: table `No Username Password Left Limit Bandwidth used Status Type`
      (`days_left`, `bw_used_display` `used/quota GB` or `used/Unlimited`,
      `acct_status` ACTIVE/LOCKED/EXPIRED/MISSING). Online users from `who`
      intersected with managed users; offers to kick a typed username (`pkill -u`).
- [ ] `lock_unlock lock|unlock`: `passwd -S` state check, `usermod -L/-U`,
      `pkill -u` on lock, log. Already-locked / not-locked messages.
- [ ] `edit_user`: change password (Enter = auto), expiry (days from today),
      multi-login limit (0 = unlimited), bandwidth limit GB (0 = unlimited;
      raising it auto-unlocks within a minute via kok-limit.sh). DB updated, log.
- [ ] `show_account_info`: Host/IP, Port, Username, Password, Expires, Days left, Limit.
- [ ] `print_client_config` / `generate_config`: user details + SSH Direct
      (host/port), SSL Tunnel 444 (only if `/etc/stunnel/kok.conf` exists),
      Websocket Proxy (only if `/etc/falconproxy/ports` exists, first port),
      DNSTT (only if `dnstt/domain.txt` exists: nameserver, pubkey, DNS 1.1.1.1/8.8.8.8),
      DT Proxy (only if `dtproxy/domain.txt` exists: nameserver, pubkey, UDP port).
- [ ] `days_left` rounds a partial remaining day up; `acct_status` checks
      Linux existence, expiry, then `passwd -S` lock state.
- [ ] `pub_ip`: `curl https://ifconfig.me` (4 s timeout), fallback `hostname -I`.
- [ ] `ssh_port`: `sshd -T` first, then `sshd_config` `Port`, default 22.
- [ ] `ssh_service`: `sshd` if its unit exists, else `ssh` (init.d fallback).
- [ ] Header: MOTD-style figlet "small" banner (like the Contabo login banner)
      with a per-column 256-colour gradient — KOK gold -> orange -> pink,
      MANAGER cyan -> blue -> violet — centred in min(terminal width, 60),
      then tagline / Developed by / License lines, then a single-column
      system info block (OS, uptime, memory %, sessions, managed users,
      load 1m) so nothing wraps on narrow phone terminals (T22).
- [ ] Menu theme (picked by the user, changed 2026-12-09 23:29): hot pink
      USER MANAGEMENT (`38;5;198`), royal blue VPN & PROTOCOLS (`38;5;27`),
      violet SYSTEM SETTINGS (`38;5;141`); numbers gold, Danger red, Exit
      green (T23). Earlier themes (red+blue, Colour cyan/magenta/green)
      superseded — do not re-apply unless he asks.

## 6. DNSTT (SlowDNS) — menu option 7, `dnstt_menu`

- [ ] `dnstt_setup [preset-domain]`: migrates legacy v2 units (`kok-dnstt`,
      `kok-dnstt-fw` removed, redirect rules deleted). Stops `systemd-resolved`
      (records resolv.conf target, writes 1.1.1.1/8.8.8.8, marks
      `.resolved_stopped`); an abort restores resolved automatically
      (RETURN trap — only when DNSTT itself is not running; a successful
      setup keeps resolved stopped while DNSTT owns :53). Checks UDP :53
      free via `ss`, ignoring `dnstt-server` itself (re-setup does not stop
      the running service first; an orphan dnstt-server is hard-stopped
      just before the fresh service starts). Firewall note (ufw/firewalld).
      Forward choice: [1] SSH (local port), [2] V2Ray 8787 (default) —
      the chosen upstream is pre-flight-checked with `ss` before any
      domain/key work: a dead 8787 offers the SSH forward instead (and
      aborts if SSH is dead too), so SUCCESS can never mean "forwarding
      into nothing". Domain: preset from CloudFlare flow, or
      auto (parent domain -> `ns<rand6>.<parent>` / `tun<rand6>.<parent>`) or
      custom (nameserver + tunnel domain). Domain validation (lowercase,
      dotted, valid chars). MTU prompt (100-9000, else default).
      `dnstt_ensure_binary`, then a key choice: [1] generate a new key,
      [2] paste your own 64-hex private key (public key derived from it via
      `dnstt_derive_pub`, probe-run fallback, shown for confirmation before
      anything is written — the prompt warns it wants the PRIVATE key, not
      the public key from the details), [3] keep the current key
      (same public key; only offered when one exists). A regenerated or
      custom key is re-synced to DT Proxy (key + pub copied, service
      restarted if it was active) so the two never desync. Keys land in
      `server.key`/`server.pub` (600/644) with stdout-parse fallback.
      Backup (option 16) also tars `dnstt/` + `dtproxy/` key dirs when they
      exist (backup file chmod 600); restore (option 17) offers to put the
      keys back and restarts the services, so the public key survives an
      uninstall (T21 covers the restore). Writes unit (`dnstt.service`, `-udp :53`,
      `-privkey-file`, optional `-mtu`, `Restart=always`, `RestartSec=3`),
      saves `domain.txt` / `ns.txt` / `forward.txt` / `mtu.txt`, enables +
      restarts. SUCCESS requires `systemctl is-active` AND UDP :53 actually
      listening (is-active alone can lie during a Restart=always crash
      loop); otherwise an honest failure with `systemctl status` + journal.
      The `ss` port checks read BOTH `$4` and `$5`: real `ss` output has no
      Netid column ($4 is the local address, $5 the peer) — the old `$5`-only
      read saw the peer (`*:*`) and falsely reported "did not start" on a
      live server (Dec 9). The test stub `ss` now emits the real layout.
      Prints details.
- [ ] `dnstt_details`: Tunnel Domain / Public Key / Forwarding To / NS Record +
      the two one-time DNS records (A `<ns>` -> server IP, NS `<domain>` -> `<ns>`).
- [ ] `dnstt_info` / `dnstt_restart` / `dnstt_remove` (removes unit, rules,
      restores resolved, deletes `$DNSTT_DIR` + binary, logs). Protocol
      menu option 7 opens the `dnstt_menu` submenu (setup/re-setup,
      details, restart, remove) — it was previously unreachable dead code.
- [ ] `dnstt_derive_pub`: X25519 pubkey from 64-hex privkey via openssl DER.
- [ ] `dnstt_pub_from_run`: fallback — brief probe run of the binary, grep `pubkey`.
- [ ] `dnstt_binary_ok`: ELF check + real `-gen-key` run emitting 64-hex keys.
- [ ] `dnstt_ensure_binary`: prebuilt from tools-v1 release
      (`$DNSTT_REL/dnstt-server-linux-$arch`, amd64/arm64), smoke-tested;
      fallback: install Go, clone pinned dnstt source, `go build`.
- [ ] `dnstt_install_go`: `apt golang-go` first; else pinned Go 1.22.12 tarball
      from go.dev/dl (fallback dl.google.com), sha256-verified per arch,
      `go version` must report 1.22.12.
- [ ] `dnstt_clone_pinned`: clones Mygod/dnstt (fallback gharib-uk/dnstt),
      checks out `DNSTT_SRC_COMMIT`, verifies HEAD equals it.
- [ ] `dnstt_fw_add` / `dnstt_fw_del`: NAT REDIRECT UDP :53 -> 5300 (iptables
      + ip6tables, idempotent add, loop delete).
- [ ] `dnstt_restore_resolved`: only if `.resolved_stopped` exists; restores
      resolv.conf symlink target, re-enables/starts systemd-resolved.

## 7. DT Proxy — menu option 10, `dtproxy_menu`

- [ ] Second direct DNSTT endpoint on its own UDP port (no DNS delegation).
- [ ] `dtproxy_setup`: domain label prompt (validated), UDP port [5500]
      (1-65535). The UDP port is checked free before any key/unit work
      (a running DT Proxy is stopped first on re-setup, same pattern as
      the WS proxy), and the details block prints only if the service is
      active AND the UDP port is listening — otherwise an honest
      "did not start" message. Key: reuse DNSTT `server.key` if present, else
      **`dnstt_choose_key` (audit B1 — properly defined)**: reuse existing
      DNSTT key, else offer to generate a fresh one (`-gen-key`, stdout-parse
      fallback), prompts on stderr only (stdout = the key), decline -> fail.
      Derives pubkey (openssl, else probe run), saves `server.key` (600),
      `server.pub`, `domain.txt`, `port.txt`. Writes unit
      `kok-dtproxy.service` (`-udp :<port>`, forwards to SSH, `Restart=always`),
      enables (so it survives a reboot and the watchdog covers it) + restarts,
      prints resolver/port/domain/pubkey/status.
- [ ] Menu: setup/re-setup, restart, remove (unit + `$DTP_DIR`).

## 8. Protocol & Panel Management — menu option 9

- [ ] Status tags: `svc_tag` (Active/Inactive via `systemctl is-active`),
      `inst_tag` (Installed/Not Installed). `port_busy` via `ss -tulnp`.
- [ ] badvpn (1/2): install only if `/usr/local/bin/badvpn-udpgw` missing;
      `apt_install build-essential cmake git pkg-config libnspr4-dev libnss3-dev`;
      clone ambrop72/badvpn at tag `1.999.130` (`--depth 1 --branch`), or
      `BADVPN_COMMIT_OVERRIDE` full-sha checkout; verify HEAD == pinned commit
      `752c6b49…`; cmake Release build (`-DBUILD_TUN2SOCKS=OFF -DBUILD_CLIENT=OFF
      -DBUILD_FLOODER=OFF`), `make badvpn-udpgw`, ELF-verify, install,
      record commit in `/etc/kok-manager/badvpn.commit`; unit
      `badvpn-udpgw.service` (`--listen-addr 127.0.0.1:7300 --max-clients 1000
      --max-connections-for-client 100`, `Restart=always`); enable --now.
      Uninstall removes unit + binary + reload. Already-installed: repairs
      a missing unit via `badvpn_write_unit` (same unit content) and reports
      the honest running/NOT-running status instead of printing details.
- [ ] udp-custom (3/4): install only if `/root/udp/udp-custom` missing; amd64
      only (arm64 cleanly refused). Download pinned commit `c76058cd…` from
      `raw.githubusercontent.com/http-custom/udp-custom/<commit>/bin/udp-custom-linux-amd64`,
      sha256-verify, `chmod +x`. Config `/root/udp/config.json`
      (listen `:36712`, stream_buffer 33554432, receive_buffer 83886080,
      auth passwords). Unit `udp-custom.service` (`Restart=always`,
      `RestartSec=2s`, WorkingDirectory /root/udp). sysctl rmem/wmem 83886080.
      Uninstall removes unit + `/root/udp`. Already-installed: repairs a
      missing unit (`udpcustom_write_unit`) and a missing config
      (`udpcustom_write_config`), and reports the honest running/NOT-running
      status instead of printing details.
- [ ] SSL Tunnel (5/6): install only if `/etc/stunnel/kok.conf` missing;
      `apt_install stunnel4`; self-signed cert (RSA 2048, 3650 days,
      `/C=MM/.../CN=localhost`) -> `kok.key`/`kok.crt`/`kok.pem` (600);
      config `kok.conf` (accept 444 -> 127.0.0.1:<ssh_port>); `ENABLED=1` in
      `/etc/default/stunnel4`; `systemctl enable stunnel4`; watchdog
      `--ensure-only` for the Restart drop-in; restart; verify port 444
      listening. Uninstall removes `kok.conf` + `kok.pem` + `kok.key` +
      `kok.crt` (audit fix: key/cert no longer left behind) and restarts stunnel4.
- [ ] Websockets Proxy (9/10): profile picker [1] v1.2-RustFast (`rustfast`),
      [2] v1-vodafoneIE (`vodafone`), [3] v0-WebSockets (`v0`), [0] cancel.
      DEFAULT is [3] v0 + port 80 (teacher's setup, 2026-12-09).
      Port prompt (space-separated, default 80), each validated 1-65535
      and free (`port_busy`). `fw_note`. Arch detect (amd64/arm64).
      Download falconproxy from tools-v1 (`$DNSTT_REL/falconproxy-linux-$arch`);
      if unavailable, build from `$KOK_RAW/wsproxy.go` with Go
      (`dnstt_install_go`). Save `/etc/falconproxy/profile` + `/etc/falconproxy/ports`.
      Unit `falconproxy.service` (`-ports "<ports>" -backend 127.0.0.1:<ssh>
      -profile <profile>`, `Restart=always`); enable --now; report.
      Re-install stops a running falconproxy first, so the port-free check
      does not refuse while the proxy itself holds the port (the unit stays
      enabled, so the watchdog revives it if the install then fails).
      Uninstall removes unit + binary + `/etc/falconproxy`.
- [ ] Nginx Proxy (11): if nginx missing: install nginx + openssl, self-signed
      cert `/etc/nginx/kok.crt/.key`, config `/etc/nginx/conf.d/kok-ws-proxy.conf`
      (80 + 443 ssl default_server, proxy_pass to first falconproxy port,
      default 8080, Upgrade headers), `nginx -t`, enable --now + reload,
      watchdog `--ensure-only`. SUCCESS requires the service actually
      active, not just a passing config test. Install is REFUSED (before
      any download) while the Websockets Proxy holds port 80 — nginx would
      listen on 80 and proxy to 127.0.0.1:80 (itself); move the proxy to
      another port first. If installed: manage submenu — restart,
      view config, remove KOK config only (nginx package kept), back.
- [ ] ZiVPN (16/17): install only if `/usr/local/bin/zivpn` missing; runs the
      OFFICIAL installer `zi.sh` from `zahidbd2/udp-zivpn` (main) — no checksum,
      amd64 binary only (other arches refused with a plain message). The
      installer itself asks for the UDP password(s) (comma-separated, default
      `zi`), does a full apt upgrade, generates the self-signed cert RSA 4096
      (`CN=zivpn`, `/etc/zivpn/`), writes config `/etc/zivpn/config.json`
      (listen `:5667`, obfs `zivpn`, auth passwords), sysctl rmem/wmem
      16777216, the unit `zivpn.service` (WorkingDirectory /etc/zivpn,
      `Restart=always`, `ZIVPN_LOG_LEVEL=info`, CapabilityBoundingSet /
      AmbientCapabilities CAP_NET_ADMIN/BIND_SERVICE/RAW, NoNewPrivileges=true),
      and adds iptables DNAT 6000:19999 -> 5667 + ufw allow 6000:19999/udp and
      5667/udp. Already-installed: repairs a missing unit via `zivpn_write_unit`
      (same unit content) and shows live details. Uninstall runs the official
      `ziun.sh` first, then our hard-stop verification + leftover cleanup.
- [ ] X-UI Panel (12/13): install only if no `x-ui.service` and no
      `/usr/local/x-ui`. Installs plain x-ui from alireza0 (NOT 3x-ui):
      warns it runs the official installer for the LATEST version with NO
      checksum verification (installer downloads with --no-check-certificate);
      confirm `[y/N]`. Downloads `https://x-ui.alireza0.dev/install.sh` and
      runs `bash <installer>` with no version arg (installer prompts for
      port/user/password). Afterwards runs watchdog `--ensure-only`
      for the x-ui Restart drop-in and restarts x-ui if active. Prints a
      real end verdict: SUCCESS only if `systemctl is-active x-ui` AND an
      x-ui TCP listener exists (the panel port is chosen inside the
      upstream installer), otherwise an honest "did not start" message.
      Logs. (An old 3x-ui still counts as "already installed" — uninstall
      it first via Protocol 13.)
      Uninstall: confirm, hard-stop verification, remove unit + `/usr/local/x-ui`
      + `/etc/x-ui`.
- [ ] Protocol manager menu numbering kept exactly: 1-13, 16, 17, 0 (16/17 for
      ZiVPN, 12/13 for X-UI — historical numbering preserved).

## 9. Traffic Monitor (Lite) — menu option 11

- [ ] Default interface from `ip route`, fallback first non-lo interface.
- [ ] Since-boot RX/TX/Total from `/sys/class/net/<iface>/statistics/*_bytes`.
- [ ] `vnstat -d` / `vnstat -m` if installed, else tip to install vnstat.
- [ ] Speed test [1]: `ping -c 4 -q 1.1.1.1`, 25 MB download from
      `speed.cloudflare.com/__down?bytes=25000000`, prints Mbps + MB/s.

## 10. Block Torrent (Anti-P2P) — menu option 12

- [ ] 10 match strings: `BitTorrent`, `BitTorrent protocol`, `peer_id=`,
      `.torrent`, `announce.php?passkey=`, `info_hash`, `get_peers`,
      `find_node`, `announce_peer`, `torrent`.
- [ ] `torrent_on`: iptables string-match DROP rules (tcp + udp) in FORWARD and
      OUTPUT, idempotent (`-C` before `-A`).
- [ ] `torrent_off`: removes all such rules (loop while `-C` succeeds).
- [ ] `torrent_status`: ON iff the FORWARD/tcp BitTorrent rule exists.
- [ ] Menu: enable (touches `/etc/kok-manager/torrent_block` marker on success,
      removes it if rules could not be added), disable (removes rules + marker).
- [ ] Watchdog re-applies the rules when the marker exists and rules are OFF
      (reboot persistence).

## 11. CloudFlare Free Domain — menu option 13

- [ ] Token stored in `/etc/kok-manager/cf_token` (600), shown only as saved/not set.
- [ ] Set/change token: instructions (My Profile -> API Tokens -> Edit zone DNS),
      verify via `GET /user/tokens/verify` (`"success":true`).
- [ ] Create records: prompt zone + subdomain label [t]; look up zone id
      (`GET /zones?name=`); upsert A `ns.<zone>` -> server IP and NS
      `<label>.<zone>` -> `ns.<zone>` (proxied false, ttl 120; PATCH if exists,
      else POST). On success offers to run `dnstt_setup <fqdn>`.
- [ ] Delete token. `cf_api` helper (Bearer token, 30 s timeout, JSON).
      `cf_first_id` extracts the first 32-hex-char id from JSON.

## 12. SSH Banner — menu option 14

- [ ] Shows current banner (`/etc/kok-manager/banner.txt`) or (none).
- [ ] Set: writes banner file (644), backs up `sshd_config` to
      `sshd_config.kokbak` (first time only), sets/replaces the `Banner` line,
      restarts ssh service. Remove: deletes the `Banner` line for this file,
      removes banner file, restarts ssh.
- [ ] Live banner [3] (off by default): writes marker
      `/etc/kok-manager/banner.live` + cron `/etc/cron.d/kok-livebanner`
      (`* * * * * root /usr/local/kok-manager/kok-menu.sh --update-banner`),
      regenerates the banner immediately and every minute. Format (plain text,
      never ANSI — sshd shows it raw):
      `KOK CHANNEL` / `Traffic: RX x.xx GB | TX y.yy GB | Total z.zz GB`
      (default-route iface stats since boot; `Traffic: n/a` if unreadable) /
      `Online users: N` or `Online users: N (name1, name2)`. "Online" =
      managed SSH users with a live `who` session (DNSTT/WS-proxy users count,
      they authenticate via SSH; VLESS/VMess users are not SSH users).
      Static [1] and Remove [2] turn live off first (marker + cron removed).
      Full uninstall removes the live cron file + marker. `--update-banner`
      (handled before the root/activation checks) only rewrites the banner
      file. Option [3] also sets the `Banner` line in `sshd_config` itself
      (same as [1]: backup, replace-or-append, restart sshd), so the live
      banner shows immediately with nothing extra to do.

## 13. Auto-Reboot — menu option 15

- [ ] Shows current schedule from `/etc/cron.d/kok-autoreboot` or (not set).
- [ ] Daily reboot at HH:MM [04:00] (validated 0-23 / 0-59); weekly Sunday
      same time. Writes cron file (644), logs.
- [ ] Disable (removes cron file). Reboot now (confirm `[y/N]`, `reboot`).

## 14. Cleanup / Backup / Restore / Uninstall — menu options 16-18, 99

- [ ] `cleanup_expired`: runs `kok-expire.sh`, logs `CLEANUP manual`.
- [ ] `backup_accounts`: `tar -czf /root/kok-manager-backup-<YYYYMMDD-HHMM>.tar.gz`
      with `etc/kok-manager/users.db` + `etc/kok-manager/keys.txt`, logs.
- [ ] `restore_accounts`: prompts backup path; extracts to temp dir; requires
      `users.db` inside. Holds the DB lock for the whole restore. Reads the
      backup on fd 3 so re-register prompts can still use stdin. For each line:
      already managed -> skip; Linux user missing -> `useradd`, set password +
      expiry from backup, append full line, `bw_rule_add`; orphan Linux user
      -> per-user y/n prompt to re-register from the backup (password/expiry
      from backup, `chpasswd` + `chage` + append line + `bw_rule_add`,
      log `RESTORE-REREGISTER`). A stale line for the same username is
      removed before the fresh append, so a restore never leaves duplicate
      DB lines. If the backup also has DNSTT/DT Proxy keys, it offers to
      restore them too (key dirs copied back, perms fixed, services
      enabled + restarted). Reports restored / re-registered / skipped.
- [ ] `uninstall`: confirm `[y/N]`; ask "Also DELETE all managed SSH accounts?
      [y/N]". Yes -> delete accounts (`bw_rule_del`, `bw_state_clean`,
      `pkill`, `userdel -r`) and remove `$CONF_DIR` entirely. No -> keep the
      Linux accounts AND `users.db` + `keys.txt` (audit G2 fix) so a reinstall
      finds them again; still removes bw rules/state for the accounts.
      Disables/removes all KOK units (incl. legacy `kok-dnstt*`), removes
      binaries, stunnel files, nginx KOK config, `/root/udp`, `/etc/zivpn`,
      `/etc/falconproxy`, DNSTT firewall rules, torrent rules + marker,
      Restart drop-ins, banner line, live-banner marker + cron file, cron files, `/usr/local/bin/menu`,
      `/usr/local/bin/kok-genkey`, `$BASE_DIR`, log file. Exits 0.
      (Audit fix: no duplicated `disable --now kok-dnstt...` line; kokbw
      iptables rules are removed via `bw_rule_del`.)

## 15. kok-expire.sh (hourly cron)

- [ ] Exits 0 silently if no `users.db`.
- [ ] Locks DB (fd 9) then BW (fd 8); skips run if a lock cannot be taken.
- [ ] For each expired line (`expiry <= now`): remove iptables kokbw rule,
      delete from `bw.state` / `bw.locked`, `pkill -u`, `userdel -r`
      (fallback `userdel`), log `EXPIRED-REMOVED user=<u>`.
- [ ] Live lines are kept (exact-username match); DB rewritten atomically
      via `mktemp` + `mv`, mode 600.

## 16. kok-limit.sh (every-minute cron)

- [ ] Exits 0 silently if no `users.db`.
- [ ] Holds BW lock (fd 8) for the whole run; snapshots `bw.state` under it.
- [ ] Multi-login limit: counts `pgrep -u <user> -x sshd` PIDs; kills the
      newest sessions above the limit (`tail -n <extra>`), logs `LIMIT-KILL`.
      Limit 0/empty = unlimited.
- [ ] Bandwidth quota: ensures the iptables owner-match ACCEPT rule exists
      (`kokbw:<user>`); reads its byte counter (`iptables -L OUTPUT -v -x -n`);
      accumulates into `total` (handles counter going backwards after a
      reboot/rule reset by counting fresh bytes); writes `user|last|total`
      to new `bw.state`, atomic `mv`, mode 600.
- [ ] Quota reached (`total >= bw * 1073741824`, bw != 0): `usermod -L`,
      `pkill -u`, append to `bw.locked`, log `BW-LOCK`. Usage below quota
      (or quota raised/0): `usermod -U`, remove from `bw.locked`, log `BW-UNLOCK`.
- [ ] Users missing from Linux are skipped for that minute.

## 17. kok-genkey.sh

- [ ] Root check. Mints `KOK-<6 A-Z0-9>-<6 A-Z0-9>`, appends to
      `/etc/kok-manager/keys.txt` (600), prints the key and where it was saved.

## 18. kok-watchdog.sh (cron every 5 min + @reboot)

- [ ] Usage: `kok-watchdog.sh [--ensure-only]` (overrides only) or full run.
- [ ] Exits 0 if `systemctl` is missing.
- [ ] `ensure_restart <unit> [required-config]`: creates
      `/etc/systemd/system/<unit>.d/10-kok-restart.conf` with
      `[Service]\nRestart=always\nRestartSec=5` (only when the unit exists
      and the required config file exists, if any); `systemctl enable <unit>`;
      `daemon-reload` once if anything changed. Drop-in path built in a
      separate statement (the old one-line `local` expansion bug is gone).
- [ ] `ensure_all`: stunnel4 (needs `/etc/stunnel/kok.conf`), nginx (needs
      `/etc/nginx/conf.d/kok-ws-proxy.conf`), sshd/ssh (always), x-ui
      (whenever its unit exists). Own KOK units are NOT touched (they already
      carry `Restart=always`).
- [ ] `check_service <unit> [required-config]`: restarts a unit that is
      enabled but not active; logs outcome. Covers dnstt, kok-dtproxy,
      badvpn-udpgw, udp-custom, falconproxy, zivpn, stunnel4, nginx,
      sshd/ssh, x-ui — each gated on its config file / binary / unit.
- [ ] `torrent_ensure`: if the `torrent_block` marker exists and rules are
      OFF, re-applies them and logs.
- [ ] Port-53 hint: if DNSTT is configured but down and UDP :53 is held by
      another process, logs that restart alone will not fix it.
- [ ] Admin escape hatch: a `systemctl disable`d service is left alone.
- [ ] Test seams (env overrides, test suite only): `KOK_CONF_DIR`,
      `KOK_LOG_FILE`, `KOK_SYSTEMD_DIR`.

## 19. wsproxy.go (falconproxy-compatible WebSocket -> SSH proxy)

- [ ] Flags: `-ports` (space-separated, default `80`), `-backend`
      (default `127.0.0.1:22`), `-profile` (`rustfast` | `vodafone` | `v0`).
- [ ] Listens on each port; per-connection goroutine; `sync.WaitGroup`.
- [ ] WebSocket upgrade: parses headers (max 64), requires
      `Upgrade: websocket` + `Sec-WebSocket-Key`; computes `Sec-WebSocket-Accept`
      (SHA-1 + GUID, base64); replies `101 Switching Protocols`.
- [ ] Non-WebSocket requests get a camouflage landing page by profile:
      rustfast = plain `OK` text, vodafone = Apache "It works!" HTML,
      v0 = empty (connection closed with no body).
- [ ] Frame handling: client frames unmasked + forwarded to backend;
      backend bytes sent as binary WS frames; ping -> pong; close -> close.
- [ ] **Audit B3 fixes**: `maxFrameSize = 1 MiB` — frames larger than that are
      rejected before allocation; 30 s read deadline for the upgrade request;
      per-frame read deadline renewed to `idleTimeout = 10 min`; 30 s write
      deadline on backend->client writes.

## 20. Pinned versions / hashes (exact values from v3 — do not re-derive)

- [ ] Go `1.22.12`: amd64 sha256 `4fa4f869b0f7fc6bb1eb2660e74657fbf04cdd290b5aef905585c86051b34d43`,
      arm64 sha256 `fd017e647ec28525e86ae8203236e0653242722a7436929b1f775744e26278e7`.
- [ ] dnstt source commit `17aa1fed864cd5493e3d09a14df1b8b5cc1df123`
      (Mygod/dnstt, fallback gharib-uk/dnstt).
- [ ] badvpn tag `1.999.130`, commit `752c6b492bc6866e8af8313a6e348d5e0370fe1f`.
- [ ] udp-custom commit `c76058cd37c1516b1c869e8ef45cdc952441b962`,
      amd64 sha256 `2a1b5584c7947feb5a02e847e09795751024f63ce7137a353c2b9c2a4282d636`.
- [ ] ZiVPN: official `zi.sh` / `ziun.sh` (repo `zahidbd2/udp-zivpn`, main) —
      no checksum, amd64 binary only. `zivpn_write_unit()` content matches
      the unit `zi.sh` writes (verified 2026-12-09).
- [ ] X-UI: plain x-ui from alireza0, latest — installer URL
      `https://x-ui.alireza0.dev/install.sh`, run with no version arg, NO
      checksum verification (installer downloads with --no-check-certificate).
      User's explicit choice (2026-12-09); NOT 3x-ui.
- [ ] dnstt-server + falconproxy: user's own tools-v1 release
      `https://github.com/KOKOWNER/kok-ssh-manager/releases/download/tools-v1`
      (dnstt binary verified by functional smoke test — no published checksum).
- [ ] `verify_sha256 <file> <expected>`: deletes the file on mismatch.
- [ ] `verify_elf <file>`: non-empty + ELF magic `7f454c46`.

## 21. Tests — `test_kok_manager_v4.sh`

- [ ] Fresh stub suite (fake `id`/`useradd`/`systemctl`/`iptables`/`ss`, real
      `flock`/`sha256sum`), same ground as the old suite: orphan re-register,
      `pick_user`, `create_account`, locked rewrite race, watchdog ensure-only
      + full run + port-53 hint, wsproxy.go structural checks,
      `dnstt_choose_key` reuse/generate/decline, `verify_sha256`/`verify_elf`,
      `restore_accounts` orphan flow, unknown user.
- [ ] 57 checks, all passing (two consecutive full runs). Added for the
      2026-12-09 teacher-parity / functional review: T31 DT Proxy enable;
      T32/T32b DNSTT re-setup does not stop the running service; T33 WS
      proxy re-install while running; T34 restore dedupes stale DB lines;
      T35 key restore enables services; T36 option 7 opens `dnstt_menu`;
      T37/T38 badvpn / udp-custom already-installed unit repair; T39a/T39b/T39c
      X-UI end verdict (incl. active-but-no-listener); T40a/T40b nginx
      end verdict; T41 nginx refuses while WS proxy holds :80; T42/T42b/T42c
      DNSTT upstream pre-flight + :53-listening check; T43 DNSTT key
      regeneration re-syncs DT Proxy; T44a/T44b DT Proxy port-free check +
      details only on a live service; T45a/T45b/T45c aborted DNSTT setup
      restores systemd-resolved (or correctly does not); T46 real `ss`
      layout (no Netid column) — DNSTT SUCCESS, not a false "did not start".
- [ ] `bash -n` on every shell script; `gofmt`/`go vet`/`go build` on
      wsproxy.go if a Go toolchain exists (none in this sandbox — structural
      review only, stated plainly).

## 22. Deliberate changes vs v3 (clean-rewrite improvements, behaviour kept)

- [ ] DB lookups use exact-field matching (awk `$1==u`) instead of
      `grep -F "user|"` — the old form could match a longer username that
      contains the searched name as a substring (e.g. searching `alice`
      also matched `malice`). Same on-disk format, same results for real
      usernames, no silent cross-user edits. (Same fix in kok-expire.sh.)
- [ ] `ssltunnel_uninstall` also removes `kok.key` / `kok.crt` (v3 left them).
- [ ] `uninstall` has no duplicated `disable --now kok-dnstt...` line and
      removes kokbw iptables rules via `bw_rule_del` (v3 left them).
- [ ] `dnstt_choose_key` is a real, defined function (v3 called an undefined
      one — audit B1).
- [ ] Code is reorganised into clearly-named sections/functions with English
      comments; no duplicated blocks (shared helpers: `confirm_yn`,
      `read_validated_*`, `db_*`, `lock_*`, `torrent_*` shared with the watchdog
      via the same rule list, `svc_*` tags, `stop_service_hard` — every
      uninstall stops the service for real (stop, SIGKILL the unit, pkill the
      process pattern) and verifies it is gone before reporting "removed",
      so no orphan process keeps the menu showing (Active)).

## 23. Known unverifiable-in-sandbox items (kept as in v3, noted)

- [ ] DNSTT live behaviour: `dnstt_derive_pub` (openssl DER), `dnstt_pub_from_run`
      (probe run), badvpn source build, Go toolchain install path, udp-custom
      arm64 refusal — never live-verified; kept verbatim from v3.
- [ ] tools-v1 release asset list (dnstt-server + falconproxy, amd64/arm64)
      from a 2026-11-08 connector note — not re-verified here.
- [ ] X-UI installer behaviour after the checksum gate (it prompts the operator
      for port/user/password on screen).
- [ ] `check_activation` edge case: a lost `keys.txt` forces re-activation.
- [ ] New 2026-12-09 checks still need LIVE confirmation on the VPS (all are
      stub-verified only): DNSTT pre-flight on a dead 8787 + the SSH-forward
      offer, UDP :53 actually listening after a crash-loop, DT Proxy busy-port
      refusal, nginx :80 refusal with a real falconproxy on :80, aborted DNSTT
      setup leaving DNS working, DNSTT key regeneration re-syncing a live
      DT Proxy.
