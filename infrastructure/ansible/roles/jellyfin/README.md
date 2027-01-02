# jellyfin

Jellyfin media server in an LXC (`make lxc-apps`, VMID 107 on pve-02):

- official Debian repository (`jellyfin` + the bundled `jellyfin-ffmpeg`, which ships the Intel
  media driver and `vainfo`);
- the media dataset `misc/media` bind-mounted **read-only** at `/srv/media` (role `lxc_mounts`);
  `jellyfin` joins the media group (gid 1000, Samba's user) to read it. Library folders are
  created on the node (the container cannot write), with the owner and mode role `arr` uses;
- the iGPU render node passed through (`devices` in `terraform.tfvars`), Quick Sync transcoding
  set through the API (only the keys this role owns; the rest stays as set in the UI).
  Check: `/usr/lib/jellyfin-ffmpeg/vainfo --display drm --device /dev/dri/renderD128`;
- first-run wizard, admin account and libraries through the API. The admin password comes from
  SOPS (`jellyfin_admin_password`), generated there on the first run;
- not upgraded unattended (third-party repository, excluded by `auto_updates`): upgrade with
  `apt full-upgrade` in the container after reading the release notes;
- port 8096 and client discovery (7359/udp) open to the LAN and the VPN only.

Metadata, images and the transcode cache live in the container (backed up by the nightly job);
the media are not backed up.

The test container (`jellyfin_test` group) uses a throwaway password and never writes to SOPS.

| Variable | Type | Description |
|---|---|---|
| `jellyfin_port` | int | Web/API port (catalog entry `jellyfin`) |
| `jellyfin_media_group` | str | Group owning the media (jellyfin joins it) |
| `jellyfin_media_gid` | int | Its gid (the `mounts` gid, same as Samba's user) |
| `jellyfin_media_root` | path | Bind-mounted media dataset (read-only) |
| `jellyfin_libraries` | list | Libraries created when missing: name, type (collection type), dir (below the media root) |
| `jellyfin_admin_user` | str | Admin account created by the first-run wizard (password: SOPS `jellyfin_admin_password`) |
| `jellyfin_hwaccel` | str | Hardware acceleration (qsv, vaapi, none) |
| `jellyfin_render_device` | path | Render node passed through (terraform.tfvars `devices`) |
| `jellyfin_hw_decoding_codecs` | list | Codecs decoded on the GPU |
| `jellyfin_allowed_cidrs` | list | Client networks allowed (LAN + VPN) |
| `jellyfin_store_secrets` | bool | Write a generated admin password to SOPS (production) |
| `jellyfin_sops_file` | path | SOPS file for the password |
| `jellyfin_id_offset` | int | Host id of container uid/gid 0 (unprivileged) |
