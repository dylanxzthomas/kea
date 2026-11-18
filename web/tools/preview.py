#!/usr/bin/env python3
"""Serve this private static preview on loopback only; never deploys it."""
import argparse
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class PreviewHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Robots-Tag', 'noindex, nofollow')
        self.send_header('Referrer-Policy', 'no-referrer')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Content-Security-Policy', "default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self'; connect-src 'none'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'")
        super().end_headers()

    def log_message(self, *args):
        pass


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', type=int, default=8866)
    options = parser.parse_args()
    if not 1024 <= options.port <= 65535: parser.error('Choose a port from 1024 to 65535')
    directory = str(Path(__file__).resolve().parents[1])
    try:
        server = ThreadingHTTPServer(('127.0.0.1', options.port), partial(PreviewHandler, directory=directory))
    except OSError as error:
        parser.exit(1, f'Preview could not start: {error}. Check local server permissions or choose another --port. No site was published.\n')
    print(f'Private preview: http://127.0.0.1:{options.port}/ — Ctrl-C to stop', flush=True)
    try: server.serve_forever()
    except KeyboardInterrupt: pass
    finally: server.server_close()
