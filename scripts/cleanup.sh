#!/bin/sh
# cleanup.sh — alias legible de 4-cleanup.sh (paquetes huérfanos y caché).
BASE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec "$BASE/4-cleanup.sh" "$@"
