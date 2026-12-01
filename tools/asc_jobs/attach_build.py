"""Attaches the newest uploaded build to the 1.0 version once it is VALID. Does NOT submit for review."""
from asc import api, pages

APP_ID = "6840665113"
versions = list(pages(f"/v1/apps/{APP_ID}/appStoreVersions?filter[platform]=IOS"))
vid = versions[0]["id"]
status, data = api("GET", f"/v1/builds?filter[app]={APP_ID}&sort=-uploadedDate&limit=5")
for b in (data or {}).get("data", []):
    a = b["attributes"]
    print("build", a.get("version"), a.get("processingState"), a.get("uploadedDate"), "expired" if a.get("expired") else "", "nonExemptEncryption=", a.get("usesNonExemptEncryption"))
# Only the newest upload: never fall back to an older build while the new one is still processing.
newest = ((data or {}).get("data") or [None])[0]
if not newest or newest["attributes"].get("processingState") != "VALID" or newest["attributes"].get("expired"):
    print("newest build not processed yet:", newest and newest["attributes"].get("version"), newest and newest["attributes"].get("processingState"))
else:
    b = newest
    st, _ = api("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": b["id"]}})
    print("attached build", b["attributes"]["version"], "status", st)
