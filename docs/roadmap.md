# Roadmap – from one node to an HA cluster

Target: several Proxmox nodes (mini PCs) + Raspberry Pis, highly-available services and
Kubernetes-style scaling, along the lines of
[Talos Linux on Proxmox with Terraform](https://www.jonashietala.se/blog/2026/05/22/talos_linux_on_proxmox_with_terraform/).

## What provides what

| Goal | Mechanism |
|---|---|
| HA for VMs that must stay VMs (HAOS) | Proxmox cluster (≥3 votes) + Proxmox HA + replicated/shared storage |
| HA for services | Kubernetes (Talos): pods are rescheduled on healthy nodes |
| Autoscaling | Kubernetes HPA for workloads; node count = a list in tfvars (`tofu apply`) |
| Desired state for apps | GitOps (ArgoCD/Flux) watching `gitops/` |
| Secrets everywhere | SOPS + age (Ansible, OpenTofu today; KSOPS / Flux SOPS in Kubernetes) |

## Stage A – single node (now)

- [x] OpenTofu creates all guests; Ansible configures them; SOPS secrets; `make test`
- [x] Multi-node-ready structure: `nodes` map, per-node image downloads, guest maps, modules
- [x] Ground-zero rebuild of all guests from the repo (Debian 13, IDs 100–103); adoption path kept for future nodes (`adopt_existing_guests`)
- [x] DHCP pool `.100–.150` documented; static ranges outside it (`docs/network.md`)
- [ ] AdGuard: encryption (DoH 8053 / DoT 853) is enabled without a certificate – disable it or
      reuse the Traefik wildcard certificate (existing production issue, logged at every start).
      Waits for the own domain (DuckDNS is not reliable enough for certificates)
- [x] OpenTofu verifies the Proxmox API certificate against the cluster CA (`insecure = false`)
- [ ] Proxmox API certificate via ACME once the own domain exists (replaces the cluster-CA trust)
- [ ] Traefik verifies the self-signed HTTPS backends (Proxmox nodes, PBS, router) instead of
      `insecure_tls`: a `serversTransport` per backend with its certificate/CA as `rootCAs`
      (cluster CA for the nodes, PBS `proxy.pem`) – today a LAN impersonator could capture logins
- [ ] Off-host backups: PBS on the NAS (pve-02, `docs/nas.md`) – encrypted, 7/4/6 retention;
      switch `backup_job.storage` to `pbs` after the rollout. Real redundancy once `main` is the
      WD Red mirror (`zpool attach` when the second disk arrives)
- [x] Media stack on the NAS (`docs/nas.md`): Jellyfin (Quick Sync) + Sonarr/Radarr/Prowlarr/
      qBittorrent on `misc/media`
- [ ] Media stack follow-ups: downloads through a VPN (qBittorrent bound to a WireGuard
      interface in the `arr` container, kill switch in its firewall), Bazarr and Jellyseerr
- [ ] 3-2-1 for the NAS data:
      - `cold`: nightly job imports the pool, `zfs send` of `main`'s important datasets, exports
        it and spins the disk down. Exported is **not** offline: root on the NAS (or malware with
        it) can re-import and overwrite it – it protects against disk failure and mistakes, not
        ransomware
      - `misc`: spin down when idle
      - off-site to Backblaze B2, encrypted before upload: PBS sync to an S3 datastore (check
        the PBS S3 support status first) and restic for the shares. The ransomware-proof copy:
        B2 object lock (immutable for N days) with a key that cannot delete – the NAS must not
        be able to destroy it
      - optional ZFS native encryption for private shares (decide: key file at boot or passphrase)
- [x] Image updates: every image pinned to version@digest, Renovate PRs (Watchtower removed)
- [x] Service catalog (`group_vars/all/services.yml`): Traefik routes + firewall ports for any
      host and every Proxmox node; MySpeed moved into the Docker stack (LXC removed)
- [x] Bootstrap: `make bootstrap` calls `sudo`, which a fresh Proxmox host doesn't have (root
      login) – only use `sudo` when not already root
- [x] Bootstrap: `apt-get update` fails with `401 Unauthorized` on a fresh Proxmox host
      (enterprise repos enabled, no subscription). Phase 1 (`pve_host/tasks/apt.yml`) fixes the
      sources, but it runs after bootstrap – switch to the no-subscription repos inside
      `scripts/bootstrap.sh` when it detects Proxmox
- [x] Phase ordering: `make pve-host` renders the inventory via `tofu console`, which needs
      `tofu init` (Phase 2) first – run init in bootstrap or auto-init in `scripts/inventory.sh`
- [x] Hostname mismatch: the repo assumed `pve1`, the host was installed as `pve-01`; plan failed
      with "hostname lookup 'pve1' failed". Add a Phase 1 preflight check that
      `ansible_hostname` is a key in `nodes` (terraform.tfvars) before Phase 2
- [x] Stale state: the committed state described guests on the old host; a ground-zero rebuild
      on a new host needed manual `tofu state rm`. Document/script a "fresh host" state reset
      (keep `random_password.*`)
- [x] Storage mismatch: tfvars assumed `local-lvm`, the host has `local-zfs`; apply failed at
      VM creation. Preflight-check that `nodes.*.vm_datastore` exists (`pvesm status`) in Phase 1,
      or make the `vm_datastore` default `local-zfs` to match the ZFS-only policy

## Stage B – Proxmox cluster (nodes 2 and 3)

Prerequisites per new node:
- Install with **ZFS** (`rpool`) → enables storage replication + HA without Ceph.
  pve-01 is already ZFS (`local-zfs`).
- Same Proxmox major version, unique hostname, static IP from `.4 – .9`.

Done ahead of node 2 (multi-node audit):
- [x] API user/token managed on `api_node` only (a fresh, unjoined node would otherwise overwrite
      the token in SOPS)
- [x] HA services: stopped on a single node, enabled again once the node is clustered
- [x] Per-node host settings in `inventory/host_vars/<node>.yml` (ZFS ARC, bridge NIC)

Work:
- [x] pve-02 (NAS, Ugreen DXP4800 Pro, `.6`) installed with ZFS, `make pve-host`
- [x] Ansible role `pve_cluster` (`make pve-cluster`): cluster `homelab` created on pve-01,
      pve-02 joined; pve-01 has 2 votes until the QDevice exists
- [ ] Add node to `nodes` in `terraform.tfvars` with `vm_datastore = "local-zfs"` (the default is
      `local-lvm`; replication/HA need the same ZFS storage on every node) + `host_vars/<node>.yml`
- [ ] QDevice on a Raspberry Pi 3B+ (`.10`), then pve-01 back to 1 vote (today pve-01 alone
      stays quorate, pve-02 alone does not)
- [ ] Before HA rules: decide who owns guest placement. A failover changes `node_name`, which
      OpenTofu would migrate back or replace (ignore it for HA guests, or `migrate = true`); the
      inventory's `proxmox_node` (haos_check, `pct exec`) goes stale the same way
- [ ] Controller on pve-01 only: keep the age key off-host, ideally a second machine that can
      run `make`; move `make test` guests to the node with free RAM
- [ ] ZFS storage replication jobs + Proxmox HA rules for HAOS and the Docker VM
      (OpenTofu `proxmox_virtual_environment_haresource`, replication via Ansible/API)
- [ ] Tested runbook for reinstalling pve-01 (the founder) while pve-02 keeps running: restore
  quorum on pve-02, rejoin pve-01 to the surviving cluster with its 2 votes, archive the lost
  guests' configs, reset only pve-01's resources in the OpenTofu state
- [ ] Optional later: Ceph (≥3 nodes, ideally 10 GbE dedicated network)

Raspberry Pis are **not** Proxmox nodes (no official ARM support): they become the QDevice
and/or bare-metal Talos workers in Stage C.

## Stage C – Kubernetes (Talos)

Layout (separate OpenTofu root so cluster state is isolated from guest state):

```
infrastructure/
├── terraform/            # Proxmox guests (this)
├── terraform-talos/      # Talos VMs (reuse modules/…), siderolabs/talos provider, bootstrap
└── ansible/
gitops/                   # ArgoCD/Flux apps – replaces docker/ service by service
```

- [ ] Talos image from the image factory (`qemu-guest-agent`, `iscsi-tools`, `util-linux-tools`)
- [ ] 3 control-plane VMs spread over the Proxmox nodes (`.20+`), VIP `.40`
- [ ] Raspberry Pis join as workers (bare metal, `.11+`)
- [ ] Cilium (kube-proxy replacement, L2 announcements, Gateway API), LB pool `.41 – .59`
- [ ] Storage: Longhorn (replicated across nodes) or NFS/democratic-csi
- [ ] ArgoCD + SOPS (age key) for secrets
- [ ] Migrate `docker/` services one at a time: AdGuard+Unbound, Traefik → Gateway API,
      tinyauth, homepage, dozzle, beszel, wg-easy, MySpeed; Gotify (LXC) too
- [ ] Retire the Docker VM when empty. HAOS stays a VM (Proxmox HA).

## Stage D – scaling & polish

- [ ] HPA / resource requests for workloads
- [ ] Node pools as tfvars lists (add a worker = one line + `tofu apply`); consider Omni
- [ ] Monitoring (Prometheus/Grafana or Beszel), alerting to Gotify
- [ ] Remote OpenTofu state (S3/MinIO) once more than one operator/CI applies changes
- [ ] CI: `make test` on a self-hosted runner for every PR
