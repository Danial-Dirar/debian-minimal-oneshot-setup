#!/bin/bash
# Safely detach every USB drive (or only the one named). Same as Unmount in the control room.
# Usage: sudo /opt/homebox/usb-eject.sh [label]
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
exec /usr/bin/python3 -I - "${1:-}" <<'PY'
import glob, json, os, socket, sys
parts = [os.path.basename(f) for f in glob.glob("/run/homebox-usb/*")
         if sys.argv[1] in ("", os.path.basename(open(f).readline().strip()))]
for part in parts:
    s = socket.socket(socket.AF_UNIX)
    s.connect("/run/homebox/ctl.sock")
    s.sendall(json.dumps({"action": "unmount", "part": part}).encode())
    print(json.loads(s.recv(4096))["message"])
if not parts:
    print("No matching USB drive is mounted.")
PY
