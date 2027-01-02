# Production guests (rebuilt from scratch on Debian 13; adopt_existing_guests is no longer needed).
# The `test` workspace overrides guests via envs/test.tfvars.
# Adding a node or a guest is a change to this file only.

nodes = {
  "pve-01" = {
    vm_datastore = "local-zfs" # ZFS (rpool/data): supports replication/HA
  }
  # NAS (Ugreen DXP4800 Pro): storage services (Samba, PBS, Jellyfin) + non-critical guests
  "pve-02" = {
    vm_datastore = "local-zfs"
  }
}

# ----------------------------------------------------------------- images
# Images track the latest stable release (resolved + checksum-verified at plan time).
# To pin one instead, replace the *_latest field with url/file_name/checksum.
cloud_images = {
  "debian-13" = { debian_latest = "trixie/debian-13-genericcloud-amd64" }
}

appliance_images = {
  "haos" = { haos_latest = true }
}

lxc_templates = {
  "debian-13" = { pve_latest = "debian-13-standard" }
}

# ----------------------------------------------------------------- guests
appliance_vms = {
  haos = {
    node        = "pve-01"
    vmid        = 101
    image       = "haos"
    cores       = 1
    memory      = 4096
    disk_size   = 32
    tags        = ["haos"]
    description = "Home Assistant OS – restore data from an HA backup"
    ansible     = { groups = ["homeassistant"] }
  }
}

cloud_vms = {
  docker = {
    node        = "pve-01"
    vmid        = 100
    image       = "debian-13"
    cores       = 2
    memory      = 4096
    disk_size   = 39
    tags        = ["docker"]
    description = "Docker host for the docker/ stack"
    ansible     = { groups = ["docker_hosts"] }
  }
  # Autonomous agent (runs shell/browser commands): a VM, so it does not share the host kernel.
  # Unprivileged user, LAN egress blocked (role hermes)
  hermes = {
    node          = "pve-01"
    vmid          = 104
    image         = "debian-13"
    cores         = 2
    memory        = 2048 # measured ~0.8 GB in use; the gateway is capped at 1.5 GB (role hermes)
    disk_size     = 32
    tags          = ["ai"]
    description   = "Hermes Agent (Nous Research)"
    startup_order = 4
    ansible       = { groups = ["hermes_hosts"] }
  }
}

lxcs = {
  # Proxmox Backup Server on the NAS; datastore = bind mount of main/pbs (Ansible, lxc_mounts)
  pbs = {
    ansible     = { groups = ["lxc_apps"], vars = { lxc_app = "pbs" } }
    node        = "pve-02"
    vmid        = 105
    template    = "debian-13"
    cores       = 2
    memory      = 2048
    swap        = 512
    disk_size   = 8
    tags        = ["backup"]
    description = "Proxmox Backup Server – datastore on main/pbs"
    backup      = false
    mounts      = [{ dataset = "main/pbs", path = "/mnt/datastore/main", uid = 34, gid = 34, properties = { atime = "on", relatime = "on" } }]
  }
  # Samba shares on the NAS; private/family inherit the encryption of main/secure (make pve-host)
  samba = {
    ansible     = { groups = ["lxc_apps"], vars = { lxc_app = "samba" } }
    node        = "pve-02"
    vmid        = 106
    template    = "debian-13"
    cores       = 1
    memory      = 512
    swap        = 512
    disk_size   = 4
    tags        = ["nas"]
    description = "Samba – shares on main/secure (encrypted) and misc"
    # the data is in the datasets (snapshots + their own copies), not in the container
    backup = false
    mounts = [
      { dataset = "main/secure/private", path = "/srv/samba/private", uid = 1000, gid = 1000, encryption_root = "main/secure" },
      { dataset = "main/secure/family", path = "/srv/samba/family", uid = 1000, gid = 1000, encryption_root = "main/secure" },
      { dataset = "misc/media", path = "/srv/samba/media", uid = 1000, gid = 1000 },
      { dataset = "misc/scratch", path = "/srv/samba/scratch", uid = 1000, gid = 1000 },
    ]
  }
  # Jellyfin on the NAS: reads misc/media (read-only), transcodes on the iGPU (Quick Sync)
  jellyfin = {
    ansible     = { groups = ["lxc_apps"], vars = { lxc_app = "jellyfin" } }
    node        = "pve-02"
    vmid        = 107
    template    = "debian-13"
    cores       = 2
    memory      = 2048
    swap        = 512
    disk_size   = 16 # metadata, images and the transcode cache
    tags        = ["media"]
    description = "Jellyfin – library on misc/media (read-only), iGPU transcoding"
    mounts      = [{ dataset = "misc/media", path = "/srv/media", uid = 1000, gid = 1000, read_only = true }]
    devices     = [{ path = "/dev/dri/renderD128", group = "render" }]
  }
  # Sonarr, Radarr, Prowlarr and qBittorrent: downloads and library share misc/media, so imports
  # are hardlinks / atomic moves
  arr = {
    ansible     = { groups = ["lxc_apps"], vars = { lxc_app = "arr" } }
    node        = "pve-02"
    vmid        = 108
    template    = "debian-13"
    cores       = 2
    memory      = 2048
    swap        = 512
    disk_size   = 8
    tags        = ["media"]
    description = "Sonarr, Radarr, Prowlarr, qBittorrent – misc/media (library + downloads)"
    mounts      = [{ dataset = "misc/media", path = "/srv/media", uid = 1000, gid = 1000 }]
  }
  gotify = {
    ansible   = { groups = ["lxc_apps"], vars = { lxc_app = "gotify" } }
    node      = "pve-01"
    vmid      = 103
    template  = "debian-13"
    cores     = 1
    memory    = 512
    swap      = 512
    disk_size = 2
    tags      = ["notification"]
  }
}

# Storage: "local" until PBS is registered (make lxc-apps), then "pbs" (docs/nas.md)
backup_job = {
  storage      = "pbs"
  schedule     = "02:00"
  keep_daily   = 7
  keep_weekly  = 4
  keep_monthly = 6
}
