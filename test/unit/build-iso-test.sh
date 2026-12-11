#!/bin/bash
#
# Static checks for the ISO build. These run without Docker and guard the
# pieces that a wrong edit would silently break: the entrypoint's argument
# contract, the GRUB templates, the live initramfs size gate, and the shipped
# mirror's checksums.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# --- entrypoint argument contract -------------------------------------------
bash -n "$ROOT/bin/nomarchy-iso-make" "$ROOT/builder/build-iso.sh" \
  "$ROOT/builder/node-release.sh" "$ROOT/configs/airootfs/root/.automated_script.sh"

grep -Fq '/var/cache/pacman/pkg:/var/cache/pacman/pkg' "$ROOT/bin/nomarchy-iso-make" && fail "the host pacman cache is mounted into the build container"
grep -Fq -- '-e "NOMARCHY_RUNTIME_PACKAGE=${NOMARCHY_RUNTIME_PACKAGE:-}"' "$ROOT/bin/nomarchy-iso-make" \
  || fail "the Nomarchy package pair cannot be overridden for a --local-source build"
# The entrypoint's contract, checked by running it up to its first refusal.
make_refuses() { # expected message, then arguments
  local want=$1 out; shift
  out=$(cd "$ROOT" && bash bin/nomarchy-iso-make "$@" 2>&1) && fail "nomarchy-iso-make $* was accepted"
  grep -Fq -- "$want" <<<"$out" || fail "nomarchy-iso-make $*: expected '$want', got: $out"
}
make_refuses 'Unknown option: --arch' --arch x86_64
make_refuses 'Unknown option: --kernel' --kernel linux-lts

# --- builder wiring -----------------------------------------------------------
if grep -Fq -- '--config "/configs/pacman-online-' "$ROOT/builder/build-iso.sh"; then
  fail "a pacman call hardcodes the online pacman config instead of reading it from online_pacman_conf"
fi
grep -Fqx 'arch="x86_64"' "$ROOT/configs/profiledef.sh" || fail "profiledef does not build an x86_64 image"
grep -Fqx "bootmodes=('bios.syslinux' 'uefi.grub')" "$ROOT/configs/profiledef.sh" || fail "profiledef lost a boot mode"
# The live initramfs size gate looks where mkarchiso puts it:
# <install_dir>/boot/x86_64. The builder's own gate, run on a small and an
# oversized initramfs.
initramfs_gate=$(sed -n '/^live_initramfs_limit=/,/^done$/p' "$ROOT/builder/build-iso.sh")
[[ -n $initramfs_gate ]] || fail "the builder no longer gates the live initramfs size"
mkdir -p "$fixture/gate/work/iso/arch/boot/x86_64"
live_img="$fixture/gate/work/iso/arch/boot/x86_64/initramfs-linux.img"
truncate -s 96M "$live_img"
(build_cache_dir="$fixture/gate" iso_subdir=arch/x86_64; eval "$initramfs_gate") >/dev/null 2>&1 \
  || fail "the live initramfs size gate does not find the initramfs"
truncate -s 129M "$live_img"
(build_cache_dir="$fixture/gate" iso_subdir=arch/x86_64; eval "$initramfs_gate") >/dev/null 2>&1 \
  && fail "a 129 MiB live initramfs passes the 128 MiB gate"

# --- GRUB templating -----------------------------------------------------------
# The builder's own substitution, run over both templates; mkarchiso fills in
# the rest.
templating=$(sed -n '/^boot_splash_kernel_options=/,/^done$/p' "$ROOT/builder/build-iso.sh")
[[ -n $templating ]] || fail "the builder no longer templates the GRUB configs"
mkdir -p "$fixture/cache/grub"
cp "$ROOT/configs/grub/grub.cfg" "$ROOT/configs/grub/loopback.cfg" "$fixture/cache/grub/"
(build_cache_dir="$fixture/cache"; eval "$templating") || fail "the builder's GRUB templating did not run"
for cfg in grub.cfg loopback.cfg; do
  src="$ROOT/configs/grub/$cfg"
  out="$fixture/cache/grub/$cfg"
  grep -Fqx 'set live_kernel=%KERNEL%' "$src" || fail "$cfg does not template the kernel"
  grep -Fq 'vmlinuz-${live_kernel} ' "$src" || fail "$cfg entries do not boot the live kernel"
  grep -Eq 'linux-t2|sys_vendor' "$src" && fail "$cfg still picks a Mac kernel"
  grep -Fq '%BOOT_SPLASH_KERNEL_OPTIONS%%KERNEL_OPTIONS%' "$src" || fail "$cfg does not template boot options"
  sed -i -e 's|%INSTALL_DIR%|arch|g' -e 's|%ARCH%|x86_64|g' -e 's|%ARCHISO_UUID%|x|g' "$out"
  if command -v grub-script-check >/dev/null; then
    grub-script-check "$out" || fail "$cfg is not valid GRUB script"
  fi
  grep -Eq '%[A-Z_]+%' "$out" && fail "template markers remain in $cfg"
  grep -Fqx 'set live_kernel=linux' "$out" || fail "$cfg does not boot Arch's linux"
  # Ventoy boots an ISO by hooking the initramfs it finds by literal path, and
  # skips an initrd path with a variable in it.
  grep -E '^\s*initrd\s' "$out" | grep -F '$' && fail "a $cfg entry loads an initramfs Ventoy can't find by name"
  # Every entry that boots the live kernel loads its initramfs through
  # live_initrd.
  entries=$(grep -c 'vmlinuz-${live_kernel} ' "$out")
  ((entries > 0)) && [[ $(grep -cx '\s*live_initrd' "$out") == "$entries" ]] \
    || fail "a $cfg entry boots the live kernel without live_initrd"
  # The live kernel loads its own initramfs. live_initrd is plain enough for
  # bash to run, with initrd printing the path GRUB would load.
  # shellcheck disable=SC2034,SC2329 # used by the live_initrd under test
  chosen=$(initrd() { echo "$1"; }; eval "$(sed -n '/^function live_initrd {$/,/^}$/p' "$out")"; live_initrd)
  [[ $chosen == /arch/boot/x86_64/initramfs-linux.img ]] || fail "$cfg loads '$chosen'"
  grep -Fqx 'timeout_style=hidden' "$out" || fail "$cfg shows the boot menu"
  grep -Fqx 'timeout=0' "$out" || fail "$cfg waits at the boot menu"
done

# --- shipped mirror checksums ---------------------------------------------------
# The boot-time mirror check (nomarchy-mirror-verify.service) runs the
# builder's checksum list before anything formats a disk, over every package
# the ISO ships and its signature. The builder's own list, over a shipped
# mirror whose signature is then damaged.
sums_block=$(sed -n '/^mirror_files() {/,/sha256sum) >"\$mirror_sums"$/p' "$ROOT/builder/build-iso.sh")
[[ -n $sums_block ]] || fail "the builder no longer checksums the shipped mirror"
shipped_mirror=$fixture/shipped-mirror
mkdir -p "$shipped_mirror" "$fixture/sums-cache/airootfs/usr/share/nomarchy-iso"
for file in nomarchy-keyring-20261201-1-any.pkg.tar.zst{,.sig} linux-firmware-1-1-any.pkg.tar.zst{,.sig} \
  nomarchy-local-1-1-any.pkg.tar.zst offline.db.tar.gz; do
  echo "$file" >"$shipped_mirror/$file"
done
printf '%s\n' nomarchy-keyring-20261201-1-any.pkg.tar.zst linux-firmware-1-1-any.pkg.tar.zst \
  nomarchy-local-1-1-any.pkg.tar.zst >"$fixture/shipped.list"
(
  offline_mirror_dir=$shipped_mirror shipped_list=$fixture/shipped.list build_cache_dir=$fixture/sums-cache
  eval "$sums_block"
) || fail "the builder's mirror checksum list did not run"
shipped_sums=$fixture/sums-cache/airootfs/usr/share/nomarchy-iso/offline-mirror.sha256
(cd "$shipped_mirror" && sha256sum --check --strict --quiet "$shipped_sums") \
  || fail "an intact shipped mirror fails its own checksums"
echo damaged >>"$shipped_mirror/nomarchy-keyring-20261201-1-any.pkg.tar.zst.sig"
(cd "$shipped_mirror" && sha256sum --check --strict --quiet "$shipped_sums") >/dev/null 2>&1 \
  && fail "a damaged package signature passes the boot-time mirror check"

echo "build tests passed"
