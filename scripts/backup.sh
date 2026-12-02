#!/usr/bin/env bash
set -Eeuo pipefail
set +x

# Create a protected logical backup of the NetAxis database and its deployment
# inputs. The script does not stop services or modify the running deployment.

umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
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
            if (count > 1) {
                exit 2
            }
        }
    ' "$ENV_FILE")" || fail "Duplicate key in .env: $key"

    printf '%s' "$value"
}

[[ -f "$ENV_FILE" && -r "$ENV_FILE" && ! -L "$ENV_FILE" ]] ||
    fail ".env must exist as a readable regular non-symlink file"
[[ -f "${REPO_ROOT}/docker-compose.yml" ]] ||
    fail "docker-compose.yml not found"

NETAXIS_DEPLOYMENT_NAME="$(read_env_value NETAXIS_DEPLOYMENT_NAME)"
POSTGRES_DB="$(read_env_value POSTGRES_DB)"
POSTGRES_USER="$(read_env_value POSTGRES_USER)"
NETAXIS_IMAGE="$(read_env_value NETAXIS_IMAGE)"
POSTGRES_IMAGE="$(read_env_value POSTGRES_IMAGE)"
NETAXIS_LICENSE_FILE="$(read_env_value NETAXIS_LICENSE_FILE)"

POSTGRES_DB="${POSTGRES_DB:-netaxis_db}"
POSTGRES_USER="${POSTGRES_USER:-netaxis_app}"
[[ "$NETAXIS_DEPLOYMENT_NAME" =~ ^[a-z0-9][a-z0-9_-]*$ ]] ||
    fail "NETAXIS_DEPLOYMENT_NAME must use lowercase letters, digits, hyphens, or underscores"
export COMPOSE_PROJECT_NAME="$NETAXIS_DEPLOYMENT_NAME"
[[ -n "$NETAXIS_IMAGE" && -n "$POSTGRES_IMAGE" ]] ||
    fail "NETAXIS_IMAGE and POSTGRES_IMAGE must be set in .env"
[[ -n "$NETAXIS_LICENSE_FILE" ]] ||
    fail "NETAXIS_LICENSE_FILE must not be empty"

if [[ "$NETAXIS_LICENSE_FILE" == /* ]]; then
    LICENSE_PATH="$NETAXIS_LICENSE_FILE"
else
    LICENSE_PATH="${REPO_ROOT}/${NETAXIS_LICENSE_FILE}"
fi

[[ -f "$LICENSE_PATH" && -r "$LICENSE_PATH" && -s "$LICENSE_PATH" ]] ||
    fail "Customer license file is missing, unreadable, or empty"

command -v docker >/dev/null 2>&1 || fail "Docker CLI is required"
docker info >/dev/null 2>&1 || fail "Docker Engine is not running or is inaccessible"
docker compose version >/dev/null 2>&1 || fail "Docker Compose plugin is required"

cd "$REPO_ROOT"
docker compose config --quiet ||
    fail "Docker Compose configuration validation failed"

postgres_id="$(docker compose ps -q postgres)"
[[ -n "$postgres_id" ]] || fail "PostgreSQL service is not running in this Compose project"

postgres_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$postgres_id")"
[[ "$postgres_health" == "healthy" ]] ||
    fail "PostgreSQL is not healthy; refusing to create a database backup"

postgres_image_id="$(docker inspect --format '{{.Image}}' "$postgres_id")"
netaxis_id="$(docker compose ps -q netaxis || true)"
netaxis_image_id="not-running"
if [[ -n "$netaxis_id" ]]; then
    netaxis_image_id="$(docker inspect --format '{{.Image}}' "$netaxis_id")"
fi

BACKUP_ROOT="${1:-${REPO_ROOT}/backups}"
if [[ "$BACKUP_ROOT" != /* ]]; then
    BACKUP_ROOT="${REPO_ROOT}/${BACKUP_ROOT}"
fi
BACKUP_ROOT="$(realpath -m -- "$BACKUP_ROOT")"
REPO_ROOT_REAL="$(realpath -e -- "$REPO_ROOT")"

case "${BACKUP_ROOT}/" in
    "${REPO_ROOT_REAL}/backups/"*)
        ;;
    "${REPO_ROOT_REAL}/"*)
        fail "Backup destinations inside the repository must use the ignored backups/ directory"
        ;;
esac

if [[ -e "$BACKUP_ROOT" || -L "$BACKUP_ROOT" ]]; then
    [[ -d "$BACKUP_ROOT" && ! -L "$BACKUP_ROOT" && -w "$BACKUP_ROOT" && -x "$BACKUP_ROOT" ]] ||
        fail "Existing backup root must be a writable, searchable, non-symlink directory"
else
    mkdir -p -m 0700 -- "$BACKUP_ROOT"
    chmod 0700 "$BACKUP_ROOT"
fi

TMP_DIR="$(mktemp -d "${BACKUP_ROOT%/}/.netaxis-backup.XXXXXX")"
cleanup() {
    [[ -z "${TMP_DIR:-}" ]] || rm -rf -- "$TMP_DIR"
}
trap cleanup EXIT

cp -- "$ENV_FILE" "$TMP_DIR/.env"
cp -- "${REPO_ROOT}/docker-compose.yml" "$TMP_DIR/docker-compose.yml"
cp -- "$LICENSE_PATH" "$TMP_DIR/license.bin"
chmod 0600 "$TMP_DIR/.env" "$TMP_DIR/docker-compose.yml" "$TMP_DIR/license.bin"

printf 'Creating PostgreSQL custom-format dump...\n'
docker compose exec -T postgres sh -c \
    'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom' \
    > "$TMP_DIR/database.dump"

[[ -s "$TMP_DIR/database.dump" ]] ||
    fail "PostgreSQL produced an empty backup archive"

# Ask the database container's pg_restore to inspect the archive without
# restoring it. This verifies that the dump can be read by the matching tools.
docker compose exec -T postgres pg_restore --list \
    < "$TMP_DIR/database.dump" > /dev/null

POSTGRES_SERVER_VERSION="$(docker compose exec -T postgres psql \
    -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc 'SHOW server_version;' |
    tr -d '\r')"

{
    printf 'format_version=1\n'
    printf 'created_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'netaxis_image=%s\n' "$NETAXIS_IMAGE"
    printf 'netaxis_container_image_id=%s\n' "$netaxis_image_id"
    printf 'postgres_image=%s\n' "$POSTGRES_IMAGE"
    printf 'postgres_container_image_id=%s\n' "$postgres_image_id"
    printf 'postgres_server_version=%s\n' "$POSTGRES_SERVER_VERSION"
    printf 'database_name=%s\n' "$POSTGRES_DB"
    printf 'database_user=%s\n' "$POSTGRES_USER"
} > "$TMP_DIR/manifest.txt"

chmod 0600 "$TMP_DIR/database.dump" "$TMP_DIR/manifest.txt"
(
    cd "$TMP_DIR"
    sha256sum .env docker-compose.yml license.bin database.dump manifest.txt > SHA256SUMS
)
chmod 0600 "$TMP_DIR/SHA256SUMS"

TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
FINAL_DIR="${BACKUP_ROOT%/}/netaxis-${TIMESTAMP}-$$"
[[ ! -e "$FINAL_DIR" ]] || fail "Backup destination already exists: $FINAL_DIR"

mv -T -- "$TMP_DIR" "$FINAL_DIR"
TMP_DIR=""

printf 'Backup completed: %s\n' "$FINAL_DIR"
printf 'Contains database dump, deployment environment, Compose file, license, and checksums. Protect this directory as sensitive data.\n'
