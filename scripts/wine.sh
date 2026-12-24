#!/bin/sh
# wine.sh — alias legible de 6-wine.sh (Wine Staging, DXVK y prefijo listo).
BASE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec "$BASE/6-wine.sh" "$@"
