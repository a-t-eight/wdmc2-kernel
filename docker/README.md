# Docker toolchain

Use [the builder guide](../docs/BUILDER.md) to create the local Buildx
builder. From the repository root, run `./docker/builder.sh` to test Trixie.
Pass `trixie` and a fresh work parent to compile Linux. The optional
`baseline` argument selects the Jammy comparison.

The compiler helper uses Docker Buildx and runs unprivileged tests.
[USB image assembly and ARM guest testing](../docs/USB.md) use a separate
`Dockerfile.usb` image. No host binary handler or physical device is required.
