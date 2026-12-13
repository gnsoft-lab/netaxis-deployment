# NetAxis Deployment

Customer deployment resources for **NetAxis Cloud Manager** and the **NetAxis OpenWrt Agent**.

This repository provides the resources and documentation required to deploy NetAxis Cloud Manager using Docker Compose and install the NetAxis OpenWrt Agent on supported devices.

## Prerequisites

The deployment host must have:

- A supported Linux system.
- Docker Engine installed and running.
- Docker Compose plugin (`docker compose`).
- Nginx installed for the standard production deployment.
- `bash`, `openssl`, and standard Linux utilities.
- Access to the NetAxis Docker image registry. The NetAxis RC1 image will be publicly available on Docker Hub.
- A valid NetAxis license.
- A DNS hostname and trusted TLS certificate for production access.

PostgreSQL runs as a Docker Compose service. It does not need to be installed separately on the host.

## Installation

### 1. Prepare the deployment

Obtain this repository and enter the deployment directory.

Generate the protected environment configuration:

```bash
bash scripts/generate-secrets.sh
```

The script creates the `.env` file with independently generated secrets. It refuses to overwrite an existing file.

The secret-generation script also generates an initial administrator password and stores it in `.env`.

Retrieve the initial login credentials from `.env`:

- Username: `ADMIN_LOGIN` (default: `admin`)
- Password: `ADMIN_PASSWORD` (randomly generated)

Keep these credentials secure. Use them for the initial NetAxis Cloud Manager login. Store the generated `.env` file securely because it contains administrator, database, and application authentication secrets.

### 2. Configure the deployment

Open `.env` and verify the application image:

```dotenv
NETAXIS_IMAGE=gnsoftlab/netaxis:0.1.0-rc1
```

The default application host binding is:

```dotenv
NETAXIS_BIND_ADDRESS=127.0.0.1
NETAXIS_HOST_PORT=8080
```

Keep the loopback binding for the standard Nginx deployment. If you change the host port, the Nginx upstream configuration must use the same address and port.

Protect the `.env` file. It contains deployment secrets and must not be committed to version control.

### 3. Install the NetAxis license

A valid license must be installed before starting NetAxis.

To request and install a NetAxis Community license through the GNSOFTLAB License Portal:

```bash
sudo bash scripts/install-netaxis-license.sh
```

Alternatively, install a license file supplied to you:

```bash
sudo bash scripts/install-license-file.sh /path/to/customer-license.bin
```

Both methods install the license at:

```text
/opt/netaxis/license/license.bin
```

Use `--replace` with the file installer only when intentionally replacing an existing license.

### 4. Configure HTTPS access

For production access:

1. Configure the deployment DNS hostname to point to the server.
2. Obtain and configure a trusted TLS certificate.
3. Configure Nginx as the HTTPS reverse proxy.
4. Ensure the Nginx upstream matches the host address and port configured in `.env`.

The default upstream is:

```nginx
proxy_pass http://127.0.0.1:8080;
```

Nginx runs separately on the host; it is not managed by Docker Compose.

See the [Nginx Reverse Proxy Guide](examples/reverse-proxy/README.md) for configuration details.

### 5. Validate and install

Validate the Docker Compose configuration:

```bash
docker compose config --quiet
```

Run the guarded installation script:

```bash
bash scripts/install.sh
```

The installer checks the deployment configuration and prerequisites, validates the license and image settings, and starts the NetAxis and PostgreSQL services.

This is a **fresh-install procedure**. Do not use it to upgrade an existing deployment.

### 6. Verify the installation

After installation:

- Confirm that the NetAxis and PostgreSQL containers are running.
- Confirm that PostgreSQL reports healthy.
- Open the configured NetAxis HTTPS hostname.
- Verify that the NetAxis portal is accessible.

Complete the [Deployment Checklist](docs/DEPLOYMENT_CHECKLIST.md) after installation.

## OpenWrt Agent

The NetAxis OpenWrt Agent runs on supported OpenWrt devices and connects them to NetAxis Cloud Manager.

See the [OpenWrt Agent Installation Guide](agent/README.md) for supported platforms, package verification, and installation instructions.

## NetAxis Cloud Manager — UI Preview

Explore the NetAxis Cloud Manager interface.

The dashboard provides centralized visibility into managed devices,
connectivity, configuration health, and network activity.

![NetAxis Cloud Manager Dashboard](docs/ui/images/dashboard.webp)

Explore the complete interface:

**[View UI Screenshots and Gallery](docs/ui/README.md)**

The gallery includes:

- Dashboard
- Device Management
- Device Provisioning
- Runtime Status
- Wireless Configuration

## Community & Feedback

Join the NetAxis community and help shape future development.

- [RC1 General Feedback & Bug Reports](https://github.com/gnsoft-lab/netaxis-deployment/discussions/2) — Share your experience, questions and suggestions.
- [Supported Hardware Wishlist](https://github.com/gnsoft-lab/netaxis-deployment/discussions/3) — Suggest devices and help prioritize hardware compatibility.
- [All NetAxis Discussions](https://github.com/gnsoft-lab/netaxis-deployment/discussions) — Join the community conversation.
- [GitHub Issue Tracker](https://github.com/gnsoft-lab/netaxis-deployment/issues/new/choose) — Report reproducible bugs or request device support.

## Additional Documentation

- [Detailed Installation Guide](docs/INSTALLATION.md)
- [Configuration Guide](docs/CONFIGURATION.md)
- [Security Guide](docs/SECURITY.md)
- [Operations Guide](docs/OPERATIONS.md)
- [Backup and Restore](docs/BACKUP_RESTORE.md)
- [Upgrade Guide](docs/UPGRADING.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
