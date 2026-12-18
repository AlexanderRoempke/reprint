"""Read-only outbound agent for Linux Pis/IPCs. No remote shell or actuator control."""
import json, os, platform, time, urllib.request, urllib.error, signal, sys
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
url = os.environ["REPRINT_SERVER_URL"].rstrip('/')
device_id = os.environ["REPRINT_DEVICE_ID"]
token = os.environ["REPRINT_DEVICE_TOKEN"]
while True:
    body = {"agent_version": "0.1.0", "architecture": platform.machine(), "mode": os.environ.get("REPRINT_EDGE_MODE", "telemetry-only"), "uptime_seconds": int(time.monotonic())}
    request = urllib.request.Request(url + '/api/devices/' + device_id + '/heartbeat', data=json.dumps(body).encode(), headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            print('heartbeat', response.status, flush=True)
    except (OSError, urllib.error.URLError):
        print('server unavailable; retry in 15 seconds', flush=True)
    time.sleep(15)
