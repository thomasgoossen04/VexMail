# Running VexMail webmail on a VPS

VexMail's web mode speaks plain HTTP. Run it on loopback and let Caddy terminate TLS.

## 1. Install and set the password

Install the package from [Releases](https://github.com/thomasgoossen04/VexMail/releases), then create an
unprivileged user and set the web password as that user:

```console
$ sudo useradd --system --create-home --home-dir /var/lib/vexmail vexmail
$ sudo -u vexmail -H VexMail auth set-password
```

`which VexMail` shows where the package put the binary; use that path in the unit below.

## 2. systemd service

`/etc/systemd/system/vexmail.service`:

```ini
[Unit]
Description=VexMail webmail
After=network-online.target
Wants=network-online.target

[Service]
User=vexmail
Group=vexmail
Environment=HOME=/var/lib/vexmail
# Optional: keep secrets out of the config directory.
# EnvironmentFile=/etc/vexmail.env   # VEXMAIL_MASTER_KEY=..., VEXMAIL_MAIL_PASSWORD=...
ExecStart=/usr/bin/VexMail --web --bind 127.0.0.1 --port 7425
Restart=on-failure
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=read-only
ReadWritePaths=/var/lib/vexmail

[Install]
WantedBy=multi-user.target
```

```console
$ sudo systemctl daemon-reload
$ sudo systemctl enable --now vexmail
$ journalctl -u vexmail -f
```

If `/etc/vexmail.env` holds secrets, make it `chmod 600` and owned by root.

## 3. Caddy

`/etc/caddy/Caddyfile`:

```caddyfile
mail.example.com {
	reverse_proxy 127.0.0.1:7425
}
```

Caddy obtains the certificate itself. Then turn on **Settings → Web Access → Require HTTPS**, so the session
cookie is marked `Secure`.

Keep port 7425 closed in the firewall: only Caddy should reach it.

## Backups

Everything VexMail stores is under the service user's home: settings and `master.key` in the config
directory, the mailbox database `vexmail.kv` in the data directory. Stop the service before copying the
database. Back up `master.key` too, or the stored mail passwords cannot be decrypted.
