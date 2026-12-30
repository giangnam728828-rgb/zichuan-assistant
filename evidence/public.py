#!/usr/bin/python3
import sys, urllib.request, urllib.error
url=sys.argv[1]
assert url.startswith(('https://api.github.com/repos/giangnam728828-rgb/zichuan-assistant/', 'https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/'))
request=urllib.request.Request(url,headers={'User-Agent':'za-pr5-stage2-review','Cache-Control':'no-cache','Accept':'application/vnd.github+json' if url.startswith('https://api.') else '*/*'})
try:
    with urllib.request.urlopen(request,timeout=45) as r:
        print('HTTP',r.status,'date',r.headers.get('Date'),'request',r.headers.get('X-GitHub-Request-Id'),file=sys.stderr)
        sys.stdout.buffer.write(r.read())
except urllib.error.HTTPError as e:
    print('HTTP',e.code,file=sys.stderr);sys.stdout.buffer.write(e.read());sys.exit(22)
