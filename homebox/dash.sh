#!/bin/sh
# Start the dashboard on the console: status, btop beside it, storage below.
# Needs 106x30 characters for the full layout (1080p with the default font). Smaller or portrait
# screens get the same panels stacked, without btop when it does not fit.
P="/usr/bin/python3 -I /opt/homebox/panel.py"
set -- $(stty size)
rows=${1:-30} cols=${2:-106}
if [ "$cols" -ge 106 ] && [ "$rows" -ge 29 ]; then
  exec /usr/bin/tmux -u new-session -s dash "$P status" \; split-window -v -l 10 "$P storage" \; \
    select-pane -t 0 \; split-window -h -l 60 btop
elif [ "$cols" -ge 60 ] && [ "$rows" -ge 50 ]; then
  exec /usr/bin/tmux -u new-session -s dash "$P status" \; split-window -v -l 10 "$P storage" \; \
    select-pane -t 0 \; split-window -v -l 20 btop
fi
exec /usr/bin/tmux -u new-session -s dash "$P status" \; split-window -v -l 10 "$P storage"
