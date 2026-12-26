#!/bin/sh
# update-zoneinfo.sh KIT STATE [--uninstall]
# Mac OS X 10.5-10.13 carry the time zone rules of their last update. Brazil dropped daylight
# saving time in 2019 (tzdata 2019b) after Apple's last update for these systems, so the clock
# still moves an hour in November. Install the IANA time zone database the kit was built with
# (KIT/ZoneInfo, compiled with zic -b fat, which these systems' readers need), keeping the
# original files once in STATE for --uninstall.
KIT=$1; STATE=$2; ZI=/usr/share/zoneinfo; ORIG="$STATE/zoneinfo-original.tar"
if [ "$3" = --uninstall ]; then
  [ -f "$ORIG" ] || exit 0
  rm -rf "$ZI.kit-old" && mv "$ZI" "$ZI.kit-old" && mkdir "$ZI" &&
    tar -xpf "$ORIG" -C "$ZI" && rm -rf "$ZI.kit-old" && rm -f "$ORIG" &&
    echo "Original time zone files restored." && exit 0
  echo "Could not restore the original time zone files from $ORIG"; exit 1
fi
[ -d "$KIT/ZoneInfo" ] || { echo "ZoneInfo missing from the kit"; exit 1; }
[ -d "$ZI" ] && [ ! -L "$ZI" ] || { echo "$ZI is not a folder; time zones left unchanged"; exit 0; }
if [ ! -f "$ORIG" ]; then
  mkdir -p "$STATE" && tar -cpf "$ORIG" -C "$ZI" . || { echo "Could not back up $ZI"; exit 1; }
  chmod 600 "$ORIG"
fi
ditto "$KIT/ZoneInfo" "$ZI" && chown -R root:wheel "$ZI" && chmod -R u=rwX,go=rX "$ZI" ||
  { echo "Could not install the time zone files"; exit 1; }
echo "Time zones updated to IANA tzdata $(cat "$KIT/ZoneInfo/+VERSION" 2>/dev/null)."
