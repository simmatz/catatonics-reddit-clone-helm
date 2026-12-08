# catDevOps26-helm

Helm chart of the Reddit clone of team catatonics. The application code and the image builds are in the
[catdevops26](https://gitlab.cs.ut.ee/devops/teams/catatonics/catdevops26) repository, this repository only describes
how the application runs in Kubernetes.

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

- **Image tags** are not in the values files. CI gives the commit SHA with
  `--set api.image.tag=<sha> --set app.image.tag=<sha>`; without them rendering fails.
- **Secrets** are not in the chart. CI creates the Secret `reddit-secrets` from its variables, the templates only refer
  to it by name (`secretName`).
- **Object names are fixed** (`reddit-db`, `silo`, ...) and do not use the release name.
  The PVC names come from the StatefulSet names (`postgres-data-reddit-db-0`), and a renamed StatefulSet would get new,
  empty volumes.
  For the same reason the selectors keep only the `app` label: selectors and `volumeClaimTemplates` cannot change on an
  existing StatefulSet.
- `files/init-roles.sh` is a copy of `infra/postgres/init-roles.sh` of the app repository, where docker-compose uses it.

## Deploy

Two jobs on `main` call [scripts/deploy.sh](scripts/deploy.sh):

| Job              | Namespace               | Values file           | Starts                                         |
|------------------|-------------------------|-----------------------|------------------------------------------------|
| `deploy:staging` | `ns-catatonics-staging` | `values-staging.yaml` | automatically                                  |
| `deploy:prod`    | `ns-catatonics-prod`    | `values-prod.yaml`    | by hand, only after `deploy:staging` succeeded |

The script:

1. Takes the image tags from `API_TAG` and `APP_TAG`, which the app repository pipeline passes.
   Without them (a chart change in this repository) it keeps the tags that run in the cluster now.
   `deploy:prod` gets them from the artifact `deployed.env` of `deploy:staging`, so production runs the images tested in
   staging.
2. Creates or updates the Secret `reddit-secrets` from the CI variables.
3. Runs `helm upgrade --install reddit` with `values-<environment>.yaml` and waits until all objects are ready (
   `--wait`, 10
   minutes).
4. Writes the deployed tags to `deployed.env`.

The first release in staging takes over the objects that `kubectl apply` created before Helm (
`--take-ownership --force-conflicts`, only while the release does not exist yet). Names and data stay the same.

CI variables (Settings → CI/CD → Variables, protected, masked). Each one exists twice, with the environment scope
`staging` and `production` and different values:

| Variable                                                               | Content                                                                          |
|------------------------------------------------------------------------|----------------------------------------------------------------------------------|
| `KUBECONFIG_B64`                                                       | kubeconfig of the ServiceAccount `cicd-serviceaccount` of that namespace, base64 |
| `POSTGRES_PASSWORD`, `REDDIT_APP_PASSWORD`, `REDDIT_MIGRATOR_PASSWORD` | passwords of the application database                                            |
| `KEYCLOAK_DB_PASSWORD`, `KEYCLOAK_ADMIN`, `KEYCLOAK_ADMIN_PASSWORD`    | Keycloak database password and admin user                                        |
| `MINIO_ROOT_USER`, `MINIO_ROOT_PASSWORD`                               | Silo access                                                                      |

Postgres sets the passwords only when the database is created the first time, so the values must stay the same as the
ones the databases were created with.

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
