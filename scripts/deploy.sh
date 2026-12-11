#!/usr/bin/env bash
# Deploys the chart to one environment.
#
#   ENVIRONMENT=staging NAMESPACE=ns-catatonics-staging [API_TAG=<sha>] [APP_TAG=<sha>] bash scripts/deploy.sh
#
# ENVIRONMENT       picks reddit/values-<ENVIRONMENT>.yaml
# API_TAG, APP_TAG  image tags (commit SHAs). Staging: given by the app repository pipeline, empty when this
#                   repository's own pipeline runs (chart change): then the images that run now are kept.
#                   Production: the tags that deploy:staging wrote to deployed.env.
# The passwords come from the CI variables, see README.md.
set -euo pipefail

cd "$(dirname "$0")/.."

: "${ENVIRONMENT:?ENVIRONMENT is required (staging or prod)}"
: "${NAMESPACE:?NAMESPACE is required}"
RELEASE=reddit

current_tag() {
  kubectl -n "$NAMESPACE" get deployment "$1" -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null | sed 's/.*://'
}
API_TAG="${API_TAG:-$(current_tag reddit-api)}"
APP_TAG="${APP_TAG:-$(current_tag reddit-app)}"
echo "API_TAG=${API_TAG} APP_TAG=${APP_TAG}"

# The Secret is not part of the chart: a helm rollback does not touch the passwords
kubectl create secret generic reddit-secrets \
  --namespace="$NAMESPACE" \
  --from-literal=reddit-app-password="${REDDIT_APP_PASSWORD}" \
  --from-literal=reddit-migrator-password="${REDDIT_MIGRATOR_PASSWORD}" \
  --from-literal=minio-root-user="${MINIO_ROOT_USER}" \
  --from-literal=minio-root-password="${MINIO_ROOT_PASSWORD}" \
  --from-literal=keycloak-db-password="${KEYCLOAK_DB_PASSWORD}" \
  --from-literal=keycloak-admin-user="${KEYCLOAK_ADMIN}" \
  --from-literal=keycloak-admin-password="${KEYCLOAK_ADMIN_PASSWORD}" \
  --from-literal=rabbitmq-user="${RABBITMQ_USER}" \
  --from-literal=rabbitmq-password="${RABBITMQ_PASSWORD}" \

  --dry-run=client -o yaml | kubectl apply -f -

# Changes only when the Secret content changes; used to restart the Pods that read it
SECRET_VERSION=$(kubectl -n "$NAMESPACE" get secret reddit-secrets -o jsonpath='{.metadata.resourceVersion}')

# Login roles of the PostgreSQL cluster: the CloudNativePG operator reads them from basic-auth Secrets
db_role_secret() {
  kubectl create secret generic "$1" --namespace="$NAMESPACE" --type=kubernetes.io/basic-auth \
    --from-literal=username="$2" --from-literal=password="$3" \
    --dry-run=client -o yaml | kubectl apply -f -
}
db_role_secret reddit-db-migrator reddit_migrator "${REDDIT_MIGRATOR_PASSWORD}"
db_role_secret reddit-db-app reddit_app "${REDDIT_APP_PASSWORD}"
db_role_secret keycloak-db keycloak "${KEYCLOAK_DB_PASSWORD}"


# First release in a namespace where the objects were created with kubectl apply (staging before Helm):
# Helm takes them over instead of failing with "invalid ownership metadata".
adopt_args=""
if ! helm status "$RELEASE" -n "$NAMESPACE" >/dev/null 2>&1; then
  adopt_args="--take-ownership"
fi

# Allow controlled rolling updates in staging only.
rollout_args=()
if [[ "$ENVIRONMENT" == "staging" ]]; then
  rollout_token="${ROLLOUT_TOKEN:-$(kubectl -n "$NAMESPACE" get deployment reddit-api -o jsonpath='{.spec.template.metadata.annotations.rollout-token}' 2>/dev/null || true)}"
  if [[ -n "$rollout_token" ]]; then
    rollout_args+=(--set-string "rolloutToken=${rollout_token}")
  fi
fi

helm upgrade --install "$RELEASE" reddit \
  --namespace "$NAMESPACE" \
  -f "reddit/values-${ENVIRONMENT}.yaml" \
  --set api.image.tag="${API_TAG}" \
  --set app.image.tag="${APP_TAG}" \
  --set-string secretVersion="${SECRET_VERSION}" \
  "${rollout_args[@]}" \
  --wait --timeout 10m \
  --rollback-on-failure \
  --force-conflicts \
  $adopt_args

# For deploy:prod (dotenv artifact): the tags that are now deployed and ready
printf 'API_TAG=%s\nAPP_TAG=%s\n' "$API_TAG" "$APP_TAG" > deployed.env
