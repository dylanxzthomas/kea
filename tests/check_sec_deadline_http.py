"""Actual urllib response lifecycle on temporary loopback, never SEC/model IO."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import threading
import time
from urllib import request

from backend.research_api import SECClient, ResearchError


BODY = b'{"authored":"bounded metadata fixture"}'


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Type','application/json')
        if self.path == '/chunked': self.send_header('Transfer-Encoding','chunked')
        elif self.path != '/eof': self.send_header('Content-Length',str(len(BODY)+(5 if self.path == '/truncated' else 0)))
        self.send_header('Connection','close');self.end_headers()
        if self.path == '/chunked': self.wfile.write(f'{len(BODY):X}\r\n'.encode()+BODY+b'\r\n0\r\n\r\n')
        else: self.wfile.write(BODY)
        self.close_connection=True
    def log_message(self,*args): pass


def main():
    try: server=HTTPServer(('127.0.0.1',0),Handler)
    except OSError as error: raise SystemExit('BLOCKED: temporary loopback bind unavailable; no simulated result claimed.') from error
    thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
    client=SECClient('Offline HTTP Fixture fixture@unit.invalid')
    opener=request.build_opener(request.ProxyHandler({}))
    try:
        checks=0
        for path in ('/complete','/chunked','/eof'):
            url=f'http://127.0.0.1:{server.server_port}'+path
            with opener.open(url,timeout=2) as response:
                result=client._read_before_deadline(response,url,time.monotonic()+2)
            assert result==BODY,(path,result)
            checks+=1
        url=f'http://127.0.0.1:{server.server_port}/truncated'
        with opener.open(url,timeout=2) as response:
            try: client._read_before_deadline(response,url,time.monotonic()+2)
            except ResearchError: checks+=1
            else: raise AssertionError('Truncated declared-length metadata accepted')
        print(f'PASS: {checks} actual urllib complete/chunked/EOF/truncation deadline reads; no external requests.')
    finally:
        server.shutdown();server.server_close();thread.join(timeout=2)
        if thread.is_alive(): raise RuntimeError('Temporary loopback listener did not stop')


if __name__=='__main__':main()
