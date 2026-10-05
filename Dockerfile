FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive DISPLAY=:99 LIBGL_ALWAYS_SOFTWARE=1 QT_X11_NO_MITSHM=1
RUN apt-get update && apt-get install -y --no-install-recommends python3 python3-venv python3-dev python3-pyqt6 python3-gdal python3-rasterio python3-tk python3-numpy libspatialindex-dev libgeos-dev libfreetype6 libgl1-mesa-dri libegl1 libxkbcommon-x11-0 xvfb x11vnc novnc websockify openbox xdotool scrot ca-certificates && rm -rf /var/lib/apt/lists/*
RUN python3 -m venv --system-site-packages /opt/venv
ENV PATH=/opt/venv/bin:$PATH
COPY flatcam /opt/flatcam
RUN sed -E '/^(gdal|rasterio|pyqt6|numpy)([>=].*)?$/Id' /opt/flatcam/requirements.txt > /tmp/requirements.txt && pip install --no-cache-dir 'numpy<2' -r /tmp/requirements.txt
COPY start.sh /opt/start.sh
RUN apt-get update && apt-get install -y --no-install-recommends libglu1-mesa && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/flatcam
CMD ["bash", "/opt/start.sh"]
