# NetAxis Upgrade Procedure

## 1. Scope and Compatibility

The deployment bundle and NetAxis application image have independent versions.

This procedure upgrades only the NetAxis application image. It does not change the PostgreSQL image or remove/recreate the named PostgreSQL data volume.

An application upgrade may include database schema migrations. Reverting the application image after a migration is not necessarily safe. Always review release notes and compatibility information for the target application image before upgrading.

## 2. Preconditions

Before an upgrade:

- Confirm the target image tag or immutable digest is approved and qualified.
- Confirm the host architecture is supported by that image.
- Confirm the current NetAxis and PostgreSQL services are healthy.
- Confirm sufficient disk space for the new image and a database backup.
- Confirm the customer license is current and available.
- Schedule an appropriate maintenance window.
- Ensure a protected off-host backup policy exists.

Use the exact image tag or digest supplied for the target deployment.

## 3. Run the Upgrade

The helper accepts one target image reference:

```bash
bash scripts/upgrade.sh gnsoftlab/netaxis:<qualified-version>
```

Or use an immutable digest:

```bash
bash scripts/upgrade.sh gnsoftlab/netaxis@sha256:<image-digest>
```

The helper:

1. Validates the current and target image references.
2. Requires both services to be running and healthy.
3. Creates a pre-upgrade backup of the current database, environment, Compose configuration, and license.
4. Pulls the target application image.
5. Updates only the `NETAXIS_IMAGE` setting in `.env` and secures the file with mode `0600`.
6. Validates the resolved Compose configuration in quiet mode.
7. Recreates only the NetAxis application service using `docker compose up -d --no-deps netaxis`.
8. Waits for the application image health check.

PostgreSQL is not recreated by the upgrade helper. The database volume is not removed.

## 4. Failure Handling

If the new application does not become healthy, the helper leaves the environment and containers in place for inspection. The new image reference remains configured in `.env`; the helper does not automatically restore the previous image reference, restart PostgreSQL, delete volumes, or restore the database.

This is intentional: an application migration may have changed the database schema. Automatically switching back to an older image could make the deployment less recoverable.

Inspect:

```bash
docker compose ps --all
docker compose logs --tail=200 netaxis
docker compose logs --tail=200 postgres
```

Review the pre-upgrade backup and target image compatibility before choosing a recovery action.

A database restore is a separate, explicitly confirmed operation described in [Backup and Restore](BACKUP_RESTORE.md).

## 5. Post-Upgrade Checks

After the health check passes, verify:

- Frontend availability.
- `/api/version` reports the expected application version and build metadata.
- Administrator login.
- Community license validation.
- Dashboard and core API requests.
- Device management and telemetry workflows.
- OpenWrt agent communication over the intended HTTPS endpoint.
- Database-backed application data is intact.

The container health check only verifies the HTTP version endpoint. It does not replace these functional checks.

## 6. PostgreSQL Upgrades

Do not upgrade PostgreSQL major versions as part of an application image upgrade.

A PostgreSQL major-version migration requires its own backup, compatibility assessment, migration plan, and restore/recovery procedure. Changing `POSTGRES_IMAGE` to another major version against the existing data directory is not a supported upgrade method.
