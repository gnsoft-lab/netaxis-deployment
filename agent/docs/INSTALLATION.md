# NetAxis OpenWrt Agent Installation

This guide describes how to install the NetAxis OpenWrt agent using the
qualified NetAxis OpenWrt installer.

## 1. Supported devices

The installer accepts only these qualified device and firmware
combinations:

  ------------------------------------------------------------------------------------
  Device            OpenWrt release   Target              Architecture
  ----------------- ----------------- ------------------- ----------------------------
  GL.iNet GL-B1300  24.10.8           `ipq40xx/generic`   `arm_cortex-a7_neon-vfpv4`

  GL.iNet GL-AR750  24.10.8           `ath79/generic`     `mips_24kc`
  ------------------------------------------------------------------------------------

Other devices, board identifiers, OpenWrt releases, targets, or
architectures are rejected by the installer.

## 2. Requirements

Before installation, ensure that:

-   The device is running one of the supported combinations listed
    above.
-   You have root access to the OpenWrt device.
-   At least 6 MB of free overlay storage is available.
-   The device has a default network route and working DNS.
-   The device can access the OpenWrt package feeds and the NetAxis
    agent distribution endpoint over HTTPS.
-   You can perform the installation from a wired/LAN connection where
    possible.

Wireless connectivity may be interrupted while packages are changed.

## 3. Obtain the installer

Copy `agent/netaxis-install.sh` from this repository to the OpenWrt
device.

For example, from a workstation with SSH/SCP access:

``` sh
scp agent/netaxis-install.sh root@<DEVICE_IP>:/tmp/netaxis-install.sh
```

Replace `<DEVICE_IP>` with the management IP address of the OpenWrt
device.

## 4. Run the installer

Connect to the device:

``` sh
ssh root@<DEVICE_IP>
```

Run the installer:

``` sh
NETAXIS_AGENT_BASE_URL="https://netaxis.tech/downloads/agent" \
  sh /tmp/netaxis-install.sh
```

The installer performs preflight checks before making installation
changes. It identifies the device and platform, checks available storage
and network connectivity, downloads the NetAxis manifest, selects the
matching agent package, and verifies the package SHA256 checksum.

Review the preflight results. The installer asks for confirmation before
proceeding with package installation.

Enter `y` to continue, or any other response to cancel.

## 5. What the installer installs

The installer installs or verifies:

-   `wpad-mbedtls`
-   `uspot`
-   `uspot-www`
-   `uspotfilter`
-   `agent-openwrt`
-   NetAxis radcli dictionary definitions

If `wpad-basic-mbedtls` is installed, it is removed before installing
the full `wpad-mbedtls` package because the packages conflict.

The installer enables the following services at boot:

-   `agent-openwrt`
-   `uspotfilter`
-   `uspot`

It also requests the NetAxis agent service to start.

## 6. Backups and reboot behavior

Before package changes, the installer saves the installed package
inventory and system board information. It also backs up existing
`/etc/config` and `/etc/radcli` directories when present.

The backup is stored under:

``` text
/root/netaxis-qualification/
```

The installer does not automatically reboot the device.

Review the installation output and verify device connectivity and
services before proceeding.

## 7. Post-installation configuration

The installer prepares the required packages and installs the NetAxis
agent. It does not configure customer-specific:

-   Wireless SSIDs
-   RADIUS server addresses or credentials
-   UAM portal settings
-   Site-specific hotspot configuration

These settings must be configured separately as part of the deployment.

## 8. Activate and onboard the device

Installation does not automatically register the device with NetAxis Cloud.

After installation, follow the
[Device Activation & Onboarding Guide](DEVICE_ACTIVATION.md)
to configure the NetAxis Cloud URL, enter the portal-generated activation
code, and establish authenticated cloud communication.

## 9. Troubleshooting

If preflight checks fail, the installer stops before package
installation changes are made. Review the reported failure and correct
the underlying device, storage, network, DNS, package-feed, or
distribution-endpoint issue.

If package installation fails, review the `opkg` output and the
installer backup directory before attempting another installation.

Do not run the installer on an unsupported device or firmware
combination.
