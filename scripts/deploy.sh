#!/usr/bin/env bash
# Deploys the chart to one environment.
#
#   ENVIRONMENT=staging NAMESPACE=ns-catatonics-staging [API_TAG=<sha>] [APP_TAG=<sha>] bash scripts/deploy.sh
#
# ENVIRONMENT       picks reddit/values-<ENVIRONMENT>.yaml
# API_TAG, APP_TAG  image tags (commit SHAs), given by the app repository pipeline. Empty when this
#                   repository's own pipeline runs (chart change): then the images that run now are kept.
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
  --from-literal=postgres-password="${POSTGRES_PASSWORD}" \
  --from-literal=keycloak-db-password="${KEYCLOAK_DB_PASSWORD}" \
  --from-literal=keycloak-admin-user="${KEYCLOAK_ADMIN}" \
  --from-literal=keycloak-admin-password="${KEYCLOAK_ADMIN_PASSWORD}" \
  --dry-run=client -o yaml | kubectl apply -f -

# First release in a namespace where the objects were created with kubectl apply (staging before Helm):
# Helm takes them over instead of failing with "invalid ownership metadata",
# and takes the fields over from kubectl's field manager.
adopt_args=""
if ! helm status "$RELEASE" -n "$NAMESPACE" >/dev/null 2>&1; then
  adopt_args="--take-ownership --force-conflicts"
fi

helm upgrade --install "$RELEASE" reddit \
  --namespace "$NAMESPACE" \
  -f "reddit/values-${ENVIRONMENT}.yaml" \
  --set api.image.tag="${API_TAG}" \
  --set app.image.tag="${APP_TAG}" \
  --wait --timeout 10m \
  $adopt_args
