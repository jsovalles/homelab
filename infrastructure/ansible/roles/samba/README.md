# samba

Samba file server in an LXC (`make lxc-apps`, VMID 106 on pve-02):

- shares on bind-mounted ZFS datasets (`terraform.tfvars` → `mounts`, role `lxc_mounts`);
  `private` and `family` live under the encrypted `main/secure` (role `nas_storage`), `media` and
  `scratch` on `misc`. A share path that is not a mount point stops the run;
- SMB3 only, signing required, encryption when the client supports it, no guest access,
  no NetBIOS; clients only from the LAN and the WireGuard network (`hosts allow` + the
  container firewall from `host_firewall`);
- accounts without shell or home; passwords from SOPS (`samba_passwords.<user>`), generated
  there on the first run (`sops -d --extract '["samba_passwords"]["<user>"]' …` to read one);
- Windows sees the server in *Network* (wsdd2) and resolves `\\samba` by name (LLMNR);
  `private`/`family` show the sanoid snapshots as *Previous Versions*.

The test container (`samba_test` group) keeps its generated password for the run only.

| Variable | Type | Description |
|---|---|---|
| `samba_users` | list | Accounts: name, uid (owns the datasets) |
| `samba_shares` | list | Shares: name, path, users, snapshots, comment |
| `samba_allowed_cidrs` | list | Client networks allowed (LAN + VPN) |
| `samba_store_secrets` | bool | Write generated passwords to SOPS (production) |
| `samba_sops_file` | path | SOPS file for the passwords |
