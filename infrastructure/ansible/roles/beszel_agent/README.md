# beszel_agent

Beszel agent on bare-metal hosts (every Proxmox node, `make pve-host`), as a sandboxed systemd
service. The hub (Docker VM) connects to it on `beszel_agent_port` with the key from SOPS
(`homelab_secrets.beszel.agent_key`); add the node once in the Beszel UI (Add system: host = node
IP, port 45876). The version matches the hub and is bumped by Renovate; the agent's own
self-update timer of a manual install is removed.

| Variable | Type | Description |
|---|---|---|
| `beszel_agent_version` | str | Release tag (same as the hub) |
| `beszel_agent_dir` | path | Install directory |
| `beszel_agent_user` | str | System user the agent runs as |
| `beszel_agent_port` | int | Port the hub connects to |
| `beszel_agent_key` | str | Hub public key (SOPS) |
| `beszel_agent_arch_map` | dict | ansible_architecture -> release asset arch |

Defaults: `defaults/main.yml`.
