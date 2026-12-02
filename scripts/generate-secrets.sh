#!/usr/bin/env bash
set -Eeuo pipefail
set +x

# Create a new .env from the tracked example without overwriting an existing
# file. Secret values are generated in memory and are never printed.

umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

ENV_FILE="${1:-${REPO_ROOT}/.env}"
TEMPLATE_FILE="${2:-${REPO_ROOT}/.env.example}"

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

[[ -r "$TEMPLATE_FILE" ]] || fail "Template not found or unreadable: $TEMPLATE_FILE"
command -v openssl >/dev/null 2>&1 || fail "openssl is required"

ENV_DIR="$(dirname -- "$ENV_FILE")"
[[ -d "$ENV_DIR" ]] || fail "Destination directory does not exist: $ENV_DIR"
[[ ! -e "$ENV_FILE" ]] || fail "Refusing to overwrite existing file: $ENV_FILE"

POSTGRES_INITDB_PASSWORD="$(openssl rand -hex 32)"
POSTGRES_PASSWORD="$(openssl rand -hex 32)"
JWT_ADMIN_SECRET="$(openssl rand -hex 32)"
JWT_DEVICE_SECRET="$(openssl rand -hex 32)"
ADMIN_PASSWORD="$(openssl rand -hex 32)"

for secret in "$POSTGRES_INITDB_PASSWORD" "$POSTGRES_PASSWORD" "$JWT_ADMIN_SECRET" "$JWT_DEVICE_SECRET" "$ADMIN_PASSWORD"; do
    [[ "$secret" =~ ^[a-f0-9]{64}$ ]] ||
        fail "openssl returned an unexpected secret format"
done

TMP_FILE="$(mktemp "${ENV_DIR%/}/.netaxis-env.XXXXXX")"
cleanup() {
    [[ -z "${TMP_FILE:-}" ]] || rm -f -- "$TMP_FILE"
}
trap cleanup EXIT

count_initdb=0
count_postgres=0
count_admin=0
count_device=0
count_admin_password=0

while IFS= read -r line || [[ -n "$line" ]]; do
    key="${line%%=*}"

    case "$key" in
        POSTGRES_INITDB_PASSWORD)
            ((count_initdb += 1))
            printf 'POSTGRES_INITDB_PASSWORD=%s\n' "$POSTGRES_INITDB_PASSWORD" >> "$TMP_FILE"
            ;;
        POSTGRES_PASSWORD)
            ((count_postgres += 1))
            printf 'POSTGRES_PASSWORD=%s\n' "$POSTGRES_PASSWORD" >> "$TMP_FILE"
            ;;
        JWT_ADMIN_SECRET)
            ((count_admin += 1))
            printf 'JWT_ADMIN_SECRET=%s\n' "$JWT_ADMIN_SECRET" >> "$TMP_FILE"
            ;;
        JWT_DEVICE_SECRET)
            ((count_device += 1))
            printf 'JWT_DEVICE_SECRET=%s\n' "$JWT_DEVICE_SECRET" >> "$TMP_FILE"
            ;;
        ADMIN_PASSWORD)
            ((count_admin_password += 1))
            printf 'ADMIN_PASSWORD=%s\n' "$ADMIN_PASSWORD" >> "$TMP_FILE"
            ;;
        *)
            printf '%s\n' "$line" >> "$TMP_FILE"
            ;;
    esac
done < "$TEMPLATE_FILE"

[[ "$count_initdb" -eq 1 ]] || fail "Template must contain exactly one POSTGRES_INITDB_PASSWORD entry"
[[ "$count_postgres" -eq 1 ]] || fail "Template must contain exactly one POSTGRES_PASSWORD entry"
[[ "$count_admin" -eq 1 ]] || fail "Template must contain exactly one JWT_ADMIN_SECRET entry"
[[ "$count_device" -eq 1 ]] || fail "Template must contain exactly one JWT_DEVICE_SECRET entry"
[[ "$count_admin_password" -eq 1 ]] ||
    fail "Template must contain exactly one ADMIN_PASSWORD entry"

chmod 0600 "$TMP_FILE"

ln -- "$TMP_FILE" "$ENV_FILE" ||
    fail "Could not create $ENV_FILE (it may already exist)"

unset POSTGRES_INITDB_PASSWORD POSTGRES_PASSWORD
unset JWT_ADMIN_SECRET JWT_DEVICE_SECRET ADMIN_PASSWORD

rm -f -- "$TMP_FILE"
TMP_FILE=""

printf 'Created %s with independent database, JWT, and administrator bootstrap secrets (mode 0600).\n' "$ENV_FILE"
printf 'Review NETAXIS_IMAGE and NETAXIS_LICENSE_FILE before starting the stack.\n'
