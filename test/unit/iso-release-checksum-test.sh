#!/bin/bash
#
# Unit tests for nomarchy-iso-release: the name it gives the ISO, the checksum
# sidecar it writes, and the publish commands it prints instead of signing or
# uploading anything itself. The script derives everything from its own
# location and its arguments, so each case runs against a throwaway sandbox
# with the real script copied in, and every tool that could sign, upload or
# reach another machine stubbed out to record that it was called.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)

pass() {
  printf 'ok - %s\n' "$1"
}

fail() {
  local description="$1"
  local detail="${2:-}"

  [[ -n $detail ]] && printf '%s\n' "$detail" >&2
  printf 'not ok - %s\n' "$description" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# nomarchy-iso-release resolves its release directory from the script's own
# path, so relocating the script is what points it at the sandbox.
sandbox="$work/repo"
mkdir -p "$sandbox/bin" "$sandbox/release" "$work/stubs"
cp "$ROOT/bin/nomarchy-iso-release" "$sandbox/bin/"
printf 'not really an iso\n' >"$sandbox/release/nomarchy-2099.01.01-x86_64-quattro.iso"

# Signing happens on nomarchs1 and the upload is the maintainer's to run, so
# none of these may be called by the release itself.
for tool in nomarchy-iso-sign nomarchy-iso-upload rclone gpg op ssh scp rsync curl; do
  cat >"$work/stubs/$tool" <<STUB
#!/bin/bash
printf '%s %s\\n' "$tool" "\$*" >>"\$TEST_LOG"
STUB
done
chmod +x "$work/stubs"/*

export TEST_LOG="$work/log"
: >"$TEST_LOG"

run_release() {
  PATH="$work/stubs:$PATH" "$sandbox/bin/nomarchy-iso-release" "$@"
}

run_release --no-make 9.9.9 >"$work/out"

release_iso="$sandbox/release/nomarchy-9.9.9.iso"
checksum_file="$release_iso.sha256"

[[ -f $checksum_file ]] ||
  fail "release writes a checksum beside the ISO" "missing: $checksum_file"
pass "release writes a checksum beside the ISO"

# The name in the file has to be the ISO alone. A build path in there verifies
# only on the release machine, which is the one machine that never needs it.
expected="$(sha256sum "$release_iso" | cut -d " " -f 1)  nomarchy-9.9.9.iso"
actual="$(cat "$checksum_file")"
[[ $actual == "$expected" ]] ||
  fail "the checksum names the ISO alone" "expected: $expected"$'\n'"actual:   $actual"
pass "the checksum names the ISO alone"

[[ ! -s $TEST_LOG ]] ||
  fail "release neither signs, uploads nor connects anywhere" "$(cat "$TEST_LOG")"
[[ ! -e $release_iso.sig ]] ||
  fail "release leaves no signature behind" "found: $release_iso.sig"
pass "release neither signs, uploads nor connects anywhere"

# The printed commands are the publish step, so they have to be exactly the
# ones nomarchy-publish-iso on nomarchs1 expects, with a placeholder login.
host="<user>@nomarchs1.nomarchy.dev"
for line in \
  "  ssh -p 2022 $host mkdir -p /tmp/nomarchy-iso-inbox" \
  "  scp -P 2022 $release_iso $release_iso.sha256 $host:/tmp/nomarchy-iso-inbox/" \
  "  sudo nomarchy-publish-iso /tmp/nomarchy-iso-inbox/nomarchy-9.9.9.iso" \
  "  rm -rf /tmp/nomarchy-iso-inbox" \
  "  https://iso.nomarchy.dev/nomarchy-9.9.9.iso" \
  "  https://iso2.nomarchy.dev/nomarchy-9.9.9.iso"; do
  grep -qxF -- "$line" "$work/out" ||
    fail "release prints the publish commands and URLs" "missing: $line"$'\n'"$(cat "$work/out")"
done
pass "release prints the publish commands and URLs"

NOMARCHY_ISO_SSH=me@example.test run_release --no-make 9.9.9 >"$work/out"
grep -qxF "  ssh -p 2022 me@example.test mkdir -p /tmp/nomarchy-iso-inbox" "$work/out" ||
  fail "NOMARCHY_ISO_SSH sets the login in the printed commands" "$(cat "$work/out")"
pass "NOMARCHY_ISO_SSH sets the login in the printed commands"

# An unnumbered candidate gets -rc; a numbered one is already its own name.
printf 'not really an iso\n' >"$sandbox/release/nomarchy-2099.01.01-x86_64-rc.iso"
run_release --no-make --rc 9.9.9 >/dev/null
[[ -f $sandbox/release/nomarchy-9.9.9-rc.iso && -f $sandbox/release/nomarchy-9.9.9-rc.iso.sha256 ]] ||
  fail "an unnumbered candidate is named -rc" "$(ls "$sandbox/release")"
run_release --no-make --rc 9.9.9rc2 >/dev/null
[[ -f $sandbox/release/nomarchy-9.9.9rc2.iso && ! -e $sandbox/release/nomarchy-9.9.9rc2-rc.iso ]] ||
  fail "a numbered candidate keeps its own name" "$(ls "$sandbox/release")"
pass "release candidates keep their naming"

# A release ISO carries the Nomarchy name, in the file, its checksum and every
# command and URL printed for publishing it.
run_release --no-make 0.1.0rc2 >"$work/out"
for line in \
  "  Local:  $sandbox/release/nomarchy-0.1.0rc2.iso" \
  "  sudo nomarchy-publish-iso /tmp/nomarchy-iso-inbox/nomarchy-0.1.0rc2.iso" \
  "  https://iso.nomarchy.dev/nomarchy-0.1.0rc2.iso" \
  "  https://iso2.nomarchy.dev/nomarchy-0.1.0rc2.iso"; do
  grep -qxF -- "$line" "$work/out" ||
    fail "release ISOs are named nomarchy-<version>.iso" "missing: $line"$'\n'"$(cat "$work/out")"
done
[[ "$(cut -d " " -f 3 "$sandbox/release/nomarchy-0.1.0rc2.iso.sha256" 2>/dev/null)" == nomarchy-0.1.0rc2.iso ]] ||
  fail "release ISOs are named nomarchy-<version>.iso" "$(ls "$sandbox/release")"
pass "release ISOs are named nomarchy-<version>.iso"

# A build left in release/ from before the rename is not a Nomarchy build, even
# when it is the newest file there.
printf 'old omarchy build\n' >"$sandbox/release/omarchy-2099.12.31-x86_64-quattro.iso"
touch -d '+1 hour' "$sandbox/release/omarchy-2099.12.31-x86_64-quattro.iso"
run_release --no-make 0.1.0rc3 >/dev/null
cmp -s "$sandbox/release/nomarchy-0.1.0rc3.iso" "$sandbox/release/nomarchy-2099.01.01-x86_64-quattro.iso" ||
  fail "release takes only nomarchy-* builds" "$(ls -l "$sandbox/release")"
rm "$sandbox/release/omarchy-2099.12.31-x86_64-quattro.iso"
pass "release takes only nomarchy-* builds"

(cd "$sandbox/release" && sha256sum -c --status nomarchy-9.9.9.iso.sha256) ||
  fail "sha256sum -c verifies the ISO from its own directory"
pass "sha256sum -c verifies the ISO from its own directory"

# The whole point of the sidecar is catching bytes that changed after release,
# so prove it fails on bytes that changed after release.
printf 'corrupted\n' >>"$release_iso"
if (cd "$sandbox/release" && sha256sum -c --status nomarchy-9.9.9.iso.sha256 2>/dev/null); then
  fail "sha256sum -c rejects a corrupted ISO"
fi
pass "sha256sum -c rejects a corrupted ISO"

# An unreadable ISO must stop the release rather than publish an empty digest
# beside a stale sidecar from the previous one.
stale="$sandbox/release/nomarchy-8.8.8.iso.sha256"
printf 'deadbeef  nomarchy-8.8.8.iso\n' >"$stale"
rm "$sandbox/release/nomarchy-2099.01.01-x86_64-quattro.iso"
printf 'not really an iso\n' >"$sandbox/release/nomarchy-2099.01.02-x86_64-quattro.iso"
cp "$sandbox/release/nomarchy-2099.01.02-x86_64-quattro.iso" "$sandbox/release/nomarchy-8.8.8.iso"
chmod 000 "$sandbox/release/nomarchy-8.8.8.iso"

set +e
run_release --no-make 8.8.8 >/dev/null 2>&1
release_status=$?
set -e
chmod 644 "$sandbox/release/nomarchy-8.8.8.iso"

(( release_status != 0 )) ||
  fail "release stops when the ISO cannot be checksummed" "exit status was 0"
[[ "$(cat "$stale")" == "deadbeef  nomarchy-8.8.8.iso" ]] ||
  fail "a failed checksum leaves no half-written sidecar" "$(cat "$stale")"
pass "release stops when the ISO cannot be checksummed"
