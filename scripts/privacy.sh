#!/bin/sh
# privacy.sh — alias legible de 3-privacy.sh (DNS privado, MAC, firewall y kernel).
BASE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec "$BASE/3-privacy.sh" "$@"
