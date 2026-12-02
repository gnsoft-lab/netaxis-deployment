# NetAxis Deployment Security

## 1. Protect Deployment Data

Do not store the following in version control:

- Customer `.env` files or configuration containing secrets.
- Database passwords, JWT secrets, or access tokens.
- Customer license files or activation material.
- TLS private keys and certificates containing private key material.
- Database dumps, backups, or support bundles containing customer data.
- SSH private keys or registry credentials.

Only non-secret examples and documentation should be stored with the deployment files. Review staged files before committing changes.

## 2. Secret Handling

Generate secrets on the deployment host or use an approved secret-management facility.

The `scripts/generate-secrets.sh` helper:

- Uses OpenSSL's cryptographically secure random generator.
- Generates independent database, JWT, and initial administrator secrets.
- Creates `.env` only when it does not already exist.
- Writes `.env` with mode `0600`.
- Does not print secret values.

The generated administrator password is stored in `.env` under `ADMIN_PASSWORD`. Protect this credential and use it for the initial NetAxis Cloud Manager login.

A local `.env` file is plaintext at rest. Restrict access to the deployment operator. Keep a secure backup because the file contains credentials needed for deployment operation and recovery.

Higher-assurance environments should use an appropriate secret manager or protected runtime injection mechanism.

## 3. Database Accounts

The PostgreSQL initialization account and NetAxis application account are separate.

The initialization account is used when creating a new database volume. The application account is a non-superuser account that owns the application database and schema. The initialization credentials are not passed to the NetAxis application container.

Protect both sets of credentials. Existing database volumes are not reinitialized when environment settings change. Changes to database accounts on an existing installation require a planned, backed-up administrative procedure.

## 4. License Material

Keep customer license files protected. The deployment package provides two installation methods: a portal installer that requests a NetAxis Community license and verifies the downloaded artifact checksum, and a file installer for a customer-issued license file. Neither installer verifies the license signature; the NetAxis application performs signature and product validation.

Do not commit license files, expose their contents in logs, or include them in support material shared without appropriate protection. The application validates the license.

The license file is mounted read-only into the application container.

## 5. Network Exposure

- Do not publish PostgreSQL to a public host interface.
- Keep the application bound to loopback by default.
- Use HTTPS for browser and device access outside the host.
- Do not publish internal application ports separately.
- Do not disable TLS certificate verification for external database connections as a troubleshooting shortcut.
- Review firewall rules and reverse-proxy access controls.

The standard deployment uses 127.0.0.1 for the application host binding and Nginx for external HTTPS access. The application host port is configurable, but the Nginx upstream must match it.

## 6. Persistent Data and Destructive Actions

Database volumes and backups contain customer data.

Installation, upgrade, backup, and restore procedures must not delete persistent volumes as routine cleanup. Restore replaces database contents and must require explicit operator confirmation.

Keep backups in a protected location and test recovery procedures before relying on them.

Changing the application image does not necessarily reverse database schema changes. Review compatibility information before upgrading or attempting recovery to an older version.

## 7. Logs and Diagnostics

Review logs before sharing them. Redact passwords, tokens, license information, customer addresses, public IPs where sensitive, and other customer-identifying information.

Do not publish full rendered Compose configuration because it can contain resolved secret values.

## 8. File Permissions

| File or directory | Recommended mode |
|---|---|
| `.env` | `0600` |
| Customer license file | `0600` |
| Backup files | `0600` |
| Secret-bearing directories | `0700` |

Protect the host account and storage locations used by the deployment.
