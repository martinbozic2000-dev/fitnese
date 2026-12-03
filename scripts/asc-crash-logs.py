#!/usr/bin/env python3
"""Print the app's latest TestFlight crash reports (the ones a tester shared from the crash alert).

For each: when, build, device model, OS, then the crash log's header lines that say what happened and the crashed
thread's frames. Never prints the tester's name, e-mail or comment, nor a key.

Usage: asc-crash-logs.py KEY_PATH KEY_ID ISSUER_ID BUNDLE_ID [COUNT]
"""
import base64
import json
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(sig: bytes) -> bytes:
    assert sig[0] == 0x30
    i = 2 if sig[1] < 0x80 else 2 + (sig[1] & 0x7F)
    out = b""
    for _ in range(2):
        assert sig[i] == 0x02
        length = sig[i + 1]
        value = sig[i + 2:i + 2 + length].lstrip(b"\x00")
        out += value.rjust(32, b"\x00")
        i += 2 + length
    return out


def token(key_path: str, key_id: str, issuer: str) -> str:
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    now = int(time.time())
    payload = b64url(json.dumps({"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode())
    signing_input = f"{header}.{payload}".encode()
    sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=signing_input,
                         capture_output=True, check=True).stdout
    return f"{header}.{payload}.{b64url(der_to_raw(sig))}"


def get(url: str, jwt: str):
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {jwt}"})
    try:
        with urllib.request.urlopen(req, timeout=60) as res:
            return json.loads(res.read())
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")[:600]
        print(f"HTTP {error.code} for {url.split('?')[0]}: {detail}")
        return None


KEEP = re.compile(r"^(Incident|Hardware Model|Process|Identifier|Version|Code Type|Role|Date/Time|Launch Time|"
                  r"OS Version|Exception|Termination|Triggered by|Crashed Thread|Application Specific|"
                  r"Last Exception Backtrace|Thread \d+.*Crashed|Thread \d+ name)", re.I)


def summary(log: str) -> str:
    """The lines that say what happened, the last-exception backtrace and the crashed thread (at most 45 frames)."""
    lines = log.splitlines()
    out, i = [], 0
    while i < len(lines):
        line = lines[i]
        if KEEP.match(line):
            out.append(line)
            block = line.lower().startswith("last exception backtrace") or "crashed" in line.lower() and \
                line.lower().startswith("thread")
            asi = line.lower().startswith("application specific")
            if block or asi:
                j = i + 1
                while j < len(lines) and lines[j].strip() and j - i <= 45:
                    out.append(lines[j])
                    j += 1
                i = j
                continue
        i += 1
    return "\n".join(out)


def main() -> None:
    key_path, key_id, issuer, bundle_id = sys.argv[1:5]
    count = int(sys.argv[5]) if len(sys.argv) > 5 else 6
    jwt = token(key_path, key_id, issuer)
    apps = get(f"{API}/apps?filter[bundleId]={bundle_id}&fields[apps]=bundleId", jwt)
    if not apps or not apps.get("data"):
        print("App not found for this bundle id.")
        sys.exit(1)
    app_id = apps["data"][0]["id"]
    listing = get(f"{API}/apps/{app_id}/betaFeedbackCrashSubmissions?sort=-createdDate&limit={count}"
                  "&include=build&fields[builds]=version"
                  "&fields[betaFeedbackCrashSubmissions]=createdDate,deviceModel,osVersion,appPlatform,devicePlatform,"
                  "buildBundleId,build", jwt)
    if listing is None:
        sys.exit(1)
    builds = {b["id"]: b["attributes"].get("version") for b in listing.get("included", []) if b["type"] == "builds"}
    items = listing.get("data", [])
    print(f"{len(items)} shared crash report(s)")
    for item in items:
        a = item["attributes"]
        build_id = ((item.get("relationships", {}).get("build") or {}).get("data") or {}).get("id")
        print("=" * 100)
        print(f"{a.get('createdDate')} | build {builds.get(build_id, '?')} | {a.get('buildBundleId')} | "
              f"{a.get('deviceModel')} | {a.get('devicePlatform') or a.get('appPlatform')} {a.get('osVersion')}")
        log = get(f"{API}/betaFeedbackCrashSubmissions/{item['id']}/crashLog", jwt)
        text = ((log or {}).get("data") or {}).get("attributes", {}).get("logText")
        print(summary(text) if text else "(no crash log)")


if __name__ == "__main__":
    main()
