# pbs

Proxmox Backup Server in an LXC (`make lxc-apps`, VMID 105 on pve-02):

- installs `proxmox-backup-server` from the no-subscription repository (signing key copied from the
  Proxmox node), datastore `main` on the `main/pbs` bind mount (`lxc_mounts`), daily garbage
  collection and a weekly verify job; a rebuilt container re-uses the existing datastore;
- user `pve@pbs` with token `homelab`, both with `DatastorePowerUser` (backup + prune for the retention) on the datastore only; the token
  secret goes to SOPS (`pbs_token_secret`) – a token without its secret in SOPS is recreated;
- registers the datastore as cluster storage `pbs` on the API node (`pvesm`), with the
  certificate fingerprint and a **client-side encryption key** generated once into SOPS
  (`pbs_encryption_key`). Without that key the backups cannot be read: SOPS + age key are the backup
  of the key.

The backup job switches to it in `terraform.tfvars` (`backup_job.storage = "pbs"`, then
`make tf-apply`). Web UI: `https://pbs.<domain>` (no plain-HTTP `home.arpa` route), login `root@pam` with the
container's password (`make tf-output ARGS='-json guest_passwords'`). The test container
(`pbs_test` group) neither writes secrets nor registers storage.

| Variable | Type | Description |
|---|---|---|
| `pbs_datastore` | str | Datastore name |
| `pbs_datastore_path` | path | Datastore path (bind mount from the main pool) |
| `pbs_gc_schedule` | str | Garbage collection schedule |
| `pbs_verify_schedule` | str | Verify job schedule |
| `pbs_verify_outdated_after` | int | Days after which a verified backup is checked again |
| `pbs_user` | str | PBS user Proxmox VE backs up as |
| `pbs_token` | str | API token name of that user |
| `pbs_store_secrets` | bool | Write the token secret and encryption key to SOPS (production) |
| `pbs_allow_new_key` | bool | Allow a new encryption key although the datastore holds backups |
| `pbs_register_storage` | bool | Register PBS as storage in the Proxmox cluster |
| `pbs_storage_id` | str | Storage ID in Proxmox VE |
| `pbs_sops_file` | path | SOPS file for the secrets |
| `pbs_remove_subscription_nag` | bool | Hide the subscription dialog (apt hook re-applies) |

Defaults: `defaults/main.yml`.
