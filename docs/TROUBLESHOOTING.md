# NetAxis Troubleshooting

## 1. Check Service State

```bash
docker compose ps --all
docker compose logs --tail=200 netaxis
docker compose logs --tail=200 postgres
```

Review and redact passwords, tokens, license data, and customer-identifying information before sharing diagnostic output.

## 2. Compose Configuration Errors

Validate the configuration without displaying resolved secrets:

```bash
docker compose config --quiet
```

Common causes include:
- Missing `.env`.
- Required setting not configured.
- `NETAXIS_IMAGE` still contains the example placeholder.
- Incorrect license file path or missing license file.
- YAML indentation or quoting errors.

Do not share the full rendered Compose configuration because it can contain secret values.

## 3. PostgreSQL Is Not Healthy

Inspect:

```bash
docker compose logs --tail=200 postgres
docker compose ps postgres
```

Check that the database can initialize, host storage has free space, database settings are correct, and the persistent volume is available.

Do not remove or recreate the database volume as a troubleshooting shortcut.

## 4. NetAxis Is Unhealthy

Inspect:

```bash
docker compose logs --tail=200 netaxis
docker inspect --format '{{.State.Health.Status}}' "$(docker compose ps -q netaxis)"
```

Check application startup messages, database connectivity, and license availability. A healthy HTTP endpoint does not guarantee that all application features are working.

## 5. Database Connection Failure

Verify that PostgreSQL is healthy and that the NetAxis service uses:

- Host: `postgres`
- Port: `5432`
- Database: the configured `POSTGRES_DB`
- User: the configured `POSTGRES_USER`

The application and database must share the private Compose network. The application account must own the NetAxis database and schema.

The database initialization script runs only when the data volume is first created. If an existing volume is missing the application account, do not delete or recreate it. Use a planned, backed-up administrative recovery procedure.

## 6. License Errors

Verify that:
- A non-empty license file exists at the configured host path.
- `NETAXIS_LICENSE_FILE` matches the Compose bind-mount source.
- The file is mounted read-only at `/etc/netaxis/license/license.bin`.
- The effective user running the NetAxis container can read the mounted license file.

The standard license installer creates the host license file with mode `0600`. With the default permissions, the NetAxis container must run as root or another appropriately authorized user.

The license installer scripts install the supplied license file. The NetAxis application validates the license signature and product identity when it reads the file.

## 7. Image Pull or Registry Authentication Failure

Check that `NETAXIS_IMAGE` contains the correct image name and version and that the host is authenticated to the image registry if required.

Use the image version supplied for your deployment. Do not substitute an unrelated image version as a workaround.

## 8. Reverse Proxy or HTTPS Problems

The default application binding is `127.0.0.1:8080`. Confirm that the reverse proxy targets this endpoint and that DNS, firewall rules, and TLS certificates are correct.

If the application works locally but not through HTTPS, verify that the reverse proxy preserves the original host and forwards the HTTPS scheme and client address using the headers supported by your NetAxis version. Use the supplied reverse-proxy example as a starting point and validate it with your deployment.

## 9. Upgrade Failure

Do not automatically revert the application image after an upgrade failure. The target version may have changed the database schema.

Inspect application and PostgreSQL logs, preserve the pre-upgrade backup, and review the target version's compatibility and recovery instructions before proceeding.

See [Upgrading](UPGRADING.md) and [Backup and Restore](BACKUP_RESTORE.md).

## 10. Backup or Restore Failure

For backup failure, confirm PostgreSQL is healthy, the configured license file exists, sufficient disk space is available, and the destination is writable and protected.

For restore failure, preserve the pre-restore backup directory and inspect PostgreSQL logs. The restore helper leaves NetAxis stopped if the database restore fails. Do not delete volumes or retry against a different database until the target and recovery plan are understood.
