# Shared by db:restore and db:restore-all (sourced, not a task: it isn't executable).
# Each app that has databases to restore keeps a database-restore.yaml next to its
# install.yaml (Flux doesn't apply it: kustomizations list their files explicitly):
#
#   databases:
#     - name: bookboss            # database name; dump is <name>-latest.sql.gz
#       cluster: dbms/postgres-19 # <namespace>/<CNPG cluster> holding it
#       sed: "s/.../.../"         # optional, applied to the dump
#       stop: false               # optional: nothing connects, leave the app running
#   workloads: [deployment/bookboss] # scaled to 0 during the restore
#   kustomization: bookboss       # optional, defaults to the app folder name
#   helmrelease: bookboss         # optional, defaults to the app folder name
: "${KUBERNETES_DIR:?run via main or staging}"

# Every database, as "<name><TAB><database-restore.yaml>" lines.
db_index() {
  local f name
  while IFS= read -r -d '' f; do
    while read -r name; do printf '%s\t%s\n' "$name" "$f"; done < <(yq '.databases[].name' "$f")
  done < <(find "$KUBERNETES_DIR/apps" -name database-restore.yaml -print0 | sort -z)
}

# True when the app's install.yaml is listed in its namespace's kustomization.yaml.
app_enabled() {
  local dir app
  dir="$(dirname "$1")" app="$(basename "$(dirname "$1")")"
  grep -Eq "^[[:space:]]*-[[:space:]]+(\./)?$app/install\.yaml[[:space:]]*$" "$(dirname "$dir")/kustomization.yaml"
}
