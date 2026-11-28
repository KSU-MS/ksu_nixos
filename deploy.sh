#!/usr/bin/env bash
# Build a car computer's system (on the aarch64 builder), copy it over SSH and activate it.
set -euo pipefail

usage() {
    cat >&2 <<EOF
Usage: [TARGET=user@host] $0 <host> <command>

  host: pi5, orin-nx or xavier-nx

  build      Build only; show what would change
  test       Activate until the next reboot
  switch     Activate and make it the boot default
  boot       Make it the boot default without activating; reboot to use it
  rollback   Return to the previous generation
  status     Show generations, failed units and whether a reboot is needed

test and switch revert on their own after 3 minutes unless a new SSH login works.
TARGET defaults to nixos@<hostname>.local (on the car network, use
TARGET=nixos@192.168.1.8). Set VERIFY=user@host if the change renames the
login user.
EOF
    exit 1
}

HOST=${1-}
case "$HOST" in
    pi5) hostname=Philipp ;;
    orin-nx) hostname=ksu-orin-nx ;;
    xavier-nx) hostname=ksu-xavier-nx ;;
    *) usage ;;
esac
shift
TARGET=${TARGET:-nixos@$hostname.local}
VERIFY=${VERIFY:-$TARGET}
HERE=$(cd "$(dirname "$0")" && pwd)
PROFILE=/nix/var/nix/profiles/system
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10)

remote() { "${SSH[@]}" "$TARGET" "$@"; }

build() {
    local system
    # extra-platforms keeps aarch64 work on the builder instead of emulating it.
    system=$(nix build --max-jobs 1 --option extra-platforms i686-linux --no-link --print-out-paths \
        "path:$HERE#nixosConfigurations.$HOST.config.system.build.toplevel")
    # Share what was built, if this machine can write to the cache.
    if [ -n "${CACHIX_AUTH_TOKEN-}" ] || [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/cachix/cachix.dhall" ]; then
        "$HERE/cache-push.sh" "$system" >&2 || echo "warning: pushing to the cache failed" >&2
    fi
    echo "$system"
}

copy() {
    NIX_SSHOPTS="-o BatchMode=yes" nix copy --no-check-sigs --to "ssh-ng://$TARGET" "$1"
}

# Runs as a transient unit so that losing SSH does not interrupt it.
activate() {
    local host=$1 system=$2 action=$3
    "${SSH[@]}" "$host" sudo systemd-run --collect --wait --pipe --quiet \
        -E NIXOS_INSTALL_BOOTLOADER="${NIXOS_INSTALL_BOOTLOADER:-0}" \
        --unit=ksu-deploy "$system/bin/switch-to-configuration" "$action"
}

activate_with_revert() {
    local system=$1 old
    old=$(remote readlink -f /run/current-system)
    remote sudo systemd-run --quiet --collect --unit=ksu-revert --on-active=3min \
        "$old/bin/switch-to-configuration" test
    # Exits non-zero if a unit failed or the connection dropped; the login below decides.
    activate "$TARGET" "$system" test || echo "warning: activation reported a problem" >&2
    if ! "${SSH[@]}" -o ControlPath=none "$VERIFY" sudo systemctl stop ksu-revert.timer; then
        echo "New login failed; the car computer will revert to $old within 3 minutes." >&2
        exit 1
    fi
    if [ "$("${SSH[@]}" "$VERIFY" readlink -f /run/current-system)" != "$system" ]; then
        echo "Activation did not complete; the running system is unchanged." >&2
        exit 1
    fi
}

reboot_needed() {
    "${SSH[@]}" "$VERIFY" 'for f in kernel initrd kernel-modules kernel-params; do
        a=$(readlink -f /run/booted-system/$f); b=$(readlink -f '"$PROFILE"'/$f)
        [ "$a" = "$b" ] || cmp -s "$a" "$b" || { echo "Reboot needed: $f changed"; }
    done'
}

case "${1-}" in
    build)
        system=$(build)
        echo "$system"
        nix path-info -Sh "$system"
        ;;
    test)
        system=$(build)
        copy "$system"
        activate_with_revert "$system"
        ;;
    switch)
        system=$(build)
        copy "$system"
        activate_with_revert "$system"
        "${SSH[@]}" "$VERIFY" sudo nix-env -p "$PROFILE" --set "$system"
        activate "$VERIFY" "$system" boot
        reboot_needed
        ;;
    boot)
        system=$(build)
        copy "$system"
        remote sudo nix-env -p "$PROFILE" --set "$system"
        activate "$TARGET" "$system" boot
        reboot_needed
        ;;
    rollback)
        remote sudo nix-env -p "$PROFILE" --rollback
        activate "$TARGET" "$PROFILE" switch
        reboot_needed
        ;;
    status)
        remote "nixos-version; readlink -f /run/current-system; sudo nix-env -p $PROFILE --list-generations; systemctl --failed --no-legend"
        reboot_needed
        ;;
    *) usage ;;
esac
