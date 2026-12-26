"""Writes a TestFlight crash report (device, OS, build and the crash log) to OUT for encryption.

Nothing is printed: the repo is public and the report may hold tester details. The workflow encrypts OUT.
Env: KEY_ID, ISSUER_ID, KEY_PATH, CRASH_ID, OUT.
"""
import json
import os
import time
import urllib.request

import jwt  # pyjwt[crypto]

API = 'https://api.appstoreconnect.apple.com'
key = open(os.environ['KEY_PATH']).read()
now = int(time.time())
TOK = jwt.encode({'iss': os.environ['ISSUER_ID'], 'iat': now, 'exp': now + 600, 'aud': 'appstoreconnect-v1'},
                 key, algorithm='ES256', headers={'kid': os.environ['KEY_ID'], 'typ': 'JWT'})


def get(path):
    req = urllib.request.Request(API + path, headers={'Authorization': f'Bearer {TOK}'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        return {'error': e.code, 'body': e.read().decode()[:2000]}


cid = os.environ['CRASH_ID']
out = {'submission': get(f'/v1/betaFeedbackCrashSubmissions/{cid}?include=build')}
out['crashLog'] = get(f'/v1/betaFeedbackCrashSubmissions/{cid}/crashLog')
open(os.environ['OUT'], 'w').write(json.dumps(out, ensure_ascii=False, indent=1))
print('::notice::fetched', 'ok' if 'error' not in out['crashLog'] else f"crashLog error {out['crashLog']['error']}")
