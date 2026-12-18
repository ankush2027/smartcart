"""Private USB debug adapter; binds only to Mac loopback, never a public interface."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from http.client import HTTPConnection

class Proxy(BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def forward(self):
        try:
            size=int(self.headers.get('Content-Length', '0'))
            if size < 0 or size > 16384 or self.headers.get('Transfer-Encoding'):
                self.send_error(413); return
            if not self.path.startswith('/') or self.path.startswith('//'):
                self.send_error(400); return
            headers={k:v for k,v in self.headers.items() if k.lower() not in
                {'host','connection','transfer-encoding','x-forwarded-proto','x-forwarded-for','forwarded'}}
            # Backend trusts its loopback adapter. Phone-to-Mac transport is USB.
            headers['X-Forwarded-Proto']='https'
            headers['Host']='127.0.0.1:5051'
            conn=HTTPConnection('127.0.0.1',5051,timeout=30)
            try:
                conn.request(self.command,self.path,self.rfile.read(size),headers)
                response=conn.getresponse(); body=response.read()
                self.send_response(response.status)
                for key,value in response.getheaders():
                    if key.lower() not in {'connection','transfer-encoding','content-length','server','date'}:
                        self.send_header(key,value)
                self.send_header('Content-Length',str(len(body))); self.end_headers()
                if self.command != 'HEAD': self.wfile.write(body)
            finally: conn.close()
        except Exception:
            self.send_error(502)
    do_GET=do_POST=do_OPTIONS=do_HEAD=forward

print('SmartCart USB adapter ready: 127.0.0.1:5052 -> 127.0.0.1:5051',flush=True)
ThreadingHTTPServer(('127.0.0.1',5052),Proxy).serve_forever()
