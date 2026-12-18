# Homelab Repository Context

Flux reconciles Talos Kubernetes clusters from this repo. Git is the source of truth; Flux reverts manual `kubectl` changes.

## Clusters

Two independent clusters that share no code. Confirm which one a task targets before planning or editing.

- **main**: `clusters/main/`
- **staging**: `clusters/staging/` (Proxmox VMs; a subset of main's namespaces)

Each has `kubernetes/` (what Flux applies), `talos/` and `bootstrap/` inside.

## Layout (per cluster, under `clusters/<cluster>/`)

```text
mise.toml                                        # cluster env; includes .mise/cluster-tasks (staging also its own .mise/tasks)
kubernetes/apps/<namespace>/kustomization.yaml   # lists namespace.yaml + each <app>/install.yaml; pulls in components
kubernetes/apps/<namespace>/<app>/install.yaml   # Flux Kustomization(s) -> app/ (and db/ when the app has a CNPG database)
kubernetes/apps/<namespace>/<app>/app/           # HelmRelease, ExternalSecret, PVCs, etc.
kubernetes/apps/<namespace>/<app>/database-restore.yaml  # db:restore settings (not applied by Flux)
kubernetes/components/                           # Kustomize components (app-template OCIRepository, alerts, kopiur, ...)
talos/                                           # cluster.yaml.j2, controlplane/worker.yaml.j2, nodes/<role>/<node>.yaml.j2
bootstrap/                                       # helmfile.d + resources.yaml.j2
```

The flux-instance `sync.path` is `clusters/<cluster>/kubernetes/apps`; the `flux-system` Kustomization renders it directly (no `apps/kustomization.yaml`, so Flux auto-generates one). Defaults for every child Kustomization and HelmRelease live in the flux-instance HelmRelease `kustomize.patches`, and they replace any `spec.patches` an `install.yaml` sets.

A new app has to be added to its namespace's `kustomization.yaml` `resources:`, or Flux won't deploy it.

## Conventions

- **Charts**: apps use bjw-s `app-template` through `chartRef: {kind: OCIRepository, name: app-template}`. Vendor charts are the exception.
- **Routing**: use app-template's `route:` (Gateway API), not Ingress. Gateways are `envoy-internal` and `envoy-external` in namespace `network`.
- **Hostnames**: real domains are hardcoded. There is no `${SECRET_DOMAIN}` substitution.
- **Secrets**: an `ExternalSecret` reads from the ClusterSecretStore `onepassword-connect` (1Password). No cluster manifests are SOPS-encrypted.
- **mise tasks**: tasks that act on a cluster live in `.mise/cluster-tasks/<group>/` and load only through `[task_config] includes` in `clusters/<cluster>/mise.toml`, so they exist only as `main run <task>` / `staging run <task>`. `.mise/tasks/` holds only tasks that need no cluster (`format:*`, `k8s:fetch-config`). `includes` replaces a config root's default task dirs, so staging lists its own `.mise/tasks` (proxmox:*, cluster hooks) too.
- **Local environment**: mise (`.mise/config.toml`) sets env vars, `PATH` (`bin/`) and tools; there is no direnv. Local secrets live in `.mise/env.sops.json`, a SOPS-encrypted JSON file (the only `.sops.yaml` creation rule) that mise decrypts on load. Edit it with `sops .mise/env.sops.json`. Never print `mise env` output: it shows decrypted secrets.
- **Storage classes**: `ceph-block`, `ceph-filesystem`, `miroir-slow`, `miroir-slow-local`, plus per-app NFS classes.
- **Image tags**: write plain version tags and don't add `@sha256:` digests yourself. Renovate pins digests on many images; leave existing ones in place.
- **Jinja2**: only the `talos/` and `bootstrap/` `.j2` files are templates (minijinja, standard `{{ }}`, variables from the environment). Everything under `apps/` is plain YAML.

## Commands

| Task            | Command                                                    |
| --------------- | ---------------------------------------------------------- |
| Validate        | `<main\|staging> run k8s:kubeconform`                      |
| Force sync      | `<main\|staging> run flux:sync`                            |
| Talos/bootstrap | `<main\|staging> run talos:<task>`, `bootstrap`, `rebuild` |
| kubectl/flux    | pass `--context main` or `--context staging`               |

## Insights

This project uses `.insights/` for research, triage docs, specs, plans, and personal notes
managed by the `insights` CLI.

**At the start of brainstorming, spec writing, or planning work**, use the
`issueboss:insights-research` skill to check for prior context before proceeding. It
finds and reads the relevant documents and returns the findings inline.

Directory layout:

- `.insights/issues/` — triage documents (IB-XX-triage-*.md)
- `.insights/shared/specs/` — specs (IB-XX-spec-*.md)
- `.insights/shared/plans/` — plans (IB-XX-plan-*.md)
- `.insights/shared/research/` — research documents
- `.insights/scotte/` — personal notes
- `.insights/searchable/` — hardlink mirror for grep/search (read-only; strip "searchable/"
  from any path before reporting or editing)

All `.insights/` artifact files must include YAML front-matter.
See `.insights/shared/schema.md` for the full schema and vocabulary.
