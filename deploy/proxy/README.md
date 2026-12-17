# Reverse proxy deployment

Reference TLS-terminating reverse proxy configurations for the generated
SeedWeb starter. Each terminates TLS on port 8443 (unprivileged; change to 443
if you can bind it) and forwards HTTP/1.1 to the application on
127.0.0.1:8081. Replace `/etc/seedweb/tls/cert.pem` and `key.pem` with your
certificate paths: usher's pure-Seed TLS signer requires an ECDSA P-256 pair.

Keep the application on loopback. When the proxy runs on the same host, set
`TRUSTED_PROXIES=127.0.0.1` and `COOKIE_SECURE=true` in config/identity.env
so the application trusts forwarded client addresses only from the proxy and
marks session cookies Secure. Proxy header, body and timeout limits must be at
least as restrictive as the application's configured limits.

Files: `usher.conf`, `nginx.conf`, `httpd.conf`, `Caddyfile`.
