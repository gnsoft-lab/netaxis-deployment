#!/usr/bin/env bash
set -Eeuo pipefail
set +x

# Upgrade only the NetAxis application image. PostgreSQL image and volume are
# deliberately unchanged. No automatic rollback is attempted after migration.

umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

usage() {
    printf 'Usage: %s <target-netaxis-image-tag-or-digest>\n' "$0" >&2
    exit 2
}

read_env_value() {
    local key="$1"
    local value

    value="$(awk -v wanted="$key" '
        index($0, "=") > 0 &&
        substr($0, 1, index($0, "=") - 1) == wanted {
            sub(/^[^=]*=/, "")
            print
            count++
        }
        END {
            if (count != 1) {
                exit 2
            }
        }
    ' "$ENV_FILE")" || fail "Expected exactly one $key entry in .env"

    printf '%s' "$value"
}

[[ "$#" -eq 1 ]] || usage
[[ -f "$ENV_FILE" && -r "$ENV_FILE" && ! -L "$ENV_FILE" ]] ||
    fail ".env must exist as a regular non-symlink file"

TARGET_IMAGE="$1"
[[ "$TARGET_IMAGE" =~ ^gnsoftlab/netaxis(:v?[0-9][A-Za-z0-9._-]*|@sha256:[A-Fa-f0-9]{64})$ ]] ||
    fail "Target must be a versioned gnsoftlab/netaxis tag or sha256 digest"

chmod 0600 "$ENV_FILE"
NETAXIS_DEPLOYMENT_NAME="$(read_env_value NETAXIS_DEPLOYMENT_NAME)"
CURRENT_IMAGE="$(read_env_value NETAXIS_IMAGE)"
POSTGRES_IMAGE="$(read_env_value POSTGRES_IMAGE)"

[[ "$CURRENT_IMAGE" =~ ^gnsoftlab/netaxis(:v?[0-9][A-Za-z0-9._-]*|@sha256:[A-Fa-f0-9]{64})$ ]] ||
    fail "Current NETAXIS_IMAGE is not a qualified version tag or sha256 digest"
[[ "$POSTGRES_IMAGE" =~ ^postgres(:[A-Za-z0-9][A-Za-z0-9._-]*|@sha256:[A-Fa-f0-9]{64})$ ]] ||
    fail "POSTGRES_IMAGE must be an explicit postgres tag or sha256 digest"
[[ "$TARGET_IMAGE" != "$CURRENT_IMAGE" ]] ||
    fail "Target image is already configured"
[[ "$NETAXIS_DEPLOYMENT_NAME" =~ ^[a-z0-9][a-z0-9_-]*$ ]] ||
    fail "NETAXIS_DEPLOYMENT_NAME must use lowercase letters, digits, hyphens, or underscores"
export COMPOSE_PROJECT_NAME="$NETAXIS_DEPLOYMENT_NAME"

command -v docker >/dev/null 2>&1 || fail "Docker CLI is required"
docker info >/dev/null 2>&1 || fail "Docker Engine is not running or is inaccessible"
docker compose version >/dev/null 2>&1 || fail "Docker Compose plugin is required"

cd "$REPO_ROOT"
docker compose config --quiet ||
    fail "Current Docker Compose configuration validation failed"

postgres_id="$(docker compose ps -q postgres)"
netaxis_id="$(docker compose ps -q netaxis)"
[[ -n "$postgres_id" && -n "$netaxis_id" ]] ||
    fail "Both NetAxis and PostgreSQL must already be running"

postgres_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$postgres_id")"
netaxis_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$netaxis_id")"
[[ "$postgres_health" == "healthy" ]] ||
    fail "PostgreSQL is not healthy; refusing upgrade"
[[ "$netaxis_health" == "healthy" ]] ||
    fail "NetAxis is not healthy; stabilize the current deployment before upgrading"

printf 'Creating a pre-upgrade database and configuration backup...\n'
bash "${SCRIPT_DIR}/backup.sh"

printf 'Pulling target application image: %s\n' "$TARGET_IMAGE"
docker pull "$TARGET_IMAGE"

TMP_FILE="$(mktemp "${REPO_ROOT}/.netaxis-env.XXXXXX")"
cleanup() {
    [[ -z "${TMP_FILE:-}" ]] || rm -f -- "$TMP_FILE"
}
trap cleanup EXIT

awk -v new_image="$TARGET_IMAGE" '
    index($0, "=") > 0 &&
    substr($0, 1, index($0, "=") - 1) == "NETAXIS_IMAGE" {
        print "NETAXIS_IMAGE=" new_image
        count++
        next
    }
    { print }
    END {
        if (count != 1) {
            exit 2
        }
    }
' "$ENV_FILE" > "$TMP_FILE" ||
    fail ".env must contain exactly one NETAXIS_IMAGE entry"

chmod 0600 "$TMP_FILE"
mv -f -- "$TMP_FILE" "$ENV_FILE"
TMP_FILE=""

docker compose config --quiet ||
    fail "Updated Compose configuration failed validation; the new image reference remains in .env for inspection"

printf 'Recreating only the NetAxis application service...\n'
docker compose up -d --no-deps netaxis

printf 'Waiting for the upgraded NetAxis health check...\n'
for ((attempt = 1; attempt <= 60; attempt++)); do
    current_id="$(docker compose ps -q netaxis)"
    if [[ -n "$current_id" ]]; then
        current_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$current_id")"
        if [[ "$current_health" == "healthy" ]]; then
            printf '\nNetAxis reports healthy after upgrade.\n'
            printf 'Previous image: %s\n' "$CURRENT_IMAGE"
            printf 'Current image:  %s\n' "$TARGET_IMAGE"
            printf 'PostgreSQL was not recreated by this script.\n'
            printf 'Complete application login, licensing, device API, and data integrity checks.\n'
            exit 0
        fi

        current_state="$(docker inspect --format '{{.State.Status}}' "$current_id")"
        if [[ "$current_state" == "exited" || "$current_state" == "dead" ]]; then
            docker compose ps --all || true
            fail "Upgraded application exited. The new image reference remains configured; inspect logs and the pre-upgrade backup before deciding on recovery."
        fi
    fi
    sleep 5
done

docker compose ps --all || true
fail "Timed out waiting for the upgraded application. No automatic rollback was attempted; inspect the application and pre-upgrade backup."
