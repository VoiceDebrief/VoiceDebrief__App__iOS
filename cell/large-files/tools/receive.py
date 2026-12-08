# Receive a send.sgit.ai transfer link: download, decrypt, unwrap the SGMETA envelope, report name, size and SHA-256.
import base64, hashlib, json, struct, sys, time, urllib.request
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
link, out_dir = sys.argv[1], sys.argv[2]
frag = link.split('#', 1)[1].split('|')[0]; tid, k = frag.split('/', 1)
key = base64.urlsafe_b64decode(k + '=' * (-len(k) % 4))
host = 'https://dev.send.sgraph.ai'
t = time.time()
info = json.load(urllib.request.urlopen(f'{host}/api/transfers/info/{tid}'))
url = json.load(urllib.request.urlopen(f'{host}/api/presigned/download-url/{tid}'))['download_url']
cipher = urllib.request.urlopen(url).read()
plain = AESGCM(key).decrypt(cipher[:12], cipher[12:], None)
assert plain[:7] == b'SGMETA\0'; n = struct.unpack('>I', plain[7:11])[0]
name = json.loads(plain[11:11 + n])['filename']; body = plain[11 + n:]
open(f'{out_dir}/{name}', 'wb').write(body)
print(json.dumps({'transfer': tid, 'status': info.get('status'), 'stored_bytes': len(cipher), 'file': name, 'file_bytes': len(body),
                  'file_sha256': hashlib.sha256(body).hexdigest(), 'gcm_tag': 'valid', 'seconds': round(time.time() - t, 2)}, indent=1))
