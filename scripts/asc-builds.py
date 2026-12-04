#!/usr/bin/env python3
"""Print what App Store Connect did with the app's latest uploads: each build's processing state, whether TestFlight
offers it to internal testers, and which tester groups get it. "The upload succeeded" (what the TestFlight workflow
sees) is not "a tester can install it": Apple processes a build after the upload and can reject it or hold it back.

Prints no key and no tester names or e-mails.

Usage: asc-builds.py KEY_PATH KEY_ID ISSUER_ID BUNDLE_ID [COUNT]
"""
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("asc", os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                                 "asc-crash-logs.py"))
asc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(asc)
API = asc.API


def main() -> int:
    key_path, key_id, issuer, bundle_id = sys.argv[1:5]
    count = int(sys.argv[5]) if len(sys.argv) > 5 else 12
    jwt = asc.token(key_path, key_id, issuer)
    apps = asc.get(f"{API}/apps?filter[bundleId]={bundle_id}&fields[apps]=bundleId,name", jwt)
    if not apps or not apps.get("data"):
        print("App not found for that bundle id")
        return 1
    app_id = apps["data"][0]["id"]

    # Without the state filter the API lists only builds that finished processing: the ones still processing, failed
    # or invalid, the very ones this is run to find, are left out.
    builds = asc.get(f"{API}/builds?filter[app]={app_id}&sort=-uploadedDate&limit={count}"
                     "&filter[processingState]=PROCESSING,FAILED,INVALID,VALID"
                     "&fields[builds]=version,uploadedDate,processingState,expired,usesNonExemptEncryption,"
                     "minOsVersion,buildAudienceType,expirationDate"
                     "&include=buildBetaDetail,preReleaseVersion"
                     "&fields[buildBetaDetails]=internalBuildState,externalBuildState,autoNotifyEnabled"
                     "&fields[preReleaseVersions]=version,platform", jwt)
    if builds is None:
        return 1
    included = {(item["type"], item["id"]): item.get("attributes", {}) for item in builds.get("included", [])}
    print(f"== Latest {len(builds.get('data', []))} builds (newest first)")
    for build in builds.get("data", []):
        a = build["attributes"]
        rel = build.get("relationships", {})
        beta = included.get(("buildBetaDetails", (rel.get("buildBetaDetail", {}).get("data") or {}).get("id")), {})
        pre = included.get(("preReleaseVersions", (rel.get("preReleaseVersion", {}).get("data") or {}).get("id")), {})
        print(f"build {a.get('version'):>6} | app {pre.get('version')} {pre.get('platform')} | uploaded {a.get('uploadedDate')}"
              f" | processing {a.get('processingState')} | internal {beta.get('internalBuildState')}"
              f" | external {beta.get('externalBuildState')} | expired {a.get('expired')}"
              f" | encryption answered {a.get('usesNonExemptEncryption')} | min OS {a.get('minOsVersion')}")

    # Uploads Apple did not turn into a build: its validation after the upload failed, and the reason is here (it is
    # otherwise only e-mailed to the account holder).
    uploads = asc.get(f"{API}/apps/{app_id}/buildUploads?limit={count}", jwt)
    print("\n== Uploads (Apple's validation of each)")
    for upload in sorted((uploads or {}).get("data", []),
                         key=lambda u: u["attributes"].get("uploadedDate") or u["attributes"].get("createdDate") or "",
                         reverse=True):
        a = upload["attributes"]
        state = a.get("state") or {}
        print(f"upload {a.get('cfBundleVersion')} | app {a.get('cfBundleShortVersionString')} {a.get('platform')}"
              f" | {a.get('uploadedDate') or a.get('createdDate')} | state {state.get('state')}")
        for kind in ("errors", "warnings"):
            for item in state.get(kind) or []:
                print(f"    {kind[:-1]} {item.get('code')}: {str(item.get('description'))[:700]}")

    groups = asc.get(f"{API}/betaGroups?filter[app]={app_id}&limit=20"
                     "&fields[betaGroups]=name,isInternalGroup,hasAccessToAllBuilds,publicLinkEnabled", jwt)
    print("\n== Tester groups")
    for group in (groups or {}).get("data", []):
        g = group["attributes"]
        got = asc.get(f"{API}/betaGroups/{group['id']}/builds?limit=8&fields[builds]=version,uploadedDate", jwt)
        versions = [b["attributes"].get("version") for b in (got or {}).get("data", [])]
        testers = asc.get(f"{API}/betaGroups/{group['id']}/betaTesters?limit=50&fields[betaTesters]=inviteType", jwt)
        print(f"group \"{g.get('name')}\" | internal {g.get('isInternalGroup')} | gets every build "
              f"{g.get('hasAccessToAllBuilds')} | testers {len((testers or {}).get('data', []))}"
              f" | builds it has (up to 8): {versions}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
