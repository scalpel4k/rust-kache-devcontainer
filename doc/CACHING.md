# Caching

This devcontainer uses [kache](https://ninja.kunobi.com/docs/kache) for caching build artifacts that are shared with the whole developer machine. 

There are two volumes with different jobs.

**`kache-remote`: one for everything, off by default**
- Every devcontainer mounts the same volume at `/mnt/kache-remote`. It is unused unless a developer turns the remote on.
- The developer sets `KACHE_PROFILE=remote` in the environment of their machine. The image label passes it on as `KACHE_CONFIG=/etc/kache/remote.toml`, which tells kache to treat the volume as a filesystem remote, under the prefix `kache-<version>`. The version is the kache baked into the image. Without the variable, `KACHE_CONFIG` is `/etc/kache/local.toml`.
- It is the exchange point between containers. After a local miss, the daemon downloads an exact match from it. New entries it compiles are uploaded in the background.
- kache never deletes entries from it, so it only grows until you prune it.

**`kache-local-<id>`: one per devcontainer**
- It is mounted at `/cache`. It holds kache's local store (`/cache/kache`: the SQLite index and the cached artifacts) and cargo's target directory (`/cache/target`, set with `CARGO_TARGET_DIR` in the devcontainer).
- The store is limited to 10GiB. Set `KACHE_MAX_SIZE` in the devcontainer's environment to change it, for example `"containerEnv": { "KACHE_MAX_SIZE": "20GiB" }`. kache removes old entries to stay under the limit.
- The store and `target/` are in one mount, so kache can hardlink artifacts into `target/` instead of copying them.
- `${devcontainerId}` is derived by the Dev Containers tool from the project, so it stays the same across restarts and rebuilds. The cache survives them. A different project gets a different volume.
- It isn't shared because kache's docs say the SQLite store "is not designed for cross-machine sharing". The remote exists for sharing.

**What happens on a build**
1. `RUSTC_WRAPPER=kache` sends each rustc call to the container's own daemon.
2. The daemon looks in the local store. On a hit it restores the artifact into `target/`.
3. With the remote on: on a local miss it looks in `kache-remote` and copies a match into the local store.
4. On a miss everywhere, rustc compiles. The result goes into the local store and, with the remote on, is uploaded to the remote.

With the remote on, the second devcontainer to build a crate pulls it from the remote instead of compiling.

**Costs**
- With the remote on, a crate is stored twice, once in the local volume and once in the remote.
- There is no `target/` in the workspace. Find artifacts with `cargo metadata` or `cargo build --message-format=json`, or look in `/cache/target`. `cargo clean` only clears `/cache/target`.
- Local volumes for deleted projects stay behind.

**Useful commands**
- List them with `podman volume ls | grep kache`.
- Remove a stale local one with `podman volume rm kache-local-<id>`.
- Clear the shared cache with `podman volume rm kache-remote`, after stopping the containers that use it.
