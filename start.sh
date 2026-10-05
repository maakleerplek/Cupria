#!/bin/bash
set -e
Xvfb :99 -screen 0 1440x1000x24 -ac > /tmp/xvfb.log 2>&1 &
sleep 1
openbox > /tmp/openbox.log 2>&1 &
x11vnc -display :99 -forever -shared -nopw -localhost -rfbport 5900 > /tmp/vnc.log 2>&1 &
websockify --web=/usr/share/novnc 6080 localhost:5900 > /tmp/novnc.log 2>&1 &
python -u flatcam.py > /tmp/flatcam.log 2>&1 &
wait
