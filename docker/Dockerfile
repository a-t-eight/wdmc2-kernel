FROM docker.io/library/debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bc bison build-essential ca-certificates cpio device-tree-compiler dialog \
        flex gcc-arm-linux-gnueabihf git kmod libelf-dev libncurses-dev libssl-dev \
        debootstrap debian-archive-keyring gpgv qemu-user-static wget \
        u-boot-tools xz-utils && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /build
