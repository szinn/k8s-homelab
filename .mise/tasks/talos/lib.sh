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
  talosctl machineconfig patch <(template "$TALOS_DIR/cluster.yaml.j2") \
    -p @<(template "$TALOS_DIR/$role.yaml.j2") \
    -p @<(template "$TALOS_DIR/nodes/$role/$node.yaml.j2")
}
