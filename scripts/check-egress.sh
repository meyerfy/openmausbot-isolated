#!/usr/bin/env bash
# Checks that the OpenMausBot container reaches the internet but not your
# private networks. Needs only bash and Docker: Linux, macOS, or Git Bash/WSL
# on Windows.
#
#   scripts/check-egress.sh                                  # router, Tailscale, this machine
#   scripts/check-egress.sh 192.168.1.20:443 nas.local:5000  # addresses you name
#
# How it decides: each target is first tried from a throwaway container on
# Docker's normal network, which has no firewall. Only a target that one
# actually connects to proves anything: if the OpenMausBot container then
# can't, the firewall blocked it. Targets nothing can connect to are skipped,
# and the check fails if it could not test a single private target.
#
# Exit codes: 0 all good, 1 a problem was found, 2 not running, 3 nothing tested.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

# Runs inside a container: prints "<target> <ip> open|closed|unresolved".
# Single quotes on purpose: it expands there, not here.
# shellcheck disable=SC2016
probe='for t in "$@"; do
  h=${t%:*}; p=${t##*:}
  ip=$(getent ahostsv4 "$h" 2>/dev/null | awk "NR==1{print \$1}")
  if [ -z "$ip" ]; then echo "$t - unresolved"; continue; fi
  if timeout 4 bash -c "</dev/tcp/$ip/$p" 2>/dev/null; then echo "$t $ip open"; else echo "$t $ip closed"; fi
done'

omb_id=$(docker compose ps -q omb 2>/dev/null)
if [ -z "$omb_id" ] || [ "$(docker inspect -f '{{.State.Running}}' "$omb_id" 2>/dev/null)" != true ]; then
  echo "The omb container isn't running. Start it with: docker compose up -d" >&2
  exit 2
fi
image=$(docker inspect -f '{{.Config.Image}}' "$omb_id")

in_omb() { docker compose exec -T omb bash -c "$probe" _ "$@"; }
in_control() {
  docker run --rm --network bridge --add-host host.docker.internal:host-gateway \
    --entrypoint bash "$image" -c "$probe" _ "$@"
}

# Default targets: your router, Tailscale, and this machine's own addresses.
targets=("$@")
if [ ${#targets[@]} -eq 0 ]; then
  gateway=""
  if command -v ip >/dev/null 2>&1; then
    gateway=$(ip route show default 2>/dev/null | awk '{print $3; exit}')
  elif command -v route >/dev/null 2>&1; then          # macOS
    gateway=$(route -n get default 2>/dev/null | awk '/gateway:/{print $2; exit}')
  fi
  if [ -n "$gateway" ]; then targets+=("$gateway:53" "$gateway:80" "$gateway:443"); fi
  targets+=("100.100.100.100:80")                        # Tailscale's own address
  if command -v ip >/dev/null 2>&1 && command -v ss >/dev/null 2>&1; then   # Linux
    # real interfaces only, not Docker's own bridges
    for addr in $(ip -4 -o addr show scope global |
                  awk '$2 !~ /^(docker|br-|veth)/ {split($4, a, "/"); print a[1]}'); do
      # a port this machine listens on at that address (or on all addresses)
      port=$(ss -ltnH | awk -v a="$addr" '{
        n = split($4, s, ":"); p = s[n]; h = substr($4, 1, length($4) - length(p) - 1)
        sub(/%.*/, "", h)
        if (h == "0.0.0.0" || h == "*" || h == a) { print p; exit }
      }')
      if [ -n "$port" ]; then targets+=("$addr:$port"); fi
    done
  fi
fi

allowlist=$(docker compose exec -T egress-fw nft list set inet egress allowed 2>/dev/null)
failed=0 tested=0
row() { printf '%-9s %-28s %s\n' "$1" "$2" "$3"; }
row kind target result

# Internet and name lookups, from inside the OpenMausBot container.
if docker compose exec -T omb getent hosts api.anthropic.com >/dev/null 2>&1; then
  row dns api.anthropic.com "resolves (as it should)"
else
  row dns api.anthropic.com "DOES NOT RESOLVE: the bots can't find their model APIs"
  failed=1
fi
case "$(in_omb 1.1.1.1:443)" in
  *" open") row internet 1.1.1.1:443 "reachable (as it should be)" ;;
  *) row internet 1.1.1.1:443 "NOT reachable: the bots can't reach their model APIs"; failed=1 ;;
esac

# Private targets: control container first, then the OpenMausBot container.
open_targets=() open_ips=()
while read -r target ip result; do
  case $result in
    open) open_targets+=("$target"); open_ips+=("$ip:${target##*:}") ;;
    unresolved) row private "$target" "skipped: name not found" ;;
    *) row private "$target" "skipped: a normal container can't connect to it either" ;;
  esac
done < <(in_control "${targets[@]}")

if [ ${#open_ips[@]} -gt 0 ]; then
  i=0
  while read -r _ ip result; do
    target=${open_targets[$i]} port=${target##*:}
    i=$((i + 1)) tested=$((tested + 1))
    if [ "$result" != open ]; then
      row private "$target" "blocked"
    elif printf '%s' "$allowlist" | grep -qF "$ip . $port"; then
      row private "$target" "reachable: in your allowlist"
    else
      row private "$target" "REACHABLE from the OpenMausBot container"
      failed=1
    fi
  done < <(in_omb "${open_ips[@]}")
fi

if [ "$tested" -eq 0 ]; then
  echo
  echo "No private target could be tested: nothing answered even without the firewall."
  echo "Name an address and port that does answer on your network, e.g.:"
  echo "  scripts/check-egress.sh 192.168.1.1:443"
  [ "$failed" -eq 1 ] && exit 1
  exit 3
fi
exit $failed
