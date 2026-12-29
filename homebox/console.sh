#!/bin/bash
# Apply the screen rotation, font and colours from config.env to the console.
. /opt/homebox/config.env
echo "${ROTATE:-0}" > /sys/class/graphics/fbcon/rotate_all
font=${DASH_FONT:-/opt/homebox/homebox-18x36.psf.gz}
case $font in /*) ;; *) font=/usr/share/consolefonts/$font.psf.gz ;; esac
setfont -C /dev/tty1 "$font" || true
# 16-colour palette (one line each for red, green, blue).
setvtrgb - <<'EOP' || true
11,224,120,214,86,176,77,176,66,255,152,255,122,226,120,240
14,92,176,160,122,110,170,184,76,121,229,208,162,150,220,244
20,104,96,84,190,190,180,196,92,128,130,120,247,240,232,248
EOP
