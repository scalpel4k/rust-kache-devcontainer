# Targets, all on Debian 13.
# Build one with --target:
#   devel           dev container and build container; builds static musl by default
#   ci              devel plus the pre-merge checks (`ci-check`)
#   runtime         FROM scratch: CA certs, tzdata, nonroot; static binaries only
# Runs under rootless podman. Each container runs its own kache daemon.
# Sharing compiled crates through the `kache-remote` volume is chosen by each
# developer: set KACHE_PROFILE=remote in the environment of the machine.

ARG DEBIAN=docker.io/library/debian:trixie-slim

# ---- runtime rootfs: only what a binary needs -------------------------------

FROM ${DEBIAN} AS rootfs
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates tzdata \
 && mkdir /dl \
 && cd /dl \
 && apt-get download ca-certificates tzdata \
 && rm -rf /var/lib/apt/lists/*
# One status file per package, so scanners see them.
RUN mkdir -p /rootfs/etc/ssl/certs /rootfs/tmp /rootfs/var/lib/dpkg/status.d \
 && cp -L /etc/os-release /rootfs/etc/os-release \
 && cp /etc/ssl/certs/ca-certificates.crt /rootfs/etc/ssl/certs/ \
 && printf 'root:x:0:0:root:/root:/sbin/nologin\nnonroot:x:65532:65532:nonroot:/home/nonroot:/sbin/nologin\n' > /rootfs/etc/passwd \
 && printf 'root:x:0:\nnonroot:x:65532:\n' > /rootfs/etc/group \
 && chmod 1777 /rootfs/tmp \
 && for deb in /dl/*.deb; do \
      dpkg-deb -x "$deb" /rootfs; \
      dpkg-deb -f "$deb" > "/rootfs/var/lib/dpkg/status.d/$(dpkg-deb -f "$deb" Package)"; \
    done \
 && rm -rf /rootfs/usr/share/doc /rootfs/usr/share/man /rootfs/usr/share/ca-certificates \
           /rootfs/usr/sbin /rootfs/usr/bin /rootfs/etc/ca-certificates* \
           /rootfs/usr/share/zoneinfo/posix /rootfs/usr/share/zoneinfo/right

FROM scratch AS runtime
COPY --from=rootfs /rootfs/ /
USER 65532:65532
WORKDIR /home/nonroot

# ---- devel ------------------------------------------------------------------

FROM docker.io/library/rust:1.100.1-slim-trixie AS devel

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      clang lld mold pkg-config libssl-dev musl-tools \
      git openssh-client ca-certificates curl less \
 && rm -rf /var/lib/apt/lists/*

RUN rustup component add clippy rustfmt rust-analyzer rust-src llvm-tools \
 && rustup target add "$(uname -m)-unknown-linux-musl"

# cargo-binstall fetches prebuilt binaries and compiles only when none exist.
RUN curl -fsSL "https://github.com/cargo-bins/cargo-binstall/releases/latest/download/cargo-binstall-$(uname -m)-unknown-linux-musl.tgz" \
    | tar -xz -C /usr/local/cargo/bin

# kache is a build cache
RUN cargo binstall -y --locked --root /usr/local/cargo kache

ARG USER_UID=1000
ARG USER_GID=1000
RUN groupadd --gid ${USER_GID} devel \
 && useradd --uid ${USER_UID} --gid ${USER_GID} --create-home --shell /bin/bash devel \
 && mkdir -p /cache /mnt/kache-remote /workspace \
 && chown -R devel:devel /home/devel /cache /mnt/kache-remote /workspace

# Local store and cargo target share one volume at /cache, so kache can
# hardlink between them. KACHE_CONFIG picks local.toml or remote.toml, the
# shared remote at /mnt/kache-remote. Its prefix holds the kache version, so
# versions never mix.
RUN mkdir -p /etc/kache \
 && printf '[cache]\nlocal_store = "/cache/kache"\nlocal_max_size = "5GiB"\n' > /etc/kache/config.toml \
 && printf '# Local cache only.\n' > /etc/kache/local.toml \
 && printf '[cache.remote]\ntype = "filesystem"\npath = "/mnt/kache-remote"\nprefix = "kache-%s"\n' "$(kache --version | cut -d' ' -f2)" > /etc/kache/remote.toml

ENV CARGO_HOME=/home/devel/.cargo \
    PATH=/home/devel/.cargo/bin:/usr/local/cargo/bin:${PATH}

# Projects build for musl by default, so the binary is static and fits `runtime`.
# Build scripts and proc-macros still build for the host. A project can set
# its own `build.target` in .cargo/config.toml.
COPY --chown=devel:devel config.toml /home/devel/.cargo/config.toml
RUN printf '\n[build]\ntarget = "%s-unknown-linux-musl"\n' "$(uname -m)" >> /home/devel/.cargo/config.toml

# Dev Containers read this label: no per-project config needed for these.
LABEL devcontainer.metadata='[{"remoteUser":"devel","containerUser":"devel","userEnvProbe":"loginInteractiveShell","capAdd":["SYS_PTRACE"],"containerEnv":{"RUSTC_WRAPPER":"kache","CARGO_TARGET_DIR":"/cache/target","KACHE_CONFIG":"/etc/kache/${localEnv:KACHE_PROFILE:local}.toml"},"mounts":["source=kache-remote,target=/mnt/kache-remote,type=volume","source=kache-local-${devcontainerId},target=/cache,type=volume"],"customizations":{"vscode":{"extensions":["rust-lang.rust-analyzer","washan.cargo-appraiser","tombi-toml.tombi","NickelWenzel.cargo-tools"],"settings":{"terminal.integrated.defaultProfile.linux":"bash"}}}}]'

USER devel
WORKDIR /workspace

# ---- ci ---------------------------------------------------------------------

FROM devel AS ci
USER root
RUN cargo binstall -y --locked --root /usr/local/cargo \
      cargo-deny cargo-audit cargo-cyclonedx
COPY ci-check /usr/local/bin/ci-check
USER devel
