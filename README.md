# rust-devcontainer

Shared Rust images. Built for linux/amd64 and linux/arm64.

| Target | Image | Use |
|---|---|---|
| `devel` | `rust-kache-devcontainer` | dev container and CI build container. Builds static musl by default |
| `ci` | `rust-ci` | `devel` plus pre-merge checks, run `ci-check` |
| `runtime` | `rust-runtime` | FROM scratch: CA certs, tzdata, `nonroot`. Static binaries only |

`devel` and `ci` are Debian 13. `runtime` has no libc and is meant for statically linked binaries.

Contents of `devel`: stable Rust, clippy, rustfmt, rust-analyzer, llvm-tools,
clang, mold, musl-tools, the musl target (default `build.target`), kache. User `devel` (uid 1000).

## Use

`.devcontainer/devcontainer.json` in a project:

```json
{ "image": "ghcr.io/scalpel4k/rust-kache-devcontainer:latest" }
```

This sets up the devcontainer with proper cache management. See
`examples/.devcontainer/devcontainer.json` for the options.

## CI

`ci-check` runs fmt, clippy (`-D warnings`), nextest, doctests, cargo-deny,
cargo-audit and writes a CycloneDX SBOM per crate. The project needs a
`deny.toml`. `examples/ci.yml` also scans the release image and uploads its SBOM.

This repo scans every image with trivy (HIGH and CRITICAL, fixed only) before
it pushes, and attaches an SBOM and provenance to the pushed image.

## Release image

See `examples/Containerfile`: build in `rust-kache-devcontainer`, copy the static
binary into `rust-runtime`. 

For TLS support, use rustls/ring, not openssl: `runtime` has no libssl.

`devel` sets `build.target` to the musl target in `~/.cargo/config.toml`.
Artifacts are in `target/<arch>-unknown-linux-musl/`. Crates that need glibc
(GUI, plugins) override `build.target` in the project's `.cargo/config.toml`.
`RUSTC_WRAPPER=kache` is not set in the image, so CI builds do not use kache.

## kache

Builds use [kache](https://ninja.kunobi.com/docs/kache). The local cache is
limited to 5GiB per project; set `KACHE_MAX_SIZE` (for example `20GiB`) to change it.

Sharing artifacts between devcontainers is off. Each developer turns it on by
setting the environment variable `KACHE_PROFILE=remote` on their machine/flatpak, before
VS Code starts. Shared artifacts are stored in the volume `kache-remote`.

The remote cache is not automatically purged like the local caches. Purge it
from time to time if it grows too big: stop the containers, then `podman volume rm kache-remote`.
Details: `doc/CACHING.md`.

## Build locally

```bash
podman build -f Containerfile --target devel -t rust-kache-devcontainer .
```

## Pipelines

| Workflow | Runs on | Does |
|---|---|---|
| `branch` | push to any branch except `main` | builds amd64 and arm64 images, uploads them as run artifacts (3 days). No scan, no publish. |
| `merge` | pull request to `main` | conventional PR title, main synced into the branch, build, trivy scan (HIGH, CRITICAL, fixed only), builds and runs `examples/`. Job `merge-gate` summarizes. |
| `main` | push to `main`, weekly | publishes to ghcr.io and keeps the 5 newest versions of each image. Does not repeat the merge checks. |

`main` first checks that the commit came from a merged pull request, that its
`merge-gate` passed and that main was synced into the branch when it was
merged. A direct push to `main` publishes nothing; the next pull request tests
it. The weekly run rebuilds `latest` on fresh base images and scans them first.

Versions are semantic. The PR title is a conventional commit (`feat:`, `fix:`,
`feat!:`). On publish the next version is derived from the commits since the
last tag, the images get `X.Y.Z`, `X.Y`, `X` and `latest`, and a GitHub release
and tag `vX.Y.Z` are created. Every merge releases at least a patch.

Branch protection on `main`:
- require a pull request
- require the status check `merge-gate`
- require branches to be up to date before merging
- squash merge, with the PR title as the commit message

Download a branch image: open the run, take the artifact, then
`podman load -i image.tar`.

## Renovate

`renovate.json` updates base images, including the Rust version, and GitHub
Actions. `.github/workflows/renovate.yml` runs it weekly: add a `RENOVATE_TOKEN` secret (PAT with contents, pull requests and
workflows write). Skip the workflow if you use the hosted Renovate app.

Renovate collects all minor, patch and digest updates into one weekly pull
request and merges it by itself once `merge-gate` passes, using GitHub auto-merge: turn on "Allow auto-merge" in the repository
settings. Major updates wait for a review.

Pruning old image versions needs a `PACKAGES_TOKEN` secret: a PAT with
`delete:packages` and `read:packages`.
