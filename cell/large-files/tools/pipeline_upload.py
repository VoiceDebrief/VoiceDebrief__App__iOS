# Pipelined large transfer for SG/Send: read, encrypt and upload at the same time, then download and verify.
#
# Always encrypted: AES-256-GCM, one message over the SGMETA envelope (iv(12) || ciphertext || tag(16)), the same
# bytes the one-shot browser client makes, but produced a piece at a time so parts can go up while the rest of the
# file is still being encrypted. Every step is written to a level-3 event log (JSON lines) for the dashboard.
#
# Usage: python3 -I pipeline_upload.py <host> <plain file> <events.jsonl> [workers]
# The access token is read from SG_SEND_ACCESS_TOKEN and never printed or written.
import base64, hashlib, json, os, queue, re, struct, sys, threading, time, urllib.error, urllib.request
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

HOST, SOURCE, EVENTS = sys.argv[1], sys.argv[2], sys.argv[3]
WORKERS = int(sys.argv[4]) if len(sys.argv) > 4 else 5
TOKEN = os.environ['SG_SEND_ACCESS_TOKEN']
READ_BLOCK = 1024 * 1024
T0 = time.time()
lock = threading.Lock()
out = open(EVENTS, 'w')


def event(level, stage, name, **fields):
    record = {'t_ms': int((time.time() - T0) * 1000), 'level': level, 'stage': stage, 'event': name, **fields}
    with lock:
        out.write(json.dumps(record) + '\n'); out.flush()
    return record


def safe_host(url):
    host = re.sub(r'^https://(\d{12})--', 'https://{account}--', url.split('?')[0])
    return host


def http(method, url, body=None, ctype=None, auth=True, headers=None, timeout=300):
    h = dict(headers or {})
    if auth: h['x-sgraph-access-token'] = TOKEN
    if ctype: h['content-type'] = ctype
    req = urllib.request.Request(url, data=body, method=method, headers=h)
    started = time.time()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            data, status, hdrs = r.read(), r.status, {k.lower(): v for k, v in r.headers.items()}
    except urllib.error.HTTPError as e:
        data, status, hdrs = e.read(), e.code, {k.lower(): v for k, v in e.headers.items()}
    return status, data, hdrs, int((time.time() - started) * 1000)


def api(method, path, payload=None, auth=True, label=None):
    body = json.dumps(payload).encode() if payload is not None else None
    status, data, _, ms = http(method, HOST + path, body, 'application/json' if body else None, auth)
    event(3, 'api', label or path, method=method, path=path, status=status, ms=ms)
    if not 200 <= status < 300:
        raise RuntimeError(f'{method} {path} answered {status}: {data[:200]!r}')
    return json.loads(data) if data else {}


# ---- plan ----------------------------------------------------------------------------------------------------
plain_size = os.path.getsize(SOURCE)
meta = json.dumps({'filename': os.path.basename(SOURCE)}).encode()
header = b'SGMETA\0' + struct.pack('>I', len(meta)) + meta
plaintext_bytes = len(header) + plain_size
cipher_size = 12 + plaintext_bytes + 16
caps = api('GET', '/api/presigned/capabilities', auth=False, label='capabilities')
part_size = caps['max_part_size']
num_parts = (cipher_size + part_size - 1) // part_size
event(1, 'plan', 'planned', file=os.path.basename(SOURCE), file_bytes=plain_size, ciphertext_bytes=cipher_size,
      part_size=part_size, parts=num_parts, workers=WORKERS, host=HOST.replace('https://', ''))

created = api('POST', '/api/transfers/create', {'file_size_bytes': cipher_size, 'content_type_hint': 'application/octet-stream',
                                                'max_downloads': 0, 'expires_at': int((time.time() + 86400) * 1000)},
              label='transfers/create')
transfer_id = created['transfer_id']
init = api('POST', '/api/presigned/initiate', {'transfer_id': transfer_id, 'file_size_bytes': cipher_size, 'num_parts': num_parts},
           label='presigned/initiate')
upload_id = init['upload_id']
urls = {p['part_number']: p['upload_url'] for p in init['part_urls']}
expires = re.search(r'X-Amz-Expires=(\d+)', urls[1])
event(2, 'upload', 'initiated', transfer_id=transfer_id, part_urls=len(urls), url_expires_s=int(expires.group(1)) if expires else None,
      server_part_size=init.get('part_size'))

# ---- encrypt (producer) -----------------------------------------------------------------------------------------
key, iv = os.urandom(32), os.urandom(12)
parts_q = queue.Queue(maxsize=WORKERS * 2)          # bounded: memory stays at about (2 x workers + 1) parts
plain_hash, cipher_hash = hashlib.sha256(), hashlib.sha256()
done_parts, failures = {}, []


def producer():
    encryptor = Cipher(algorithms.AES(key), modes.GCM(iv)).encryptor()
    cipher_hash.update(iv)
    buffer = bytearray(iv)
    number = 1
    started = time.time()
    encrypt_s = 0.0

    def emit(chunk):
        nonlocal number
        part_hash = hashlib.sha256(chunk).hexdigest()
        event(3, 'encrypt', 'part ready', part=number, bytes=len(chunk), sha256=part_hash, md5=hashlib.md5(chunk).hexdigest())
        parts_q.put((number, bytes(chunk), part_hash))
        number += 1

    def feed(data):
        nonlocal encrypt_s
        plain_hash.update(data)
        t = time.time(); c = encryptor.update(data); encrypt_s += time.time() - t
        cipher_hash.update(c)
        buffer.extend(c)
        while len(buffer) >= part_size:
            emit(buffer[:part_size]); del buffer[:part_size]

    feed(header)
    with open(SOURCE, 'rb') as f:
        while True:
            block = f.read(READ_BLOCK)
            if not block: break
            feed(block)
    t = time.time(); tail = encryptor.finalize() + encryptor.tag; encrypt_s += time.time() - t
    cipher_hash.update(tail)
    buffer.extend(tail)
    if buffer: emit(buffer)
    event(2, 'encrypt', 'encrypted', seconds=round(time.time() - started, 3), cipher_seconds=round(encrypt_s, 3),
          plaintext_sha256=plain_hash.hexdigest(), ciphertext_sha256=cipher_hash.hexdigest())
    for _ in range(WORKERS): parts_q.put(None)


def worker(index):
    while True:
        item = parts_q.get()
        if item is None: return
        number, chunk, part_hash = item
        for attempt in range(1, 6):
            event(3, 'upload', 'part start', part=number, attempt=attempt, worker=index, bytes=len(chunk))
            try:
                status, _, hdrs, ms = http('PUT', urls[number], chunk, auth=False)
            except Exception as e:  # network error: try again
                status, hdrs, ms = 0, {}, 0
                event(3, 'upload', 'part error', part=number, attempt=attempt, error=type(e).__name__)
            if 200 <= status < 300 and hdrs.get('etag'):
                etag = hdrs['etag'].strip('"')
                md5 = hashlib.md5(chunk).hexdigest()
                event(3, 'upload', 'part done', part=number, attempt=attempt, worker=index, status=status, ms=ms, bytes=len(chunk),
                      mbps=round(len(chunk) * 8 / max(ms, 1) / 1000, 2), etag=etag, etag_is_md5=(etag == md5), sha256=part_hash,
                      s3_request_id=hdrs.get('x-amz-request-id'))
                with lock: done_parts[number] = hdrs['etag']
                break
            event(3, 'upload', 'part retry', part=number, attempt=attempt, status=status, ms=ms)
            if status == 403: break
            time.sleep(min(2 ** attempt, 20))
        else:
            failures.append(number)
        if number not in done_parts and number not in failures: failures.append(number)


started_upload = time.time()
threads = [threading.Thread(target=producer)] + [threading.Thread(target=worker, args=(i,)) for i in range(WORKERS)]
for th in threads: th.start()
for th in threads: th.join()
upload_s = time.time() - started_upload
if failures or len(done_parts) != num_parts:
    event(1, 'upload', 'failed', missing=sorted(set(range(1, num_parts + 1)) - set(done_parts)))
    api('POST', f'/api/presigned/cancel/{transfer_id}/{upload_id}', label='presigned/cancel')
    sys.exit(1)
event(2, 'upload', 'parts uploaded', seconds=round(upload_s, 3), mbps=round(cipher_size * 8 / upload_s / 1e6, 2))
completed = api('POST', '/api/presigned/complete', {'transfer_id': transfer_id, 'upload_id': upload_id,
                'parts': [{'part_number': n, 'etag': done_parts[n]} for n in sorted(done_parts)]}, label='presigned/complete')
event(3, 'upload', 'assembled', status_text=completed.get('status'), s3_etag=completed.get('etag', '').strip('"'))
api('POST', f'/api/transfers/complete/{transfer_id}', label='transfers/complete')
info = api('GET', f'/api/transfers/info/{transfer_id}', auth=False, label='transfers/info')
event(1, 'upload', 'sent', transfer_id=transfer_id, seconds=round(time.time() - T0, 3), stored_bytes=info.get('file_size_bytes'))

# ---- download in ranges and verify -------------------------------------------------------------------------------
download = api('GET', f'/api/presigned/download-url/{transfer_id}', auth=False, label='presigned/download-url')
durl = download['download_url']
started_dl = time.time()
ranges = queue.Queue()
for n in range(num_parts): ranges.put(n)
got = {}


def fetcher():
    while True:
        try: n = ranges.get_nowait()
        except queue.Empty: return
        start, end = n * part_size, min(cipher_size, (n + 1) * part_size) - 1
        status, data, hdrs, ms = http('GET', durl, auth=False, headers={'Range': f'bytes={start}-{end}'})
        event(3, 'download', 'range done', part=n + 1, status=status, ms=ms, bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
        with lock: got[n] = data


fetchers = [threading.Thread(target=fetcher) for _ in range(WORKERS)]
for th in fetchers: th.start()
for th in fetchers: th.join()
event(2, 'download', 'downloaded', seconds=round(time.time() - started_dl, 3))
blob_tag = (got[num_parts - 1])[-16:]
decryptor = Cipher(algorithms.AES(key), modes.GCM(got[0][:12], blob_tag)).decryptor()
check_plain, check_cipher = hashlib.sha256(), hashlib.sha256()
for n in range(num_parts):
    data = got.pop(n)
    check_cipher.update(data)
    if n == 0: data = data[12:]
    if n == num_parts - 1: data = data[:-16]
    check_plain.update(decryptor.update(data))
decryptor.finalize()                                   # raises if the tag does not match
event(1, 'verify', 'verified', ciphertext_sha256_match=check_cipher.hexdigest() == cipher_hash.hexdigest(),
      plaintext_sha256_match=check_plain.hexdigest() == plain_hash.hexdigest(), gcm_tag='valid')
print(json.dumps({'transfer_id': transfer_id, 'parts': num_parts, 'upload_s': round(upload_s, 1),
                  'upload_mbps': round(cipher_size * 8 / upload_s / 1e6, 1), 'total_s': round(time.time() - T0, 1),
                  'verified': check_plain.hexdigest() == plain_hash.hexdigest()}))
