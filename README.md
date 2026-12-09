# KOK SSH Manager v4

VPS ပေါ်မှာ SSH အကောင့်တွေ စီမံတဲ့ menu script — KØ.K ကိုယ်ပိုင် အသစ်ရေးထားတဲ့ code ဖြစ်ပါတယ်။
**v4 သည် v3 ကို အစမှ ပြန်ရေးထားတာ (clean rewrite)** — feature အားလုံး အတူတူပဲ၊
code ကိုတော့ သန့်ရှင်းအောင် ပြန်စီထားတယ်။ အဟောင်း `kok-manager` ထဲက data
(`users.db`, `keys.txt`, settings) တွေနဲ့ အပြည့်အဝ ကိုက်ညီတယ် — upgrade လုပ်ရင်
user/key တွေ ဘာမှ မပျက်ဘူး။

## GitHub repo

v4 repo: **KOKOWNER/kok-ssh-manager** (အသစ် — ဒီ repo ကို မဖွင့်ရသေးဘူး၊
publish လုပ်တဲ့အချိန်မှ ဖွင့်မယ်)။

⚠️ **သတိပြု:** အဟောင်း `KOKOWNER/kok-manager` repo ကို **မဖျက်ရသေးဘူး** —
v4 ကို repo အသစ်မှာ တင်၊ စစ်ပြီး၊ အတည်ပြုပြီးမှ ဖျက်ရမယ်။ ပြီးတော့
dnstt-server + falconproxy binary တွေက အဟောင်း repo ရဲ့ **tools-v1 release**
မှာ ရှိနေသေးတယ် (`DNSTT_REL` ကြည့်) — အဟောင်း repo မဖျက်ခင် အဲဒီ asset တွေကို
repo အသစ်ဆီ ရွှေ့ထားရမယ်၊ မဟုတ်ရင် DNSTT / Websockets Proxy download ပျက်မယ်။

⚠️ **keys.txt ကို GitHub မှာ ဘယ်တော့မှ မတင်ပါနဲ့** — serial key တွေ public
ဖြစ်သွားမယ်။ install.sh က `keys.txt` ကို တင်တာ မဟုတ်ဘူး၊ ဒါပေမဲ့ folder
တစ်ခုလုံး manual တင်ရင် `keys.txt` ပါ ပါသွားနိုင်လို့ အရင် ဖယ်ထားပါ။

## တပ်ဆင်နည်း (VPS ပေါ်မှာ)

ဒီ folder တစ်ခုလုံးကို VPS ပေါ် တင်ပြီး:

```bash
sudo bash install.sh
```

တပ်နေစဉ် Serial Key တောင်းရင် `keys.txt` ထဲက key တစ်ခုကို ထည့်ပါ။

GitHub ကနေ one-line တပ်ချင်ရင် `install.sh` ထဲက `RAW_BASE` က
`KOKOWNER/kok-ssh-manager` အတိုင်း အဆင်သင့် ဖြစ်နေပါပြီ:

```bash
curl -L -o install.sh "https://raw.githubusercontent.com/KOKOWNER/kok-ssh-manager/main/install.sh" \
  && chmod +x install.sh && sudo ./install.sh
```

အဟောင်း v3 ကနေ upgrade လုပ်ချင်ရင်: ဒီ folder ကို VPS ပေါ် တင်ပြီး
`sudo bash install.sh` ပဲ run လိုက်ပါ — `/etc/kok-manager/users.db` နဲ့
`keys.txt` တွေက အလိုအလျောက် ကျန်နေပြီး၊ `menu` ပြန်ဖွင့်ရင် အကောင့်တွေ
အကုန် ဆက်ပြီး manage လုပ်လို့ရတယ်။

## သုံးနည်း

```bash
menu
```

- Menu ကို အပိုင်း ၄ ခု (USER MANAGEMENT / VPN & PROTOCOLS / SYSTEM SETTINGS / DANGER ZONE) နဲ့ နှစ်ကော်လံ ပြတယ်
- SSH အကောင့် ထုတ် (username + password (Enter = auto) + days + connection limit + **bandwidth limit GB**, ပြီးရင် client config တန်း ထုတ်ပေး) / သက်တမ်းတိုး / ဖျက် / Lock / Unlock / Edit (password, ရက်, limit, bandwidth ပြင်) / စာရင်း (Bandwidth used ကော်လံ ပါ) / Generate Client Config
- Online user ကြည့်၊ session ပိတ်ချ
- Protocol & Panel Management: badvpn (UDP 7300), udp-custom, SSL Tunnel (444), DNSTT (53), Websockets Proxy (version ရွေး), Nginx Proxy (80/443), ZiVPN (UDP 5667), X-UI Panel — install/uninstall + status
- Traffic Monitor (Lite) + Speedtest
- Block Torrent (Anti-P2P), SSH Banner, Auto-Reboot Task, Cleanup Expired, Backup/Restore, Uninstall [99]
- သက်တမ်းကုန် အကောင့်တွေ နာရီတိုင်း အလိုအလျောက် ဖျက်ပေးတယ်
- Multi-login limit ကို မိနစ်တိုင်း စစ်ပြီး ပိုနေတဲ့ connection တွေ ပိတ်ပေးတယ်
- **Bandwidth (GB) limit**: အကောင့် တစ်ခုချင်း traffic ကို iptables owner-match counter နဲ့ တိုင်းတယ် — quota ပြည့်ရင် အကောင့် lock + session ပိတ် (`BW-LOCK`), Edit မှာ quota တိုးပေး/0 လုပ်ရင် ၁ မိနစ်အတွင်း auto unlock (`BW-UNLOCK`)။ သုံးပြီးသား ပမာဏ `/etc/kok-manager/bw.state` မှာ သိမ်းလို့ reboot ကြောင့် မပျက်ဘူး

## DNSTT (SlowDNS)

Protocol Manager ထဲက `[7] Install/View DNSTT (Port 53)`:

- **Setup** – မူရင်း script ရဲ့ flow အတိုင်း:
  1. Port 53 ကို လွှတ်ပေး (systemd-resolved ကို ရပ်)၊ port လွတ်/မလွတ် စစ်
  2. Forward ရွေး: `[1]` SSH (local SSH port) / `[2]` V2Ray backend (port 8787) — ရွေးထားတဲ့ backend မှာ တကယ် နားထောင်နေတဲ့ service ရှိမရှိ အရင် စစ်တယ်၊ V2Ray 8787 သေနေရင် SSH forward ကို ပြောင်းဖို့ မေးတယ်
  3. DNS records: `auto` (parent domain ထည့်ရုံနဲ့ nameserver + tunnel domain auto ထုတ်) / `custom` (nameserver domain + tunnel domain ကိုယ်တိုင် ထည့်)
  4. MTU ထည့် (သို့) Enter = default
  5. Key အသစ် auto ထုတ် (`server.key` / `server.pub`)၊ `dnstt` systemd service အနေနဲ့ UDP **53 တိုက်ရိုက်** run
- Setup ပြီးရင် **DNSTT Connection Details** ပြပေးတယ် (Tunnel Domain / Public Key / Forwarding To / NS Record) — customer တွေကို ဒါပဲ ပေးရုံပဲ
- တစ်ခါထည့်ရမယ့် **DNS record ၂ ခု** ကိုလည်း ပြပေးတယ် (Cloudflare မှာ DNS only / grey cloud):
  1. `A` record: `<nameserver domain>` → ဆာဗာ IP
  2. `NS` record: `<tunnel domain>` → `<nameserver domain>`
- **View** – Connection Details ပြန်ပြ၊ **Uninstall** – service ဖျက် + systemd-resolved ပြန်ဖွင့်
- dnstt-server binary ကို GitHub release ကနေ pre-compiled ဆွဲချ (မရှိသေးရင် source ကနေ တစ်ခါ build)

## Orphan အကောင့် ပြန်သွင်း (Re-register)

Linux မှာ အကောင့် ရှိနေပြီး managed list (`users.db`) မှာ မရှိရင် (ဥပမာ
uninstall တုန်း အကောင့် မဖျက်ခဲ့ရင်):
- Menu → **Create New User** → အဲဒီ username ရိုက်ရင် "Re-register this
  user under KOK management? (y/n)" လို့ မေးတယ် — `y` ဆို password /
  ရက် / limit / bandwidth အသစ် သတ်မှတ်ပြီး list ထဲ ပြန်သွင်းပေးတယ်။
- Renew / Edit / Lock / Unlock လုပ်တုန်း အဲဒီ username ရိုက်ရင်လည်း
  အတူတူ မေးပြီး ပြန်သွင်းပေးတယ်။
- **Restore User Data** လုပ်တုန်း backup ထဲက user က Linux မှာ ရှိနေရင်
  တစ်ယောက်ချင်း မေးပြီး backup က password/expiry နဲ့ ပြန်သွင်းပေးတယ်။
- Uninstall လုပ်တုန်း အကောင့် မဖျက်ဘူးဆို `users.db` + `keys.txt` ကို
  ချန်ထားပေးတယ် — ပြန် install ရင် အဲဒီ အကောင့်တွေ ဆက်ပြီး manage
  လုပ်လို့ရတယ်။

## Watchdog (အမြဲ run နေအောင်)

- `kok-watchdog.sh` က ၅ မိနစ်တစ်ခါ (cron) + reboot တိုင်း run တယ်။
- stunnel4 / nginx / sshd / X-UI တို့ကို `Restart=always` drop-in နဲ့
  ထားပေးတယ် (unit file ကိုယ်တိုင် မပြင်ဘူး — upstream update က
  ဖျက်လို့ မရဘူး)။ `systemctl disable <service>` လုပ်ထားရင် watchdog က
  မထိဘူး — အဲဒါက ရပ်ချင်တဲ့အခါ သုံးတဲ့ escape hatch ပါ။
- Enabled ဖြစ်ပြီး သေနေတဲ့ service ကို ပြန် run ပေးတယ်။ DNSTT သေနေပြီး
  UDP :53 ကို တခြား process (systemd-resolved) က ယူထားရင် log မှာ
  သတိပေးတယ် — restart လုပ်ရုံနဲ့ မရဘူး။
- Torrent block ဖွင့်ထားရင် reboot ပြီးလည်း rule တွေ ပြန်ထည့်ပေးတယ်
  (`/etc/kok-manager/torrent_block` file က ရည်ရွယ်ချက် မှတ်ထားတယ်)။

## Pinned upstream versions

Internet ကနေ ဆွဲတဲ့ binary/installer အများစု fixed version + checksum နဲ့
စစ်ပြီးမှ သုံးတယ် (`kok-menu.sh` အပေါ်ပိုင်းက constants တွေ ကြည့်) —
ခြွင်းချက်က ၂ ခု ရှိတယ် (မင်း ကိုယ်တိုင် ရွေးထားတာ): X-UI က alireza0 latest
(checksum မစစ်ဘူး) နဲ့ ZiVPN က official zi.sh (checksum မစစ်ဘူး, amd64 ပဲ):
- **X-UI:** plain x-ui, alireza0 latest — `https://x-ui.alireza0.dev/install.sh`
  ကို checksum မစစ်ဘဲ run တယ် (installer က --no-check-certificate နဲ့ ဆွဲတယ်)။
  3x-ui မဟုတ်ဘူး။
- **badvpn:** tag `1.999.130` (commit `752c6b49…`) — checkout ပြီးရင်
  commit id ပြန်စစ်တယ်၊ build ပြီးတဲ့ commit ကို
  `/etc/kok-manager/badvpn.commit` မှာ မှတ်တယ်။
  `BADVPN_COMMIT_OVERRIDE=<sha>` နဲ့ တခြား commit build လို့ရတယ်။
- **udp-custom:** commit `c76058cd…` + sha256 စစ်။ amd64 ပဲ ရတယ် —
  arm64 binary upstream မှာ မရှိလို့ cleanly ငြင်းတယ်။
- **ZiVPN:** official `zi.sh` / `ziun.sh` (`zahidbd2/udp-zivpn`) — checksum
  မစစ်ဘူး။ amd64 binary ပဲ ရတယ် — တခြား arch ဆို cleanly ငြင်းတယ်။
  installer ကိုယ်တိုင် password မေးတယ်, apt upgrade အပြည့် လုပ်တယ်,
  DNAT 6000:19999 -> 5667 + ufw rule တွေ ထည့်တယ်။
- **dnstt source fallback:** Mygod/dnstt commit `17aa1fed…` — prebuilt
  binary (tools-v1 mirror) က checksum မရှိလို့ `-gen-key` smoke test နဲ့
  စစ်တယ်။
- **Go toolchain:** `1.22.12` + sha256 စစ်၊ install ပြီးရင်
  `go version` ပြန်စစ်တယ်။

## v3 နဲ့ ဘာကွာလဲ (v4 မှာ ပြင်ထားတာ)

- အစမှ ပြန်ရေးထားတယ် — function နာမည်ရှင်း၊ ထပ်နေတဲ့ block တွေ ဖြုတ်
  (`ask_account_params`, `register_account`, `confirm_yn`, `db_fields`,
  `watchdog_ensure_only`, `valid_domain` စတဲ့ shared helper တွေ)။
- `dnstt_choose_key` ကို အမှန် define လုပ်ထားတယ် (v3 မှာ ခေါ်ထားပြီး
  define မလုပ်ထားလို့ DT Proxy standalone setup ပျက်နေတာ — audit B1)။
- `users.db` lookup ကို field-1 အတိအကျ စစ်တယ် (awk `$1==u`) — v3 ရဲ့
  `grep -F "user|"` က `alice` ရှာရင် `malice` ကိုပါ မှားကိုင်မိတယ်။
  `kok-expire.sh` နဲ့ restore မှာလည်း အတူတူ ပြင်ထားတယ်။
- `ssltunnel_uninstall` က `kok.key` / `kok.crt` ကိုပါ ဖျက်တယ် (v3 က ချန်ထားတယ်)။
- `uninstall` မှာ ထပ်နေတဲ့ `disable --now kok-dnstt...` စာကြောင်း မရှိတော့ဘူး၊
  kokbw iptables rule တွေကိုပါ `bw_rule_del` နဲ့ ဖျက်တယ်။
- Repo အသစ်: **KOKOWNER/kok-ssh-manager**။ `install.sh` ရဲ့ `RAW_BASE` နဲ့
  `wsproxy.go` download URL တွေက အဲဒီ repo ကို ညွှန်တယ်။

## Serial Key အသစ် ထုတ်နည်း (ပိုင်ရှင်အတွက်)

```bash
kok-genkey
```

Key အသစ် ထွက်လာပြီး `/etc/kok-manager/keys.txt` မှာ အလိုအလျောက် မှတ်သွားမယ် —
အဲဒီ key ကို နောက်ဆာဗာ တစ်လုံးမှာ သုံးလို့ရတယ်။

## ဖိုင်တွေ

| ဖိုင် | အလုပ် |
|---|---|
| `install.sh` | တပ်ဆင်တဲ့ script |
| `kok-menu.sh` | အဓိက menu program (`menu` command) |
| `kok-expire.sh` | သက်တမ်းကုန် အကောင့် ရှင်းတာ (cron, နာရီတိုင်း) |
| `kok-limit.sh` | multi-login limit + bandwidth စစ်တာ (cron, မိနစ်တိုင်း) |
| `kok-genkey.sh` | serial key အသစ် ထုတ်တာ |
| `kok-watchdog.sh` | service တွေ အမြဲ run နေအောင် စောင့်ကြည့်တာ (cron, ၅ မိနစ်တစ်ခါ + reboot) |
| `wsproxy.go` | Websockets Proxy source (falconproxy-compatible, prebuilt မရရင် build လုပ်ဖို့) |
| `FEATURES.md` | feature checklist (v3 code ကနေ ထုတ်ထားတာ — parity စစ်ဖို့) |
| `test_kok_manager_v4.sh` | stub test suite (sandbox မှာ run ရတယ်) |

ဒေတာက `/etc/kok-manager/users.db` မှာ root ပဲ ဖတ်လို့ရအောင် (600) သိမ်းတယ်။
Log: `/var/log/kok-manager.log`
