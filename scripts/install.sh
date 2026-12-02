#!/usr/bin/env bash
set -Eeuo pipefail
set +x

# Fresh installation only. Existing Compose project containers are left alone.

umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"
COMPOSE_FILE="${REPO_ROOT}/docker-compose.yml"

IMAGE_MODE="pull"
case "${1:-}" in
    "")
        ;;
    --local-images)
        IMAGE_MODE="local"
        ;;
    *)
        printf 'Usage: %s [--local-images]\n' "$0" >&2
        exit 2
        ;;
esac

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
    fail ".env must exist as a readable regular non-symlink file. Run scripts/generate-secrets.sh first."
[[ -f "$COMPOSE_FILE" ]] || fail "docker-compose.yml not found"

# Enforce restrictive permissions on the local secret file.
chmod 0600 "$ENV_FILE"

NETAXIS_DEPLOYMENT_NAME="$(read_env_value NETAXIS_DEPLOYMENT_NAME)"
POSTGRES_DB="$(read_env_value POSTGRES_DB)"
POSTGRES_INITDB_USER="$(read_env_value POSTGRES_INITDB_USER)"
POSTGRES_INITDB_PASSWORD="$(read_env_value POSTGRES_INITDB_PASSWORD)"
POSTGRES_USER="$(read_env_value POSTGRES_USER)"
POSTGRES_PASSWORD="$(read_env_value POSTGRES_PASSWORD)"
JWT_ADMIN_SECRET="$(read_env_value JWT_ADMIN_SECRET)"
JWT_DEVICE_SECRET="$(read_env_value JWT_DEVICE_SECRET)"
ADMIN_PASSWORD="$(read_env_value ADMIN_PASSWORD)"
NETAXIS_IMAGE="$(read_env_value NETAXIS_IMAGE)"
POSTGRES_IMAGE="$(read_env_value POSTGRES_IMAGE)"
NETAXIS_BIND_ADDRESS="$(read_env_value NETAXIS_BIND_ADDRESS)"
NETAXIS_HOST_PORT="$(read_env_value NETAXIS_HOST_PORT)"
NETAXIS_LICENSE_FILE="$(read_env_value NETAXIS_LICENSE_FILE)"
POSTGRES_SSLMODE="$(read_env_value POSTGRES_SSLMODE)"

[[ "$POSTGRES_INITDB_PASSWORD" =~ ^[a-fA-F0-9]{64}$ ]] ||
    fail "POSTGRES_INITDB_PASSWORD must be exactly 64 hexadecimal characters"
[[ "$POSTGRES_PASSWORD" =~ ^[a-fA-F0-9]{64}$ ]] ||
    fail "POSTGRES_PASSWORD must be exactly 64 hexadecimal characters"
[[ "$JWT_ADMIN_SECRET" =~ ^[a-fA-F0-9]{64}$ ]] ||
    fail "JWT_ADMIN_SECRET must be exactly 64 hexadecimal characters"
[[ "$JWT_DEVICE_SECRET" =~ ^[a-fA-F0-9]{64}$ ]] ||
    fail "JWT_DEVICE_SECRET must be exactly 64 hexadecimal characters"
[[ "$ADMIN_PASSWORD" =~ ^[a-fA-F0-9]{64}$ ]] ||
    fail "ADMIN_PASSWORD must be exactly 64 hexadecimal characters"

role_pattern='^[a-z_][a-z0-9_]{0,62}$'
[[ "$POSTGRES_INITDB_USER" =~ $role_pattern ]] ||
    fail "POSTGRES_INITDB_USER must be a lowercase PostgreSQL role identifier"
[[ "$POSTGRES_USER" =~ $role_pattern ]] ||
    fail "POSTGRES_USER must be a lowercase PostgreSQL role identifier"
[[ "$POSTGRES_DB" =~ $role_pattern ]] ||
    fail "POSTGRES_DB must be a lowercase PostgreSQL database identifier"
[[ "$POSTGRES_INITDB_USER" != "$POSTGRES_USER" ]] ||
    fail "PostgreSQL bootstrap and NetAxis runtime roles must be different"
[[ "$NETAXIS_DEPLOYMENT_NAME" =~ ^[a-z0-9][a-z0-9_-]*$ ]] ||
    fail "NETAXIS_DEPLOYMENT_NAME must use lowercase letters, digits, hyphens, or underscores"

INIT_SCRIPT="${REPO_ROOT}/config/postgres/10-create-netaxis-app-user.sh"
[[ -f "$INIT_SCRIPT" && -x "$INIT_SCRIPT" && ! -L "$INIT_SCRIPT" ]] ||
    fail "PostgreSQL role initialization script must exist as an executable regular file"

[[ "$NETAXIS_IMAGE" =~ ^gnsoftlab/netaxis(:v?[0-9][A-Za-z0-9._-]*|@sha256:[A-Fa-f0-9]{64})$ ]] ||
    fail "NETAXIS_IMAGE must be a versioned gnsoftlab/netaxis tag or sha256 digest"
[[ "$POSTGRES_IMAGE" =~ ^postgres(:[A-Za-z0-9][A-Za-z0-9._-]*|@sha256:[A-Fa-f0-9]{64})$ ]] ||
    fail "POSTGRES_IMAGE must reference an explicit postgres tag or sha256 digest"

case "$POSTGRES_SSLMODE" in
    disable|allow|prefer|require|verify-ca|verify-full)
        ;;
    *)
        fail "POSTGRES_SSLMODE has an unsupported value"
        ;;
esac

[[ "$NETAXIS_BIND_ADDRESS" == "127.0.0.1" ]] ||
    fail "This installer currently supports loopback-only binding (127.0.0.1)"
[[ "$NETAXIS_HOST_PORT" =~ ^[0-9]{1,5}$ ]] ||
    fail "NETAXIS_HOST_PORT must be a numeric TCP port"
port_number=$((10#$NETAXIS_HOST_PORT))
(( port_number >= 1 && port_number <= 65535 )) ||
    fail "NETAXIS_HOST_PORT must be between 1 and 65535"

[[ -n "$NETAXIS_LICENSE_FILE" ]] ||
    fail "NETAXIS_LICENSE_FILE must not be empty"

if [[ "$NETAXIS_LICENSE_FILE" == /* ]]; then
    LICENSE_PATH="$NETAXIS_LICENSE_FILE"
else
    LICENSE_PATH="${REPO_ROOT}/${NETAXIS_LICENSE_FILE}"
fi

[[ -f "$LICENSE_PATH" && -r "$LICENSE_PATH" && -s "$LICENSE_PATH" ]] ||
    fail "Customer license file is missing, unreadable, or empty: $LICENSE_PATH"

command -v docker >/dev/null 2>&1 || fail "Docker CLI is required"
docker info >/dev/null 2>&1 || fail "Docker Engine is not running or is inaccessible"
docker compose version >/dev/null 2>&1 || fail "Docker Compose plugin is required"

if [[ "$IMAGE_MODE" == "local" ]]; then
    docker image inspect "$NETAXIS_IMAGE" >/dev/null 2>&1 ||
        fail "NetAxis image is not available locally: $NETAXIS_IMAGE"
    docker image inspect "$POSTGRES_IMAGE" >/dev/null 2>&1 ||
        fail "PostgreSQL image is not available locally: $POSTGRES_IMAGE"
fi

cd "$REPO_ROOT"
export COMPOSE_PROJECT_NAME="$NETAXIS_DEPLOYMENT_NAME"

# Quiet mode avoids printing resolved environment values, which include secrets.
docker compose config --quiet ||
    fail "Docker Compose configuration validation failed"

# Include stopped containers: a fresh install must not adopt or recreate an
# existing project instance. Upgrades are handled by a separate procedure.
existing_containers="$(docker compose ps --all -q)"
[[ -z "$existing_containers" ]] ||
    fail "This Compose project already has containers. Use the documented operations/upgrade workflow; fresh install will not recreate them."

# PostgreSQL init scripts only execute for an empty data directory. Refuse to
# attach an old volume to a fresh install rather than silently skipping role
# creation or touching existing customer data.
expected_volume="${NETAXIS_DEPLOYMENT_NAME}_postgres_data"
matching_volumes="$(docker volume ls -q --filter "name=${expected_volume}")"
while IFS= read -r volume_name; do
    [[ -z "$volume_name" ]] && continue
    [[ "$volume_name" != "$expected_volume" ]] ||
        fail "Persistent PostgreSQL volume ${expected_volume} already exists. Fresh initialization is refused; use a controlled migration or recovery procedure."
done <<< "$matching_volumes"

if [[ "$IMAGE_MODE" == "pull" ]]; then
    printf 'Pulling the configured NetAxis and PostgreSQL images...\n'
    docker compose pull

    printf 'Starting NetAxis and PostgreSQL services...\n'
    docker compose up -d
else
    printf 'Using locally available NetAxis and PostgreSQL images (no registry pulls)...\n'
    printf 'Starting NetAxis and PostgreSQL services...\n'
    docker compose up -d --pull never
fi
printf 'Waiting for PostgreSQL and NetAxis health checks...\n'
for ((attempt = 1; attempt <= 60; attempt++)); do
    postgres_id="$(docker compose ps -q postgres)"
    netaxis_id="$(docker compose ps -q netaxis)"

    if [[ -n "$postgres_id" && -n "$netaxis_id" ]]; then
        postgres_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$postgres_id")"
        netaxis_health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$netaxis_id")"

        if [[ "$postgres_health" == "healthy" && "$netaxis_health" == "healthy" ]]; then
            printf '\nNetAxis and PostgreSQL report healthy.\n'
            printf 'Local application endpoint: http://127.0.0.1:%s/\n' "$NETAXIS_HOST_PORT"
            printf 'Configure an HTTPS reverse proxy before exposing operator or device access.\n'
            exit 0
        fi

        postgres_state="$(docker inspect --format '{{.State.Status}}' "$postgres_id")"
        netaxis_state="$(docker inspect --format '{{.State.Status}}' "$netaxis_id")"

        if [[ "$postgres_state" == "exited" || "$postgres_state" == "dead" ||
              "$netaxis_state" == "exited" || "$netaxis_state" == "dead" ]]; then
            docker compose ps --all || true
            fail "A service exited during startup. The stack was left in place for inspection."
        fi
    fi

    sleep 5
done

docker compose ps --all || true
fail "Timed out waiting for healthy services. The stack was left in place; inspect it before taking further action."
