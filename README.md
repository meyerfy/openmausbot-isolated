# openmausbot-isolated

Run [OpenMausBot](https://github.com/milind-soni/OpenMausBot) so its bots start with access to
**nothing**: none of your files, none of your home network, not the machine they run on, not your
tailnet. Only the internet, which they need for their AI models. You then open up exactly what you
want, one connector or one address at a time, and use it from your Mac and iPhone over Tailscale.

It is OpenMausBot's own Docker Compose setup with one small firewall container added. Everything else
keeps upstream's defaults; [the differences](#differences-from-upstream) are listed below.

> Not affiliated with the OpenMausBot project. This repository only wraps its published server image.

## What is isolated

| | Default | How to open it up |
|---|---|---|
| Your files | No host folder is mounted. Bots only see their own Docker volume | Share folders from your Mac (see [Connectors](#give-the-bots-access-connectors)) |
| Home network and tailnet | Blocked by `egress-fw` | One line per service in [`egress-fw/egress.nft`](egress-fw/egress.nft) |
| This machine | Blocked by `egress-fw`, assuming it sits behind a router (see [Limitations](#limitations)) | Same allowlist |
| The internet | Open (model APIs, connected apps) | n/a |
| Who can use the bots | Devices on your tailnet that paired with a one-time code | `openmausbot pair` |

## How it works

```mermaid
flowchart LR
  devices["Mac / iPhone"] -- "HTTPS, tailnet only" --> serve["Tailscale Serve<br/>(on the host)"]
  serve --> caddy["caddy<br/>127.0.0.1:8080"]
  caddy -- "unix socket" --> omb
  subgraph fw ["egress-fw's network (rules from egress.nft)"]
    omb["omb<br/>server + bots"]
  end
  omb -- "allowed" --> internet[("Internet")]
  omb -- "only listed address:port" --> allowed[("Allowlisted service")]
  omb -. "rejected" .-> lan[("Home network,<br/>this machine")]
  omb -. "rejected" .-> tailnet[("Tailnet")]
```

Three containers, in [`compose.yaml`](compose.yaml):

- **`egress-fw`** (added by this repo): a tiny Alpine container that owns the network. It loads the
  firewall rules in [`egress-fw/egress.nft`](egress-fw/egress.nft) and then just waits.
- **`omb`** (upstream): the OpenMausBot server and every bot, with the agent CLIs (Claude Code, Codex,
  Grok) added. It has no network of its own: `network_mode: service:egress-fw` puts it inside
  `egress-fw`'s, so every packet it sends passes those rules. It runs with all Linux capabilities
  dropped, so nothing in it can change the rules.
- **`caddy`** (upstream): the web entrance, published on `127.0.0.1` only. It talks to the server over
  a unix socket, and every device that comes through it has to pair.

**Why the firewall container is needed:** a Docker container can reach your home network and tailnet by
default. The host routes its traffic like a router, and a host firewall such as ufw never sees that
routed traffic. For most containers that's acceptable. For AI agents that run commands and read
untrusted web pages and emails, it isn't.

## Requirements

- **Linux** with Docker Engine and the Compose plugin (`docker compose version`). Tested on an
  Arch-based distribution with Docker 29.
- Or **macOS / Windows** with Docker Desktop: see [macOS and Windows](#macos-and-windows). Not tested yet.
- [Tailscale](https://tailscale.com/download) on that machine and on your Mac and iPhone, with
  **MagicDNS** and **HTTPS Certificates** enabled in the admin console's DNS page.
- An account for at least one agent: Claude (Pro/Max or API), ChatGPT/OpenAI for Codex, or Grok.

## Setup

**1. Get the files and configure**

```sh
git clone https://github.com/meyerfy/openmausbot-isolated && cd openmausbot-isolated
cp .env.example .env
tailscale status --self     # shows your machine's tailnet name
```

Edit `.env`: put your machine's full tailnet name (it ends in `.ts.net`) into `OMB_HTTPS_HOST` and
`OMB_PUBLIC_URL`. If port 8080 is taken, pick another and use it everywhere you see `8080` below:
`OMB_HTTP_PORT`, the end of `OMB_PUBLIC_URL`, and the `tailscale serve` commands.

**2. Start it and check the firewall**

```sh
docker compose up -d --build
scripts/check-egress.sh
```

The check should say names resolve, the internet is reachable, and every private target it could test
is `blocked`. To test more, name them: `scripts/check-egress.sh 192.168.1.20:443`.

**3. Sign the agents in** (inside the container, separate from any logins on the host)

```sh
docker compose exec -it omb claude                    # then type /login and follow the link
docker compose exec omb codex login --device-auth     # optional
```

Grok signs in from the app.

**4. Publish it on your tailnet**

```sh
tailscale serve --bg --https=8080 http://127.0.0.1:8080
```

Only devices on your tailnet can reach it. Don't use Tailscale Funnel: that would publish it to the internet.

**5. Connect your Mac**

```sh
docker compose exec omb openmausbot pair --label "Mac"
```

Open the printed link in a browser, or in the [OpenMausBot desktop app](https://github.com/milind-soni/OpenMausBot/releases/latest)
choose **＋ → Connect to another computer** and paste it. Each code works once, for 10 minutes.

**6. Connect your iPhone**

```sh
docker compose exec omb openmausbot pair --phone
```

Scan the QR code with the **MausBot** app from the App Store, or open the link in Safari and use
**Share → Add to Home Screen**. `--phone` allows chat, approvals and reading. Use plain `pair` if the
phone should manage bots and connections too.

**7. Optional:** turn off anonymous usage analytics in **Settings → General → Usage analytics**.

## macOS and Windows

The same files work with [Docker Desktop](https://www.docker.com/products/docker-desktop/), which runs
the containers in a small Linux virtual machine. The firewall runs inside the container's own network,
so the rules apply there too, including to the Mac or PC itself (`host.docker.internal`).
**Not tested yet:** if Docker Desktop can't load the rules, `egress-fw` never becomes healthy and
OpenMausBot doesn't start at all, so it fails safe rather than running unprotected.

Differences from the Linux steps:

- **Windows:** run the commands in **Git Bash** or **WSL**, so `cp` and `scripts/check-egress.sh` work.
  Clone with git (not a ZIP download) so the files keep their Linux line endings.
- **macOS:** if `tailscale` isn't on your PATH, use the app's CLI:
  `/Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg --https=8080 http://127.0.0.1:8080`.
- **The check script** finds your router on macOS, but not on Windows, and only finds the machine's own
  addresses on Linux. Name what you want tested: `scripts/check-egress.sh 192.168.1.1:443
  host.docker.internal:<a port your Mac or PC listens on>`.

On a Mac, the OpenMausBot desktop app is the other option: it runs the bots directly on your Mac, which
is the opposite of what this repository is for.

## Give the bots access (connectors)

Nothing is connected at the start. Add only what you need:

- **Apps** (Gmail, GitHub, Slack, …): put a Composio project key (`ak_…`) in **Settings → API keys**, then
  sign in to each app in **Connected apps**. See OpenMausBot's [Composio guide](https://github.com/milind-soni/OpenMausBot/blob/main/docs/composio.md).
- **MCP servers**: **Plugins → MCP servers → Add server**. Ones that run as a command run inside the
  container, behind the same firewall.
- **Folders on your Mac**: in the desktop app, turn on **Let \<server\>'s bots use this computer**, then
  **Choose what it can use**. It only works while the app is open, and the switch turns it off at once.
- **A service on your network** (Home Assistant, a NAS, …): see below.

### Allow a service on your network

Open [`egress-fw/egress.nft`](egress-fw/egress.nft), un-comment the `elements` block and put in the
address and port, one service per line:

```nft
    elements = {
      192.168.1.50 . 8123,    # Home Assistant
    }
```

Then load the change. Nothing restarts:

```sh
docker compose exec egress-fw nft -f /etc/egress-fw/egress.nft
```

A file with a mistake is refused as a whole, nft shows the line and column, and the old rules stay in
force. Removing an entry stops new connections; connections already open stay open until you run
`docker compose restart omb`.

## Day to day

| Task | Command |
|---|---|
| Status | `docker compose ps` |
| Logs | `docker compose logs -f omb` |
| Pair another device | `docker compose exec omb openmausbot pair --label "iPad"` |
| List / sign out devices | `docker compose exec omb openmausbot devices` / `… devices revoke ID` |
| Check the firewall | `scripts/check-egress.sh` |
| Update | `git pull && docker compose pull --ignore-buildable && docker compose build --pull --no-cache && docker compose up -d` |
| Stop | `docker compose stop` |
| Remove, keeping chats and logins | `docker compose down` and `tailscale serve --https=8080 off` |
| Remove everything, including data | `docker compose down -v` |

The update rebuilds without cache on purpose: the agent CLIs are installed at build time, and the
bots can't update them inside the container. To make updates predictable, pin the server image in
`.env` (`OMB_BASE_IMAGE=ghcr.io/milind-soni/openmausbot@sha256:…`).

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `omb` shows `unhealthy`, bots can't reach their models | `egress-fw` restarted on its own and `omb` lost its network. It fails closed: no network at all, never an unfiltered one | `docker compose restart omb` |
| `egress-fw` keeps restarting, `omb` doesn't start or shows `Exited` | `egress.nft` has a mistake | `docker compose logs egress-fw` shows the line. Fix it, then `docker compose up -d` |
| `check-egress.sh` says names don't resolve | The DNS servers in `.env` are private or unreachable | Use public ones (`OMB_DNS_PRIMARY`, `OMB_DNS_SECONDARY`), then `docker compose up -d` |
| `check-egress.sh` exits with "No private target could be tested" | Nothing on your network answered on the default ports | Name an address and port that answers, e.g. your router's web page |
| The pairing link points at `localhost` | `OMB_PUBLIC_URL` isn't set | Set it in `.env`, then `docker compose up -d` |
| `pair` prints `Reach ✗ https://….ts.net:… doesn't reach this server (no such name yet)` | Expected: the server checks its own address from inside the firewall, where public DNS doesn't know tailnet names and the tailnet is blocked anyway | Nothing. Check from the host instead: `curl https://<your name>.ts.net:8080/api/health` should print `{"app":"openmausbot"}` |
| The page doesn't load on your devices | Tailscale Serve isn't set up, or HTTPS Certificates are off for the tailnet | `tailscale serve status` |

## Limitations

- **A hijacked bot can act as you inside OpenMausBot.** The server trusts anything on its own loopback
  address as its owner (upstream's self-hosted default), and the bots share that loopback. A bot
  manipulated by a web page or email could approve its own requests or change settings. Approvals
  protect against a bot's mistakes, not against a hijacked bot. The real boundary is the container
  plus the firewall: whatever happens inside, it can't reach your files, network or tailnet.
- **Bots aren't separated from each other.** OpenMausBot's per-bot sandbox (bubblewrap) is off unless
  it's switched on and installed, which the published image doesn't do. Every bot runs in the same
  container as the server and could read the agent logins and settings in it, but nothing outside it.
- **Home machine behind a router assumed.** The rules block private addresses. On a machine with a
  public IP address (a VPS), bots could reach its services through that address: add it to the
  `private` list in `egress.nft`.
- **The internet is fully open.** Allowing only certain websites would need a proxy, which OpenMausBot's
  server and browser don't fit well.
- **No IPv6.** All IPv6 is blocked. Docker gives containers none by default anyway.
- **Local VM desktops and control of the host's screen aren't available**, on purpose: both need access
  this setup takes away.

## Differences from upstream

Compared with OpenMausBot's `compose.yaml` and `deploy/local/`. Each is also marked in the files.

| Change | Why |
|---|---|
| `egress-fw` container; `omb` uses its network | The firewall |
| `omb` drops all capabilities and can't gain new ones | Raw sockets would bypass the firewall |
| Public DNS servers for the bots | Lookups through a router would be blocked, and would reveal home-network names |
| Caddy always on `127.0.0.1` (no `OMB_BIND_ADDRESS`) | Devices come in through Tailscale only |
| No `OMB_PHONE_RELAY` | Same |
| `OMB_HTTPS_HOST` defaults to a never-matching name | Upstream passes an empty value when it's unset, which Caddy refuses |
| Extra `omb` healthcheck condition | Shows when `omb` has lost its network |

## License

Apache-2.0. Some files come from OpenMausBot; see [NOTICE](NOTICE).
