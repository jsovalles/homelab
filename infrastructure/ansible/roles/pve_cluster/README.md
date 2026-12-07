# pve_cluster

Creates the Proxmox cluster on the founder node (the OpenTofu API node by default) and joins every
other node of the `proxmox` group, one at a time (`make pve-cluster`, playbook `06-pve-cluster.yml`).

- The founder keeps running its guests; a **joining node must be empty** (checked).
- Joining uses SSH as root to the founder: only the joining node's key is authorised there, and the
  founder's host key is read through Ansible.
- Votes per node (`pve_cluster_votes` in `host_vars/<node>.yml`) are set when a node creates or
  joins. With two nodes and no QDevice, pve-01 has 2 votes so it stays quorate on its own.
- Membership is checked against the founder's member list: a node with a corosync.conf that is
  not a member (failed join, removed node, another cluster with the same name) stops the run.
- Joins run with `serial: 1`: each node is quorate before the next one joins.

**Votes** are only set when a node creates or joins; the role warns when `pve_cluster_votes`
differs. To change them: edit `/etc/pve/corosync.conf` on any node (the node's `quorum_votes` and
`totem.config_version` + 1). Rules: back to 1 for pve-01 when the QDevice is added, **and** when a
third node joins (with 2+1+1 the two other nodes together would not be quorate).

| Variable | Type | Description |
|---|---|---|
| `pve_cluster_name` | str | Cluster name (permanent) |
| `pve_cluster_founder` | str | Node that creates the cluster (default: the API node) |
| `pve_cluster_link0` | str | Corosync link0 address of this node |
| `pve_cluster_votes` | int | Quorum votes of this node (set when it creates or joins) |
| `pve_cluster_step` | str | Step run by this play (06-pve-cluster.yml) |

Defaults: `defaults/main.yml`.
