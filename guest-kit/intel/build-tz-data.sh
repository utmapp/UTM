#!/bin/bash
# build-tz-data.sh ISO WORK PY
# Current time zone rules for a guest kit, into the kit folder ISO (WORK: scratch folder;
# PY: Python 3). Used by the Intel kit (build-kit.sh) and the PowerPC kit (ppc-guest-tools.yml).
#   ISO/ZoneInfo           IANA tzdata compiled with zic -b fat: the readers of Mac OS X
#                          10.4-10.13 use only the version 1 data that slim files leave out.
#   ISO/ICU/44             ICU 4.4 and later (10.7-10.13): ICU's own .res files.
#   ISO/ICU/40, ICU/40b    ICU 3.6 (10.5) and 4.0 (10.6): zoneinfo.res in the old layout;
#                          40b byte-swapped for the big-endian package of 10.5 on PowerPC.
#   ISO/update-zoneinfo.sh, ISO/update-icu-tz.py: the installers' steps.
set -euo pipefail
ISO=$1; WORK=$2; PY=$3
HERE=$(cd "$(dirname "$0")" && pwd)
echo "==> Time zones"
# The newest release ICU publishes its time zone data for; the IANA files use the same one.
# Authenticated where CI gives a token: shared runners hit the anonymous API rate limit.
AUTH="X-Client: utm-guest-kit"; [ -z "${GH_TOKEN:-}" ] || AUTH="Authorization: Bearer $GH_TOKEN"
TZV=$(curl -fsSL -H "$AUTH" https://api.github.com/repos/unicode-org/icu-data/contents/tzdata/icunew |
  "$PY" -c 'import json, sys; print(max(e["name"] for e in json.load(sys.stdin) if e["type"] == "dir"))')
curl -fsSL "https://data.iana.org/time-zones/releases/tzdata$TZV.tar.gz" -o "$WORK/tzdata.tar.gz"
mkdir -p "$WORK/tzdata" && tar -xzf "$WORK/tzdata.tar.gz" -C "$WORK/tzdata"
(cd "$WORK/tzdata" && zic -b fat -d "$ISO/ZoneInfo" africa antarctica asia australasia europe \
  northamerica southamerica etcetera backward)
cp "$WORK/tzdata/zone.tab" "$WORK/tzdata/iso3166.tab" "$ISO/ZoneInfo/"
cp "$WORK/tzdata/version" "$ISO/ZoneInfo/+VERSION"
cp "$HERE/update-zoneinfo.sh" "$ISO/update-zoneinfo.sh"
# Foundation takes offsets from ICU's data, not from the TZif files: the same release for
# ICU 4.4 and later as published, and for ICU 3.6 and 4.0 in their (shared) old layout.
ICUD="https://raw.githubusercontent.com/unicode-org/icu-data/main/tzdata/icunew/$TZV/44"
mkdir -p "$ISO/ICU/44" "$ISO/ICU/40" "$ISO/ICU/40b"
for f in zoneinfo64 metaZones timezoneTypes windowsZones; do
  curl -fsSL "$ICUD/le/$f.res" -o "$ISO/ICU/44/$f.res"
done
curl -fsSL "$ICUD/zoneinfo64.txt" -o "$WORK/zoneinfo64.txt"
"$PY" -I "$HERE/icu-zoneinfo-legacy.py" "$WORK/zoneinfo64.txt" "$WORK/zoneinfo.txt"
# genrb and icupkg from the same ICU (Homebrew's keg-only icu4c: genrb in bin, icupkg in sbin)
command -v genrb >/dev/null && command -v icupkg >/dev/null ||
  PATH="$(brew --prefix icu4c 2>/dev/null || true)/bin:$(brew --prefix icu4c 2>/dev/null || true)/sbin:$PATH"
command -v genrb >/dev/null && command -v icupkg >/dev/null ||
  { brew install icu4c >/dev/null && PATH="$(brew --prefix icu4c)/bin:$(brew --prefix icu4c)/sbin:$PATH"; }
genrb -q --formatVersion 1 -d "$ISO/ICU/40" "$WORK/zoneinfo.txt"
[ -s "$ISO/ICU/40/zoneinfo.res" ] || { echo "genrb did not write zoneinfo.res" >&2; exit 1; }
icupkg -tb "$ISO/ICU/40/zoneinfo.res" "$ISO/ICU/40b/zoneinfo.res"
[ -s "$ISO/ICU/40b/zoneinfo.res" ] || { echo "icupkg did not write the big-endian zoneinfo.res" >&2; exit 1; }
cp "$HERE/update-icu-tz.py" "$ISO/update-icu-tz.py"
