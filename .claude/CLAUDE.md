# Homelab Repository Context

Flux reconciles Talos Kubernetes clusters from this repo. Git is the source of truth; Flux reverts manual `kubectl` changes.

## Clusters

Two independent clusters that share no code. Confirm which one a task targets before planning or editing.

- **main**: `clusters/main/`
- **staging**: `clusters/staging/` (Proxmox VMs; a subset of main's namespaces)

## Layout (per cluster, under `clusters/<cluster>/`)

```text
mise.toml                                        # cluster env; includes .mise/cluster-tasks (staging also its own .mise/tasks)
kubernetes/apps/<namespace>/kustomization.yaml   # lists namespace.yaml + each <app>/install.yaml; pulls in components
kubernetes/apps/<namespace>/<app>/install.yaml   # Flux Kustomization(s) -> app/ (and db/ when the app has a CNPG database)
kubernetes/apps/<namespace>/<app>/app/           # HelmRelease, ExternalSecret, PVCs, etc.
kubernetes/apps/<namespace>/<app>/database-restore.yaml  # db:restore settings (not applied by Flux)
```

The flux-instance `sync.path` is `clusters/<cluster>/kubernetes/apps`; the `flux-system` Kustomization renders it directly (no `apps/kustomization.yaml`, so Flux auto-generates one). Defaults for every child Kustomization and HelmRelease live in the flux-instance HelmRelease `kustomize.patches`, and they replace any `spec.patches` an `install.yaml` sets.

A new app has to be added to its namespace's `kustomization.yaml` `resources:`, or Flux won't deploy it.

## Conventions

- **Charts**: apps use bjw-s `app-template` through `chartRef: {kind: OCIRepository, name: app-template}`. Vendor charts are the exception.
- **Routing**: use app-template's `route:` (Gateway API), not Ingress. Gateways are `envoy-internal` and `envoy-external` in namespace `network`.
- **Hostnames**: real domains are hardcoded. There is no `${SECRET_DOMAIN}` substitution.
- **Secrets**: an `ExternalSecret` reads from the ClusterSecretStore `onepassword-connect` (1Password). No cluster manifests are SOPS-encrypted.
- **mise tasks**: cluster tasks live in `.mise/cluster-tasks/<group>/` and run only as `main run <task>` / `staging run <task>`. `includes` replaces the default task dirs, so staging lists its own `.mise/tasks` too.
- **Local environment**: mise (`.mise/config.toml`) sets env vars, `PATH` (`bin/`) and tools; there is no direnv. Local secrets live in `.mise/env.sops.json`, a SOPS-encrypted JSON file (the only `.sops.yaml` creation rule) that mise decrypts on load. Edit it with `sops .mise/env.sops.json`. Never print `mise env` output: it shows decrypted secrets.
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

Before brainstorming, specs or plans, check `.insights/` with the `issueboss:insights-research` skill. Write new docs under `.insights/shared/{specs,plans,research}/` with the front-matter from `.insights/shared/schema.md`. Never edit `.insights/searchable/` (hardlink mirror).
