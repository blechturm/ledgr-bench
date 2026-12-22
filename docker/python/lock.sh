#!/bin/sh
# Not part of the image build. Run by hand, inside the image, from this
# folder, to write a peer's lock file from its requirements file:
#
#   sh lock.sh ml4t
#
# The date keeps a later run from resolving to packages released after it.
# Changing a lock file changes the image, and with it every stored result.
set -eu
for peer in "$@"; do
  uv pip compile --quiet --generate-hashes --python-version 3.12 \
    --exclude-newer 2026-12-21T00:00:00Z "$peer.in" -o "$peer.lock"
done
