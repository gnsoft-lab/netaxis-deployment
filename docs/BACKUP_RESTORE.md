# NetAxis Backup and Restore

## 1. Backup Contents

The backup helper creates a timestamped directory containing:

- `database.dump` — PostgreSQL custom-format database dump.
- `.env` — deployment environment file, including secrets.
- `docker-compose.yml` — Compose configuration used for the backup.
- `license.bin` — customer license file.
- `manifest.txt` — non-secret deployment and database metadata.
- `SHA256SUMS` — checksums for the backup files.

A backup contains sensitive credentials, customer data, and license material. Protect it accordingly.

The default backup root is `./backups/`, which is excluded from version control. An alternate protected destination may be supplied as the first argument.

## 2. Create a Backup

Run from the deployment directory:

```bash
bash scripts/backup.sh
```

Or specify a destination:

```bash
bash scripts/backup.sh /secure/backups/netaxis
```

The helper verifies that PostgreSQL is healthy, copies the protected deployment configuration and license, creates a database dump, checks that the dump can be read, and writes SHA-256 checksums.

The helper does not stop or modify the running services. PostgreSQL data is exported using `pg_dump` while the application remains available. Deployment configuration and license files are copied separately, so coordinate backups with any changes to those files.

## 3. Verify a Backup

From the backup directory:

```bash
sha256sum --check SHA256SUMS
```

A checksum pass verifies the files against the recorded checksums. It does not prove that the database can be restored. Test restoration in a separate deployment.

## 4. Restore a Database

Restore replaces database objects and customer data. Confirm the backup, target deployment, database, and application version before proceeding.

Run:

```bash
bash scripts/restore.sh /path/to/netaxis-backup-directory
```

The helper:
1. Verifies required backup files and checksums.
2. Checks the target database name, database user, and configured NetAxis image reference against the backup manifest.
3. Checks PostgreSQL major-version compatibility and database archive readability.
4. If NetAxis is running, verifies that its container image matches the image recorded in the backup.
5. Creates a pre-restore backup of the current database.
6. Stops NetAxis to prevent application writes.
7. Restores the database.
8. Starts NetAxis again only if it was running before the restore. Otherwise, it remains stopped.

If restoration fails, NetAxis remains stopped for inspection. The helper does not delete Docker volumes or automatically revert the database.

The current `.env` and license file are not overwritten. For recovery onto a new host, configure the deployment and install the corresponding license before running the restore helper.

After restoration, verify application sign-in, licensing, and data integrity. An HTTP health check alone is not sufficient.

## 5. Protect Backup Storage

Treat the backup directory as confidential material. Do not commit it to version control, attach unredacted backups to support requests, or store it in a publicly accessible location.

Maintain protected off-host copies according to your organization's recovery policy.
