#!/bin/bash
#
# The build container installs its own tools (archiso, base-devel, ...) with
# pacman before it builds anything. Those must come from the same mirror as the
# ISO's packages, not from whatever mirror the container image came with: on
# x86_64 that is Arch's own mirror from the online configuration, on aarch64
# Omarchy's mirror of Arch Linux ARM for the build's channel.

# shellcheck disable=SC2034 # online_pacman_conf is read by the builder lines run through eval

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
builder="$ROOT/builder/build-iso.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

eval "$(sed -n '/^channel_core_server() {$/,/^}$/p' "$builder")"
declare -F channel_core_server >/dev/null || fail "the builder has no channel_core_server"

# Every online configuration names a mirror for [core], and that is what the
# build container is given: Arch's own on x86_64, Omarchy's on aarch64.
OMARCHY_ARCH=x86_64
server=$(channel_core_server "$ROOT/configs/pacman-online-stable.conf") || fail "x86_64: no [core] mirror"
[[ $server == 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' ]] || fail "x86_64: [core] is $server"
OMARCHY_ARCH=aarch64
for conf in "$ROOT"/configs/pacman-online-aarch64-*.conf; do
  server=$(channel_core_server "$conf") || fail "${conf##*/}: no Omarchy mirror for [core]"
  [[ $server == "Server = https://"*"mirror.omarchy.org/"* ]] || fail "${conf##*/}: [core] is $server"
done
echo "ok - x86_64's [core] is Arch's own mirror, every aarch64 channel's an Omarchy mirror"

# On aarch64 a configuration whose [core] is somebody else's mirror is refused.
printf '[core]\nServer = https://fastly.mirror.pkgbuild.com/$repo/os/$arch\n' >"$work/foreign.conf"
if channel_core_server "$work/foreign.conf" >/dev/null 2>&1; then fail "a foreign [core] mirror is accepted on aarch64"; fi
printf '[core]\nInclude = /etc/pacman.d/mirrorlist\n' >"$work/no-server.conf"
OMARCHY_ARCH=x86_64
if channel_core_server "$work/no-server.conf" >/dev/null 2>&1; then fail "a [core] without a server is accepted on x86_64"; fi
echo "ok - a [core] without the expected mirror stops the build"

# On x86_64 the online configuration's mirror goes first in the container's
# mirrorlist and the image's own mirrors stay after it as the fallback. It
# happens before the first pacman call.
x86=$(sed -n '/^else$/,/^fi$/p' "$builder" | sed -n '1,/pacman --noconfirm -Sy archlinux-keyring/p')
grep -q 'channel_core_server "\$online_pacman_conf"' <<<"$x86" \
  || fail "the x86_64 build container installs its tools from the mirror its image came with"
mirrorlist="$work/mirrorlist"
printf 'Server = https://mirror.example.org/$repo/os/$arch\n' >"$mirrorlist"
step=$(sed -n '/channel_core_server "\$online_pacman_conf"/,/\/etc\/pacman.d\/mirrorlist$/p' <<<"$x86" | sed "s|/etc/pacman.d/mirrorlist|$mirrorlist|")
online_pacman_conf="$ROOT/configs/pacman-online-stable.conf"
eval "$step"
servers=$(grep '^Server' "$mirrorlist")
[[ $(head -n1 <<<"$servers") == 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' ]] \
  || fail "the online configuration's mirror is not first: $servers"
grep -qF 'mirror.example.org' <<<"$servers" || fail "the image's own mirrors are gone: $servers"
# And a [core] without a server stops it before pacman runs, not with an empty line.
online_pacman_conf="$work/no-server.conf"
if (eval "$step") 2>/dev/null; then fail "the x86_64 step carries on without a [core] mirror"; fi
echo "ok - the x86_64 build container prefers the online configuration's mirror and keeps the rest as fallback"
