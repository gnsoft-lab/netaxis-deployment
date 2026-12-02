# NetAxis Deployment Checklist

Use this checklist after installing NetAxis or making a significant configuration change.

## 1. Host and Services

- [ ] Docker Engine is running.
- [ ] Docker Compose is available.
- [ ] The configured NetAxis and PostgreSQL images are present.
- [ ] Both Compose services are running.
- [ ] PostgreSQL reports healthy.
- [ ] NetAxis reports healthy.
- [ ] The application is bound to the intended host address and port.
- [ ] PostgreSQL is not exposed on a public host port.
- [ ] NetAxis is running the expected RC1 image (`gnsoftlab/netaxis:0.1.0-rc1`).

Useful commands:

```bash
docker compose ps
docker compose logs --tail=100 netaxis
docker compose logs --tail=100 postgres
```

## 2. Application

- [ ] The web interface opens through the configured HTTPS endpoint.
- [ ] The initial administrator credentials have been retrieved securely from `.env`.
- [ ] Administrator sign-in works.
- [ ] The application version is the expected RC1 version (`0.1.0-rc1`).
- [ ] Main dashboard and application pages load.
- [ ] API requests complete successfully.
- [ ] The initial administrator credentials are stored securely.

## 3. License

- [ ] The customer license file exists at the configured host path.
- [ ] The license file is protected from unauthorized access.
- [ ] The application accepts the license.
- [ ] The expected edition and licensed limits are displayed or enforced.

## 4. Network and HTTPS

- [ ] DNS resolves to the intended host.
- [ ] HTTPS certificate is valid for the configured hostname.
- [ ] The reverse proxy forwards requests to the local NetAxis endpoint.
- [ ] Browser access works without mixed-content or redirect errors.
- [ ] Managed devices can reach the configured HTTPS endpoint.
- [ ] Nginx upstream matches `NETAXIS_BIND_ADDRESS` and `NETAXIS_HOST_PORT`.

## 5. Persistence and Recovery

- [ ] Application data remains available after restarting NetAxis.
- [ ] Application data remains available after recreating the NetAxis container.
- [ ] The PostgreSQL data volume is present and persistent.
- [ ] A backup has been created.
- [ ] Backup checksums verify successfully.
- [ ] Restore has been tested in a separate deployment.

## 6. Operational Readiness

- [ ] `.env` and the license file have restrictive permissions.
- [ ] Backups are stored in a protected location.
- [ ] Disk usage and backup retention are monitored.
- [ ] Upgrade and recovery procedures are understood by the operator.
- [ ] Support logs are reviewed and redacted before sharing.
- [ ] The generated `.env` file is backed up securely.
