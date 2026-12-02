#!/usr/bin/env bash
set -Eeuo pipefail
set +x

# Restore a verified PostgreSQL logical backup into the configured database.
# The current database is backed up first and replacement requires confirmation.

umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

usage() {
    printf 'Usage: %s <verified-backup-directory>\n' "$0" >&2
    exit 2
}

read_key_value() {
    local file="$1"
    local key="$2"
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
    ' "$file")" || fail "Expected exactly one $key entry in $file"

    printf '%s' "$value"
}

[[ "$#" -eq 1 ]] || usage
[[ -f "$ENV_FILE" && -r "$ENV_FILE" && ! -L "$ENV_FILE" ]] ||
    fail "Current .env must exist as a readable regular non-symlink file"

BACKUP_DIR="$(realpath -e -- "$1")"
[[ -d "$BACKUP_DIR" ]] || fail "Backup path is not a directory"

for required in .env docker-compose.yml license.bin database.dump manifest.txt SHA256SUMS; do
    [[ -f "${BACKUP_DIR}/${required}" && -r "${BACKUP_DIR}/${required}" ]] ||
        fail "Backup is missing required file: $required"
done

(
    cd "$BACKUP_DIR"
    sha256sum --check --strict SHA256SUMS
) || fail "Backup checksum verification failed"

BACKUP_MANIFEST="${BACKUP_DIR}/manifest.txt"

NETAXIS_DEPLOYMENT_NAME="$(read_key_value "$ENV_FILE" NETAXIS_DEPLOYMENT_NAME)"
CURRENT_DB="$(read_key_value "$ENV_FILE" POSTGRES_DB)"
CURRENT_USER="$(read_key_value "$ENV_FILE" POSTGRES_USER)"
CURRENT_IMAGE="$(read_key_value "$ENV_FILE" NETAXIS_IMAGE)"
CURRENT_LICENSE_FILE="$(read_key_value "$ENV_FILE" NETAXIS_LICENSE_FILE)"

CURRENT_DB="${CURRENT_DB:-netaxis_db}"
CURRENT_USER="${CURRENT_USER:-netaxis_app}"
[[ "$NETAXIS_DEPLOYMENT_NAME" =~ ^[a-z0-9][a-z0-9_-]*$ ]] ||
    fail "NETAXIS_DEPLOYMENT_NAME must use lowercase letters, digits, hyphens, or underscores"
export COMPOSE_PROJECT_NAME="$NETAXIS_DEPLOYMENT_NAME"

BACKUP_DB="$(read_key_value "$BACKUP_MANIFEST" database_name)"
BACKUP_USER="$(read_key_value "$BACKUP_MANIFEST" database_user)"
BACKUP_IMAGE="$(read_key_value "$BACKUP_MANIFEST" netaxis_image)"
BACKUP_PG_VERSION="$(read_key_value "$BACKUP_MANIFEST" postgres_server_version)"
BACKUP_APP_IMAGE_ID="$(read_key_value "$BACKUP_MANIFEST" netaxis_container_image_id)"

[[ "$CURRENT_DB" == "$BACKUP_DB" ]] ||
    fail "Backup database name does not match the configured target database"
[[ "$CURRENT_USER" == "$BACKUP_USER" ]] ||
    fail "Backup database user does not match the configured target database user"
[[ "$CURRENT_IMAGE" == "$BACKUP_IMAGE" ]] ||
    fail "Configured NetAxis image reference differs from the backup; use the matching image for recovery"

[[ -n "$CURRENT_LICENSE_FILE" ]] ||
    fail "NETAXIS_LICENSE_FILE is not configured"

if [[ "$CURRENT_LICENSE_FILE" == /* ]]; then
    LICENSE_PATH="$CURRENT_LICENSE_FILE"
else
    LICENSE_PATH="${REPO_ROOT}/${CURRENT_LICENSE_FILE}"
fi
[[ -f "$LICENSE_PATH" && -r "$LICENSE_PATH" && -s "$LICENSE_PATH" ]] ||
    fail "The currently configured customer license file is missing or empty"

command -v docker >/dev/null 2>&1 || fail "Docker CLI is required"
docker info >/dev/null 2>&1 || fail "Docker Engine is not running or is inaccessible"
docker compose version >/dev/null 2>&1 || fail "Docker Compose plugin is required"

cd "$REPO_ROOT"
docker compose config --quiet ||
    fail "Current Docker Compose configuration validation failed"

postgres_id="$(docker compose ps -q postgres)"
[[ -n "$postgres_id" ]] || fail "PostgreSQL service is not running"

postgres_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$postgres_id")"
[[ "$postgres_health" == "healthy" ]] ||
    fail "PostgreSQL is not healthy; refusing to restore"

current_pg_version="$(docker compose exec -T postgres psql \
    -U "$CURRENT_USER" -d "$CURRENT_DB" -Atc 'SHOW server_version;' | tr -d '\r')"
[[ -n "$current_pg_version" ]] || fail "Could not determine target PostgreSQL server version"

backup_pg_major="${BACKUP_PG_VERSION%%.*}"
current_pg_major="${current_pg_version%%.*}"
[[ "$backup_pg_major" == "$current_pg_major" ]] ||
    fail "Backup and target PostgreSQL major versions differ"

docker compose exec -T postgres pg_restore --list \
    < "${BACKUP_DIR}/database.dump" > /dev/null ||
    fail "The database dump cannot be read by pg_restore"

netaxis_id="$(docker compose ps -q netaxis || true)"
if [[ -n "$netaxis_id" && "$BACKUP_APP_IMAGE_ID" != "not-running" ]]; then
    current_app_image_id="$(docker inspect --format '{{.Image}}' "$netaxis_id")"
    [[ "$current_app_image_id" == "$BACKUP_APP_IMAGE_ID" ]] ||
        fail "Running NetAxis image ID differs from the image recorded in this backup"
fi

printf '\nRESTORE WARNING\n'
printf 'Target database: %s\n' "$CURRENT_DB"
printf 'Backup created: %s\n' "$(read_key_value "$BACKUP_MANIFEST" created_utc)"
printf 'NetAxis image: %s\n' "$CURRENT_IMAGE"
printf 'This operation replaces database objects in the target database.\n'
printf 'A safety backup of the current database will be created first.\n'
printf 'The current .env and license file will not be overwritten.\n'

[[ -t 0 ]] || fail "Restore requires an interactive terminal for explicit confirmation"
read -r -p "Type RESTORE ${CURRENT_DB} to continue: " confirmation
[[ "$confirmation" == "RESTORE ${CURRENT_DB}" ]] ||
    fail "Restore confirmation did not match; no data was changed"

printf '\nCreating a pre-restore safety backup of the current database...\n'
bash "${SCRIPT_DIR}/backup.sh"

if [[ -n "$netaxis_id" ]]; then
    printf 'Stopping NetAxis to prevent application writes during restore...\n'
    docker compose stop netaxis
fi

printf 'Restoring the verified PostgreSQL archive...\n'
if ! docker compose exec -T postgres pg_restore \
    --clean --if-exists --no-owner --no-acl --exit-on-error --single-transaction \
    -U "$CURRENT_USER" -d "$CURRENT_DB" \
    < "${BACKUP_DIR}/database.dump"; then
    fail "Database restore failed. NetAxis remains stopped; inspect PostgreSQL and the pre-restore backup before proceeding."
fi

if [[ -n "$netaxis_id" ]]; then
    printf 'Starting NetAxis after database restore...\n'
    docker compose start netaxis

    printf 'Waiting for the NetAxis health check...\n'
    for ((attempt = 1; attempt <= 60; attempt++)); do
        current_id="$(docker compose ps -q netaxis)"
        if [[ -n "$current_id" ]]; then
            current_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$current_id")"
            if [[ "$current_health" == "healthy" ]]; then
                printf 'NetAxis reports healthy after restore.\n'
                printf 'Complete application login, licensing, and data integrity checks.\n'
                exit 0
            fi
        fi
        sleep 5
    done

    docker compose ps --all || true
    fail "NetAxis did not become healthy after restore. The services were left in place for inspection."
fi

printf 'Database restore completed. NetAxis was not running before restore and remains stopped.\n'
printf 'Start the application only after completing recovery checks.\n'
