#!/usr/bin/env bash
# Zero-surprise deploy with automatic rollback.
# Runs ON THE SERVER, piped over SSH by the CI pipeline:
#   ssh user@host "IMAGE=registry/app:sha bash -s" < deploy/deploy.sh
#
# 1. pulls the new image
# 2. restarts only the `app` service
# 3. waits for the container healthcheck
# 4. if it never becomes healthy -> switches back to the previous image and fails the job
set -euo pipefail

: "${IMAGE:?IMAGE must be set, e.g. ghcr.io/user/app:abc1234}"
APP_DIR="${APP_DIR:-/opt/app}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-90}"

cd "$APP_DIR"

previous=$(grep -E '^APP_IMAGE=' .env | cut -d= -f2- || true)
echo "Current image: ${previous:-<none>}"
echo "New image:     ${IMAGE}"

set_image() {
  if grep -qE '^APP_IMAGE=' .env; then
    sed -i "s|^APP_IMAGE=.*|APP_IMAGE=$1|" .env
  else
    echo "APP_IMAGE=$1" >> .env
  fi
}

wait_healthy() {
  local cid status
  cid=$(docker compose ps -q app)
  for _ in $(seq 1 "$HEALTH_TIMEOUT"); do
    status=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$cid")
    case "$status" in
      healthy) return 0 ;;
      unhealthy|exited|dead) return 1 ;;
    esac
    sleep 1
  done
  return 1
}

set_image "$IMAGE"
if ! docker compose pull app; then
  echo "❌ Cannot pull $IMAGE — nothing changed"
  [ -n "$previous" ] && set_image "$previous"
  exit 1
fi
docker compose up -d --no-deps app

if wait_healthy; then
  echo "$(date -Iseconds) $IMAGE" >> deploy-history.log
  docker image prune -f >/dev/null
  echo "✅ Deployed $IMAGE"
  exit 0
fi

echo "❌ $IMAGE is not healthy. Last logs:"
docker compose logs --tail=50 app || true

if [ -n "$previous" ]; then
  echo "↩️  Rolling back to $previous"
  set_image "$previous"
  docker compose up -d --no-deps app
  wait_healthy && echo "Rollback OK" || echo "Rollback is unhealthy too — check the server!"
fi
exit 1
