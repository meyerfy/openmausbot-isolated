# openmausbot-isolated

Run [OpenMausBot](https://github.com/milind-soni/OpenMausBot) on a Linux machine so its bots start with
access to **nothing**: none of your files, none of your home network, none of your tailnet. Only the
internet, which they need for their AI models. You then open up exactly what you want, one connector or
one address at a time, and use it from your Mac and iPhone over Tailscale.

> Not affiliated with the OpenMausBot project. This repository only wraps its published server image.

## What is isolated

| | Default | How to open it up |
|---|---|---|
| Your files | No host folder is mounted. Bots only see their own Docker volume | Share folders from your Mac (see [Connectors](#give-the-bots-access-connectors)) |
| Home network and tailnet | Blocked by `egress-fw` | One line per service in [`egress-fw/egress.nft`](egress-fw/egress.nft) |
| Services on this machine | Blocked by `egress-fw` too: all of the host's addresses are private | Same allowlist |
| The internet | Open (model APIs, connected apps) | n/a |
| Who can use the bots | Devices on your tailnet that paired with a one-time code | `openmausbot pair` |

## How it works

```mermaid
flowchart LR
  devices["Mac / iPhone"] -- "HTTPS, tailnet only" --> serve["Tailscale Serve<br/>(on the host)"]
  serve --> caddy["caddy<br/>127.0.0.1:8790"]
  caddy -- "unix socket" --> omb
  subgraph fw ["egress-fw's network (rules from egress.nft)"]
    omb["omb<br/>server + bots"]
  end
  omb -- "allowed" --> internet[("Internet")]
  omb -- "only listed address:port" --> allowed[("Allowlisted service")]
  omb -. "rejected" .-> lan[("Home network")]
  omb -. "rejected" .-> tailnet[("Tailnet")]
```

Three containers, in [`compose.yaml`](compose.yaml):

- **`egress-fw`**: a tiny Alpine container that owns the network. It loads the firewall rules in
  [`egress-fw/egress.nft`](egress-fw/egress.nft) and then just waits.
- **`omb`**: the OpenMausBot server and every bot, with the agent CLIs (Claude Code, Codex) added. It has
  no network of its own: `network_mode: service:egress-fw` puts it inside `egress-fw`'s, so every packet
  it sends passes those rules. It has no Linux capabilities, so it can't change them.
- **`caddy`**: the web entrance, published on `127.0.0.1` only. It talks to the server over a unix socket.

**Why the firewall container is needed:** a Docker container can reach your home network and tailnet by
default. The host routes its traffic like a router, and a host firewall such as ufw never sees that
routed traffic. For most containers that's acceptable. For AI agents that run commands and read
untrusted web pages and emails, it isn't.

## Requirements

- A Linux machine with Docker Engine and the Compose plugin (`docker compose version`).
- [Tailscale](https://tailscale.com/download) on that machine and on your Mac and iPhone, with
  **MagicDNS** and **HTTPS Certificates** enabled in the admin console's DNS page.
- An account for at least one agent: Claude (Pro/Max or API) or ChatGPT/OpenAI for Codex.

Tested on an Arch-based distribution with Docker 29.

## Setup

**1. Get the files and configure**

```sh
git clone https://github.com/meyerfy/openmausbot-isolated && cd openmausbot-isolated
cp .env.example .env
tailscale status --self     # shows your machine's tailnet name
```

Edit `.env`: put your machine's full tailnet name (it ends in `.ts.net`) into `OMB_HTTPS_HOST` and
`OMB_PUBLIC_URL`. Change `OMB_HTTP_PORT` if 8790 is taken (in both places).

**2. Start it**

```sh
docker compose up -d --build
scripts/check-egress.sh
```

The check should say the internet is reachable and your router and Tailscale are `blocked`. Add any
other address you care about, e.g. `scripts/check-egress.sh 192.168.1.20:443`.

**3. Sign the agents in** (inside the container, separate from any logins on the host)

```sh
docker compose exec -it omb claude                    # then type /login and follow the link
docker compose exec omb codex login --device-auth     # optional
```

**4. Publish it on your tailnet**

```sh
tailscale serve --bg --https=8790 http://127.0.0.1:8790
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

A file with a mistake is refused as a whole, nft shows the line and column, and the old rules stay in force.

## Day to day

| Task | Command |
|---|---|
| Status | `docker compose ps` |
| Logs | `docker compose logs -f omb` |
| Pair another device | `docker compose exec omb openmausbot pair --label "iPad"` |
| List / sign out devices | `docker compose exec omb openmausbot devices` / `… devices revoke ID` |
| Check the firewall | `scripts/check-egress.sh` |
| Update | `git pull && docker compose build --pull && docker compose up -d` |
| Stop | `docker compose stop` |
| Remove, keeping chats and logins | `docker compose down` and `tailscale serve --https=8790 off` |
| Remove everything, including data | `docker compose down -v` |

To make updates predictable, pin the server image in `.env` (`OMB_BASE_IMAGE=ghcr.io/milind-soni/openmausbot@sha256:…`).

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Bots fail to reach their models, `check-egress.sh` says the internet is NOT reachable | `egress-fw` restarted on its own and `omb` lost its network. It fails closed: no network at all, never an unfiltered one | `docker compose up -d` |
| `egress-fw` is unhealthy and `omb` doesn't start | `egress.nft` has a mistake | `docker compose logs egress-fw` shows the line |
| The pairing link points at `localhost` | `OMB_PUBLIC_URL` isn't set | Set it in `.env`, then `docker compose up -d` |
| The page doesn't load on your devices | Tailscale Serve isn't set up, or HTTPS Certificates are off for the tailnet | `tailscale serve status` |

## Limitations

- **Bots aren't separated from each other.** OpenMausBot's per-bot sandbox is only used on its hosted
  Cloud. Here every bot runs in the same container as the server, so treat the container as one trust zone.
  A bot could read the agent logins and settings inside it, but nothing outside it.
- **The internet is fully open.** Allowing only certain websites would need a proxy, which OpenMausBot's
  browser and server don't fit well. Approvals in the app remain your control over what bots do online.
- **IPv4 rules, plus a blanket block on private IPv6.** Docker gives containers no IPv6 by default. If you
  turn it on, review `egress.nft`.
- **Local VM desktops and control of the host's screen aren't available**, on purpose: both need access
  this setup takes away.

## License

Apache-2.0. Some files are derived from OpenMausBot; see [NOTICE](NOTICE).
