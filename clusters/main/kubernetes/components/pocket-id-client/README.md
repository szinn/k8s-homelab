# pocket-id-client

Declares an app's Pocket ID OIDC client and its groups. pocket-id-operator
(`apps/security/pocket-id`) reconciles them into Pocket ID.

The component creates, in the app's namespace:

- `PocketIDUserGroup/${APP}-users` and `PocketIDUserGroup/${APP}-admins`.
  `spec.users` is unset, so members are managed in the Pocket ID UI and the
  operator leaves them alone. Group names are global in Pocket ID, so they keep
  the app prefix. Apps map roles from the `groups` claim, which carries these
  names.
- `PocketIDOIDCClient/${APP}`: client ID `${APP}`, PKCE on, open to both
  groups, secret pushed from `Secret/${APP}-pocket-id-secret`.
- `ExternalSecret/${APP}-pocket-id`: reads `POCKETID_CLIENT_SECRET` from the
  1Password item `${APP}`.

## Usage

Add `POCKETID_CLIENT_SECRET` (at least 16 printable ASCII characters, e.g.
`openssl rand -hex 32`) to the app's 1Password item, then add a Flux
Kustomization to the app's `install.yaml`:

```yaml
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: <app>-pocket-id
spec:
  targetNamespace: <namespace>
  path: ./clusters/main/kubernetes/apps/<namespace>/<app>/pocket-id
  sourceRef:
    kind: ExternalArtifact
    name: <app>
    namespace: flux-system
  components:
    - ../../../../components/pocket-id-client
  dependsOn:
    - name: pocket-id-instance
      namespace: security
  postBuild:
    substitute:
      APP: <app>
      APP_DISPLAY_NAME: <App>   # client name and group friendly names in the UI
      OIDC_CALLBACK_URL: https://<host>/<callback path>
      OIDC_LAUNCH_URL: https://<host>   # app link on the Pocket ID dashboard
  prune: true
  interval: 1h
```

`<app>/pocket-id/kustomization.yaml` can be empty (`resources: []`) or add
extra groups and patches. Patches run before Flux substitutes `${APP}`, so
target the client by kind only (see `observability/grafana/pocket-id`). Point the app at
`https://id.zinn.ca/.well-known/openid-configuration` (one issuer for every
client) and give it the same 1Password field as its client secret.
