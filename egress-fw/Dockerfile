# A tiny container that owns the network the OpenMausBot container uses.
# It loads egress.nft and then just waits. It has the NET_ADMIN capability,
# the OpenMausBot container does not, so the bots cannot change the rules.
FROM alpine:3.20
RUN apk add --no-cache nftables
CMD ["sh", "-ec", "nft -f /etc/egress-fw/egress.nft && exec sleep infinity"]
