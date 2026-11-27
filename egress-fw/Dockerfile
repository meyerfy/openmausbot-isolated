# A tiny container that owns the network the OpenMausBot container uses.
# It loads egress.nft and then just waits. It has the NET_ADMIN capability,
# the OpenMausBot container has no capabilities at all, so the bots cannot
# change the rules.
#
# Pinned to an Alpine release, not a digest, so `docker compose build --pull`
# picks up its security fixes. Move to the next release when this one ends.
FROM alpine:3.24
RUN apk add --no-cache nftables
CMD ["sh", "-ec", "nft -f /etc/egress-fw/egress.nft && exec sleep infinity"]
