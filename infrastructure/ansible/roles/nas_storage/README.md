# nas_storage

NAS storage on a Proxmox node (`make pve-host`, pve-02 via `host_vars`):

- **encryption roots**: datasets created with `encryption=aes-256-gcm`, `keyformat=hex` and a key
  file in `/etc/zfs/keys/` (root only) written from SOPS; children (e.g. the Samba shares) inherit
  the key. An existing dataset is never re-keyed, and a key file that differs from SOPS stops the run;
- **boot unlock**: `zfs-load-file-keys.service` loads file-based keys between the pool import and
  `zfs mount -a`, so the datasets and the containers bind-mounting them start unattended. This
  protects disks that leave the house (warranty, theft of a disk) – not a stolen NAS;
- **snapshots** with sanoid (hourly/daily, pruned automatically); Samba shows them as
  *Previous Versions*.

The key is the data's lifeline: SOPS + an offline copy (`docs/nas.md`).

| Variable | Type | Description |
|---|---|---|
| `nas_storage_encryption_roots` | list | Encrypted datasets: dataset, key (64-char hex from SOPS) |
| `nas_storage_snapshots` | list | Snapshot policies: dataset, recursive, hourly, daily, monthly |
| `nas_storage_key_dir` | path | Directory for the key files (root only) |
