#!/usr/bin/env python3
"""Prints the key string of a Google Maps API key (by display name) for the build.

The key is not stored in the repo or in GitHub secrets: the build reads it from the
Firebase project with the deploy service account (env SERVICE_ACCOUNT, the JSON).
Usage: maps_key.py "Maps Android"   -> key string on stdout, nothing else.
"""
import base64, json, os, subprocess, sys, tempfile, time, urllib.parse, urllib.request

PROJECT = "taawanu-4ca70"


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def token(sa: dict) -> str:
    now = int(time.time())
    head = b64(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
    body = b64(json.dumps({
        "iss": sa["client_email"], "scope": "https://www.googleapis.com/auth/cloud-platform",
        "aud": "https://oauth2.googleapis.com/token", "iat": now, "exp": now + 600,
    }).encode())
    with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as f:
        f.write(sa["private_key"])
        pem = f.name
    try:
        sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", pem], input=f"{head}.{body}".encode(),
                             capture_output=True, check=True).stdout
    finally:
        os.remove(pem)
    data = urllib.parse.urlencode({
        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": f"{head}.{body}.{b64(sig)}",
    }).encode()
    with urllib.request.urlopen("https://oauth2.googleapis.com/token", data=data, timeout=30) as r:
        return json.load(r)["access_token"]


def get(url: str, tok: str) -> dict:
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {tok}"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def main() -> int:
    name = sys.argv[1]
    try:
        tok = token(json.loads(os.environ["SERVICE_ACCOUNT"]))
        keys = get(f"https://apikeys.googleapis.com/v2/projects/{PROJECT}/locations/global/keys?pageSize=300", tok).get("keys", [])
        # الأحدث أولًا، وبقيود تطبيق بس (مفتاح من غير قيود ما يتاخدش).
        match = [k for k in keys if k.get("displayName") == name and (
            k.get("restrictions", {}).get("androidKeyRestrictions") or k.get("restrictions", {}).get("iosKeyRestrictions"))]
        if not match:
            print(f"no restricted key named {name!r}", file=sys.stderr)
            return 1
        match.sort(key=lambda k: k.get("createTime", ""), reverse=True)
        print(get(f"https://apikeys.googleapis.com/v2/{match[0]['name']}/keyString", tok)["keyString"])
        return 0
    except Exception as e:  # never print secrets: the type only
        print(f"maps key lookup failed: {type(e).__name__}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
