# NetAxis Deployment Configuration

## 1. Configuration Files

The deployment uses:

- `docker-compose.yml` — NetAxis and PostgreSQL services.
- `.env` — deployment name, application image, database settings, secrets, and host paths.
- `/opt/netaxis/license/license.bin` — default host-side customer license file.

Generate a new environment file:

```bash
bash scripts/generate-secrets.sh
```

The generator creates `.env` only if it does not already exist. It generates independent database, JWT, and initial administrator secrets and writes the file with mode `0600`. Secret values are never printed.

The generated `.env` file contains sensitive credentials. Keep it protected and do not commit it to version control.

Review the generated settings before starting the services.

## 2. Application Image

The NetAxis RC1 deployment uses the following application image:

```dotenv
NETAXIS_IMAGE=gnsoftlab/netaxis:0.1.0-rc1
```

Supported reference formats:

```text
gnsoftlab/netaxis:<version>
gnsoftlab/netaxis@sha256:<image-digest>
```

Use an explicitly versioned image or an image digest. Do not use the `latest` tag.

For the RC1 installation, use `gnsoftlab/netaxis:0.1.0-rc1`. Keep the image reference consistent when performing an upgrade or restoring a deployment.

## 3. PostgreSQL

The default database service uses PostgreSQL 16.

| Setting | Default |
|---|---|
| Image | `postgres:16` |
| Database | `netaxis_db` |
| Initialization account | `netaxis_bootstrap` |
| Application account | `netaxis_app` |
| Service hostname | `postgres` |
| Service port | `5432` |

The database is reachable by the application over the private Compose network. It is not published on a host port.

The database data directory is stored in a named volume. The volume name is derived from `NETAXIS_DEPLOYMENT_NAME`. Keep that setting stable; changing it causes Compose to address a different volume.

The initialization account is used only when PostgreSQL creates a new data directory. The initialization script creates the separate application account and grants it ownership of the application database and schema. Existing database volumes are not changed by editing these settings. In particular, changing `POSTGRES_DB` from an earlier database name to `netaxis_db` does not rename an existing database; an existing deployment needs a planned database migration and matching application configuration.

Do not remove the database volume during routine upgrades or troubleshooting. A PostgreSQL major-version upgrade requires a separate migration plan and verified backup.

## 4. Required Secrets

The `scripts/generate-secrets.sh` script automatically generates the following independent secrets:

- `POSTGRES_INITDB_PASSWORD` — database initialization account password.
- `POSTGRES_PASSWORD` — NetAxis application database password.
- `JWT_ADMIN_SECRET` — administrator authentication secret.
- `JWT_DEVICE_SECRET` — device authentication secret.
- `ADMIN_PASSWORD` — initial NetAxis administrator password.

The generator creates independent 32-byte random values encoded as 64 hexadecimal characters.

The initial administrator username is configured through `ADMIN_LOGIN` (default: `admin`). The generated administrator password is stored in `.env` under `ADMIN_PASSWORD`.

Retrieve these credentials from `.env` for the initial NetAxis Cloud Manager login.

Keep the generated `.env` file protected. Do not reuse secrets across installations or commit the file to version control.

The initialization and application database account names must be different.

Do not change generated secrets on an existing deployment without understanding their impact on database access and application authentication.

## 5. License Installation

The recommended method requests a NetAxis Community license from the GNSOFTLAB License Portal:

```bash
sudo bash scripts/install-netaxis-license.sh
```

For a customer-issued license file already on the host, use:

```bash
sudo bash scripts/install-license-file.sh /path/to/customer-license.bin
```

Both installers default to `/opt/netaxis/license/license.bin`. They install the file with mode `0600` and refuse to overwrite an existing license unless `--replace` is supplied. Replacement creates a timestamped backup. For a custom absolute host path, set the same value in `.env` as `NETAXIS_LICENSE_FILE` and pass it to the installer with `--license-path` (portal method) or as the optional second argument (file method).

The portal installer verifies the downloaded artifact's SHA-256 checksum. The application remains responsible for validating the license signature and product identity.

## 6. Network Binding

The default NetAxis host endpoint is:

```text
127.0.0.1:8080 -> NetAxis container port 80
```

The corresponding `.env` settings are:

```dotenv
NETAXIS_BIND_ADDRESS=127.0.0.1
NETAXIS_HOST_PORT=8080
```

The application is published on the host through this address and port. The container itself listens on port `80`.

The standard deployment keeps the application bound to `127.0.0.1` and uses Nginx as the external HTTPS reverse proxy.

The installation script currently restricts the application host binding to `127.0.0.1`. Do not change this setting to expose the application directly on a public interface.

If the host port is changed, update the Nginx upstream configuration to match. For example, if `NETAXIS_HOST_PORT=8082`, the corresponding upstream must use:

```nginx
proxy_pass http://127.0.0.1:8082;
```

PostgreSQL has no host port mapping. It is accessible only through the private Docker Compose network.

## 7. License Mount

The host-side path is configured by `NETAXIS_LICENSE_FILE`. The default in `.env.example` is:

```text
/opt/netaxis/license/license.bin
```

The file is mounted read-only inside the container at:

```text
/etc/netaxis/license/license.bin
```

The host-side file must exist before starting the application. Use `scripts/install.sh` for the first start so the license file and configuration are checked before containers are created. The container-side `NETAXIS_LICENSE_PATH` remains `/etc/netaxis/license/license.bin`.

## 8. Configuration Validation

Validate the Compose configuration:

```bash
docker compose config --quiet
```

The full rendered Compose configuration can contain resolved secret values. Do not share unredacted output.
