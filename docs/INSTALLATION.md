# NetAxis Installation Guide

## 1. Overview

This guide describes how to install NetAxis Cloud Manager using the supplied Docker Compose configuration and publish it through the standard Nginx HTTPS reverse proxy.

The deployment repository also provides installation resources for the NetAxis OpenWrt Agent. Agent installation is covered separately in the [OpenWrt Agent Installation Guide](../agent/README.md).

## 2. Prerequisites

The target host must have:

- A supported Linux distribution.
- Docker Engine installed and running.
- The Docker Compose plugin available as `docker compose`.
- Nginx installed on the host.
- Network access to the configured container registry.
- Registry authentication configured if required.
- A valid customer-issued NetAxis license file.
- A DNS hostname for the NetAxis portal.
- A trusted TLS certificate for that hostname.
- Firewall rules permitting the required inbound HTTP/HTTPS traffic (normally TCP ports 80 and 443).

PostgreSQL is supplied as a Docker Compose service. **Do not install PostgreSQL separately on the host.**

Nginx is a separate host service and is not currently installed or managed by this Compose project. It is required for the standard production deployment because it provides the customer-facing HTTPS endpoint and forwards requests to the application.

Check the NetAxis product documentation for supported host architectures and application versions.

## 3. Prepare DNS, Nginx, and TLS

Before publishing NetAxis to remote users and devices:

1. Choose the DNS hostname that customers and managed devices will use (for example, `netaxis.example.com`).
2. Point the hostname's DNS A/AAAA records to the deployment server.
3. Install Nginx on the host using the package manager for the supported Linux distribution.
4. Obtain a trusted TLS certificate for the hostname. Certbot may be used, but it is not mandatory if certificates are provisioned by another method.
5. Review `examples/reverse-proxy/nginx.conf.example`. Replace the example hostname and certificate paths with the real values.

The Nginx configuration forwards HTTPS requests to `http://127.0.0.1:8080`. The NetAxis application must be running before the proxy can successfully serve application requests.

Keep the Nginx site configuration ready; enable/reload it after the NetAxis services have started and the upstream endpoint is responding.

## 4. Prepare the Deployment

Obtain the deployment package and enter its directory.

Generate a protected environment file:

```bash
bash scripts/generate-secrets.sh
```

The script creates `.env` with independently generated database, JWT, and initial administrator secrets. It refuses to overwrite an existing file and creates the file with permissions `0600`.

### Configure the deployment

Open `.env` and verify the NetAxis application image:

```dotenv
NETAXIS_IMAGE=gnsoftlab/netaxis:0.1.0-rc1
```

The default application host binding is:

```dotenv
NETAXIS_BIND_ADDRESS=127.0.0.1
NETAXIS_HOST_PORT=8080
```

Keep the loopback binding for the standard Nginx deployment. If you change the host address or port, update the Nginx upstream configuration to match.

Also review the following settings:

- `POSTGRES_IMAGE` — PostgreSQL container image.
- `POSTGRES_DB` — NetAxis application database name.
- `NETAXIS_LICENSE_FILE` — absolute host-side path to the customer license file.

Do not copy secrets from another installation or reuse credentials across deployments.

### Initial administrator credentials

The secret-generation script also generates a random initial administrator password and stores it in `.env`.

Retrieve the initial login credentials from `.env`:

- Username: `ADMIN_LOGIN` (default: `admin`).
- Password: `ADMIN_PASSWORD` (randomly generated).

Use these credentials for the initial NetAxis Cloud Manager login.

Keep the credentials secure. The `.env` file contains administrator, database, and application authentication secrets. Store it securely and do not commit it to version control.

## 5. Install the Customer License

Install a NetAxis Community license from the GNSOFTLAB License Portal:

```bash
sudo bash scripts/install-netaxis-license.sh
```

The installer requests the organization, contact name, and email address, obtains the issued artifact, verifies its SHA-256 checksum, and installs it. It does not verify the license signature; the NetAxis application performs signature and product validation at runtime.

If you already have a customer-issued license file, install it instead:

```bash
sudo bash scripts/install-license-file.sh /path/to/customer-license.bin
```

Both installers default to the host path `/opt/netaxis/license/license.bin`, matching the read-only container mount at `/etc/netaxis/license/license.bin`. For a custom absolute host path, set the same value in `.env` as `NETAXIS_LICENSE_FILE` and pass that path to the installer (`--license-path` for the portal installer, or the optional destination argument for the file installer).

Both installers refuse to overwrite an existing license unless `--replace` is supplied. Replacement creates a timestamped backup. Neither installer runs Docker commands or restarts services.

Install the license before the first deployment. If replacing a license on an already running deployment, recreate only the NetAxis service after installation:

```bash
docker compose up -d --no-build --force-recreate netaxis
```

The portal installer requires root, curl 8.4.0 or newer, Python 3, and the standard Linux utilities listed by its help output.

## 6. Validate and Start NetAxis

Before starting the deployment, ensure that:

- The `.env` file is configured with the intended NetAxis application image.
- A valid NetAxis license is installed at the configured host path.
- The `.env` file has restrictive permissions (`0600`).
- Docker Engine and Docker Compose are installed and running.

Review the configuration without displaying resolved secret values:

```bash
docker compose config --quiet
```

Authenticate to the container registry if required, then run the installer:

```bash
bash scripts/install.sh
```

Use this helper for the first start rather than running `docker compose up` directly. It checks the environment, license file, Docker Engine, Compose configuration, and existing project resources before starting services.

The installer:

1. Validates required settings and secret formats.
2. Verifies the PostgreSQL initialization script.
3. Checks that the `.env` file has restrictive permissions (`0600`).
4. Checks Docker Engine and Docker Compose.
5. Validates the Compose configuration.
6. Refuses to adopt existing project containers or an existing database volume.
7. Pulls the configured application and PostgreSQL images.
8. Starts the services and waits for their health checks.

If startup fails or times out, the stack is left in place for inspection. The installer does not delete volumes or perform automatic cleanup.

This procedure is intended for a fresh installation. Do not use it to upgrade an existing deployment.

## 7. Enable and Verify Nginx

The standard production URL is the HTTPS hostname configured in DNS and Nginx, for example:

```text
https://netaxis.example.com/
```

The default local application endpoint is:

```text
http://127.0.0.1:8080/
```

This is the internal Nginx upstream. It is intended for local health checks and troubleshooting, not direct remote customer access.

### Configure the Nginx upstream

The default deployment configuration uses:

```dotenv
NETAXIS_BIND_ADDRESS=127.0.0.1
NETAXIS_HOST_PORT=8080
```

The corresponding Nginx upstream is:

```nginx
proxy_pass http://127.0.0.1:8080;
```

If you change `NETAXIS_BIND_ADDRESS` or `NETAXIS_HOST_PORT` in `.env`, update the Nginx upstream to use the same host address and port.

The upstream must point to the host-side published port, not the application's internal container port (80).

### Enable the Nginx site

After replacing the example hostname and certificate paths in the Nginx configuration:

1. Install the site configuration in the appropriate Nginx configuration directory for your distribution.

2. Validate the Nginx configuration:

   ```bash
   sudo nginx -t
   ```

3. Enable the site using the distribution's Nginx layout, then reload Nginx:

   ```bash
   sudo systemctl reload nginx
   ```

4. Confirm that the HTTPS hostname reaches the NetAxis login page and that the certificate is trusted.

Do not expose the NetAxis application port or PostgreSQL directly to the Internet. Keep the application bound to loopback and allow public web traffic through Nginx.

## 8. Post-Installation Checks

Check service status:

```bash
docker compose ps
```

Check the local application upstream:

```bash
curl -fsS http://127.0.0.1:8080/api/version
```

Check the customer-facing HTTPS endpoint:

```bash
curl -fsS https://netaxis.example.com/api/version
```

A healthy HTTP endpoint does not by itself verify administrator access, licensing, database-backed features, or device connectivity. Complete the [Deployment Checklist](DEPLOYMENT_CHECKLIST.md).

## 9. Basic Operations

Stop services without deleting persistent data:

```bash
docker compose stop
```

Start stopped services:

```bash
docker compose start
```

Nginx is managed separately through the host's service manager. Stopping the NetAxis Compose services does not stop Nginx, but the portal will be unavailable until the application is running again.

Do not use `docker compose down -v` as routine maintenance. The named PostgreSQL volume contains persistent application data.

Read the [Upgrade](UPGRADING.md), [Backup and Restore](BACKUP_RESTORE.md), and [Operations](OPERATIONS.md) guides before performing maintenance.
