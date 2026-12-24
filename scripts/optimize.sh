#!/bin/sh
# optimize.sh — alias legible de 2-optimize.sh (memoria, disco, espejos y batería).
BASE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec "$BASE/2-optimize.sh" "$@"
