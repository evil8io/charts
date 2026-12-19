#!/bin/sh
set -eu

# systemd reads only the files whose name ends with .conf
printf '%s\n' "$@" > "$SYSCTL_FILE.tmp"
mv "$SYSCTL_FILE.tmp" "$SYSCTL_FILE"

sysctl -p "$SYSCTL_FILE"
