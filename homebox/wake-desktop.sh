#!/bin/bash
# Usage: wake-desktop   -> sends a Wake-on-LAN magic packet to the desktop from this box.
. /opt/homebox/config.env
[ -n "${DESKTOP_MAC:-}" ] || { echo "No DESKTOP_MAC in /opt/homebox/config.env"; exit 1; }
wakeonlan "$DESKTOP_MAC"
wakeonlan -i "$DESKTOP_IP" "$DESKTOP_MAC" >/dev/null
echo "Magic packet sent to ${DESKTOP_NAME} (${DESKTOP_IP})."
