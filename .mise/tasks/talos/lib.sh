# Shared by the talos:* tasks (sourced, not a task: it isn't executable).
# Node configs are $TALOS_DIR/nodes/<role>/<node>.yaml.j2, role controlplane or worker.
: "${CLUSTER:?run via main or staging}" "${TALOS_DIR:?}" "${TALOSCONFIG:?}"

tctl() { talosctl --context "$CLUSTER" "$@"; }

# Every node, control planes first.
all_nodes() {
  local f
  for f in "$TALOS_DIR"/nodes/controlplane/*.yaml.j2 "$TALOS_DIR"/nodes/worker/*.yaml.j2; do
    [[ -f "$f" ]] && basename "$f" .yaml.j2
  done
  return 0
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
