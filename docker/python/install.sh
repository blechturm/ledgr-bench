#!/bin/sh
# Build time: one environment per Python peer, each installed from its own
# hash-locked requirements file. uv refuses a package whose hash is not in the
# lock, and it checks the Python build it downloads against its own list.
set -eu
export UV_PYTHON_INSTALL_DIR=/opt/ledgr-bench/python
export UV_CACHE_DIR=/tmp/uv-cache
export UV_LINK_MODE=hardlink
cd /opt/ledgr-bench/python-envs
uv python install 3.12.16
for lock in *.lock; do
  peer="${lock%.lock}"
  uv venv --quiet --python 3.12.16 "/opt/ledgr-bench/py/$peer"
  # Bytecode is compiled here, at install time, as R does for its packages:
  # no engine pays for it again in each timed process.
  # Two packages have no built distribution and are built here from their
  # hashed source archives: lib-pybroker and peewee (which zipline needs).
  # The tools that build them are not in the lock file; the date keeps them
  # from being newer than the lock.
  uv pip sync --quiet --compile-bytecode --exclude-newer 2026-12-21T00:00:00Z \
    --python "/opt/ledgr-bench/py/$peer/bin/python" --require-hashes "$lock"
  uv pip freeze --quiet --python "/opt/ledgr-bench/py/$peer/bin/python" > "/opt/ledgr-bench/py/$peer.observed.txt"
done
rm -rf /tmp/uv-cache
