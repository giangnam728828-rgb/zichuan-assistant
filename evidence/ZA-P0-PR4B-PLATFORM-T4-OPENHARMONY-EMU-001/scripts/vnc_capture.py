#!/usr/bin/env python3
"""Minimal RFB 3.8 client (security None, Raw encoding, big-endian RGBX) -> PNG via stdlib."""
import argparse
import json
import socket
import struct
import time
import zlib

p = argparse.ArgumentParser()
p.add_argument('--port', type=int, default=5900)
p.add_argument('--out', required=True)
p.add_argument('--out-after', default='')
p.add_argument('--swipe', action='store_true')
args = p.parse_args()


def recvn(s, n):
    buf = bytearray()
    while len(buf) < n:
        chunk = s.recv(n - len(buf))
        if not chunk:
            raise ConnectionError(f'EOF after {len(buf)}/{n} bytes')
        buf.extend(chunk)
    return bytes(buf)


def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)


def write_png(path, w, h, rgb):
    raw = b''.join(b'\x00' + bytes(rgb[y * w * 3:(y + 1) * w * 3]) for y in range(h))
    ihdr = struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr) + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b'')
    with open(path, 'wb') as f:
        f.write(png)


def read_fbu(s, w, h, fb, deadline_s=35):
    s.settimeout(deadline_s)
    end = time.time() + deadline_s
    got = 0
    area = 0
    while time.time() < end and got < 2:
        hdr = recvn(s, 4)
        mtype = hdr[0]
        if mtype == 0:
            nrects = struct.unpack('>H', hdr[2:4])[0]
            got += 1
            for _ in range(nrects):
                x, y, rw, rh, enc = struct.unpack('>HHHHi', recvn(s, 12))
                if enc != 0:
                    raise RuntimeError(f'Unexpected encoding {enc}; only raw(0) requested')
                raw = recvn(s, rw * rh * 4)
                # bigendian=1 pixel bytes are [00, R, G, B]
                conv = bytearray(rw * rh * 3)
                conv[0::3] = raw[1::4]
                conv[1::3] = raw[2::4]
                conv[2::3] = raw[3::4]
                for row in range(rh):
                    if 0 <= y + row < h:
                        dst0 = ((y + row) * w + x) * 3
                        fb[dst0:dst0 + rw * 3] = conv[row * rw * 3:(row + 1) * rw * 3]
                area += rw * rh
        elif mtype == 2:
            continue
        elif mtype == 3:
            b = recvn(s, 7)
            ln = struct.unpack('>I', b[3:])[0]
            recvn(s, ln)
        else:
            raise RuntimeError(f'Unexpected server message type {mtype}')
        if area >= w * h and got >= 1:
            break
    return got, area


def fbu_req(s, w, h):
    s.sendall(struct.pack('>BBHHHH', 3, 0, 0, 0, w, h))


meta = {'port': args.port, 'ok': False}
s = socket.create_connection(('127.0.0.1', args.port), timeout=30)
banner = recvn(s, 12)
meta['server_banner'] = banner.decode('ascii', errors='replace').strip()
s.sendall(b'RFB 003.008\n')
nsec = recvn(s, 1)[0]
secs = list(recvn(s, nsec)) if nsec else []
meta['security_types'] = secs
if 1 not in secs:
    raise RuntimeError(f'Server requires non-None VNC security: {secs}')
s.sendall(b'\x01')
sec_result = struct.unpack('>I', recvn(s, 4))[0]
if sec_result != 0:
    raise RuntimeError(f'VNC security handshake failed: {sec_result}')
s.sendall(b'\x01')  # ClientInit shared
sinit = recvn(s, 24)
w, h = struct.unpack('>HH', sinit[:4])
name_len = struct.unpack('>I', sinit[20:24])[0]
name = recvn(s, name_len).decode('utf-8', errors='replace')
meta.update(width=w, height=h, server_name=name)
# SetPixelFormat: 32bpp depth 24, bigendian=1, truecolor, rmax/gmax/bmax=255, shifts 16/8/0
pix_fmt = bytes([32, 24, 1, 1]) + struct.pack('>HHH', 255, 255, 255) + bytes([16, 8, 0]) + b'\x00\x00\x00'
assert len(pix_fmt) == 16
s.sendall(bytes([0, 0, 0, 0]) + pix_fmt)
s.sendall(struct.pack('>BBHi', 2, 0, 1, 0))  # SetEncodings: raw only

fb = bytearray(w * h * 3)
fbu_req(s, w, h)
meta['initial_area'] = read_fbu(s, w, h, fb)[1]
if meta['initial_area'] < w * h:
    fbu_req(s, w, h)
    meta['initial_area'] += read_fbu(s, w, h, fb)[1]
fbu_req(s, w, h)
read_fbu(s, w, h, fb, 15)
write_png(args.out, w, h, fb)
meta['screenshot_1'] = args.out

if args.swipe and args.out_after:
    x0, y0, y1 = w // 2, int(h * 0.78), int(h * 0.25)
    # PointerEvent: type 5, button-mask, x u16, y u16
    s.sendall(struct.pack('>BBHH', 5, 1, x0, y0))
    for i in range(1, 21):
        yy = y0 + (y1 - y0) * i // 20
        s.sendall(struct.pack('>BBHH', 5, 1, x0, yy))
        time.sleep(0.05)
    s.sendall(struct.pack('>BBHH', 5, 0, x0, y1))
    time.sleep(3)
    fbu_req(s, w, h)
    meta['after_area'] = read_fbu(s, w, h, fb, 20)[1]
    write_png(args.out_after, w, h, fb)
    meta['screenshot_2'] = args.out_after

meta['ok'] = True
s.close()
with open(args.out + '.json', 'w') as f:
    json.dump(meta, f, indent=2)
print(json.dumps(meta, indent=2))
