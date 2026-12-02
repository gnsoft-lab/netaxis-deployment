#!/usr/bin/env bash
set -Eeuo pipefail
set +x
umask 077

# Installs an already-issued customer license file.
# This script does not issue, sign, or cryptographically validate the license.

DEFAULT_LICENSE_PATH="/opt/netaxis/license/license.bin"
DESTINATION="${NETAXIS_LICENSE_FILE:-$DEFAULT_LICENSE_PATH}"
REPLACE_EXISTING=0

usage() {
    cat <<EOF
Usage:
  $0 [--replace] <source-license-file> [destination-path]

Options:
  --replace       Replace an existing license after creating a verified,
                  timestamped backup.
  --help, -h      Show this help.

Environment:
  NETAXIS_LICENSE_FILE  Host destination (default: $DEFAULT_LICENSE_PATH)

The destination must be an absolute path. The default NetAxis directory is
created securely if it does not exist. Custom destination directories must
already exist and must be root-owned and not writable by group or others.

The installed file is mode 0600. The application performs license signature
and product validation when it reads the file. This installer does not contact
the licensing portal and does not restart or recreate Docker containers.
EOF
}

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --replace) REPLACE_EXISTING=1; shift ;;
        --help|-h) usage; exit 0 ;;
        --) shift; break ;;
        -*) fail "Unknown option: $1" ;;
        *) break ;;
    esac
done

[[ $# -ge 1 && $# -le 2 ]] || { usage; exit 2; }
SOURCE_FILE="$1"
[[ $# -ne 2 ]] || DESTINATION="$2"

[[ $EUID -eq 0 ]] || fail "Run this installer as root (for example: sudo $0)"
[[ -f "$SOURCE_FILE" && -r "$SOURCE_FILE" ]] ||
    fail "Source license must be an existing readable regular file"
[[ -s "$SOURCE_FILE" ]] || fail "Source license file is empty"
[[ "$DESTINATION" == /* ]] || fail "Destination path must be absolute"
[[ "$DESTINATION" != *$'\n'* && "$DESTINATION" != *$'\r'* ]] ||
    fail "Destination path must not contain newline characters"
[[ "$(basename -- "$DESTINATION")" == "license.bin" ]] ||
    fail "Destination filename must be license.bin"

SOURCE_REAL="$(realpath -e -- "$SOURCE_FILE")"
DESTINATION_DIR="$(dirname -- "$DESTINATION")"

if [[ "$DESTINATION" == "$DEFAULT_LICENSE_PATH" ]]; then
    [[ -d /opt && ! -L /opt ]] || fail "/opt must be a real directory"
    for directory in /opt/netaxis /opt/netaxis/license; do
        if [[ ! -e "$directory" && ! -L "$directory" ]]; then
            mkdir -m 0700 -- "$directory" ||
                fail "Could not create directory: $directory"
        fi
        [[ -d "$directory" && ! -L "$directory" ]] ||
            fail "Directory must be a real directory, not a symlink: $directory"
        [[ "$(stat -c '%u' -- "$directory")" == "0" ]] ||
            fail "Directory must be owned by root: $directory"
        mode="$(stat -c '%a' -- "$directory")"
        (( (8#$mode & 022) == 0 )) ||
            fail "Directory must not be group/other writable: $directory"
    done
else
    [[ -d "$DESTINATION_DIR" && ! -L "$DESTINATION_DIR" ]] ||
        fail "Custom destination directory must already exist and not be a symlink"
    [[ "$(stat -c '%u' -- "$DESTINATION_DIR")" == "0" ]] ||
        fail "Custom destination directory must be owned by root"
    mode="$(stat -c '%a' -- "$DESTINATION_DIR")"
    (( (8#$mode & 022) == 0 )) ||
        fail "Custom destination directory must not be group/other writable"
fi

DESTINATION_DIR_REAL="$(realpath -e -- "$DESTINATION_DIR")"
DESTINATION_REAL="${DESTINATION_DIR_REAL}/license.bin"
[[ "$SOURCE_REAL" != "$DESTINATION_REAL" ]] ||
    fail "Source and destination refer to the same file"
[[ ! -L "$DESTINATION_REAL" ]] ||
    fail "Destination is a symbolic link; refusing to follow it"

LOCK_FILE="${DESTINATION_DIR_REAL}/.netaxis-license-install.lock"
[[ ! -L "$LOCK_FILE" ]] || fail "Installer lock path is a symbolic link"
exec {LOCK_FD}>>"$LOCK_FILE" || fail "Could not open installer lock"
chmod 0600 "$LOCK_FILE"
flock -n "$LOCK_FD" || fail "Another license installation is already running"

TMP_FILE="$(mktemp "${DESTINATION_DIR_REAL}/.netaxis-license.XXXXXX")"
BACKUP_TMP=""
cleanup() {
    [[ -z "$TMP_FILE" ]] || rm -f -- "$TMP_FILE"
    [[ -z "$BACKUP_TMP" ]] || rm -f -- "$BACKUP_TMP"
}
trap cleanup EXIT

cp -- "$SOURCE_REAL" "$TMP_FILE"
[[ -s "$TMP_FILE" ]] || fail "Copied license file is empty"
chown root:root "$TMP_FILE"
chmod 0600 "$TMP_FILE"

if [[ -e "$DESTINATION_REAL" ]]; then
    [[ -f "$DESTINATION_REAL" ]] ||
        fail "Destination exists and is not a regular file"
    [[ "$REPLACE_EXISTING" -eq 1 ]] ||
        fail "License already exists; use --replace to replace it"

    BACKUP_SUFFIX="$(date -u +%Y%m%dT%H%M%SZ)"
    BACKUP_PATH="${DESTINATION_REAL}.backup.${BACKUP_SUFFIX}"
    [[ ! -e "$BACKUP_PATH" && ! -L "$BACKUP_PATH" ]] ||
        fail "Backup already exists; refusing to overwrite: $BACKUP_PATH"

    BACKUP_TMP="$(mktemp "${DESTINATION_DIR_REAL}/.netaxis-license-backup.XXXXXX")"
    cp -- "$DESTINATION_REAL" "$BACKUP_TMP"
    chown root:root "$BACKUP_TMP"
    chmod 0600 "$BACKUP_TMP"
    cmp -s -- "$DESTINATION_REAL" "$BACKUP_TMP" ||
        fail "Could not verify backup; existing license was not changed"
    ln -- "$BACKUP_TMP" "$BACKUP_PATH" ||
        fail "Could not publish backup; existing license was not changed"
    rm -f -- "$BACKUP_TMP"
    BACKUP_TMP=""

    mv -fT -- "$TMP_FILE" "$DESTINATION_REAL" ||
        fail "Could not replace license; previous license backup remains at $BACKUP_PATH"
else
    ln -- "$TMP_FILE" "$DESTINATION_REAL" ||
        fail "Could not publish license; destination may already exist"
    rm -f -- "$TMP_FILE"
fi
TMP_FILE=""

printf 'Installed customer license at %s (owner root:root, mode 0600).\n' "$DESTINATION_REAL"
if [[ -n "${BACKUP_PATH:-}" ]]; then
    printf 'Previous license backup: %s\n' "$BACKUP_PATH"
fi
printf 'The NetAxis application will validate the license when it reads the file.\n'
printf 'If NetAxis is already running, recreate only that service after installation:\n'
printf '  docker compose up -d --no-build --force-recreate netaxis\n'
