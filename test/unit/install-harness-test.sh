#!/bin/bash
#
# Two things the integration harness (test/integration.d/base-test.sh) decides
# from what it is given: which Nomarchy packages an ISO installs, and when the
# installed system has started.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
harness="$ROOT/test/integration.d/base-test.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
equal() { [[ $2 == "$3" ]] || fail "$1: got '$2', expected '$3'"; }

# The harness is a script that starts a VM when it is read; take the two
# functions out of it.
eval "$(sed -n '/^detect_packages() {$/,/^}$/p; /^installed_system_started() {$/,/^}$/p' "$harness")"
declare -F detect_packages installed_system_started >/dev/null || fail "the harness no longer has detect_packages and installed_system_started"

packages_of() { ISO=$1; detect_packages; echo "$RUNTIME_PACKAGE $SETTINGS_PACKAGE"; }
# [nomarchy] publishes no -dev builds, so every ISO installs the release
# packages whatever its ref.
equal "an edge ISO installs the release packages" "$(packages_of release/nomarchy-2026.10.09-x86_64-edge.iso)" "nomarchy nomarchy-settings"
equal "a dev ISO installs the release packages" "$(packages_of release/nomarchy-2026.10.09-x86_64-dev.iso)" "nomarchy nomarchy-settings"
equal "a released ISO installs the release packages" "$(packages_of release/nomarchy-4.0.4.iso)" "nomarchy nomarchy-settings"
equal "a stable build installs the release packages" "$(packages_of /x/edge/nomarchy-2026.10.09-x86_64-stable.iso)" "nomarchy nomarchy-settings"

printf '%s\r\n' 'BdsDxe: loading Boot0002 "UEFI QEMU DVD-ROM QM00011 " from PciRoot(0x0)/Pci(0x1F,0x2)/Sata(0x5,0xFFFF,0x0)' \
  'BdsDxe: starting Boot0002 "UEFI QEMU DVD-ROM QM00011 " from PciRoot(0x0)/Pci(0x1F,0x2)/Sata(0x5,0xFFFF,0x0)' >"$tmp/serial"
if installed_system_started "$tmp/serial"; then fail "the installer's own boot counts as the installed system's"; fi
printf '%s\r\n' 'BdsDxe: loading Boot0005 "Limine" from HD(1,GPT,774175D2,0x800,0x400000)/\EFI\limine\limine_x64.efi' >>"$tmp/serial"
if installed_system_started "$tmp/serial"; then fail "loading Limine counts as having started it"; fi
printf '%s\r\n' 'BdsDxe: starting Boot0005 "Limine" from HD(1,GPT,774175D2,0x800,0x400000)/\EFI\limine\limine_x64.efi' >>"$tmp/serial"
installed_system_started "$tmp/serial" || fail "the installed system's Limine starting is not noticed"
if installed_system_started "$tmp/no-such-log"; then fail "a missing serial log counts as a started system"; fi

echo "install harness tests passed"
