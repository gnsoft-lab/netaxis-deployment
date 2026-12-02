# NetAxis OpenWrt Agent

This directory contains the customer-facing installer and installation
documentation for deploying the NetAxis agent on supported OpenWrt devices.

It is separate from the cloud deployment workflow documented in the repository
root. The existing Docker Compose deployment, database, licensing, backup, and
upgrade procedures remain in the repository root and its `scripts/` and
`docs/` directories.

## Supported devices

The installer currently accepts only these qualified device and firmware
combinations:

| Device | OpenWrt release | Target | Architecture |
|---|---|---|---|
| GL.iNet GL-B1300 | 24.10.8 | `ipq40xx/generic` | `arm_cortex-a7_neon-vfpv4` |
| GL.iNet GL-AR750 | 24.10.8 | `ath79/generic` | `mips_24kc` |

The installer checks the exact device, board identifier, release, target, and
architecture. Unsupported combinations are rejected.

## Installation

Read the [NetAxis OpenWrt Installation Guide](docs/INSTALLATION.md)
before installing.

The installer is:

```text
netaxis-install.sh
```

Copy it to the OpenWrt device and run it as root:

```sh
NETAXIS_AGENT_BASE_URL="https://netaxis.tech/downloads/agent" \
  sh /tmp/netaxis-install.sh
```

The installer downloads the published manifest and selects the agent IPK
matching the device's OpenWrt release, target, and architecture. It verifies
the downloaded IPK against the SHA256 value in the manifest before installing.

## Installer integrity

Qualified installer SHA256:

```text
2658764e9e675d0309e96d1a2a0ea281c1db8277332a9d34cd666762017a8ebe
```

Verify the file before distribution:

```sh
sha256sum netaxis-install.sh
```

The published manifest and agent IPK packages are hosted separately at:

```text
https://netaxis.tech/downloads/agent
```

## Installation scope

The installer prepares the required OpenWrt packages, installs the NetAxis
agent, installs the required radcli dictionaries, and enables the relevant
services.

It does not configure customer-specific wireless SSIDs, RADIUS credentials,
UAM portal settings, or site-specific hotspot configuration. Those settings
must be configured separately for the deployment.

The installer does not automatically reboot the device.

## Directory contents

```text
agent/
├── docs/
│   ├── DEVICE_ACTIVATION.md
│   └── INSTALLATION.md
├── netaxis-install.sh
└── README.md
```

## Device Activation & Onboarding

After installing the agent, configure the customer's NetAxis Cloud URL
and redeem the activation code generated in the portal.

Follow the [Device Activation & Onboarding Guide](docs/DEVICE_ACTIVATION.md)
to establish cloud communication and verify device claiming.
