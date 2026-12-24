#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source /Users/tianli/Dev/tools/dev/lib/tools/macapp/xcode_env.sh
xcode_env_use macosx
mkdir -p build
xcrun swiftc -parse-as-library Sources/Native/ClipCopy.swift Sources/Native/Settings.swift Sources/Native/LinkTitle.swift Sources/Native/LinkTitleSelfTest.swift tests/LinkTitleTest.swift -o build/link-title-test
python3 - <<'PY'
import http.server,threading,time,subprocess
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith('/gbk'):
            header=self.path=='/gbk-header'
            meta='' if header else '<meta http-equiv="Content-Type" content="text/html; charset=gb2312">'
            body=f'<html><head>{meta}<title>中文标题</title></head></html>'.encode('gb18030')
            self.send_response(200)
            self.send_header('Content-Type','text/html; charset=GBK' if header else 'text/html')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers();self.wfile.write(body);return
        self.send_response(200)
        self.send_header('Content-Length','10485760')
        self.end_headers()
        try:
            body=b'<title>bounded response</title>'
            self.wfile.write(body+b'x'*(262144-len(body)));self.wfile.flush()
            time.sleep(20)   # 远大于客户端的上限：电脑忙时慢几秒不误判，等到正文收完才返回的照样判红
            self.wfile.write(b'x'*(10485760-262144))
        except (BrokenPipeError,ConnectionResetError): pass
    def log_message(self,*args): pass
server=http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
threading.Thread(target=server.serve_forever,daemon=True).start()
try: subprocess.run(['build/link-title-test',f'http://127.0.0.1:{server.server_port}/'],check=True)
finally: server.shutdown()
PY
