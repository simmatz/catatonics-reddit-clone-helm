# catDevOps26-helm

Helm chart of the Reddit clone of team catatonics. The application code and the image builds are in the
[catdevops26](https://gitlab.cs.ut.ee/devops/teams/catatonics/catdevops26) repository, this repository only describes how the application runs in Kubernetes.

## Why Helm

- One chart for staging and production, the differences are in small values files.
- Helm keeps a history of releases, so a failed release can be rolled back (`--rollback-on-failure`, `helm rollback`).
- `helm template` gives plain manifests that can be checked before the deploy.

## Layout

```
reddit/
  Chart.yaml
  values.yaml            # defaults for all environments: images, resources, storage sizes
  values-staging.yaml    # staging: host
  values-prod.yaml       # production: host
  files/                 # realm-reddit-prod.json and init-roles.sh, read into ConfigMaps
  templates/             # one file per Kubernetes object
```

- **Image tags** are not in the values files. CI gives the commit SHA with `--set api.image.tag=<sha> --set app.image.tag=<sha>`; without them rendering fails.
- **Secrets** are not in the chart. CI creates the Secret `reddit-secrets` from its variables, the templates only refer to it by name (`secretName`).
- **Object names are fixed** (`reddit-db`, `silo`, ...) and do not use the release name.
  The PVC names come from the StatefulSet names (`postgres-data-reddit-db-0`), and a renamed StatefulSet would get new, empty volumes.
  For the same reason the selectors keep only the `app` label: selectors and `volumeClaimTemplates` cannot change on an existing StatefulSet.
- `files/init-roles.sh` is a copy of `infra/postgres/init-roles.sh` of the app repository, where docker-compose uses it.

## Render and check locally

```bash
helm lint reddit -f reddit/values-staging.yaml --set api.image.tag=test --set app.image.tag=test
```

```bash
helm template reddit reddit -n ns-catatonics-staging -f reddit/values-staging.yaml --set api.image.tag=<sha> --set app.image.tag=<sha>
```

Compare with what runs in the cluster (server dry-run, changes nothing):

```bash
helm template reddit reddit -n ns-catatonics-staging -f reddit/values-staging.yaml --set api.image.tag=<sha> --set app.image.tag=<sha> | kubectl diff -n ns-catatonics-staging -f -
```
