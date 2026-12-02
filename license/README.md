# Customer License File

Install a NetAxis Community license from the GNSOFTLAB License Portal:

```bash
sudo bash scripts/install-netaxis-license.sh
```

If a customer-issued license file has already been provided, install it with:

```bash
sudo bash scripts/install-license-file.sh /path/to/customer-license.bin
```

Both installers use `/opt/netaxis/license/license.bin` as the default host-side path. For a custom absolute host path, set the same value in `.env` as `NETAXIS_LICENSE_FILE` and pass it to the installer with `--license-path` (portal method) or as the optional second argument (file method).

The Compose configuration mounts the host-side file read-only inside the application container at:

```text
/etc/netaxis/license/license.bin
```

The portal installer verifies the downloaded artifact's SHA-256 checksum. The NetAxis application performs license signature and product validation when it reads the file.

Use `--replace` only when intentionally replacing an existing license. Both installers create a timestamped backup before replacement. After replacing a license on a running deployment, recreate only the NetAxis service:

```bash
docker compose up -d --no-build --force-recreate netaxis
```

Neither installer executes Docker commands or restarts services automatically.

Do not commit license files or customer-specific license data to version control. Keep the file protected and retain a secure copy according to your organization's recovery policy.
