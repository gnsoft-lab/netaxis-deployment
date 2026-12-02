#!/usr/bin/env bash
# NetAxis Community License Installer – hardened v6.2 Docker candidate
# Requests a license from the GNSOFTLAB portal, verifies the artifact checksum,
# and installs it for the NetAxis runtime. Cryptographic signature validation
# remains the responsibility of the NetAxis licensing framework.

set -euo pipefail
umask 077

PORTAL_BASE_URL="${NETAXIS_LICENSE_PORTAL_URL:-https://license.gnsoftlab.com}"
DEFAULT_LICENSE_PATH="/opt/netaxis/license/license.bin"
LICENSE_PATH="${NETAXIS_LICENSE_FILE:-$DEFAULT_LICENSE_PATH}"
LICENSE_GROUP="${NETAXIS_LICENSE_GROUP:-root}"
REPLACE_EXISTING=0
VALIDATE_ONLY=0
RESPONSE_PATH=""
METADATA_PATH=""
CURL_CONFIG_PATH=""
TMP_PATH=""
LOCK_PATH=""
LOCK_FD=""
ORIGINAL_SNAPSHOT=""

# Bound portal responses and backups to limit disk use from malformed or compromised endpoints.
MAX_ISSUE_RESPONSE_BYTES=65536       # 64 KiB JSON metadata response
MAX_LICENSE_ARTIFACT_BYTES=1048576   # 1 MiB license artifact
MAX_EXISTING_LICENSE_BACKUP_BYTES=1048576 # 1 MiB existing-license backup

usage() {
    cat <<'EOF_USAGE'
Usage:
  install-netaxis-license.sh [--portal-url URL] [--license-path PATH] [--replace]
  install-netaxis-license.sh --validate-path [--license-path PATH]
  install-netaxis-license.sh --help

Requests a NetAxis Community license, downloads the issued artifact, verifies
its SHA-256 checksum, and installs it. The script does not verify the license
signature; the NetAxis licensing framework must do that at runtime.

Options:
  --portal-url URL    Override the License Portal base URL.
  --license-path PATH Override the absolute destination license path.
  --replace           Replace an existing license after the new artifact passes
                      validation. The previous license is atomically published as a
                      timestamped backup alongside the destination.
  --validate-path     Validate the destination path without modifying anything.
  --help, -h          Show this help.

Environment:
  NETAXIS_LICENSE_PORTAL_URL  Portal base URL (default: https://license.gnsoftlab.com)
  NETAXIS_LICENSE_FILE        Absolute host destination (default: /opt/netaxis/license/license.bin)
  NETAXIS_LICENSE_GROUP       Installed file group metadata (default: root)

Docker deployment:
  Host license:      /opt/netaxis/license/license.bin
  Container license: /etc/netaxis/license/license.bin
  Required mount:    /opt/netaxis/license/license.bin:/etc/netaxis/license/license.bin:ro
  Required setting:  NETAXIS_LICENSE_PATH=/etc/netaxis/license/license.bin

Install the license on the Docker host before the first Docker Compose deployment.
The installer does not build images, run Docker Compose, or restart/recreate containers.
The NetAxis container must run with an effective user that can read the host-mounted
0600 license file (root when using the default permissions).
The installer never changes permissions or ownership of an existing directory.
The installed license is mode 0600; group ownership does not grant group read access.
Installation runs are serialized with flock. This coordinates installer instances; it does not defend against a malicious process running as root.
Custom destinations require an existing root-owned parent directory that is not group/other writable and has no symlinked path components.
The production portal must use HTTPS. HTTP is permitted only for localhost or
a literal loopback IP, for local development/testing. Redirects are not followed.
Requires curl 8.4.0 or newer for reliable transfer-time size enforcement.
Issuance JSON responses are limited to 64 KiB; license artifacts and existing-license backups are limited to 1 MiB.
EOF_USAGE
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

cleanup() {
    # Best-effort cleanup must not hide the installer's original exit status.
    local path
    for path in "$TMP_PATH" "$RESPONSE_PATH" "$METADATA_PATH" "$CURL_CONFIG_PATH"; do
        [[ -n "$path" ]] || continue
        if [[ -e "$path" || -L "$path" ]]; then
            if ! rm -f -- "$path"; then
                printf 'WARNING: could not remove temporary file: %s\n' "$path" >&2
            fi
        fi
    done
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
    case "$1" in
        --portal-url)
            [[ $# -ge 2 && -n "$2" ]] || die "--portal-url requires a value"
            PORTAL_BASE_URL="$2"
            shift 2
            ;;
        --license-path)
            [[ $# -ge 2 && -n "$2" ]] || die "--license-path requires a value"
            LICENSE_PATH="$2"
            shift 2
            ;;
        --replace)
            REPLACE_EXISTING=1
            shift
            ;;
        --validate-path)
            VALIDATE_ONLY=1
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1"
            ;;
    esac
done

[[ $EUID -eq 0 ]] || die "run this installer as root (for example: sudo $0)"
command -v curl >/dev/null 2>&1 || die "curl is required"
command -v python3 >/dev/null 2>&1 || die "python3 is required"
command -v getent >/dev/null 2>&1 || die "getent is required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required"
command -v awk >/dev/null 2>&1 || die "awk is required"
command -v mktemp >/dev/null 2>&1 || die "mktemp is required"
command -v mv >/dev/null 2>&1 || die "mv is required"
command -v mkdir >/dev/null 2>&1 || die "mkdir is required"
command -v stat >/dev/null 2>&1 || die "stat is required"
command -v chown >/dev/null 2>&1 || die "chown is required"
command -v chmod >/dev/null 2>&1 || die "chmod is required"
command -v date >/dev/null 2>&1 || die "date is required"
command -v basename >/dev/null 2>&1 || die "basename is required"
command -v dirname >/dev/null 2>&1 || die "dirname is required"
command -v flock >/dev/null 2>&1 || die "flock is required"
command -v ln >/dev/null 2>&1 || die "ln is required"

[[ "$LICENSE_PATH" == /* ]] || die "license path must be absolute"
[[ "$LICENSE_PATH" != *$'\n'* && "$LICENSE_PATH" != *$'\r'* ]] || die "license path must not contain newline characters"
case "/$LICENSE_PATH/" in
    */../*) die "license path must not contain '..' path components" ;;
esac
[[ "$LICENSE_PATH" != "/" ]] || die "license path cannot be /"
[[ "$(basename -- "$LICENSE_PATH")" == "license.bin" ]] || die "license filename must be license.bin"
LICENSE_DIR="$(dirname -- "$LICENSE_PATH")"
[[ "$LICENSE_DIR" != "/" ]] || die "refusing to use / as the license directory"

getent group "$LICENSE_GROUP" >/dev/null 2>&1 || die "group '$LICENSE_GROUP' does not exist"

# Validate portal scheme and authority before any network access. Plain HTTP is
# permitted only for localhost or a literal loopback IP used by local tests.
PORTAL_SCHEME="$(python3 - "$PORTAL_BASE_URL" <<'PYPORTAL'
import ipaddress, sys
from urllib.parse import urlsplit
u = urlsplit(sys.argv[1])
if u.scheme not in ("https", "http") or not u.hostname:
    raise SystemExit(1)
if u.username is not None or u.password is not None or u.query or u.fragment:
    raise SystemExit(1)
if u.path not in ("", "/"):
    raise SystemExit(1)
try:
    _ = u.port
except ValueError:
    raise SystemExit(1)
if u.scheme == "http":
    host = u.hostname.rstrip(".").lower()
    ok = host == "localhost"
    try:
        ok = ok or ipaddress.ip_address(host).is_loopback
    except ValueError:
        pass
    if not ok:
        raise SystemExit(1)
print(u.scheme)
PYPORTAL
)" || die "invalid portal URL; use HTTPS (HTTP only for localhost or literal loopback IP)"

# Reject symlinked components and unsafe directories. All ancestors must be
# root-owned; writable sticky ancestors such as /tmp are allowed, but the
# actual license directory must be root-owned and not group/other writable.
validate_secure_directory() {
    python3 - "$1" <<'PYDIR'
import os, stat, sys
path = os.path.abspath(sys.argv[1])
if not os.path.isdir(path):
    raise SystemExit(1)
cur = os.sep
for part in path.split(os.sep):
    if not part:
        continue
    cur = os.path.join(cur, part)
    st = os.lstat(cur)
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        raise SystemExit(2)
    if st.st_uid != 0:
        raise SystemExit(3)
    if st.st_mode & 0o022 and not (st.st_mode & stat.S_ISVTX and st.st_uid == 0):
        raise SystemExit(4)
st = os.stat(path, follow_symlinks=False)
if st.st_uid != 0 or (st.st_mode & 0o022):
    raise SystemExit(5)
PYDIR
}

validate_portal_origin() {
    python3 - "$PORTAL_BASE_URL" "$1" <<'PYORIGIN'
import sys
from urllib.parse import urlsplit, unquote
base = urlsplit(sys.argv[1])
raw = sys.argv[2]
if not raw.startswith("/") or raw.startswith("//"):
    raise SystemExit(1)
if any(ord(c) < 33 or ord(c) == 127 for c in raw) or "\\" in raw:
    raise SystemExit(1)
u = urlsplit(raw)
if u.scheme or u.netloc or u.query or u.fragment:
    raise SystemExit(1)
decoded = unquote(u.path)
if "\\" in decoded or any(x == ".." for x in decoded.split("/")):
    raise SystemExit(1)
print(base.scheme + "://" + base.netloc + raw)
PYORIGIN
}

# A persistent lock file coordinates installer instances. The lock is held
# throughout network issuance, download, backup, and publication. It is not a
# defense against a malicious process running as root; directory ownership and
# permissions are part of the trust boundary.
acquire_install_lock() {
    LOCK_PATH="${LICENSE_DIR}/.netaxis-license-install.lock"
    [[ ! -L "$LOCK_PATH" ]] || die "installer lock path is a symbolic link"
    if [[ -e "$LOCK_PATH" ]]; then
        [[ -f "$LOCK_PATH" ]] || die "installer lock path is not a regular file"
        local lock_uid lock_mode
        lock_uid="$(stat -c '%u' -- "$LOCK_PATH")"
        lock_mode="$(stat -c '%a' -- "$LOCK_PATH")"
        [[ "$lock_uid" == 0 ]] || die "installer lock file is not owned by root"
        # Reject group/other access to the lock file.
        (( (8#$lock_mode & 077) == 0 )) || die "installer lock file has unsafe permissions"
    fi
    exec {LOCK_FD}>>"$LOCK_PATH" || die "could not open installer lock file"
    chmod 0600 -- "$LOCK_PATH" || die "could not secure installer lock file"
    flock -n "$LOCK_FD" || die "another NetAxis license installation is already running"
}

# Copy the current license into a private temporary file in the same directory,
# verify that the source did not change while copying, then publish the backup
# with link(2). Creating a hard link at the final name is atomic and fails if
# that name already exists; unlike mv, it cannot overwrite an older backup.
# Prints a stable source snapshot token used for the pre-publication recheck.
create_atomic_backup() {
    local source="$1" backup="$2" group_name="$3"
    python3 - "$source" "$backup" "$group_name" "$MAX_EXISTING_LICENSE_BACKUP_BYTES" <<'PYBACKUP'
import grp, hashlib, os, stat, sys, tempfile
source, backup, group_name, max_bytes_text = sys.argv[1:]
max_bytes = int(max_bytes_text)
gid = grp.getgrnam(group_name).gr_gid
src_fd = None
tmp_path = None
try:
    src_fd = os.open(source, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    before = os.fstat(src_fd)
    if not stat.S_ISREG(before.st_mode):
        raise RuntimeError("existing license is not a regular file")
    if before.st_size > max_bytes:
        raise RuntimeError("existing license exceeds the 1 MiB backup limit")
    directory = os.path.dirname(backup)
    fd, tmp_path = tempfile.mkstemp(prefix=".license-backup.", dir=directory)
    digest = hashlib.sha256()
    with os.fdopen(fd, "wb", closefd=True) as out:
        copied = 0
        while True:
            block = os.read(src_fd, 64 * 1024)
            if not block:
                break
            copied += len(block)
            if copied > max_bytes:
                raise RuntimeError("existing license grew beyond the 1 MiB backup limit")
            out.write(block)
            digest.update(block)
        out.flush()
        os.fsync(out.fileno())
        os.fchown(out.fileno(), 0, gid)
        os.fchmod(out.fileno(), 0o600)
        os.fsync(out.fileno())
    after = os.fstat(src_fd)
    fields = ("st_dev", "st_ino", "st_size", "st_mtime_ns", "st_ctime_ns")
    if any(getattr(before, f) != getattr(after, f) for f in fields):
        raise RuntimeError("existing license changed while backup was being created")
    # link() is an atomic no-overwrite publication on the same filesystem.
    os.link(tmp_path, backup, follow_symlinks=False)
    os.unlink(tmp_path)
    tmp_path = None
    dir_fd = os.open(directory, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
    try:
        os.fsync(dir_fd)
    finally:
        os.close(dir_fd)
    snapshot = ":".join(str(getattr(after, f)) for f in fields)
    print(snapshot + ":" + digest.hexdigest())
except FileExistsError:
    raise SystemExit("backup path already exists; refusing to overwrite it")
except Exception as exc:
    print("backup creation failed: " + str(exc), file=sys.stderr)
    raise SystemExit(1)
finally:
    if src_fd is not None:
        os.close(src_fd)
    if tmp_path is not None:
        try:
            os.unlink(tmp_path)
        except FileNotFoundError:
            pass
PYBACKUP
}

# Re-open the destination without following symlinks and compare its identity
# and metadata with the snapshot taken during backup creation.
verify_destination_snapshot() {
    local source="$1" expected="$2"
    python3 - "$source" "$expected" <<'PYSNAPSHOT'
import os, stat, sys
path, expected = sys.argv[1:]
try:
    fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    st = os.fstat(fd)
    os.close(fd)
except Exception:
    raise SystemExit(1)
if not stat.S_ISREG(st.st_mode):
    raise SystemExit(1)
fields = ("st_dev", "st_ino", "st_size", "st_mtime_ns", "st_ctime_ns")
actual = ":".join(str(getattr(st, f)) for f in fields)
if actual != expected:
    raise SystemExit(1)
PYSNAPSHOT
}

# Flush a verified downloaded artifact before publication. Directory fsync is
# performed after the final name is published so the rename/link is durable.
fsync_file() {
    python3 - "$1" <<'PYFSYNCFILE'
import os, stat, sys
path = sys.argv[1]
fd = os.open(path, os.O_RDWR | getattr(os, "O_NOFOLLOW", 0))
try:
    st = os.fstat(fd)
    if not stat.S_ISREG(st.st_mode):
        raise SystemExit("temporary license artifact is not a regular file")
    os.fsync(fd)
finally:
    os.close(fd)
PYFSYNCFILE
}

fsync_directory() {
    python3 - "$1" <<'PYFSYNCDIR'
import os, sys
fd = os.open(sys.argv[1], os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
try:
    os.fsync(fd)
finally:
    os.close(fd)
PYFSYNCDIR
}

# Directory policy:
# - For the standard destination, create only the known NetAxis directory
#   components if missing. Never change permissions/ownership on existing dirs.
# - After creating a directory, synchronize the new directory and its parent
#   so the directory entry and its metadata are durable before proceeding.
# - For custom destinations, the parent must already exist and be a real
#   directory (not a symlink). No arbitrary directory creation or chmod/chown.
if [[ "$VALIDATE_ONLY" -eq 1 ]]; then
    if [[ "$LICENSE_PATH" == "$DEFAULT_LICENSE_PATH" ]]; then
        [[ -d /opt && ! -L /opt ]] || die "/opt must be a real directory, not a symlink"
        validate_secure_directory /opt || die "/opt has unsafe ownership or permissions"
        if [[ -e /opt/netaxis || -L /opt/netaxis ]]; then
            [[ -d /opt/netaxis && ! -L /opt/netaxis ]] || die "/opt/netaxis must be a real directory, not a symlink"
            validate_secure_directory /opt/netaxis || die "/opt/netaxis has unsafe ownership or permissions"
        fi
        if [[ -e /opt/netaxis/license || -L /opt/netaxis/license ]]; then
            [[ -d /opt/netaxis/license && ! -L /opt/netaxis/license ]] || die "/opt/netaxis/license must be a real directory, not a symlink"
            validate_secure_directory /opt/netaxis/license || die "/opt/netaxis/license has unsafe ownership or permissions"
        fi
    else
        [[ -d "$LICENSE_DIR" && ! -L "$LICENSE_DIR" ]] || die "custom license parent must already exist and must not be a symlink"
        validate_secure_directory "$LICENSE_DIR" || die "custom license parent has unsafe ownership, permissions, or symlink components"
    fi
    if [[ -L "$LICENSE_PATH" ]]; then
        die "destination is a symbolic link; refusing to follow it"
    fi
    if [[ -e "$LICENSE_PATH" ]]; then
        [[ -f "$LICENSE_PATH" ]] || die "destination exists and is not a regular file"
        [[ "$REPLACE_EXISTING" -eq 1 ]] || die "license already exists at '$LICENSE_PATH'; use --replace to replace it"
    fi
    printf 'Path validation passed.\n'
    printf 'Destination: %s\n' "$LICENSE_PATH"
    printf 'Parent:      %s\n' "$LICENSE_DIR"
    printf 'No filesystem changes were made.\n'
    exit 0
fi

CURL_VERSION_OUTPUT="$(curl --version)" || die "could not determine curl version"
python3 - "$CURL_VERSION_OUTPUT" <<'PYCURLVERSION' || die "curl 8.4.0 or newer is required for safe response-size enforcement"
import re, sys
first_line = sys.argv[1].splitlines()[0] if sys.argv[1].splitlines() else ""
m = re.match(r"curl\s+(\d+)\.(\d+)\.(\d+)(?:\s|$)", first_line)
if not m or tuple(map(int, m.groups())) < (8, 4, 0):
    raise SystemExit(1)
PYCURLVERSION

if [[ "$LICENSE_PATH" == "$DEFAULT_LICENSE_PATH" ]]; then
    [[ -d /opt && ! -L /opt ]] || die "/opt must be a real directory, not a symlink"
    validate_secure_directory /opt || die "/opt has unsafe ownership or permissions"
    if [[ ! -e /opt/netaxis && ! -L /opt/netaxis ]]; then
        mkdir -m 0755 -- /opt/netaxis || die "could not create /opt/netaxis"
        fsync_directory /opt/netaxis || die "could not synchronize newly created /opt/netaxis"
        fsync_directory /opt || die "could not synchronize /opt after creating /opt/netaxis"
    fi
    [[ -d /opt/netaxis && ! -L /opt/netaxis ]] || die "/opt/netaxis must be a real directory, not a symlink"
    validate_secure_directory /opt/netaxis || die "/opt/netaxis has unsafe ownership or permissions"
    if [[ ! -e /opt/netaxis/license && ! -L /opt/netaxis/license ]]; then
        mkdir -m 0700 -- /opt/netaxis/license || die "could not create /opt/netaxis/license"
        chown root:"$LICENSE_GROUP" -- /opt/netaxis/license || die "could not set ownership on newly created license directory"
        fsync_directory /opt/netaxis/license || die "could not synchronize newly created license directory"
        fsync_directory /opt/netaxis || die "could not synchronize /opt/netaxis after creating its license directory"
    fi
    [[ -d /opt/netaxis/license && ! -L /opt/netaxis/license ]] || die "/opt/netaxis/license must be a real directory, not a symlink"
    validate_secure_directory /opt/netaxis/license || die "/opt/netaxis/license has unsafe ownership or permissions"
else
    [[ -d "$LICENSE_DIR" && ! -L "$LICENSE_DIR" ]] || die "custom license parent must already exist and must not be a symlink"
    validate_secure_directory "$LICENSE_DIR" || die "custom license parent has unsafe ownership, permissions, or symlink components"
fi

# Serialize cooperating installer instances before examining or changing the
# destination. --validate-path remains read-only and intentionally takes no lock.
acquire_install_lock

if [[ -L "$LICENSE_PATH" ]]; then
    die "destination is a symbolic link; refusing to follow it"
fi
if [[ -e "$LICENSE_PATH" ]]; then
    [[ -f "$LICENSE_PATH" ]] || die "destination exists and is not a regular file"
    [[ "$REPLACE_EXISTING" -eq 1 || "$VALIDATE_ONLY" -eq 1 ]] || die "license already exists at '$LICENSE_PATH'; use --replace to replace it"
fi

read -r -p "Organization: " ORGANIZATION
read -r -p "Contact name: " CONTACT
read -r -p "Email: " EMAIL
[[ -n "$ORGANIZATION" ]] || die "organization must not be empty"
[[ -n "$CONTACT" ]] || die "contact name must not be empty"
[[ "$EMAIL" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] || die "enter a valid email address"

RESPONSE_PATH="$(mktemp)"
METADATA_PATH="$(mktemp)"
CURL_CONFIG_PATH="$(mktemp)"
chmod 0600 "$RESPONSE_PATH" "$METADATA_PATH" "$CURL_CONFIG_PATH"

ISSUE_URL="${PORTAL_BASE_URL%/}/api/v1/licenses/netaxis/community"
printf '\nRequesting NetAxis Community license...\n'
# Stream JSON directly from Python to curl. The request fields are not placed
# in curl arguments, environment variables, or a long-lived shell JSON variable.
if HTTP_STATUS="$(printf '%s\0%s\0%s' "$ORGANIZATION" "$CONTACT" "$EMAIL" | \
    python3 -c '
import json, sys
values = sys.stdin.buffer.read().split(b"\0")
if len(values) != 3:
    raise SystemExit("could not encode license request fields")
organization, contact, email = (value.decode("utf-8") for value in values)
print(json.dumps({"organization": organization, "contact": contact, "email": email}))
' | \
    curl --disable --noproxy '*' --proxy '' --silent --show-error --connect-timeout 10 --max-time 30 \
    --max-filesize "$MAX_ISSUE_RESPONSE_BYTES" \
    --proto "=$PORTAL_SCHEME" --max-redirs 0 \
    --header 'Content-Type: application/json' \
    --output "$RESPONSE_PATH" --write-out '%{http_code}' \
    --request POST --data-binary @- "$ISSUE_URL")"; then
    :
else
    CURL_EXIT_CODE=$?
    [[ "$CURL_EXIT_CODE" -ne 63 ]] || die "license portal response exceeds the 64 KiB limit"
    die "could not submit the license request or receive a valid portal response"
fi
[[ "$HTTP_STATUS" =~ ^2[0-9][0-9]$ ]] || die "license issuance failed (HTTP $HTTP_STATUS); portal response body suppressed"
[[ -s "$RESPONSE_PATH" ]] || die "license portal returned an empty response"
RESPONSE_SIZE="$(stat -c '%s' -- "$RESPONSE_PATH")"
[[ "$RESPONSE_SIZE" =~ ^[0-9]+$ ]] || die "could not determine license portal response size"
(( RESPONSE_SIZE <= MAX_ISSUE_RESPONSE_BYTES )) || die "license portal response exceeds the 64 KiB limit"

if ! python3 - "$RESPONSE_PATH" >"$METADATA_PATH" <<'PY'
import json
import re
import sys
from urllib.parse import urlsplit

try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    raise SystemExit("invalid JSON response")
if not isinstance(data, dict):
    raise SystemExit("invalid response object")

license_id = data.get("license_id")
if isinstance(license_id, int) and not isinstance(license_id, bool):
    license_id = str(license_id)
if not isinstance(license_id, str) or not re.fullmatch(r"[0-9]+", license_id):
    raise SystemExit("invalid license_id")

download_url = data.get("download_url")
if not isinstance(download_url, str) or not download_url.startswith("/") or download_url.startswith("//"):
    raise SystemExit("invalid download_url")
if any(ord(c) < 33 or ord(c) == 127 for c in download_url) or "\\" in download_url:
    raise SystemExit("invalid download_url")
try:
    path = urlsplit(download_url)
    from urllib.parse import unquote
    decoded_path = unquote(path.path)
except Exception:
    raise SystemExit("invalid download_url")
if path.scheme or path.netloc or path.query or path.fragment or not path.path.startswith("/"):
    raise SystemExit("download_url must be a same-origin absolute path without query or fragment")
if "\\" in decoded_path or any(part == ".." for part in decoded_path.split("/")):
    raise SystemExit("download_url contains an unsafe encoded path component")

token = data.get("download_token")
if not isinstance(token, str) or not re.fullmatch(r"[A-Za-z0-9._~+/=-]{1,4096}", token):
    raise SystemExit("invalid download_token")

checksum = data.get("artifact_sha256")
if not isinstance(checksum, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", checksum):
    raise SystemExit("invalid artifact_sha256")

for value in (license_id, download_url, token, checksum):
    print(value)
PY
then
    die "license portal returned invalid metadata"
fi
mapfile -t LICENSE_METADATA < "$METADATA_PATH"
[[ "${#LICENSE_METADATA[@]}" -eq 4 ]] || die "unexpected license portal metadata"
LICENSE_ID="${LICENSE_METADATA[0]}"
DOWNLOAD_URL_PATH="${LICENSE_METADATA[1]}"
DOWNLOAD_TOKEN="${LICENSE_METADATA[2]}"
EXPECTED_SHA256="${LICENSE_METADATA[3]}"
DOWNLOAD_URL="$(validate_portal_origin "$DOWNLOAD_URL_PATH")" || die "license portal returned a cross-origin or unsafe download URL"

TMP_PATH="$(mktemp "${LICENSE_DIR}/.license.bin.XXXXXX")"
chmod 0600 "$TMP_PATH"
chown root:"$LICENSE_GROUP" -- "$TMP_PATH" || die "could not set ownership on temporary license artifact"
printf 'License issued. ID: %s\nDownloading license artifact...\n' "$LICENSE_ID"

printf 'header = "Authorization: Bearer %s"\n' "$DOWNLOAD_TOKEN" > "$CURL_CONFIG_PATH"
if DOWNLOAD_STATUS="$(curl --disable --noproxy '*' --proxy '' --config "$CURL_CONFIG_PATH" --silent --show-error --connect-timeout 10 --max-time 30 \
    --max-filesize "$MAX_LICENSE_ARTIFACT_BYTES" \
    --proto "=$PORTAL_SCHEME" --max-redirs 0 \
    --output "$TMP_PATH" --write-out '%{http_code}' "$DOWNLOAD_URL")"; then
    :
else
    CURL_EXIT_CODE=$?
    [[ "$CURL_EXIT_CODE" -ne 63 ]] || die "license artifact exceeds the 1 MiB limit"
    die "could not download the license artifact"
fi
[[ "$DOWNLOAD_STATUS" == "200" ]] || die "license download failed (HTTP $DOWNLOAD_STATUS); response body suppressed"
[[ -s "$TMP_PATH" ]] || die "downloaded license artifact is empty"
ARTIFACT_SIZE="$(stat -c '%s' -- "$TMP_PATH")"
[[ "$ARTIFACT_SIZE" =~ ^[0-9]+$ ]] || die "could not determine downloaded license artifact size"
(( ARTIFACT_SIZE <= MAX_LICENSE_ARTIFACT_BYTES )) || die "license artifact exceeds the 1 MiB limit"
ACTUAL_SHA256="$(sha256sum "$TMP_PATH" | awk '{print $1}')"
[[ "${ACTUAL_SHA256,,}" == "${EXPECTED_SHA256,,}" ]] || die "license artifact SHA-256 mismatch; existing license was not changed"
fsync_file "$TMP_PATH" || die "could not synchronize the verified license artifact; existing license was not changed"
printf 'SHA-256 verified: %s\n' "$ACTUAL_SHA256"

if [[ -L "$LICENSE_PATH" ]]; then
    die "destination became a symbolic link; refusing to replace it"
fi
if [[ -e "$LICENSE_PATH" ]]; then
    [[ -f "$LICENSE_PATH" ]] || die "destination exists and is not a regular file"
    [[ "$REPLACE_EXISTING" -eq 1 ]] || die "license appeared at destination during installation; refusing to overwrite"
    BACKUP_SUFFIX="$(date -u +%Y%m%dT%H%M%SZ)"
    BACKUP_PATH="${LICENSE_PATH}.backup.${BACKUP_SUFFIX}"
    ORIGINAL_SNAPSHOT="$(create_atomic_backup "$LICENSE_PATH" "$BACKUP_PATH" "$LICENSE_GROUP")" || die "could not create a verified backup; existing license was not changed"
    [[ -n "$ORIGINAL_SNAPSHOT" ]] || die "backup snapshot was not returned"
    # The backup's content digest is the final colon-delimited field.
    BACKUP_SHA256="${ORIGINAL_SNAPSHOT##*:}"
    BACKUP_ACTUAL_SHA256="$(sha256sum "$BACKUP_PATH" | awk '{print $1}')"
    [[ "${BACKUP_ACTUAL_SHA256,,}" == "${BACKUP_SHA256,,}" ]] || die "backup verification failed; existing license was not changed"
fi

# Revalidate the directory and destination immediately before publication.
# The lock prevents concurrent instances of this installer from interfering.
validate_secure_directory "$LICENSE_DIR" || die "license parent security changed during installation"
if [[ -L "$LICENSE_PATH" ]]; then
    die "destination became a symbolic link; refusing to install"
fi
if [[ -n "$ORIGINAL_SNAPSHOT" ]]; then
    ORIGINAL_IDENTITY="${ORIGINAL_SNAPSHOT%:*}"
    verify_destination_snapshot "$LICENSE_PATH" "$ORIGINAL_IDENTITY" || die "existing license changed during installation; refusing to replace it"
else
    [[ ! -e "$LICENSE_PATH" ]] || die "destination appeared during installation; refusing to overwrite it"
fi

# The downloaded temporary file already has root:<group> ownership and mode
# 0600. For a new install, link() provides atomic no-overwrite publication.
# For --replace, same-directory rename is atomic; the verified backup remains
# available if publication fails. No post-rename chmod/chown is needed.
PUBLICATION_CLEANUP_FAILED=0
if [[ -n "$ORIGINAL_SNAPSHOT" ]]; then
    if ! mv -fT -- "$TMP_PATH" "$LICENSE_PATH"; then
        die "could not install the validated license; previous license and backup remain available"
    fi
else
    if ! ln -- "$TMP_PATH" "$LICENSE_PATH"; then
        die "could not publish the validated license; destination may have appeared concurrently"
    fi
    # Both names refer to the same verified inode. Attempt directory sync even
    # if temporary-link cleanup fails, so successful publication is not left
    # without its durability operation. The EXIT trap retries temp cleanup.
    if rm -f -- "$TMP_PATH"; then
        TMP_PATH=""
    else
        PUBLICATION_CLEANUP_FAILED=1
    fi
fi
if ! fsync_directory "$LICENSE_DIR"; then
    die "license was published, but destination directory synchronization failed; verify the installed file before retrying"
fi
if [[ "$PUBLICATION_CLEANUP_FAILED" -eq 1 ]]; then
    die "license was published and directory-synchronized, but temporary link cleanup failed; verify the installed file"
fi
TMP_PATH=""

printf '\nNetAxis Community license installed successfully.\n'
printf 'License: %s\nOwner:   root:%s\nMode:    0600\nSHA-256: %s\n' "$LICENSE_PATH" "$LICENSE_GROUP" "$ACTUAL_SHA256"
if [[ -n "${BACKUP_PATH:-}" ]]; then
    printf 'Previous license backup: %s\n' "$BACKUP_PATH"
fi

printf '\nChecksum verification confirms download integrity; it does not verify the license signature.\n'
printf 'The NetAxis licensing framework must validate the license signature and product identity.\n\n'
printf 'Docker deployment instructions (run from the NetAxis deployment package directory):\n'
printf '  Host license:       %s\n' "$LICENSE_PATH"
printf '  Container license:  /etc/netaxis/license/license.bin\n'
printf '  Read-only mount:    %s:/etc/netaxis/license/license.bin:ro\n' "$LICENSE_PATH"
printf '  Container setting:  NETAXIS_LICENSE_PATH=/etc/netaxis/license/license.bin\n\n'
printf 'For the first deployment, run the guarded installer from the deployment package directory:\n'
printf '  bash scripts/install.sh\n\n'
printf 'After replacing a license on an existing deployment, recreate only NetAxis with:\n'
printf '  docker compose up -d --no-build --force-recreate netaxis\n\n'
printf 'The installer does not execute Docker commands or restart/recreate containers.\n'
printf 'Ensure the NetAxis container runs as a user permitted to read the mounted 0600 license file.\n'
