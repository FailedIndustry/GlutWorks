"""Render the official standalone container config. JSON is valid YAML."""
import json
import os
from urllib.parse import urlsplit
from pathlib import Path

env = os.environ
root = Path(__file__).resolve().parents[1]
state = Path(env["FORUM_STATE"]).resolve()
production = env.get("FORUM_MODE", "local") == "production"
templates = ["postgres", "redis", "web", "web.ratelimited"]
settings = {
    "LANG": "en_US.UTF-8",
    "UNICORN_WORKERS": "2",
    "DISCOURSE_HOSTNAME": env.get("FORUM_HOST", "localhost"),
    "DISCOURSE_DEVELOPER_EMAILS": env.get("ADMIN_EMAIL", "admin@localhost.test"),
    "DISCOURSE_NOTIFICATION_EMAIL": env.get("FROM_EMAIL", "forum@localhost.test"),
}
ports = ["127.0.0.1:4080:80"]
if production:
    templates += ["web.ssl", "web.letsencrypt.ssl"]
    ports = ["80:80", "443:443"]
    settings.update({
        "LETSENCRYPT_ACCOUNT_EMAIL": env["ADMIN_EMAIL"],
        "DISCOURSE_SMTP_ADDRESS": env["SMTP_HOST"],
        "DISCOURSE_SMTP_PORT": "587",
        "DISCOURSE_SMTP_USER_NAME": env["SMTP_USER"],
        "DISCOURSE_SMTP_PASSWORD": env["SMTP_PASSWORD"],
        "DISCOURSE_S3_USE_IAM_PROFILE": "true",
        "DISCOURSE_S3_REGION": env["AWS_REGION"],
        "DISCOURSE_S3_UPLOAD_BUCKET": env["MEDIA_BUCKET"],
        "DISCOURSE_ENABLE_S3_UPLOADS": "true",
        "DISCOURSE_SECURE_UPLOADS": "true",
        "DISCOURSE_S3_USE_ACLS": "false",
        "DISCOURSE_S3_ENABLE_ACCESS_CONTROL_TAGS": "true",
        "DISCOURSE_S3_CDN_URL": env["MEDIA_CDN"],
        "DISCOURSE_S3_USE_CDN_URL_FOR_ALL_UPLOADS": "true",
        "DISCOURSE_S3_INSTALL_CORS_RULE": "false",
        "DISCOURSE_S3_CONFIGURE_TOMBSTONE_POLICY": "false",
        "DISCOURSE_INCLUDE_S3_UPLOADS_IN_BACKUPS": "true",
        "DISCOURSE_SECURE_UPLOADS_ALLOW_EMBED_IMAGES_IN_EMAILS": "false",
        "DISCOURSE_BACKUP_LOCATION": "s3",
        "DISCOURSE_S3_BACKUP_BUCKET": env["BACKUP_BUCKET"],
        "DISCOURSE_BACKUP_FREQUENCY": "1",
        "DISCOURSE_BACKUP_WITH_UPLOADS": "true",
    })
else:
    settings.update({
        "DISCOURSE_PORT": "4080",
        "DISCOURSE_SMTP_ADDRESS": "127.0.0.1",
        "DISCOURSE_SMTP_PORT": "1025",
        "DISCOURSE_SMTP_ENABLE_START_TLS": "false",
        "DISCOURSE_FORCE_HTTPS": "false",
    })
    ports.extend(["127.0.0.1:4081:8025", "127.0.0.1:4090:4090"])

volumes = [(state / "data", "/shared"), (state / "data/log/var-log", "/var/log"),
           (root / "website", "/glutworks/website:ro"),
           (root / "harness/addons.json", "/glutworks/addons.json:ro")]
tailnet = state / "tailnet-origin"
if not production and tailnet.is_file():
    url = urlsplit(tailnet.read_text().strip())
    if url.scheme != "https" or not url.hostname or not url.hostname.endswith(".ts.net"):
        raise ValueError("expected a Tailscale HTTPS origin")
    settings.update(DISCOURSE_HOSTNAME=url.hostname, DISCOURSE_PORT=str(url.port or 443),
                    DISCOURSE_FORCE_HTTPS="true")
    volumes.append((root / "website/tailnet-media.conf",
                    "/etc/nginx/conf.d/outlets/server/glutworks-media.conf:ro"))
config = {
    "templates": [f"templates/{name}.template.yml" for name in templates],
    "params": {"version": "125fa6f49d2f38cfcb75b5a537ed6ae0cb530e4b"},
    "env": settings,
    "expose": ports,
    "links": [],
    "volumes": [{"volume": {"host": str(host), "guest": guest}} for host, guest in volumes],
}
os.umask(0o077)
(state / "launcher/containers/glutworks-forum.yml").write_text(json.dumps(config, indent=2))
