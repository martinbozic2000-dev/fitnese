#!/usr/bin/env python3
"""Wait until Apple has validated an uploaded build, and fail if it rejected it.

`xcodebuild -exportArchive` ends with "Upload succeeded" as soon as the file is at Apple. Apple validates it after
that and can still reject it; the reason is then only e-mailed to the account holder and the build never appears in
TestFlight. Builds 21 to 28 were lost that way (ITMS-90683, a missing purpose string) while every run was green.

Exit 0: Apple accepted the build. Exit 1: Apple rejected it (the errors are printed) or didn't answer in time.
Prints no key.

Usage: asc-wait-upload.py KEY_PATH KEY_ID ISSUER_ID BUNDLE_ID BUILD_NUMBER [TIMEOUT_SECONDS]
"""
import importlib.util
import os
import sys
import time

spec = importlib.util.spec_from_file_location("asc", os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                                 "asc-crash-logs.py"))
asc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(asc)
API = asc.API


def verdict(uploads, build):
    """(state, errors) of the upload with that build number, or (None, []) when Apple doesn't list it yet."""
    for upload in (uploads or {}).get("data", []):
        attributes = upload.get("attributes", {})
        if str(attributes.get("cfBundleVersion")) != build:
            continue
        state = attributes.get("state") or {}
        errors = [f"{item.get('code')}: {item.get('description')}" for item in state.get("errors") or []]
        return state.get("state"), errors
    return None, []


def main() -> int:
    key_path, key_id, issuer, bundle_id, build = sys.argv[1:6]
    timeout = int(sys.argv[6]) if len(sys.argv) > 6 else 900
    deadline = time.time() + timeout
    app_id = None
    state = None
    while True:
        jwt = asc.token(key_path, key_id, issuer)  # a token lives ten minutes: a new one each round
        if app_id is None:
            apps = asc.get(f"{API}/apps?filter[bundleId]={bundle_id}&fields[apps]=bundleId", jwt)
            if apps and apps.get("data"):
                app_id = apps["data"][0]["id"]
        if app_id is not None:
            state, errors = verdict(asc.get(f"{API}/apps/{app_id}/buildUploads?limit=50", jwt), build)
            if state == "COMPLETE":
                print(f"Apple accepted build {build}: it will appear in TestFlight.")
                return 0
            if state == "FAILED":
                print(f"::error::Apple rejected build {build}; it will NOT appear in TestFlight.")
                for error in errors:
                    print(f"::error::{error}")
                return 1
        if time.time() >= deadline:
            print(f"::error::Apple hasn't finished validating build {build} after {timeout} s (state {state}). "
                  "Run the Crash logs workflow later to see what became of it.")
            return 1
        print(f"build {build}: {state or 'not listed yet'}, waiting…", flush=True)
        time.sleep(20)


if __name__ == "__main__":
    sys.exit(main())
