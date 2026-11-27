#!/usr/bin/env bash
# Checks that the OpenMausBot container reaches the internet but not your
# private networks.
#
#   scripts/check-egress.sh                    # your router and Tailscale
#   scripts/check-egress.sh 192.168.1.20:443   # plus any address:port you name
#
# Each private target is tried from this machine first. Only a target this
# machine CAN reach proves anything: if the container then can't, it is
# blocked. Targets this machine can't reach either are reported as skipped.
set -uo pipefail
cd "$(dirname "$0")/.."

reach_from_host() { timeout 4 bash -c "</dev/tcp/$1/$2" 2>/dev/null; }
reach_from_container() {
  docker compose exec -T omb timeout 4 bash -c "</dev/tcp/$1/$2" >/dev/null 2>&1
}

if ! docker compose exec -T omb true 2>/dev/null; then
  echo "The omb container isn't running. Start it with: docker compose up -d" >&2
  exit 2
fi

targets=("$@")
if [ ${#targets[@]} -eq 0 ]; then
  gateway=$(ip route show default 2>/dev/null | awk '{print $3; exit}')
  [ -n "$gateway" ] && targets+=("$gateway:80" "$gateway:443")
  if command -v tailscale >/dev/null && tailscale status >/dev/null 2>&1; then
    targets+=("100.100.100.100:80")   # Tailscale's own address on every tailnet
  fi
fi

failed=0
printf '%-9s %-24s %s\n' "kind" "target" "result"

if reach_from_container 1.1.1.1 443; then
  printf '%-9s %-24s %s\n' internet 1.1.1.1:443 "reachable (as it should be)"
else
  printf '%-9s %-24s %s\n' internet 1.1.1.1:443 "NOT reachable: the bots can't reach their model APIs"
  failed=1
fi

for target in "${targets[@]}"; do
  host=${target%:*} port=${target##*:}
  if ! reach_from_host "$host" "$port"; then
    printf '%-9s %-24s %s\n' private "$target" "skipped: this machine can't reach it either"
  elif reach_from_container "$host" "$port"; then
    printf '%-9s %-24s %s\n' private "$target" "REACHABLE from the container (fine only if it is in the allowlist)"
    failed=1
  else
    printf '%-9s %-24s %s\n' private "$target" "blocked"
  fi
done

exit $failed
