#!/bin/bash
# arrange-disc.sh KIT DISC
# Lays out a guest kit's disc: the installer package goes to the root (the caller puts it
# there), everything it is made of into Files/, with shortcuts (symbolic links) at the root to
# the scripts for those who prefer them, and the licenses in Licenses/.
#   DISC/ReadMe.*, DISC/Install*.command -> Files/Install*.command, DISC/Licenses, DISC/Files
# The scripts find the kit through the link, so they work from either place.
set -euo pipefail
KIT=$1; DISC=$2
mkdir -p "$DISC/Licenses"
[ ! -e "$DISC/Files" ] || { echo "$DISC/Files is already there" >&2; exit 1; }
mv "$KIT" "$DISC/Files"
for f in "$DISC/Files/"ReadMe.*; do [ ! -e "$f" ] || mv "$f" "$DISC/"; done
cp "$DISC/Files/"LICENSE-* "$DISC/Licenses/"
for f in "$DISC/Files/"Install*.command; do
  n=$(basename "$f"); chmod 755 "$f"
  ln -s "Files/$n" "$DISC/$n"
done
ls -l "$DISC"
