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
  files/                 # realm-reddit-prod.json, read into a ConfigMap
  templates/             # one file per Kubernetes object
```

- **Image tags** are not in the values files. CI gives the commit SHA with
  `--set api.image.tag=<sha> --set app.image.tag=<sha>`; without them rendering fails.
- **Secrets** are not in the chart. CI creates the Secret `reddit-secrets` from its variables, the templates only refer
  to it by name (`secretName`).
- **Object names are fixed** (`cluster-postgresql`, `silo`, ...) and do not use the release name.
  The PVC names come from the object names (`silo-data-silo-0`, `cluster-postgresql-1`), and a renamed object would get
  new, empty volumes.
  For the same reason the selectors keep only the `app` label: selectors and `volumeClaimTemplates` cannot change on an
  existing StatefulSet.
- **PostgreSQL** runs as a CloudNativePG `Cluster` (`templates/postgres-cluster.yaml`): one primary and one replica with
  the databases `reddit` and `keycloak`. The operator promotes the replica when the primary is lost, the applications
  connect through the Service `cluster-postgresql-rw`. The database roles and grants are created when the cluster is
  created (the same as `infra/postgres/init-roles.sh` of the app repository does for docker-compose).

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
2. Creates or updates the Secret `reddit-secrets` and the basic-auth Secrets of the database roles from the CI
   variables.
3. Runs `helm upgrade --install reddit` with `values-<environment>.yaml` and waits until all objects are ready
   (`--wait`, 10 minutes). If the upgrade fails, Helm automatically rolls back to the previous successful release
   (`--rollback-on-failure`). The deployment job fails even if the rollback succeeds.
4. Writes the deployed tags to `deployed.env`.

The first release in staging takes over the objects that `kubectl apply` created before Helm (
`--take-ownership --force-conflicts`, only while the release does not exist yet). Names and data stay the same.

CI variables (Settings → CI/CD → Variables, protected, masked). Each one exists twice, with the environment scope
`staging` and `production` and different values:

| Variable                                                            | Content                                                                          |
|---------------------------------------------------------------------|----------------------------------------------------------------------------------|
| `KUBECONFIG_B64`                                                    | kubeconfig of the ServiceAccount `cicd-serviceaccount` of that namespace, base64 |
| `REDDIT_APP_PASSWORD`, `REDDIT_MIGRATOR_PASSWORD`                   | passwords of the application database roles                                      |
| `KEYCLOAK_DB_PASSWORD`, `KEYCLOAK_ADMIN`, `KEYCLOAK_ADMIN_PASSWORD` | Keycloak database role password and admin user                                   |
| `MINIO_ROOT_USER`, `MINIO_ROOT_PASSWORD`                            | Silo access                                                                      |
| `RABBITMQ_USER`, `RABBITMQ_PASSWORD`                                | RabbitMQ user of reddit-api (STOMP broker relay)                                 |

The operator sets the passwords of the database roles `reddit_migrator`, `reddit_app` and `keycloak` from the Secrets
`reddit-db-migrator`, `reddit-db-app` and `keycloak-db`, which the deploy script creates from these variables.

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
