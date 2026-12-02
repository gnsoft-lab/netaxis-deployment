# Nginx HTTPS Reverse Proxy

Nginx is a required part of the standard production deployment when the NetAxis portal must be accessed by remote administrators and managed devices.

The NetAxis Docker Compose service binds to `127.0.0.1:8080`. This is the private host-local upstream for Nginx, not the public portal URL. Nginx accepts HTTPS connections for the deployment hostname and proxies them to this local endpoint.

## Host prerequisites

- Install Nginx on the deployment host using the package manager for your supported Linux distribution.
- Create a DNS A/AAAA record for the portal hostname pointing to the deployment server.
- Obtain a trusted TLS certificate for that hostname. Certbot is one option, but certificate provisioning is not tied to Certbot.
- Configure the host firewall to allow inbound TCP 443. Allow TCP 80 if you use the supplied HTTP-to-HTTPS redirect or need it for certificate validation.

## Configure Nginx

1. Copy `nginx.conf.example` into the appropriate Nginx site configuration location for your distribution.
2. Replace `netaxis.example.com` with your actual portal hostname.
3. Replace the certificate and private-key paths with the paths for your trusted TLS certificate.
4. Confirm that the NetAxis Compose service is running and that `http://127.0.0.1:8080/` responds locally.
5. Test and reload Nginx:

   ```bash
   sudo nginx -t
   sudo systemctl reload nginx
   ```

6. Browse to `https://<your-portal-hostname>/` and verify the certificate and NetAxis login page.

The supplied configuration forwards the original host, client address, and HTTPS scheme. Preserve these headers when adapting the proxy configuration. Verify browser login, redirects, API requests, and managed-device connectivity through the public HTTPS hostname before considering the deployment ready.

The supplied configuration uses separate locations for `/api/` and `/`. Both locations forward to the same NetAxis application upstream: the API location handles backend API requests, while the root location handles the frontend and remaining application routes.

## Important

- Do not publish port 8080 to a public interface. Keep the Compose bind address at `127.0.0.1` for the standard deployment.
- Do not expose the PostgreSQL service to the Internet.
- The Nginx service and TLS certificate are managed on the host, separately from Docker Compose. They must be included in host provisioning, monitoring, backup, and maintenance procedures.
- Local checks against `http://127.0.0.1:8080` are for troubleshooting only. Remote clients must use the public HTTPS hostname.
