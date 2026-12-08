# Round trip of a large transfer on an SG/Send server, recording every exchange with secrets removed.
# The access token is read from SG_SEND_ACCESS_TOKEN and never printed or written.
import base64, hashlib, json, os, re, struct, sys, time, urllib.request, urllib.error, urllib.parse
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

HOST = sys.argv[1]; SIZE = int(sys.argv[2]); OUT = sys.argv[3]
TOKEN = os.environ['SG_SEND_ACCESS_TOKEN']
log = []

def redact_url(u):
    p = urllib.parse.urlsplit(u)
    q = urllib.parse.parse_qsl(p.query)
    keep = [(k, v if k in ('X-Amz-Expires', 'X-Amz-Algorithm', 'X-Amz-SignedHeaders', 'partNumber', 'X-Amz-Date') else '[redacted]') for k, v in q]
    path = p.path
    netloc = re.sub(r'^\d{12}--', '{account}--', p.netloc)   # decision 005: no account ids
    return urllib.parse.urlunsplit((p.scheme, netloc, path, urllib.parse.urlencode(keep), ''))

def scrub(o):
    if isinstance(o, dict): return {k: ('[redacted]' if k == 'upload_id' else
                                      (redact_url(v) if isinstance(v, str) and v.startswith('http') else scrub(v))) for k, v in o.items()}
    if isinstance(o, list): return [scrub(x) for x in o]
    return o

def call(method, url, body=None, ctype=None, auth=True, record=True, label=''):
    h = {}
    if auth: h['x-sgraph-access-token'] = TOKEN
    if ctype: h['content-type'] = ctype
    req = urllib.request.Request(url, data=body, method=method, headers=h)
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            data, status, hdrs = r.read(), r.status, dict(r.headers)
    except urllib.error.HTTPError as e:
        data, status, hdrs = e.read(), e.code, dict(e.headers)
    ms = int((time.time() - t) * 1000)
    entry = {'label': label, 'method': method, 'url': redact_url(url) if not url.startswith(HOST) else url.replace(HOST, '{host}'),
             'request_headers': [k for k in h], 'request_bytes': len(body) if body else 0, 'status': status, 'ms': ms,
             'response_headers': {k: v for k, v in hdrs.items() if k.lower() in ('etag', 'content-type', 'content-length', 'x-amz-request-id', 'access-control-allow-origin', 'access-control-expose-headers')}}
    try: entry['response_json'] = scrub(json.loads(data))
    except Exception: entry['response_bytes'] = len(data)
    if record: log.append(entry)
    print(f"{label:28} {method:6} {status} {ms:6} ms", flush=True)
    return status, data, hdrs

data = os.urandom(SIZE)
meta = json.dumps({'filename': 'cl1-ios-sgit-test.bin'}).encode()
plain = b'SGMETA\0' + struct.pack('>I', len(meta)) + meta + data
key, iv = AESGCM.generate_key(256), os.urandom(12)
cipher = iv + AESGCM(key).encrypt(iv, plain, None)

s, b, _ = call('GET', f'{HOST}/api/presigned/capabilities', auth=False, label='capabilities')
caps = json.loads(b)
s, b, _ = call('POST', f'{HOST}/api/transfers/create', json.dumps({'file_size_bytes': len(cipher), 'content_type_hint': 'application/octet-stream', 'max_downloads': 0, 'expires_at': int((time.time() + 3600) * 1000)}).encode(), 'application/json', label='transfers/create')
tid = json.loads(b)['transfer_id']
part = caps.get('max_part_size', 10485760)
n = (len(cipher) + part - 1) // part
s, b, _ = call('POST', f'{HOST}/api/presigned/initiate', json.dumps({'transfer_id': tid, 'file_size_bytes': len(cipher), 'num_parts': n}).encode(), 'application/json', label='presigned/initiate')
init = json.loads(b); uid = init['upload_id']
parts = []
for pu in sorted(init['part_urls'], key=lambda x: x['part_number']):
    i = pu['part_number']; chunk = cipher[(i - 1) * part: i * part]
    s, _, h = call('PUT', pu['upload_url'], chunk, auth=False, label=f'S3 PUT part {i}')
    etag = {k.lower(): v for k, v in h.items()}.get('etag')
    parts.append({'part_number': i, 'etag': etag})
# the same part again: does S3 accept a repeat (idempotent retry)?
pu1 = sorted(init['part_urls'], key=lambda x: x['part_number'])[0]
s, _, h = call('PUT', pu1['upload_url'], cipher[:part], auth=False, label='S3 PUT part 1 again')
s, b, _ = call('POST', f'{HOST}/api/presigned/complete', json.dumps({'transfer_id': tid, 'upload_id': uid, 'parts': parts}).encode(), 'application/json', label='presigned/complete')
s, b, _ = call('POST', f'{HOST}/api/transfers/complete/{tid}', label='transfers/complete')
s, b, _ = call('GET', f'{HOST}/api/transfers/info/{tid}', auth=False, label='transfers/info')
s, b, _ = call('GET', f'{HOST}/api/presigned/download-url/{tid}', auth=False, label='presigned/download-url')
dj = json.loads(b); durl = dj.get('download_url') or dj.get('url')
# a range read on the download URL
req = urllib.request.Request(durl, headers={'Range': 'bytes=0-1023'})
with urllib.request.urlopen(req, timeout=60) as r:
    log.append({'label': 'S3 GET range 0-1023', 'status': r.status, 'bytes': len(r.read()), 'content_range': r.headers.get('Content-Range')})
    print('S3 GET range', r.status, r.headers.get('Content-Range'))
s, got, _ = call('GET', durl, auth=False, label='S3 GET whole')
back = AESGCM(key).decrypt(got[:12], got[12:], None)
ok = back == plain
print('round trip identical:', ok)
json.dump({'host': HOST.replace('https://', ''), 'when_utc': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'plaintext_bytes': SIZE, 'ciphertext_bytes': len(cipher), 'parts': n, 'round_trip_identical': ok,
           'note': 'Recorded by cl-1.ios.sgit gen 2 with tools/transfer_roundtrip.py. Token never recorded; presigned URL signatures, credentials and tokens replaced by [redacted]. Throwaway random bytes; the key was never stored.',
           'exchanges': log}, open(OUT, 'w'), indent=1)
