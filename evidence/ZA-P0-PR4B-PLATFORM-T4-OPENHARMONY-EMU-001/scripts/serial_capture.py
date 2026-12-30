#!/usr/bin/env python3
"""Record QEMU telnet serial stream to a text log, tolerating telnet IAC negotiation."""
import argparse
import socket
import time

p = argparse.ArgumentParser()
p.add_argument('--port', type=int, default=4444)
p.add_argument('--out', required=True)
p.add_argument('--seconds', type=float, default=2400)
args = p.parse_args()

end = time.time() + args.seconds
out = open(args.out, 'wb')
while time.time() < end:
    try:
        with socket.create_connection(('127.0.0.1', args.port), timeout=10) as s:
            s.settimeout(5)
            chunk = bytearray()
            while time.time() < end:
                try:
                    data = s.recv(4096)
                    if not data:
                        break
                except socket.timeout:
                    out.write(bytes(chunk))
                    out.flush()
                    chunk.clear()
                    continue
                # Minimal telnet IAC stripping (no option negotiation reply needed for passive read)
                i = 0
                while i < len(data):
                    if data[i] == 0xFF:
                        if i + 1 < len(data) and data[i + 1] == 0xFF:
                            chunk.append(0xFF)
                            i += 2
                        elif i + 2 < len(data):
                            i += 3
                        else:
                            break
                    else:
                        chunk.append(data[i])
                        i += 1
                if len(chunk) > 65536:
                    out.write(bytes(chunk))
                    out.flush()
                    chunk.clear()
            if chunk:
                out.write(bytes(chunk))
                out.flush()
    except OSError:
        time.sleep(2)
out.close()
