# Testing the upstream toolchain

Run **Actions → WD builder smoke test → Run workflow** on `debian-13`.
The manual workflow uses a GitHub-hosted Ubuntu x64 VM. It loads the builder
into the runner's Docker Engine, caches build layers in GitHub Actions and
pushes no image to a registry.

## Local Linux amd64

Run these commands from the repository root with Docker and Buildx installed.
The first command creates a dedicated builder without changing your current
selection. Skip creation if `wdmc2-builder` already exists.

```sh
docker buildx create --name wdmc2-builder --driver docker-container \
  --driver-opt default-load=true \
  --driver-opt image=docker.io/moby/buildkit@sha256:806a47f64ca083ba5729962932a9a5221cce2caf09948e20e671161835091f0c
docker buildx inspect --bootstrap wdmc2-builder
```

Check free space on the Docker data volume first. Allow 12 GiB for the initial
build and export plus 5 GiB of free space. The build loads the local tag
`wdmc2-builder:baseline`. The test runs from standard input with temporary
storage and does not mount the checkout.

```sh
docker buildx build --builder wdmc2-builder --platform linux/amd64 \
  --file docker/Dockerfile --tag wdmc2-builder:baseline --load ./docker &&
docker run --rm -i --network none --read-only --cap-drop ALL \
  --security-opt no-new-privileges --user 65534:65534 \
  --tmpfs /build:rw,nosuid,nodev,size=16m,mode=1777 \
  --tmpfs /tmp:rw,nosuid,nodev,size=16m,mode=1777 \
  wdmc2-builder:baseline sh -s < tests/builder-smoke.sh
```

The test compiles a small ARMv7-A program, checks the ELF header and CPU
attributes, and verifies that the legacy U-Boot image extracts to the original
bytes. Compare the package list and probe hashes in both logs. The upstream
Dockerfile tracks Ubuntu Jammy and live package repositories. A rebuild may
resolve different inputs. A cache hit may also reuse older packages.

This tests the builder only. It does not run the ARM program, register QEMU
on the host, compile Linux, assemble Debian or test a device.
