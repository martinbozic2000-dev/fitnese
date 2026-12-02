#!/usr/bin/env python3
"""Revoke the Apple Development certificates this CI run created, so runs don't pile them up.

Every archive on a fresh runner has Xcode create a new development certificate through the App Store Connect API
(-allowProvisioningUpdates); the account allows only a few, and once they are used up archiving fails with "Your
account has reached the maximum number of certificates". The uploaded build is re-signed for distribution, so the
run's development certificate is not needed afterwards.

Only certificates whose serial number is in this runner's keychain are revoked: never one made anywhere else (another
app or project on the same account). Prints ids and counts only, never a key.

Usage: revoke-run-certificate.py KEY_PATH KEY_ID ISSUER_ID
"""
import base64
import json
import re
import subprocess
import sys
import time
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(sig: bytes) -> bytes:
    """An ECDSA signature from openssl (DER SEQUENCE of r, s) as the 64-byte r || s JWT uses."""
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


def keychain_serials() -> set:
    """Serial numbers (hex, upper case, no leading zeros) of the development certificates in the keychains."""
    pems = subprocess.run(["security", "find-certificate", "-a", "-c", "Apple Development", "-p"],
                          capture_output=True, text=True).stdout
    serials = set()
    for pem in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", pems, re.S):
        out = subprocess.run(["openssl", "x509", "-noout", "-serial"], input=pem, capture_output=True,
                             text=True).stdout
        if "=" in out:
            serials.add(out.strip().split("=", 1)[1].upper().lstrip("0"))
    return serials


def request(method: str, url: str, jwt: str):
    req = urllib.request.Request(url, method=method, headers={"Authorization": f"Bearer {jwt}"})
    with urllib.request.urlopen(req, timeout=30) as res:
        body = res.read()
        return json.loads(body) if body else None


def main() -> int:
    key_path, key_id, issuer = sys.argv[1:4]
    serials = keychain_serials()
    print(f"development certificates in this runner's keychain: {len(serials)}")
    if not serials:
        return 0
    jwt = token(key_path, key_id, issuer)
    certs = request("GET", f"{API}/certificates?limit=200&fields[certificates]=serialNumber,certificateType", jwt)
    revoked = 0
    for cert in certs.get("data", []):
        serial = (cert["attributes"].get("serialNumber") or "").upper().lstrip("0")
        if serial in serials:
            request("DELETE", f"{API}/certificates/{cert['id']}", jwt)
            print(f"revoked certificate {cert['id']} ({cert['attributes'].get('certificateType')})")
            revoked += 1
    print(f"revoked {revoked} certificate(s) this run created")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:  # cleanup must never fail the build
        print(f"::warning::Couldn't revoke this run's development certificate: {type(error).__name__}")
        sys.exit(0)
