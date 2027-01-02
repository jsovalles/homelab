# arr

Sonarr, Radarr, Prowlarr and qBittorrent in one LXC (`make lxc-apps`, VMID 108 on pve-02):

- the media dataset `misc/media` bind-mounted read-write at `/srv/media` (role `lxc_mounts`) with
  `downloads/{incomplete,complete}` and `library/{movies,tv}` on the same filesystem, so imports
  are hardlinks (seeding keeps going) or atomic moves;
- everything runs as `media` (uid/gid 1000, the owner Samba uses) with umask 002: Samba sees the
  files with the right owner, Jellyfin reads them through the group;
- Servarr apps from their official GitHub release builds, pinned to a version **and** the
  SHA-256 of its asset (`arr_<app>_version` / `arr_<app>_sha256`, checked by `get_url`). Renovate
  bumps both in one PR (`# renovate-digest:`, datasource `github-release-attachments`: it hashes
  the same asset of the new release). The built-in updater is off (`/opt/<app>/package_info` next
  to `/opt/<app>/bin` sets `UpdateMethod=External`, the Servarr way for packagers),
  so the program stays root-owned and every installed build is verified; updates wait for the
  weekly Renovate PR + `make lxc-apps` (stop, replace, start; data in `/var/lib/<app>` stays).
  Never pin an older version than installed: the apps migrate their database forward only.
  `config.xml` keys the role owns: port, bind address, API key, forms login;
- qBittorrent from Debian (`qbittorrent-nox`), Web UI login and download paths set by the role;
  category downloads land in `downloads/complete/<category>`;
- connected through the APIs, each created when missing (never edited): root folders, qBittorrent
  as download client of Sonarr/Radarr, Sonarr/Radarr as Prowlarr applications (indexer sync);
- secrets in SOPS `arr_secrets`: `admin_password` (all logins), `qbittorrent_password`,
  `<app>_api_key`; generated there on the first run. Changing the qBittorrent password later
  also needs the download client updated in the Sonarr/Radarr UI;
- web UIs only reachable through Traefik (catalog entries); the peer port is open to everyone
  (forward it on the router for incoming peers). Downloads do **not** go through a VPN.

App settings live in the container (backed up by the nightly job); downloads and media are not.

The test container (`arr_test` group) uses throwaway secrets and never writes to SOPS.

| Variable | Type | Description |
|---|---|---|
| `arr_user` | str | Account the apps run as (owns downloads and library) |
| `arr_uid` | int | Its uid (the `mounts` uid, same as Samba's user) |
| `arr_gid` | int | Its gid (the `mounts` gid) |
| `arr_media_root` | path | Bind-mounted media dataset (downloads + library) |
| `arr_media_dirs` | list | Folders created below the media root |
| `arr_sonarr_version` | str | Sonarr release tag (Renovate bumps it with the SHA-256) |
| `arr_sonarr_sha256` | str | SHA-256 of its linux x64 release asset |
| `arr_radarr_version` | str | Radarr release tag (Renovate bumps it with the SHA-256) |
| `arr_radarr_sha256` | str | SHA-256 of its linux x64 release asset |
| `arr_prowlarr_version` | str | Prowlarr release tag (Renovate bumps it with the SHA-256) |
| `arr_prowlarr_sha256` | str | SHA-256 of its linux x64 release asset |
| `arr_apps` | list | Servarr apps: name, port, repo, version, sha256, asset (name pattern, %s = version) |
| `arr_admin_user` | str | Login of the apps and of qBittorrent (passwords: SOPS `arr_secrets`) |
| `arr_qbittorrent_port` | int | QBittorrent Web UI port (catalog entry `qbittorrent`) |
| `arr_qbittorrent_peer_port` | int | QBittorrent peer port (TCP/UDP, open to everyone) |
| `arr_categories` | dict | App -> qBittorrent category and library folder (library/<category>) |
| `arr_store_secrets` | bool | Write generated secrets to SOPS (production) |
| `arr_sops_file` | path | SOPS file for the secrets |
