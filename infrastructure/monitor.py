"""Report a single actionable alarm for each installation; no credentials in logs."""
from datetime import datetime, timedelta, timezone
import json
import os
import shutil
import socket
import subprocess
from urllib.request import urlopen

env = os.environ
aws = ["aws", "--region", env["AWS_REGION"]]

def game_responds():
    query = b"\xff\xff\xff\xffTSource Engine Query\0"
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(4)
        sock.connect(("127.0.0.1", 27015))
        sock.send(query)
        reply = sock.recv(4096)
        if reply.startswith(b"\xff\xff\xff\xffA") and len(reply) == 9:
            sock.send(query + reply[5:])
            reply = sock.recv(4096)
        return reply.startswith(b"\xff\xff\xff\xffI")

def forum_responds():
    with urlopen(f"https://{env['HOSTNAME_PUBLIC']}/srv/status", timeout=8) as response:
        if response.read().strip() != b"ok":
            return False
    objects = json.loads(subprocess.check_output(
        aws + ["s3api", "list-objects-v2", "--bucket", env["BACKUP_BUCKET"], "--output", "json"]
    )).get("Contents", [])
    cutoff = datetime.now(timezone.utc) - timedelta(hours=36)
    return any(obj["Key"].endswith((".tar.gz", ".sql.gz")) and obj["Size"] > 0
               and datetime.fromisoformat(obj["LastModified"]) > cutoff for obj in objects)

try:
    disks = [shutil.disk_usage(path) for path in ("/", "/srv/glutworks")]
    space = all(disk.free > 0.1 * disk.total for disk in disks)
    service = forum_responds() if env["SERVICE"] == "forum" else game_responds()
    healthy = space and service
    print(f"Disk space healthy: {space}. Service and backups healthy: {service}.")
except (OSError, ValueError, subprocess.SubprocessError) as exc:
    print(f"Health check failed: {exc}")
    healthy = False
subprocess.run(aws + ["cloudwatch", "put-metric-data", "--namespace", "GlutWorks",
                      "--metric-name", "Healthy", "--dimensions", f"Installation={env['MONITOR_ID']}",
                      "--value", str(int(healthy))], check=True)
