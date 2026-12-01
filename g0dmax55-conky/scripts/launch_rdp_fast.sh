#!/bin/bash
# Credentials live in the gitignored .snmp_env (RDP_PASSWORD, else PASSWORD).
# With neither set, FreeRDP prompts for the password.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "$SCRIPT_DIR/.snmp_env" ] && . "$SCRIPT_DIR/.snmp_env"
RDP_PASS="${RDP_PASSWORD:-$PASSWORD}"
: "${SERVER_IP:?set SERVER_IP in .snmp_env}" "${USERNAME:?set USERNAME in .snmp_env}"
SSH_PORT="${SSH_PORT:-22}"
SSH_KEY_OPT=()
[ -n "$SSH_KEY" ] && SSH_KEY_OPT=(-i "${SSH_KEY/#\~/$HOME}" -o IdentitiesOnly=yes)
# High-Performance FreeRDP Launcher for VPS

# Ensure local SSH tunnel is up if needed
if ! nc -z 127.0.0.1 3389 2>/dev/null; then
    echo "Starting SSH tunnel on port 3389..."
    ssh "${SSH_KEY_OPT[@]}" -p "$SSH_PORT" -N -f -L 3389:127.0.0.1:3389 "$USERNAME@$SERVER_IP"
    sleep 1
fi

echo "Launching optimized FreeRDP (Hardware GDI + RemoteFX + AVC444)..."
exec "$(command -v xfreerdp || command -v xfreerdp3)" \
  /v:127.0.0.1:3389 \
  "/u:$USERNAME" \
  ${RDP_PASS:+"/p:$RDP_PASS"} \
  /network:auto \
  /rfx \
  /gfx:avc444 \
  /gdi:hw \
  /bpp:24 \
  /compression-level:2 \
  +clipboard \
  +dynamic-resolution \
  "$@"
