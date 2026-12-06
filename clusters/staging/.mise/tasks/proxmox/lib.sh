# Shared by the proxmox:* tasks (sourced, not a task: it isn't executable).
# PROXMOX_VMS is "<n>,<mac>,<ip> ...", VM id = PROXMOX_VMID_PREFIX<n>.
: "${PROXMOX_HOST:?run via staging}" "${PROXMOX_VMID_PREFIX:?}" "${PROXMOX_VMS:?}"

vm_ns=() vm_macs=() vm_ips=()
for vm in $PROXMOX_VMS; do
  IFS=, read -r n mac ip <<<"$vm"
  vm_ns+=("$n") vm_macs+=("$mac") vm_ips+=("$ip")
done

pve() { ssh -T "$PROXMOX_HOST" "$@"; }
vmid() { echo "${PROXMOX_VMID_PREFIX}$1"; }
# running, stopped, ... or "missing" when the VM doesn't exist
vm_state() { pve qm status "$1" 2>/dev/null | awk '{print $2}' | grep . || echo missing; }
talos_up() { nc -z -w 2 "$1" 50000 >/dev/null 2>&1; }
