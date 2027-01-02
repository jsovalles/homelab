# lxc_mounts

Bind-mounts ZFS datasets and passes host devices into an LXC. OpenTofu creates the container, but only `root@pam` may add
bind mounts (and device passthrough), so this role runs on the container's Proxmox node (pct/zfs,
delegated to `proxmox_node`) from the container's play in `03-lxc-apps.yml`, before its app role.

Per container in `terraform.tfvars` (`mounts`), in mount order (`mp0`, `mp1`…):
`{ dataset = "main/pbs", path = "/mnt/datastore/main", uid = 34, gid = 34, read_only = false }`.
The dataset is created and owned by the container's uid/gid as seen from the host (unprivileged:
host id = 100000 + container id). A changed mount restarts the container. OpenTofu ignores
`mount_point`/`device_passthrough` in `modules/lxc`.

Devices (`devices` in `terraform.tfvars`, slots `dev0`, `dev1`…):
`{ path = "/dev/dri/renderD128", group = "render" }` passes the host device through, owned by the
named group inside the container (its gid is read from the container, it can differ from the
node's). A changed device restarts the container too.

Safety: a dataset's parent (other than the pool) must already exist – it is never created
implicitly, unencrypted. A mount with `encryption_root` (e.g. `main/secure`) only proceeds when
that dataset is an unlocked encryption root, and an existing dataset must be encrypted by it.

| Variable | Type | Description |
|---|---|---|
| `lxc_mounts_list` | list | Bind mounts: dataset, path (inside the container), uid, gid, optional read_only, properties, encryption_root |
| `lxc_mounts_devices` | list | Host devices passed through: path, group (owner inside the container, e.g. render) |
| `lxc_mounts_id_offset` | int | Host id of container uid/gid 0 (unprivileged) |

Defaults: `defaults/main.yml`.
