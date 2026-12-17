FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    verilator \
    iverilog \
    yosys \
    python3 \
    python3-pip \
    python3-numpy \
    python3-scipy \
    python3-matplotlib \
    python3-pandas \
    python3-pil \
    graphviz \
    fonts-noto-cjk \
    fonts-dejavu-core \
    cairosvg \
    make \
    git \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace
