FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    texlive-latex-base \
    texlive-latex-recommended \
    texlive-latex-extra \
    texlive-publishers \
    texlive-science \
    texlive-xetex \
    texlive-lang-chinese \
    texlive-bibtex-extra \
    texlive-fonts-recommended \
    texlive-fonts-extra \
    fonts-noto-cjk \
    lmodern \
    poppler-utils \
    make \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace
