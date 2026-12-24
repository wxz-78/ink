#!/bin/sh
# snapshots.sh — alias legible de 5-snapshots.sh (snapper y arranque desde snapshots).
BASE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec "$BASE/5-snapshots.sh" "$@"
