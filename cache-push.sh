#!/usr/bin/env bash
# Push the closures of the given store paths to the team's Cachix cache, less what
# cache.nixos.org and the Pi cache already serve and the raw Jetson disk images
# (large and quick to rebuild). Needs a write token: `cachix authtoken <token>`
# or CACHIX_AUTH_TOKEN.
set -euo pipefail

CACHE=${CACHE:-mathbrook}
[ $# -gt 0 ] || { echo "Usage: $0 <store path>..." >&2; exit 1; }

all=$(mktemp)
upstream=$(mktemp)
trap 'rm -f "$all" "$upstream"' EXIT

nix-store -qR "$@" | sort -u >"$all"
for c in https://cache.nixos.org https://nixos-raspberrypi.cachix.org; do
    # --json reports a missing path as null instead of failing the whole query
    xargs -n 400 nix path-info --json --store "$c" <"$all" 2>/dev/null |
        jq -r 'if type == "array" then .[] | select(.valid != false and .narHash != null) | .path
               else to_entries[] | select(.value != null) | .key end'
done | sort -u >"$upstream"

mapfile -t paths < <(comm -23 "$all" "$upstream" | grep -v -E -- '-ksu-[a-z0-9-]+-nx$' || true)
if [ ${#paths[@]} -eq 0 ]; then
    echo "Nothing to push."
    exit 0
fi
echo "Pushing ${#paths[@]} paths to $CACHE"
nix run nixpkgs#cachix -- push "$CACHE" "${paths[@]}"
