#!/bin/bash
#
# The build container installs its own tools (archiso, base-devel, ...) with
# pacman before it builds anything. Those must come from the same mirror as the
# ISO's packages, not from whatever mirror the container image came with: Arch's
# own mirror from the online configuration.

# shellcheck disable=SC2034 # online_pacman_conf is read by the builder lines run through eval

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
builder="$ROOT/builder/build-iso.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

eval "$(sed -n '/^channel_core_server() {$/,/^}$/p' "$builder")"
declare -F channel_core_server >/dev/null || fail "the builder has no channel_core_server"

# The online configuration names a mirror for [core], and that is what the
# build container is given.
server=$(channel_core_server "$ROOT/configs/pacman-online-stable.conf") || fail "no [core] mirror"
[[ $server == 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' ]] || fail "[core] is $server"
echo "ok - [core] is Arch's own mirror"

printf '[core]\nInclude = /etc/pacman.d/mirrorlist\n' >"$work/no-server.conf"
if channel_core_server "$work/no-server.conf" >/dev/null 2>&1; then fail "a [core] without a server is accepted"; fi
echo "ok - a [core] without a mirror stops the build"

# The online configuration's mirror goes first in the container's mirrorlist
# and the image's own mirrors stay after it as the fallback. It happens before
# the first pacman call.
setup=$(sed -n '/^core_server=/,/pacman --noconfirm -Sy archlinux-keyring/p' "$builder")
[[ -n $setup ]] || fail "the build container installs its tools from the mirror its image came with"
[[ $(grep -c '^pacman ' <<<"$setup") == 1 ]] || fail "pacman runs before the container's mirrorlist is set"
mirrorlist="$work/mirrorlist"
printf 'Server = https://mirror.example.org/$repo/os/$arch\n' >"$mirrorlist"
step=$(sed -n '/channel_core_server "\$online_pacman_conf"/,/\/etc\/pacman.d\/mirrorlist$/p' <<<"$setup" | sed "s|/etc/pacman.d/mirrorlist|$mirrorlist|")
online_pacman_conf="$ROOT/configs/pacman-online-stable.conf"
eval "$step"
servers=$(grep '^Server' "$mirrorlist")
[[ $(head -n1 <<<"$servers") == 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' ]] \
  || fail "the online configuration's mirror is not first: $servers"
grep -qF 'mirror.example.org' <<<"$servers" || fail "the image's own mirrors are gone: $servers"
# And a [core] without a server stops it before pacman runs, not with an empty line.
online_pacman_conf="$work/no-server.conf"
if (eval "$step") 2>/dev/null; then fail "the step carries on without a [core] mirror"; fi
echo "ok - the build container prefers the online configuration's mirror and keeps the rest as fallback"
