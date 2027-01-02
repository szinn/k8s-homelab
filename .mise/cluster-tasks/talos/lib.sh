# Shared by the talos:* tasks (sourced, not a task: it isn't executable).
# Node configs are $TALOS_DIR/nodes/<role>/<node>.yaml.j2, role controlplane or worker.
: "${CLUSTER:?run via main or staging}" "${TALOS_DIR:?}" "${TALOSCONFIG:?}"

tctl() { talosctl --context "$CLUSTER" "$@"; }

# Nodes with a config under nodes/<role>/.
role_nodes() {
  local f
  for f in "$TALOS_DIR/nodes/$1"/*.yaml.j2; do
    [[ -f "$f" ]] && basename "$f" .yaml.j2
  done
  return 0
}
controlplane_nodes() { role_nodes controlplane; }
worker_nodes() { role_nodes worker; }

# Every node, control planes first (apply-cluster and bootstrap rely on this order).
all_nodes() { controlplane_nodes; worker_nodes; }

# Wait until <node> answers the maintenance-mode (--insecure) API, for up to
# <timeout> seconds (or minutes with an "m" suffix, e.g. 15m). An installed node
# rejects --insecure, so success means the reset finished and the node rebooted.
wait_maintenance() {
  local node="$1" timeout="$2" deadline probe=()
  [[ "$timeout" == *m ]] && timeout=$((${timeout%m} * 60))
  deadline=$((SECONDS + timeout))
  # A node that's mid-reboot can blackhole the connection; cap each attempt.
  command -v timeout >/dev/null && probe=(timeout 15)
  echo "$node: waiting up to ${timeout}s for maintenance mode"
  until "${probe[@]}" talosctl -e "$node" -n "$node" get disks --insecure >/dev/null 2>&1; do
    if ((SECONDS >= deadline)); then
      echo "$node: didn't reach maintenance mode in ${timeout}s." >&2
      echo "$node: power-cycle it and pick 'Reset Talos installation' from the boot menu." >&2
      return 1
    fi
    sleep 10
  done
  echo "$node: in maintenance mode"
}

# True if every control plane's etcd member answers, is a voting member, agrees on
# the leader and reports no errors. `etcd status` rows have 14 fields, plus any errors.
etcd_healthy() {
  local nodes out
  nodes="$(controlplane_nodes | paste -sd, -)"
  out="$(tctl -n "$nodes" etcd status 2>/dev/null)" || return 1
  awk -v want="$(controlplane_nodes | wc -l)" '
    NR == 1 { next }
    NF != 14 || $12 != "false" || $8 ~ /^0+$/ || (leader != "" && $8 != leader) { bad = 1 }
    { leader = $8; n++ }
    END { exit (bad || n != want) }' <<<"$out"
}

boot_id() { tctl -n "$1" read /proc/sys/kernel/random/boot_id 2>/dev/null; }

# Wait up to <timeout> seconds for etcd to stay healthy for 30s: Talos restarts
# etcd shortly after a config is applied, so one good answer may be the old process.
# With <old boot id>, the node must have rebooted first.
wait_etcd() {
  local node="$1" timeout="$2" old_boot="${3:-}" deadline ok=0 boot
  deadline=$((SECONDS + timeout))
  echo "$node: waiting up to ${timeout}s for etcd to be healthy on every control plane"
  while ((ok < 6)); do
    if ((SECONDS >= deadline)); then
      echo "$node: etcd isn't healthy after ${timeout}s; check: talosctl --context $CLUSTER -n $(controlplane_nodes | paste -sd, -) etcd status" >&2
      return 1
    fi
    sleep 5
    if [[ -n "$old_boot" ]]; then
      boot="$(boot_id "$node")" || boot=""
      [[ -z "$boot" || "$boot" == "$old_boot" ]] && continue
      old_boot=""
    fi
    if etcd_healthy; then ok=$((ok + 1)); else ok=0; fi
  done
  echo "$node: etcd healthy"
}

first_controlplane() {
  local f
  for f in "$TALOS_DIR"/nodes/controlplane/*.yaml.j2; do
    [[ -f "$f" ]] && { basename "$f" .yaml.j2; return 0; }
  done
  echo "no control-plane nodes in $TALOS_DIR/nodes/controlplane" >&2
  return 1
}

node_role() {
  local r
  for r in controlplane worker; do
    [[ -f "$TALOS_DIR/nodes/$r/$1.yaml.j2" ]] && { echo "$r"; return 0; }
  done
  echo "no $TALOS_DIR/nodes/{controlplane,worker}/$1.yaml.j2" >&2
  return 1
}

template() { minijinja-cli "$1" | op inject; }

# template, for machine configs. 1Password holds PEM values base64-encoded, which
# the v1alpha1 document wants; every other document (those with a kind) wants raw
# PEM, so decode them there. LS0tLS1CRUdJTi is "-----BEGIN" in base64.
template_config() {
  template "$1" | yq '(select(.kind != null) | .. | select(tag == "!!str") |
    select(test("^LS0tLS1CRUdJTi"))) |= @base64d'
}

# cluster.yaml.j2, patched with the role's file and then the node's file. Each goes
# through minijinja (env as ENV.*) and `op inject` (op:// secrets). The node file
# pins the installer image by the schematic ID the image factory derives from
# schematic.yaml.
render_config() {
  local node="$1" role
  role="$(node_role "$node")"
  SCHEMATIC="$(template "$TALOS_DIR/schematic.yaml" |
    curl -fsS -X POST --data-binary @- https://factory.talos.dev/schematics | jq -r .id)"
  export SCHEMATIC
  talosctl machineconfig patch <(template_config "$TALOS_DIR/cluster.yaml.j2") \
    -p @<(template_config "$TALOS_DIR/$role.yaml.j2") \
    -p @<(template_config "$TALOS_DIR/nodes/$role/$node.yaml.j2")
}

# --- Worker storage disks (talos:wipe-disks, talos:verify-disks) ---
# Disks are identified by by-id path, never by kernel name (nvme names swap
# between boots): Ceph by the node's device in the Rook HelmRelease, Miroir by the
# startsWith() prefix of the node's RawVolumeConfig miroir-slow selector.

# talosctl against one node directly; $2 is "--insecure" (maintenance mode) or "".
tnode() {
  local node="$1" api="$2"
  shift 2
  if [[ -n "$api" ]]; then
    talosctl -e "$node" -n "$node" "$@" --insecure
  else
    tctl -e "$node" -n "$node" "$@"
  fi
}

# Prints "--insecure" if <node> is in maintenance mode, "" if it runs Talos.
node_api() {
  if talosctl -e "$1" -n "$1" get disks --insecure >/dev/null 2>&1; then
    echo "--insecure"
  elif tctl -e "$1" -n "$1" get systemdisk >/dev/null 2>&1; then
    echo ""
  else
    echo "$1: not reachable (neither maintenance mode nor installed)" >&2
    return 1
  fi
}

# "ceph <by-id path>" and/or "miroir <by-id prefix>" lines for <node>.
storage_disks() {
  local node="$1" hr="${KUBERNETES_DIR:?}/apps/rook-ceph/rook-ceph/cluster/helmrelease.yaml"
  local nf="$TALOS_DIR/nodes/worker/$1.yaml.j2" ceph match re
  re='^disk\.symlinks\.exists\(s, s\.startsWith\("(/dev/disk/by-id/[^"]+)"\)\)$'
  if [[ -f "$hr" ]]; then
    ceph="$(NODE="$node" yq '.spec.values.cephClusterSpec.storage.nodes[] | select(.name == env(NODE)) | .devices[].name' "$hr")"
    if [[ "$ceph" == *$'\n'* ]]; then
      echo "$node: more than one Ceph device in $hr" >&2
      return 1
    fi
    [[ -n "$ceph" ]] && echo "ceph $ceph"
  fi
  if [[ -f "$nf" ]]; then
    match="$(yq 'select(.kind == "RawVolumeConfig" and .name == "miroir-slow") | .provisioning.diskSelector.match' "$nf")"
    if [[ -n "$match" ]]; then
      [[ "$match" =~ $re ]] || {
        echo "$node: can't read a by-id prefix from the miroir-slow selector: $match" >&2
        return 1
      }
      echo "miroir ${BASH_REMATCH[1]}"
    fi
  fi
  return 0
}

# Device path (/dev/...) of the one disk with a by-id symlink equal to (ceph) or
# starting with (miroir) <path>. Refuses the system disk.
resolve_disk() {
  local node="$1" api="$2" role="$3" path="$4" devs sys
  devs="$(tnode "$node" "$api" get disks -o json | jq -rs --arg p "$path" --arg m "$role" '
    [.[] | select(any(.spec.symlinks[]?; if $m == "ceph" then . == $p else startswith($p) end))
      | .spec.dev_path] | unique | .[]')" || return 1
  if [[ -z "$devs" || "$devs" == *$'\n'* ]]; then
    echo "$node: $role disk $path matches ${devs:-no disk}${devs:+ (more than one)}" | tr '\n' ' ' >&2
    echo >&2
    return 1
  fi
  sys="$(tnode "$node" "$api" get systemdisk -o json 2>/dev/null | jq -r '.spec.devPath // empty')"
  if [[ "$devs" == "$sys" ]] || disk_state "$node" "$api" "$devs" | grep -qE '\[(META|STATE)\]'; then
    echo "$node: $role disk $path resolves to the system disk $devs; refusing" >&2
    return 1
  fi
  echo "$devs"
}

# What's on <dev>: its own content and each child partition, space-separated
# ("bluestore", "nvme0n1p1:lvm2-pv[r-miroir-slow]"). Empty means blank.
disk_state() {
  local node="$1" api="$2" id="${3#/dev/}"
  tnode "$node" "$api" get discoveredvolumes -o json | jq -rs --arg id "$id" '
    [(.[] | select(.metadata.id == $id and (.spec.name // "") != "") | .spec.name),
     (.[] | select(.spec.parent == $id)
       | "\(.metadata.id):\(.spec.name // "")[\(.spec.partition_label // "")]")] | join(" ")'
}

# Nodes to work on: the one given (must be a worker) or every worker.
target_workers() {
  if [[ -n "${1:-}" ]]; then
    [[ "$(node_role "$1")" == "worker" ]] || { echo "$1 isn't a worker node" >&2; return 1; }
    echo "$1"
  else
    worker_nodes
  fi
}
