# Docker toolchain

Use [the builder guide](../docs/BUILDER.md) to create the local Buildx
builder. From the repository root, run `./docker/builder.sh` to test Trixie.
Pass `trixie` and a fresh work parent to compile Linux. The optional
`baseline` argument selects the Jammy comparison.

The helper uses Docker Buildx and runs unprivileged tests. Debian rootfs
assembly and device installation are outside this workflow.
