# NAS – pve-02 (Ugreen DXP4800 Pro)

Proxmox node in cluster `homelab` (`.6`), for storage services (PBS, Samba, Jellyfin) and
non-critical guests. Critical guests (HAOS, Docker VM) stay on pve-01.

## Hardware

| Part | Use |
|---|---|
| Intel Core i3 + iGPU (`/dev/dri/renderD128`) | Jellyfin hardware transcoding (Quick Sync) |
| 16 GB DDR5 | ZFS cache 3 GB (`host_vars/pve-02.yml`), the rest for guests |
| NVMe WD Red SN700 500 GB | Proxmox (ZFS `rpool`, `local-zfs`) |
| NVMe AirDisk 128 GB | UGOS (stock OS) – left untouched; can return the NAS to stock |
| SATA bays | Pools `main` (mirror), `cold`, `misc` – see below |
| `nic1` (10 GbE, Aquantia) | Connected – `vmbr0`, Wake-on-LAN (runs at 1 Gb/s: switch) |
| `nic0` (2.5 GbE, Intel) | Unused |

BIOS: hardware watchdog **off** (it reboots the NAS when UGOS does not check in), Wake-on-LAN on,
boot entry **"UEFI OS"** (the Proxmox disk) first. NVMe device names swap between boots – always
use `/dev/disk/by-id`.

## Pools

Three pools on the SATA bays, created by hand (destroying disks stays a manual step). Disks are
found by ID (`ls -l /dev/disk/by-id/ | grep -v part`), so the bay a disk sits in does not matter.

Target layout – **not all of it exists yet** (status column; the open parts are on the roadmap):

| Pool | Disks | Runs | Holds | Status |
|---|---|---|---|---|
| `main` | WD Red Plus 4 TB ×2, mirror | 24/7 | PBS backups, important shares | **single disk – no redundancy** until the second Red is attached |
| `cold` | Seagate 2 TB (`ST2000DM008`) | only for the nightly copy | second local copy of `main`'s important datasets | pool created; **nightly copy + spin-down planned** – no copy yet |
| `misc` | Seagate 1 TB laptop disk (`ST1000LM035`, SMR – slow sustained writes) | spins down when idle | occasional, re-creatable data | **spin-down planned** – spins 24/7 for now |

Same options for every pool:

```sh
zpool create -o ashift=12 -o autoexpand=on \
  -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl -O dnodesize=auto \
  -O mountpoint=/<pool> <pool> /dev/disk/by-id/<disk>
```

`atime=off` is the pool default; datasets that need it set their own properties through
`mounts[].properties` in `terraform.tfvars` (PBS: `atime=on`, `relatime=on` – its garbage
collection relies on access times).

### `main`: one disk now, mirror later

`main` starts on the first WD Red (`ata-WDC_WD40EFZZ-68CPAN0_WD-WXB2D76H9385`) – **no redundancy**
until the second arrives. Then, without moving any data:

1. SMART long test on the new disk: `smartctl -t long /dev/disk/by-id/<red2>` (~7 h), check
   with `smartctl -a /dev/disk/by-id/<red2>` (self-test log: "Completed without error"; no
   reallocated, pending or uncorrectable sectors).
2. `zpool attach main ata-WDC_WD40EFZZ-68CPAN0_WD-WXB2D76H9385 /dev/disk/by-id/<red2>`
3. Wait until `zpool status main` shows the resilver finished – `main` is a 4 TB mirror.

A mirror protects against a failed disk, not against deletion or ransomware: back up what
matters (PBS for guests, `cold` + off-site for shares – see the roadmap).

## Datasets and services

Each service gets its own dataset under `main`, bind-mounted into its LXC by Ansible
(`terraform.tfvars` → `mounts`, role `lxc_mounts`): OpenTofu creates the container, but only
`root@pam` may add bind mounts (and pass devices through, `devices`). `make test` uses flat
`<pool>/test-*` datasets and removes them afterwards.

| Dataset | Container | Path inside |
|---|---|---|
| `main/pbs` | `pbs` (105, `.61`) | `/mnt/datastore/main` (owned by PBS's `backup` user) |
| `main/secure/private` | `samba` (106, `.62`) | `/srv/samba/private` – encrypted |
| `main/secure/family` | `samba` | `/srv/samba/family` – encrypted |
| `misc/media` | `samba` | `/srv/samba/media` |
| `misc/media` | `jellyfin` (107, `.63`) | `/srv/media` – read-only |
| `misc/media` | `arr` (108, `.64`) | `/srv/media` |
| `misc/scratch` | `samba` | `/srv/samba/scratch` |

## Encryption – `main/secure`

`main/secure` is an encrypted parent (aes-256-gcm); the datasets under it inherit its key. Role
`nas_storage` (`make pve-host`, settings in `host_vars/pve-02.yml`) writes the key from SOPS
(`nas_secure_key`) to `/etc/zfs/keys/main_secure.key` (root only), creates the dataset and
installs `zfs-load-file-keys.service`, which loads the key at boot before the datasets are
mounted – the NAS restarts unattended. This protects disks that leave the house (warranty,
a stolen disk), **not** a stolen NAS (the key is on its boot disk).

**Without the key the data is gone.** It lives in SOPS and on pve-02's boot disk; keep an
**offline copy** next to the age key and the PBS key:
`sops -d --extract '["nas_secure_key"]' infrastructure/ansible/inventory/group_vars/all/secrets.sops.yaml`.
`lxc_mounts` refuses to create a dataset whose parent is missing, so a share can never end up
in an unencrypted `main/secure` created by accident.

Snapshots: sanoid keeps hourly snapshots for 24 h and daily ones for 14 days of everything under
`main/secure`; Windows shows them in *Properties → Previous Versions*.

## Samba

One account (`jsovalles`), four shares:

| Share | Dataset | |
|---|---|---|
| `private` | `main/secure/private` | encrypted, snapshots |
| `family` | `main/secure/family` | encrypted, snapshots (more accounts later) |
| `media` | `misc/media` | library + downloads of the media stack (below) |
| `scratch` | `misc/scratch` | temporary |

Reachable from the LAN and the WireGuard VPN only; SMB3, signing required, no guest access.
Connect with `\\samba\<share>` (Windows resolves the name through LLMNR and lists the server under
*Network*) or `\\<samba IP>\<share>` (`.62`, see `site.sops.yaml`); Linux and Android
(file manager → SMB / network share) use `smb://<samba IP>/<share>`. The password is generated into SOPS on the first run:
`sops -d --extract '["samba_passwords"]["jsovalles"]' infrastructure/ansible/inventory/group_vars/all/secrets.sops.yaml`.

### Rollout

0. Only if `secrets.sops.yaml` has no `nas_secure_key` yet (never replace an existing one – it is
   the only way to open the data): `openssl rand -hex 32 | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read().strip()))' | sops set --value-stdin
   infrastructure/ansible/inventory/group_vars/all/secrets.sops.yaml '["nas_secure_key"]'` (64 hex
   characters, never in the process list), then commit the file.
   Check first with `sops -d --extract '["nas_secure_key"]' …` (an error means it is missing).
1. `make pve-host` – creates `main/secure` (encrypted), the boot unlock and the snapshots on pve-02.
2. `make tf-plan` – review it (adds the `samba` container), then `make tf-apply`.
3. `make lxc-apps` – datasets + bind mounts, Samba, firewall; the password goes into SOPS:
   commit `secrets.sops.yaml`.
4. Save `nas_secure_key` offline (above).

## Media – Jellyfin and the *arr apps

Two containers share `misc/media` (one dataset, so imports from downloads into the library are
hardlinks or atomic moves, never copies):

```
misc/media/
├── downloads/{incomplete,complete/<category>}   qBittorrent
└── library/{movies,tv}                          Radarr / Sonarr import here, Jellyfin reads
```

| Container | Apps | Access |
|---|---|---|
| `jellyfin` (107) | Jellyfin, Quick Sync on the iGPU (`/dev/dri/renderD128` passed through) | read-only |
| `arr` (108) | Sonarr, Radarr, Prowlarr, qBittorrent | read-write |

One owner for everything: uid/gid 1000 (Samba's `jsovalles`, the `media` user in `arr`, the
group `jellyfin` joins), host id 101000 in the unprivileged containers. The apps write with
umask 002, Samba with its masks (0640/0750): Samba still opens what the apps wrote and Jellyfin
reads both through the group. Roles: `jellyfin`, `arr` (details in their READMEs).

Web UIs through Traefik only (`https://<app>.<domain>`, LAN/VPN like every route); Jellyfin
also answers on port 8096 in the LAN and VPN for TV apps. Logins: `admin`, passwords in SOPS
(`jellyfin_admin_password`, `arr_secrets.admin_password` for Sonarr/Radarr/Prowlarr,
`arr_secrets.qbittorrent_password`), generated on the first run. Downloads do **not** go through
a VPN (roadmap). Indexers are added in Prowlarr's UI; it pushes them to Sonarr and Radarr.

Updates: qBittorrent comes from Debian (unattended security/point updates, `auto_updates`).
Jellyfin's repository is third-party, so like Docker's it never upgrades unannounced: update it
with `pct exec 107 -- sh -c 'apt update && apt full-upgrade'` on pve-02 after reading the release
notes. Sonarr, Radarr and Prowlarr are pinned to a version and the SHA-256 of their release
build in `roles/arr/defaults/main.yml`; their built-in updater is off. Renovate opens a PR per
new release (version + hash); after the merge, `make lxc-apps` installs it.

Backups: the nightly job keeps both containers (settings, Jellyfin metadata); the media and
downloads are **not** backed up (`misc` is a single disk, no snapshots).

### Rollout

1. `make tf-plan` (review: adds `jellyfin` and `arr`), then `make tf-apply`.
2. `make lxc-apps` (or `make lxc-apps ARGS='--tags jellyfin,arr'`) – bind mounts, render node,
   apps, logins; the secrets go into SOPS: commit `secrets.sops.yaml`.
3. `make docker-host` – Traefik routes for the new services.
4. Check: `pct exec 107 -- /usr/lib/jellyfin-ffmpeg/vainfo --display drm --device /dev/dri/renderD128`
   on pve-02 lists the iHD driver's profiles; play something in Jellyfin that needs transcoding
   (Dashboard → Activity shows `(HW)`).

## Proxmox Backup Server – rollout

1. `make tf-plan` (review), then `make tf-apply` – creates the `pbs` container on pve-02 (the backup job still writes to `local`).
2. `make lxc-apps` – bind mount, PBS, datastore, garbage collection + weekly verify, token
   (`pbs_token_secret`) and client-side encryption key (`pbs_encryption_key`) into SOPS, and the
   cluster storage `pbs`. Commit the updated `secrets.sops.yaml`.
3. `terraform.tfvars`: `backup_job.storage = "pbs"` → `make tf-plan` (review) + `make tf-apply` – the nightly backup of
   every production guest (not PBS itself) goes to the NAS, encrypted; keep 7 daily, 4 weekly,
   6 monthly.
4. Check the next morning: PBS UI (`https://pbs.<domain>`, login `root@pam` with the container's
   password from `make tf-output ARGS='-json guest_passwords'`) → Datastore `main` → Content.

**The encryption key is the backup's lifeline**: without `pbs_encryption_key` no backup can be
restored – not even by PBS. It lives only in SOPS (readable with the age key) and in pve-01's
`/etc/pve/priv/storage/pbs.enc`. Keep an **offline copy**: print it or store it next to the age-key
backup (`sops -d --extract '["pbs_encryption_key"]' infrastructure/ansible/inventory/group_vars/all/secrets.sops.yaml`).
While `main` is a single disk the backups have no redundancy. The controller needs
`proxmox-backup-client` (part of Proxmox VE) to create the key.

### Restoring from PBS

- **A guest, cluster intact**: Proxmox UI → storage `pbs` → Backups → *Restore* (to a new VMID
  to test, or over the guest). The storage already holds the key.
- **pve-02 reinstalled** (pve-01 keeps quorum alone – it has 2 votes):
  1. Shut pve-02 down and keep its old installation off the network until it is wiped.
  2. On pve-01: `pvecm delnode pve-02`, then move the leftover guest configs out of
     `/etc/pve/nodes/pve-02` (the OpenTofu state recreates the guests).
  3. Reinstall pve-02 **without touching the data disks**, then `zpool import main`,
     `zpool import misc`, `zpool import cold` – never recreate a pool.
  4. `make pve-host` (loads the `main/secure` key from SOPS), then `make pve-cluster` (joins the
     empty node again).
  5. `make tf-init`, `make tf-plan` (review: recreates pbs/samba), `make tf-apply`, `make lxc-apps`
     – PBS finds the existing datastore, Samba the existing shares.
- **pve-01 reinstalled**: not covered by a tested procedure yet (roadmap). pve-02 alone (1 vote)
  is not quorate: its guests and the backups on `main/pbs` keep running and stay intact, but
  nothing in the cluster can be changed until quorum is restored. Do not improvise – the rejoin
  has to restore pve-01's 2 votes and keep pve-02's OpenTofu state.
- **Without SOPS**: the backups need the offline copy of `pbs_encryption_key`.
