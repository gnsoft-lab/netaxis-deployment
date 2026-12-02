#!/bin/sh
#
# NetAxis OpenWrt Installer
# Qualified devices: GL.iNet GL-B1300 and GL-AR750 / OpenWrt 24.10.8
#
# This installer prepares the OpenWrt packages and NetAxis agent.
# It does not configure customer-specific SSIDs, RADIUS credentials,
# UAM portal settings, or other site-specific hotspot configuration.
#
# Usage:
#   NETAXIS_AGENT_BASE_URL="https://netaxis.tech/downloads/agent" \
#   sh netaxis-install.sh
#
# The installer downloads manifest.json, selects an exact OpenWrt
# release/target/architecture match, then verifies the IPK SHA256.
# The manifest and matching agent IPK must be published before execution.

set -u

SCRIPT_NAME="NetAxis OpenWrt Installer"
MIN_OVERLAY_KB=6144

# Explicitly qualified device/platform combinations.
# Keep each tuple exact; package discovery below remains release/target/architecture based.

# Default production agent distribution endpoint.
NETAXIS_AGENT_BASE_URL="${NETAXIS_AGENT_BASE_URL:-https://netaxis.tech/downloads/agent}"
MANIFEST_URL="${NETAXIS_AGENT_BASE_URL%/}/manifest.json"

WORK_DIR="/tmp/netaxis-install.$$"
MANIFEST_FILE="${WORK_DIR}/manifest.json"
AGENT_IPK=""
AGENT_FILENAME=""
AGENT_VERSION=""
AGENT_SHA256=""
BACKUP_ROOT="/root/netaxis-qualification"
TIMESTAMP="$(date '+%Y%m%d-%H%M%S')"
BACKUP_DIR="${BACKUP_ROOT}/installer-${TIMESTAMP}-$$"

PASS_COUNT=0
FAIL_COUNT=0

say()  { printf '%s\n' "$*"; }
pass() { say "[PASS] $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { say "[FAIL] $*" >&2; FAIL_COUNT=$((FAIL_COUNT + 1)); }
info() { say "[INFO] $*"; }
warn() { say "[WARN] $*"; }

cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT HUP INT TERM

need_command() {
    command -v "$1" >/dev/null 2>&1
}

is_installed() {
    opkg list-installed 2>/dev/null | awk -v p="$1" '$1 == p { found=1 } END { exit !found }'
}

check_installed_version() {
    pkg="$1"
    if is_installed "$pkg"; then
        version="$(opkg list-installed | awk -v p="$pkg" '$1 == p { print $3; exit }')"
        say "       ${pkg}: installed (${version:-version unknown})"
    else
        say "       ${pkg}: not installed"
    fi
}

write_dictionaries() {
    mkdir -p "${WORK_DIR}/radcli" || return 1

    cat > "${WORK_DIR}/radcli/dictionary" <<'EOF_MAIN'
ATTRIBUTE User-Name 1 string
ATTRIBUTE User-Password 2 string
ATTRIBUTE CHAP-Password 3 string
ATTRIBUTE NAS-IP-Address 4 ipaddr
ATTRIBUTE NAS-Port 5 integer
ATTRIBUTE Service-Type 6 integer
ATTRIBUTE Framed-IP-Address 8 ipaddr
ATTRIBUTE Reply-Message 18 string
ATTRIBUTE State 24 string
ATTRIBUTE Class 25 string
ATTRIBUTE Session-Timeout 27 integer
ATTRIBUTE Idle-Timeout 28 integer
ATTRIBUTE Termination-Action 29 integer
ATTRIBUTE Called-Station-Id 30 string
ATTRIBUTE Calling-Station-Id 31 string
ATTRIBUTE NAS-Identifier 32 string
ATTRIBUTE Acct-Status-Type 40 integer
ATTRIBUTE Acct-Delay-Time 41 integer
ATTRIBUTE Acct-Input-Octets 42 integer
ATTRIBUTE Acct-Output-Octets 43 integer
ATTRIBUTE Acct-Session-Id 44 string
ATTRIBUTE Acct-Authentic 45 integer
ATTRIBUTE Acct-Session-Time 46 integer
ATTRIBUTE Acct-Input-Packets 47 integer
ATTRIBUTE Acct-Output-Packets 48 integer
ATTRIBUTE Acct-Terminate-Cause 49 integer
ATTRIBUTE Acct-Input-Gigawords 52 integer
ATTRIBUTE Acct-Output-Gigawords 53 integer
ATTRIBUTE CHAP-Challenge 60 string
ATTRIBUTE NAS-Port-Type 61 integer
ATTRIBUTE Message-Authenticator 80 string
ATTRIBUTE Acct-Interim-Interval 85 integer
ATTRIBUTE Chargeable-User-Identity 89 string

VALUE Acct-Status-Type Start 1
VALUE Acct-Status-Type Stop 2
VALUE Acct-Status-Type Interim-Update 3
VALUE Acct-Status-Type Accounting-On 7
VALUE Acct-Status-Type Accounting-Off 8

VALUE Acct-Terminate-Cause User-Request 1
VALUE Acct-Terminate-Cause Lost-Carrier 2
VALUE Acct-Terminate-Cause Lost-Service 3
VALUE Acct-Terminate-Cause Idle-Timeout 4
VALUE Acct-Terminate-Cause Session-Timeout 5
VALUE Acct-Terminate-Cause Admin-Reset 6
VALUE Acct-Terminate-Cause Admin-Reboot 7
VALUE Acct-Terminate-Cause Port-Error 8
VALUE Acct-Terminate-Cause NAS-Error 9
VALUE Acct-Terminate-Cause NAS-Request 10
VALUE Acct-Terminate-Cause NAS-Reboot 11

VALUE NAS-Port-Type Wireless-802.11 19

$INCLUDE /etc/radcli/dictionary.WISPr
$INCLUDE /etc/radcli/dictionary.chillispot
EOF_MAIN

    cat > "${WORK_DIR}/radcli/dictionary.WISPr" <<'EOF_WISPR'
VENDOR WISPr 14122

BEGIN-VENDOR WISPr
ATTRIBUTE WISPr-Location-ID 1 string
ATTRIBUTE WISPr-Location-Name 2 string
ATTRIBUTE WISPr-Logoff-URL 3 string
ATTRIBUTE WISPr-Redirection-URL 4 string
ATTRIBUTE WISPr-Bandwidth-Min-Up 5 integer
ATTRIBUTE WISPr-Bandwidth-Min-Down 6 integer
ATTRIBUTE WISPr-Bandwidth-Max-Up 7 integer
ATTRIBUTE WISPr-Bandwidth-Max-Down 8 integer
ATTRIBUTE WISPr-Session-Terminate-Time 9 string
ATTRIBUTE WISPr-Billing-Class-Of-Service 11 string
END-VENDOR WISPr
EOF_WISPR

    cat > "${WORK_DIR}/radcli/dictionary.chillispot" <<'EOF_CHILLI'
VENDOR ChilliSpot 14559

BEGIN-VENDOR ChilliSpot
ATTRIBUTE ChilliSpot-Max-Input-Octets 1 integer
ATTRIBUTE ChilliSpot-Max-Output-Octets 2 integer
ATTRIBUTE ChilliSpot-Max-Total-Octets 3 integer
ATTRIBUTE ChilliSpot-Bandwidth-Max-Up 4 integer
ATTRIBUTE ChilliSpot-Bandwidth-Max-Down 5 integer
ATTRIBUTE ChilliSpot-Config 6 string
ATTRIBUTE ChilliSpot-Lang 7 string
ATTRIBUTE ChilliSpot-Version 8 string
ATTRIBUTE ChilliSpot-OriginalURL 9 string
ATTRIBUTE ChilliSpot-Acct-View-Point 10 integer
ATTRIBUTE ChilliSpot-Require-UAM 11 string
ATTRIBUTE ChilliSpot-Require-Splash 12 string
ATTRIBUTE ChilliSpot-Route-To-Interface 13 string
ATTRIBUTE ChilliSpot-Config-File 14 string
ATTRIBUTE ChilliSpot-Session-State 15 integer
ATTRIBUTE ChilliSpot-Session-Id 16 string
ATTRIBUTE ChilliSpot-AP-Session-Id 17 string
ATTRIBUTE ChilliSpot-User-Agent 18 string
ATTRIBUTE ChilliSpot-Accept-Language 19 string
ATTRIBUTE ChilliSpot-Max-Input-Gigawords 21 integer
ATTRIBUTE ChilliSpot-Max-Output-Gigawords 22 integer
ATTRIBUTE ChilliSpot-Max-Total-Gigawords 23 integer
ATTRIBUTE ChilliSpot-VLAN-Id 24 integer
ATTRIBUTE ChilliSpot-Location 25 string
ATTRIBUTE ChilliSpot-Old-Location 26 string
ATTRIBUTE ChilliSpot-Location-Change 27 integer
ATTRIBUTE ChilliSpot-Sys-Uptime 28 integer
ATTRIBUTE ChilliSpot-Sys-LoadAvg 29 integer
ATTRIBUTE ChilliSpot-UAM-Allowed 100 string
ATTRIBUTE ChilliSpot-MAC-Allowed 101 string
ATTRIBUTE ChilliSpot-Interval 102 integer
ATTRIBUTE ChilliSpot-Inject-URL 103 string
END-VENDOR ChilliSpot
EOF_CHILLI
    return 0
}

say "============================================================"
say " ${SCRIPT_NAME}"
say "============================================================"
say "Qualified devices (OpenWrt 24.10.8):"
say "  GL.iNet GL-B1300"
say "  GL.iNet GL-AR750"
say "Agent package discovery: OpenWrt release + target + architecture"
say

if [ "$(id -u)" != "0" ]; then
    fail "Run this installer as root."
    exit 1
fi

for cmd in ubus opkg uclient-fetch nslookup ping gzip sha256sum tar awk grep df ip cmp jsonfilter tr uname date id mkdir cp chmod mv rm; do
    if ! need_command "$cmd"; then
        fail "Required command not found: ${cmd}"
    fi
done
[ "$FAIL_COUNT" -eq 0 ] || exit 1
pass "Required system utilities"

mkdir -p "$WORK_DIR" || {
    fail "Cannot create temporary work directory."
    exit 1
}

BOARD_JSON="$(ubus call system board 2>/dev/null)"
MODEL="$(printf '%s\n' "$BOARD_JSON" | awk -F'"' '/"model"/ {print $4; exit}')"
BOARD="$(printf '%s\n' "$BOARD_JSON" | awk -F'"' '/"board_name"/ {print $4; exit}')"
RELEASE="$(. /etc/openwrt_release 2>/dev/null; printf '%s' "${DISTRIB_RELEASE:-}")"
TARGET="$(. /etc/openwrt_release 2>/dev/null; printf '%s' "${DISTRIB_TARGET:-}")"
ARCH="$(. /etc/openwrt_release 2>/dev/null; printf '%s' "${DISTRIB_ARCH:-}")"
KERNEL="$(uname -r)"

# Gate installation on an explicitly qualified model/board/platform tuple.
# The manifest package lookup below is intentionally release/target/architecture based.
case "${MODEL}|${BOARD}|${RELEASE}|${TARGET}|${ARCH}" in
    "GL.iNet GL-B1300|glinet,gl-b1300|24.10.8|ipq40xx/generic|arm_cortex-a7_neon-vfpv4")
        PLATFORM_PROFILE="GL-B1300"
        pass "Device identified: ${MODEL} (${BOARD})"
        pass "OpenWrt release: ${RELEASE}"
        pass "Target: ${TARGET}"
        pass "Architecture: ${ARCH}"
        ;;
    "GL.iNet GL-AR750|glinet,gl-ar750|24.10.8|ath79/generic|mips_24kc")
        PLATFORM_PROFILE="GL-AR750"
        pass "Device identified: ${MODEL} (${BOARD})"
        pass "OpenWrt release: ${RELEASE}"
        pass "Target: ${TARGET}"
        pass "Architecture: ${ARCH}"
        ;;
    *)
        fail "Unsupported hardware/platform combination: model='${MODEL}' board='${BOARD}' release='${RELEASE}' target='${TARGET}' arch='${ARCH}'"
        ;;
esac

if [ -n "$KERNEL" ]; then
    pass "Kernel detected: ${KERNEL}"
else
    fail "Cannot determine kernel version."
fi

AVAILABLE_KB="$(df -k /overlay 2>/dev/null | awk 'NR==2 {print $4}')"
case "$AVAILABLE_KB" in
    ''|*[!0-9]*) fail "Cannot determine free overlay storage." ;;
    *)
        if [ "$AVAILABLE_KB" -ge "$MIN_OVERLAY_KB" ]; then
            pass "Overlay storage: $((AVAILABLE_KB / 1024)) MB available"
        else
            fail "Insufficient overlay storage: $((AVAILABLE_KB / 1024)) MB available; minimum ${MIN_OVERLAY_KB} KB required."
        fi
        ;;
esac

if ip route 2>/dev/null | grep -q '^default '; then
    pass "Default route present"
else
    fail "No default route found."
fi

if ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
    pass "External IP connectivity (ICMP)"
else
    warn "ICMP to 1.1.1.1 did not respond; HTTPS download remains the authoritative connectivity test."
fi

if nslookup downloads.openwrt.org >/dev/null 2>&1; then
    pass "DNS resolution"
else
    fail "DNS lookup failed for downloads.openwrt.org."
fi

INDEX_URL="https://downloads.openwrt.org/releases/${RELEASE}/targets/${TARGET}/packages/Packages.gz"
if uclient-fetch -q -O "${WORK_DIR}/Packages.gz" "$INDEX_URL" >/dev/null 2>&1 &&
   gzip -t "${WORK_DIR}/Packages.gz" >/dev/null 2>&1; then
    pass "HTTPS download and package-index integrity"
else
    fail "Cannot download/validate the matching OpenWrt package index."
fi

# Download and inspect the JSON manifest. The manifest is hosted separately
# from the installer so qualification and production endpoints can be changed
# without editing the installer.
if uclient-fetch -q -O "$MANIFEST_FILE" "$MANIFEST_URL" >/dev/null 2>&1; then
    pass "NetAxis agent manifest downloaded"
else
    fail "Cannot download NetAxis agent manifest from ${MANIFEST_URL}"
fi

# Validate manifest identity and schema before selecting a package.
if [ -f "$MANIFEST_FILE" ]; then
    MANIFEST_PRODUCT="$(jsonfilter -i "$MANIFEST_FILE" -e '@.product' 2>/dev/null)"
    MANIFEST_SCHEMA="$(jsonfilter -i "$MANIFEST_FILE" -e '@.schema_version' 2>/dev/null)"
    if [ "$MANIFEST_PRODUCT" = "NetAxis" ] && [ "$MANIFEST_SCHEMA" = "1" ]; then
        pass "NetAxis manifest identity/schema"
    else
        fail "Manifest identity/schema mismatch (product='${MANIFEST_PRODUCT}' schema='${MANIFEST_SCHEMA}')."
    fi
fi

# Select an exact release + target + architecture match. Fail closed if no exact entry exists.
if [ -f "$MANIFEST_FILE" ]; then
    MANIFEST_INDEX=0
    MATCH_COUNT=0
    while [ "$MANIFEST_INDEX" -lt 100 ]; do
        M_RELEASE="$(jsonfilter -i "$MANIFEST_FILE" -e "@.packages[${MANIFEST_INDEX}].release" 2>/dev/null)"
        [ -n "$M_RELEASE" ] || break
        M_TARGET="$(jsonfilter -i "$MANIFEST_FILE" -e "@.packages[${MANIFEST_INDEX}].target" 2>/dev/null)"
        M_ARCH="$(jsonfilter -i "$MANIFEST_FILE" -e "@.packages[${MANIFEST_INDEX}].architecture" 2>/dev/null)"
        if [ "$M_RELEASE" = "$RELEASE" ] &&
           [ "$M_TARGET" = "$TARGET" ] &&
           [ "$M_ARCH" = "$ARCH" ]; then
            MATCH_COUNT=$((MATCH_COUNT + 1))
            AGENT_FILENAME="$(jsonfilter -i "$MANIFEST_FILE" -e "@.packages[${MANIFEST_INDEX}].filename" 2>/dev/null)"
            AGENT_VERSION="$(jsonfilter -i "$MANIFEST_FILE" -e "@.packages[${MANIFEST_INDEX}].version" 2>/dev/null)"
            AGENT_SHA256="$(jsonfilter -i "$MANIFEST_FILE" -e "@.packages[${MANIFEST_INDEX}].sha256" 2>/dev/null)"
        fi
        MANIFEST_INDEX=$((MANIFEST_INDEX + 1))
    done

    if [ "$MATCH_COUNT" -eq 1 ]; then
        case "$AGENT_FILENAME" in
            ""|*/*|*\\*) fail "Manifest contains an invalid agent filename." ;;
            *)
                case "$AGENT_SHA256" in
                    *[!0-9a-fA-F]*|"")
                        fail "Manifest SHA256 is missing or invalid."
                        ;;
                    *)
                        if [ "${#AGENT_SHA256}" -ne 64 ]; then
                            fail "Manifest SHA256 must contain 64 hexadecimal characters."
                        else
                            AGENT_IPK="${WORK_DIR}/${AGENT_FILENAME}"
                            AGENT_URL="${NETAXIS_AGENT_BASE_URL%/}/${RELEASE}/${TARGET}/${ARCH}/${AGENT_FILENAME}"
                            if uclient-fetch -q -O "$AGENT_IPK" "$AGENT_URL" >/dev/null 2>&1; then
                                ACTUAL_SHA256="$(sha256sum "$AGENT_IPK" | awk '{print $1}' | tr 'A-F' 'a-f')"
                                EXPECTED_SHA256="$(printf '%s' "$AGENT_SHA256" | tr 'A-F' 'a-f')"
                                if [ "$ACTUAL_SHA256" = "$EXPECTED_SHA256" ]; then
                                    pass "NetAxis agent ${AGENT_VERSION} downloaded and SHA256 verified"
                                else
                                    fail "NetAxis agent SHA256 mismatch."
                                fi
                            else
                                fail "Cannot download NetAxis agent from ${AGENT_URL}"
                            fi
                        fi
                        ;;
                esac
                ;;
        esac
    elif [ "$MATCH_COUNT" -eq 0 ]; then
        fail "Manifest has no agent package for ${RELEASE} / ${TARGET} / ${ARCH}."
    else
        fail "Manifest has multiple matching agent entries; refusing ambiguous selection."
    fi
fi

if [ "$FAIL_COUNT" -eq 0 ]; then
    if opkg update; then
        pass "OpenWrt package feeds updated"
    else
        fail "opkg update failed."
    fi
else
    info "Skipping opkg update because an earlier mandatory preflight check failed."
fi

if [ "$FAIL_COUNT" -eq 0 ]; then
    # The clean 24.10.8 B1300 image has wpad-basic-mbedtls, which conflicts
    # with the full EAP-capable wpad-mbedtls package. Simulate removal only.
    if is_installed wpad-basic-mbedtls; then
        if opkg --noaction remove wpad-basic-mbedtls >/dev/null 2>&1; then
            pass "wpad-basic-mbedtls removal simulation"
        else
            fail "Cannot safely simulate removal of wpad-basic-mbedtls."
        fi
    else
        pass "No conflicting wpad-basic-mbedtls package installed"
    fi

    if opkg info wpad-mbedtls 2>/dev/null | grep -q '^Package: wpad-mbedtls$'; then
        pass "Full wpad-mbedtls package available in feeds"
    else
        fail "Full wpad-mbedtls package is unavailable from configured feeds."
    fi

    # Simulate uSpot dependencies separately because wpad package conflict
    # prevents a combined no-action transaction while basic wpad is installed.
    if opkg --noaction install uspot uspot-www uspotfilter >/dev/null 2>&1; then
        pass "uSpot dependency resolution (simulation)"
    else
        fail "uSpot dependency resolution failed. No packages were installed."
    fi
fi

say
say "=== Current package state ==="
for pkg in wpad-mbedtls uspot uspot-www uspotfilter libradcli agent-openwrt; do
    check_installed_version "$pkg"
done

if [ "$FAIL_COUNT" -ne 0 ]; then
    say
    fail "Preflight failed (${FAIL_COUNT} failure(s)); no installation changes were made."
    exit 1
fi

write_dictionaries || {
    fail "Could not prepare radcli dictionary files."
    exit 1
}

say
say "============================================================"
say " READY TO INSTALL"
say "============================================================"
say "The following actions will be performed:"
say "  - Replace conflicting wpad-basic-mbedtls with full wpad-mbedtls when present."
say "  - Install/verify uspot, uspot-www and uspotfilter."
say "  - Allow opkg to resolve dependencies from matching feeds."
say "  - Back up existing /etc/config and /etc/radcli directories (when present)."
say "  - Install the three NetAxis-qualified radcli dictionaries."
say "  - Install/upgrade the agent selected from the downloaded manifest."
say "  - Verify the agent IPK against the manifest SHA256."
say "  - Enable agent-openwrt, uspotfilter and uspot at boot."
say
say "IMPORTANT:"
say "  - Wireless connectivity may be interrupted during package changes."
say "  - Run from a wired/LAN connection where possible."
say "  - This script will not reboot the router."
say "  - Customer-specific hotspot/RADIUS configuration is not changed."
say
printf "Continue with installation? [y/N] "
read -r ANSWER
case "$ANSWER" in
    y|Y|yes|YES) ;;
    *)
        say "Installation cancelled. No installation changes were made."
        exit 0
        ;;
esac

umask 077
mkdir -p "$BACKUP_DIR" || {
    fail "Cannot create backup directory ${BACKUP_DIR}"
    exit 1
}
chmod 0700 "$BACKUP_DIR" || {
    fail "Cannot secure backup directory ${BACKUP_DIR}"
    exit 1
}

opkg list-installed > "${BACKUP_DIR}/packages-before.txt" || {
    fail "Cannot save installed package inventory; stopping before package changes."
    exit 1
}
ubus call system board > "${BACKUP_DIR}/system-board.json" || {
    fail "Cannot save system board information; stopping before package changes."
    exit 1
}
cp /etc/openwrt_release "${BACKUP_DIR}/openwrt_release" 2>/dev/null || true

BACKUP_PATHS=""
[ -d /etc/config ] && BACKUP_PATHS="${BACKUP_PATHS} etc/config"
[ -d /etc/radcli ] && BACKUP_PATHS="${BACKUP_PATHS} etc/radcli"

if [ -n "$BACKUP_PATHS" ]; then
    # Intentional splitting: these are fixed, space-free system paths.
    # shellcheck disable=SC2086
    if ! tar -czf "${BACKUP_DIR}/configuration-backup.tar.gz" -C / $BACKUP_PATHS; then
        fail "Configuration backup failed; stopping before package changes."
        exit 1
    fi
    chmod 0600 "${BACKUP_DIR}/configuration-backup.tar.gz" || {
        fail "Cannot secure configuration backup archive."
        exit 1
    }
fi
pass "Configuration and package-state backup: ${BACKUP_DIR}"

say
info "Installing OpenWrt packages..."

REMOVED_BASIC_WPAD=0
if is_installed wpad-basic-mbedtls; then
    info "Removing conflicting wpad-basic-mbedtls before installing full EAP-capable wpad-mbedtls..."
    if opkg remove wpad-basic-mbedtls; then
        REMOVED_BASIC_WPAD=1
        pass "Conflicting wpad-basic-mbedtls removed"
    else
        fail "Could not remove wpad-basic-mbedtls; stopping before installing the replacement."
        say "Backup retained at: ${BACKUP_DIR}"
        exit 1
    fi
fi

if ! opkg install wpad-mbedtls uspot uspot-www uspotfilter; then
    fail "OpenWrt package installation failed. Review opkg output."
    if [ "$REMOVED_BASIC_WPAD" -eq 1 ]; then
        warn "Attempting to restore the original wpad-basic-mbedtls package."
        if opkg install wpad-basic-mbedtls; then
            pass "Original wpad-basic-mbedtls package restored after installation failure"
        else
            fail "Could not restore wpad-basic-mbedtls; wireless service may be unavailable."
        fi
    fi
    say "Backup retained at: ${BACKUP_DIR}"
    exit 1
fi
pass "OpenWrt full wpad and uSpot packages installed"

mkdir -p /etc/radcli || {
    fail "Cannot create /etc/radcli."
    exit 1
}

for file in dictionary dictionary.WISPr dictionary.chillispot; do
    if ! cmp -s "${WORK_DIR}/radcli/${file}" "/etc/radcli/${file}" 2>/dev/null; then
        cp "${WORK_DIR}/radcli/${file}" "/etc/radcli/${file}.netaxis-new" || {
            fail "Cannot stage ${file}."
            exit 1
        }
        chmod 0644 "/etc/radcli/${file}.netaxis-new"
        mv "/etc/radcli/${file}.netaxis-new" "/etc/radcli/${file}" || {
            fail "Cannot install ${file}."
            exit 1
        }
    fi
done
pass "radcli dictionaries installed/verified"

if ! opkg install "$AGENT_IPK"; then
    fail "NetAxis agent installation failed."
    say "Backup retained at: ${BACKUP_DIR}"
    exit 1
fi
pass "NetAxis agent package installed"

for service in agent-openwrt uspotfilter uspot; do
    if [ -x "/etc/init.d/${service}" ]; then
        if /etc/init.d/"${service}" enable; then
            pass "Enabled ${service} at boot"
        else
            fail "Could not enable ${service}."
        fi
    else
        fail "Expected init script not found: /etc/init.d/${service}"
    fi
done

if [ -x /etc/init.d/agent-openwrt ]; then
    if /etc/init.d/agent-openwrt status >/dev/null 2>&1; then
        pass "NetAxis agent is already running"
    else
        if /etc/init.d/agent-openwrt start; then
            pass "NetAxis agent start requested"
        else
            fail "NetAxis agent failed to start."
        fi
    fi
fi

say
say "=== Final package verification ==="
for pkg in wpad-mbedtls uspot uspot-www uspotfilter libradcli agent-openwrt; do
    if is_installed "$pkg"; then
        pass "${pkg} installed"
    else
        fail "${pkg} is missing after installation"
    fi
done

if grep -q '^ATTRIBUTE Message-Authenticator 80 string$' /etc/radcli/dictionary &&
   grep -q '^\$INCLUDE /etc/radcli/dictionary.WISPr$' /etc/radcli/dictionary &&
   grep -q '^\$INCLUDE /etc/radcli/dictionary.chillispot$' /etc/radcli/dictionary &&
   grep -q '^VENDOR WISPr 14122$' /etc/radcli/dictionary.WISPr &&
   grep -q '^VENDOR ChilliSpot 14559$' /etc/radcli/dictionary.chillispot; then
    pass "radcli dictionary definitions"
else
    fail "radcli dictionary verification failed."
fi

say
say "============================================================"
if [ "$FAIL_COUNT" -eq 0 ]; then
    say " INSTALLATION COMPLETED"
else
    say " INSTALLATION COMPLETED WITH ${FAIL_COUNT} FAILURE(S)"
fi
say "============================================================"
say "Backup: ${BACKUP_DIR}"
say "No automatic reboot was performed."
say "Follow the NetAxis customer guide for post-reboot verification."
say "Review the results above before proceeding with device configuration."
say

[ "$FAIL_COUNT" -eq 0 ]
