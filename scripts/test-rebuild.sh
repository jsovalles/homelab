#!/usr/bin/env bash
# Rebuild test in an isolated scratch environment:
#   tofu workspace "test" (VMIDs 91xx, test IPs)  +  ansible inventory/test.yml
# 1. create the guests in scope  2. run their playbooks  3. run them again → must report
# changed=0  4. destroy (unless KEEP=1)
#
# SCOPE (default: auto)
#   auto     pick from the files changed in git (docs-only → nothing to test)
#   all      everything (big changes, before a PR)
#   docker | haos | lxc | gotify | pbs | samba | jellyfin | arr | hermes | host   only that part
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

# ---------------------------------------------------------------- scope
scope_from_git() {
  if ! git rev-parse --verify -q HEAD >/dev/null; then echo all; return; fi
  scope_from_files "$( { git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u)"
}

# Map changed paths to test parts (one path per line)
scope_from_files() {
  local files="$1" f
  [[ -z "$files" ]] && { echo none; return; }
  local -A s=()
  while IFS= read -r f; do
    case "$f" in
      *.md|docs/*|LICENSE|.gitignore|renovate.json5|.github/*) ;;            # no runtime effect
      .agents/*|skills-lock.json) ;;                                           # agent skills
      .pre-commit-config.yaml|.checkov.yaml|.gitleaks.toml|.gitleaksignore|\
      .editorconfig|.gitattributes|.sops.yaml|\
      infrastructure/terraform/.tflint.hcl|infrastructure/ansible/.ansible-lint|\
      infrastructure/terraform/tests/*|\
      infrastructure/ansible/inventory/secrets.example.yaml|\
      scripts/bootstrap.sh|scripts/age-add-recipient.sh|scripts/check-*.sh|\
      scripts/gitleaks-all.sh) ;; # tooling (make lint / CI)
      docker/*|infrastructure/ansible/files/*|\
      infrastructure/ansible/inventory/group_vars/docker_hosts/*|infrastructure/ansible/inventory/group_vars/docker_test.yml|\
      infrastructure/ansible/playbooks/04-*|infrastructure/ansible/playbooks/9[0-9]-*|\
      infrastructure/ansible/roles/docker/*|infrastructure/ansible/roles/traefik/*|\
      infrastructure/ansible/roles/homelab_stack/*)                          s[docker]=1 ;;
      infrastructure/ansible/roles/host_firewall/*)                          s[docker]=1; s[samba]=1; s[jellyfin]=1; s[arr]=1 ;;
      # routes (Docker VM) and the Hermes/media firewalls come from the catalog
      infrastructure/ansible/inventory/group_vars/all/services.yml)        s[docker]=1; s[hermes]=1; s[jellyfin]=1; s[arr]=1 ;;
      infrastructure/ansible/roles/ssh_access/*|infrastructure/ansible/roles/console_access/*) s[docker]=1; s[hermes]=1 ;;
      infrastructure/ansible/roles/base/*)                                   s[docker]=1; s[lxc]=1; s[hermes]=1 ;;
      infrastructure/ansible/roles/gotify/*)                                 s[gotify]=1 ;;
      infrastructure/ansible/roles/pbs/*)                                    s[pbs]=1 ;;
      infrastructure/ansible/roles/samba/*|infrastructure/ansible/inventory/group_vars/samba_test.yml) s[samba]=1 ;;
      infrastructure/ansible/roles/jellyfin/*|infrastructure/ansible/inventory/group_vars/jellyfin_test.yml) s[jellyfin]=1 ;;
      infrastructure/ansible/roles/arr/*|infrastructure/ansible/inventory/group_vars/arr_test.yml) s[arr]=1 ;;
      infrastructure/ansible/roles/nas_storage/*)                            s[host]=1 ;;
      infrastructure/ansible/roles/hermes/*|infrastructure/ansible/playbooks/05-*|\
      infrastructure/ansible/inventory/group_vars/hermes_hosts/*|\
      infrastructure/ansible/inventory/group_vars/hermes_test.yml)          s[hermes]=1 ;;
      infrastructure/ansible/playbooks/03-*|\
      infrastructure/ansible/inventory/group_vars/lxc_apps.yml|\
      infrastructure/ansible/roles/lxc_mounts/*|infrastructure/ansible/inventory/group_vars/pbs_test.yml|\
      infrastructure/terraform/keys/*)                                       s[lxc]=1 ;; # template index key
      infrastructure/ansible/roles/auto_updates/*)                           s[docker]=1; s[lxc]=1; s[hermes]=1 ;;
      infrastructure/ansible/roles/haos_check/*|infrastructure/ansible/playbooks/02-*|\
      infrastructure/ansible/inventory/group_vars/homeassistant.yml)         s[haos]=1 ;;
      infrastructure/ansible/roles/pve_host/*|infrastructure/ansible/playbooks/01-*|\
      infrastructure/ansible/inventory/group_vars/proxmox.yml|\
      infrastructure/ansible/roles/beszel_agent/*|infrastructure/ansible/roles/pve_cluster/*|infrastructure/ansible/playbooks/06-*|\
      infrastructure/ansible/inventory/host_vars/pve-*)                      s[host]=1 ;; # node files only
      *)                                                                     echo all; return ;;
    esac
  done <<<"$files"
  # lxc covers the gotify, pbs, samba, jellyfin and arr containers
  if [[ -n "${s[lxc]:-}" ]]; then unset 's[gotify]' 's[pbs]' 's[samba]' 's[jellyfin]' 's[arr]'; fi
  [[ ${#s[@]} -eq 0 ]] && { echo none; return; }
  echo "${!s[@]}"
}

# `test-rebuild.sh --scope-for <files…>` prints the scope only (used to test the mapping)
if [[ "${1:-}" == --scope-for ]]; then shift; scope_from_files "$(printf '%s\n' "$@")"; exit 0; fi

SCOPE="${SCOPE:-auto}"
[[ "$SCOPE" == auto ]] && SCOPE="$(scope_from_git)"
[[ " $SCOPE " == *" all "* ]] && SCOPE=all
if [[ "$SCOPE" == none ]]; then
  log "Only documentation changed – nothing to test (use SCOPE=all to force)"
  exit 0
fi
log "Test scope: $SCOPE"

targets=()      # -target=… for OpenTofu (empty = everything)
playbooks=()    # "playbook[|--limit host]"
for part in $SCOPE; do
  case "$part" in
    all)     targets=(); playbooks=("site.yml"); break ;;
    docker)  targets+=('-target=module.cloud_vm["docker"]');     playbooks+=("04-docker-host.yml") ;;
    haos)    targets+=('-target=module.appliance_vm["haos"]');   playbooks+=("02-haos.yml") ;;
    lxc)     targets+=('-target=module.lxc');                    playbooks+=("03-lxc-apps.yml") ;;
    gotify)  targets+=('-target=module.lxc["test-gotify"]');     playbooks+=("03-lxc-apps.yml|test-gotify") ;;
    pbs)     targets+=('-target=module.lxc["test-pbs"]');        playbooks+=("03-lxc-apps.yml|test-pbs") ;;
    samba)   targets+=('-target=module.lxc["test-samba"]');      playbooks+=("03-lxc-apps.yml|test-samba") ;;
    jellyfin) targets+=('-target=module.lxc["test-jellyfin"]');  playbooks+=("03-lxc-apps.yml|test-jellyfin") ;;
    arr)     targets+=('-target=module.lxc["test-arr"]');        playbooks+=("03-lxc-apps.yml|test-arr") ;;
    hermes)  targets+=('-target=module.cloud_vm["test-hermes"]'); playbooks+=("05-hermes.yml") ;;
    host)    playbooks+=("01-pve-host.yml") ;;
    *) echo "unknown SCOPE part: $part" >&2; exit 2 ;;
  esac
done
needs_guests=true
[[ "$SCOPE" == host ]] && needs_guests=false

# ---------------------------------------------------------------- helpers
forget_host_keys() {
  # Test VMs get new host keys on every rebuild: drop the old known_hosts entries
  local ip
  for ip in $(./scripts/tofu.sh test console -lock=false -state=/nonexistent/none.tfstate <<<'nonsensitive(jsonencode([for k, v in var.cloud_vms : var.guest_network[k].ip]))' \
              | python3 -c 'import json,sys; print(" ".join(json.loads(json.loads(sys.stdin.read().strip().splitlines()[-1]))))'); do
    ssh-keygen -R "$ip" >/dev/null 2>&1 || true
  done
}

cleanup() {
  local rc=$?
  if [ "${KEEP:-0}" != "1" ]; then
    forget_host_keys || true
    log "Destroying test environment"
    if ! make --no-print-directory tf-destroy ENV=test TF_ARGS=-auto-approve; then
      log "WARNING: teardown failed – test guests may still be running. Retry: make tf-destroy ENV=test"
      [ "$rc" -eq 0 ] && rc=1
    fi
    destroy_test_datasets || true
  else
    log "KEEP=1 – leaving test guests running"
  fi
  exit "$rc"
}

# ZFS datasets bind-mounted into test LXCs (envs/test.tfvars `mounts`) outlive the containers:
# remove them so the next test starts empty. Only datasets named <pool>/test-* are touched.
destroy_test_datasets() {
  local inv=infrastructure/ansible/inventory/test.yml list
  [[ -f "$inv" ]] || return 0 # no inventory yet (fresh clone): nothing was created from it
  list="$(python3 - "$inv" <<'PY'

import json, sys
inv = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
nodes = inv["all"]["vars"]["node_ips"]
for group in inv["all"]["children"].values():
    for host in group.get("hosts", {}).values():
        for m in host.get("lxc_mounts", []) or []:
            ds = m["dataset"]
            if "/" in ds and ds.split("/", 1)[1].startswith("test-"):
                print(nodes[host["proxmox_node"]], "dataset", ds)
        if host.get("lxc_mounts"):
            # pre-start check script of the test container (role lxc_mounts)
            print(nodes[host["proxmox_node"]], "hook", int(host["proxmox_vmid"]))
PY
)" || { log "WARNING: could not read test datasets from $inv – check <pool>/test-* by hand"; return 0; }
  sort -u <<<"$list" | while read -r ip kind name; do
    [[ -n "$name" ]] || continue
    if [[ "$kind" == hook ]]; then
      ssh -n -o BatchMode=yes "root@$ip" "rm -f /usr/local/sbin/lxc-mounts-check-$((name))" || true
      continue
    fi
    log "Removing test dataset $name on $ip"
    ssh -n -o BatchMode=yes "root@$ip" "zfs list -H $(printf %q "$name") >/dev/null 2>&1 && zfs destroy -r $(printf %q "$name")" || true
  done
}

# $1: extra ansible-playbook arguments
run_playbooks() {
  local entry pb limit
  for entry in "${playbooks[@]}"; do
    pb="${entry%%|*}"; limit=""
    [[ "$entry" == *"|"* ]] && limit="--limit ${entry#*|}"
    make --no-print-directory -s ENV=test ARGS="$limit ${1:-}" ansible-run PLAYBOOK="playbooks/$pb"
  done
}

# ---------------------------------------------------------------- run
make --no-print-directory tf-init
log "Removing any leftover test environment"
make --no-print-directory tf-destroy ENV=test TF_ARGS=-auto-approve
destroy_test_datasets
forget_host_keys
trap cleanup EXIT

if $needs_guests; then
  log "Creating test guests${targets[*]:+ (${targets[*]})}"
  # One retry: Proxmox's API proxy recycles workers and can drop a long download-url request (EOF).
  # Re-planning is safe – everything already created stays in state.
  tf_targets="$(printf "'%s' " "${targets[@]}")"   # keep the quotes in module.x["key"] through make
  [[ ${#targets[@]} -eq 0 ]] && tf_targets=""
  if ! { make --no-print-directory tf-plan ENV=test TF_ARGS="$tf_targets" && make --no-print-directory tf-apply ENV=test; }; then
    log "Apply failed – retrying once (transient Proxmox API/download errors)"
    make --no-print-directory tf-plan ENV=test TF_ARGS="$tf_targets"
    make --no-print-directory tf-apply ENV=test
  fi
fi

log "First run"
run_playbooks

log "Second run – checking idempotency"
# Stream the run and keep a copy for the recap check. Not `tee /dev/stderr`: when stderr is a
# file (make test > log 2>&1), tee reopens and truncates it, losing everything logged before.
second_run_log="$(mktemp)"
# nas_storage only runs in check mode in tests (production storage): the first run validates it,
# and its simulated changes would repeat here
run_playbooks --skip-tags=nas_storage 2>&1 | tee "$second_run_log"
out="$(<"$second_run_log")"
rm -f -- "$second_run_log"
recap="$(sed -n '/PLAY RECAP/,$p' <<<"$out")"
if grep -E 'changed=[1-9]|failed=[1-9]|unreachable=[1-9]' <<<"$recap"; then
  log "FAIL: second run was not idempotent / had failures"
  exit 1
fi
log "PASS: scope '$SCOPE' rebuilds and is idempotent"
