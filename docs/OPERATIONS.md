# NetAxis Operations

## 1. Service Overview

The Compose project runs:

- `netaxis` — published NetAxis application image.
- `postgres` — PostgreSQL database.

Persistent PostgreSQL data is stored in the named `postgres_data` volume, named `<NETAXIS_DEPLOYMENT_NAME>_postgres_data`. PostgreSQL uses a bootstrap account for initial cluster setup and a separate non-superuser runtime account for NetAxis. Customer-specific configuration and license material remain on the host.

PostgreSQL init scripts execute only when the data directory is empty. Changing role settings in `.env` does not migrate an existing volume. Do not remove the volume to force initialization; use a planned, backed-up role migration for an existing deployment.

## 2. Inspect Status

From the deployment repository:

```bash
docker compose ps
docker compose ps --all
```

The application container's Docker health check requests `/api/version`. PostgreSQL has a `pg_isready` health check. Health status is a useful operational signal, not a substitute for application workflow checks.

## 3. Start and Stop

Start already-created services:

```bash
docker compose start
```

Stop services without removing containers or persistent storage:

```bash
docker compose stop
```

Restart only the application service:

```bash
docker compose restart netaxis
```

Avoid broad teardown commands during routine operations. In particular, do not use `docker compose down -v`; the named volume contains the application database.

## 4. Logs

Inspect recent logs:

```bash
docker compose logs --tail=100 netaxis
docker compose logs --tail=100 postgres
```

Follow logs during a controlled maintenance operation:

```bash
docker compose logs --follow netaxis
```

Logs may contain sensitive operational information. Review and redact before sharing.

## 5. Backup and Restore

Create a backup:

```bash
bash scripts/backup.sh
```

Verify the checksums in a backup directory:

```bash
cd /path/to/netaxis-backup-directory
sha256sum --check SHA256SUMS
```

Restore requires a verified backup and explicit interactive confirmation:

```bash
bash scripts/restore.sh /path/to/netaxis-backup-directory
```

The restore helper creates a pre-restore backup before replacing database contents. Read [Backup and Restore](BACKUP_RESTORE.md) before running it.

## 6. Upgrade

Use the dedicated helper with a qualified application image tag or digest:

```bash
bash scripts/upgrade.sh gnsoftlab/netaxis:<qualified-version>
```

Read [Upgrading](UPGRADING.md) before an upgrade. The helper updates only the application image reference and service; it does not change the PostgreSQL image or delete the data volume.

The upgrade helper creates a pre-upgrade backup before changing the application image. It does not perform an automatic rollback if the upgraded application fails to become healthy. Review the logs and pre-upgrade backup before deciding on recovery.

## 7. License Replacement

Request a renewed NetAxis Community license through the portal installer, or install a customer-issued license file:

```bash
sudo bash scripts/install-netaxis-license.sh --replace
```

Alternatively:

```bash
sudo bash scripts/install-license-file.sh --replace /path/to/renewed-license.bin
```

The installers verify or stage the new artifact before replacement and create a timestamped backup of the previous license. The default destination is `/opt/netaxis/license/license.bin`. For a custom absolute host path, pass the configured path to the installer and keep it identical to `NETAXIS_LICENSE_FILE` in `.env`. The installers do not restart containers. After a successful replacement, recreate only the NetAxis service during the maintenance window:

```bash
docker compose up -d --no-build --force-recreate netaxis
```

Validate application health, license status, and expected licensed limits after restart.

The portal installer verifies the downloaded artifact's SHA-256 checksum. The customer-issued file installer stages and checks the copied file. Neither installer validates the license signature; the NetAxis licensing framework performs signature and product validation when it reads the license.

Do not copy license contents into tickets, command output, or logs.

## 8. Host Maintenance

Keep Docker Engine and Compose updated through the host's normal maintenance process. Monitor disk use, especially image storage, database volume capacity, and backup retention.

Do not delete images, volumes, or backup directories as generic cleanup without confirming their ownership and recovery purpose.
