import pathlib, subprocess, threading, http.server, functools, tempfile, re, html
root=pathlib.Path(__file__).resolve().parents[1]
handler=functools.partial(http.server.SimpleHTTPRequestHandler,directory=root)
server=http.server.ThreadingHTTPServer(('127.0.0.1',0),handler)
threading.Thread(target=server.serve_forever,daemon=True).start()
try:
 with tempfile.TemporaryDirectory() as profile:
  r=subprocess.run(['chromium','--headless','--no-sandbox','--disable-gpu','--disable-dev-shm-usage','--user-data-dir='+profile,'--virtual-time-budget=15000','--dump-dom',f'http://127.0.0.1:{server.server_port}/tests/browser.html'],capture_output=True,text=True,timeout=45)
 m=re.search(r'<pre id="result">(.*?)</pre>',r.stdout,re.S)
 result=html.unescape(m.group(1)) if m else r.stdout
 print(result)
 assert r.returncode==0 and re.search(r'PASS \d+ assertions',result) and 'FAIL' not in result, r.stderr[-3000:]
finally:server.shutdown()
