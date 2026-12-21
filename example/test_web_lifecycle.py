"""Verify visibility through Chrome tabs and the SDK's real v0 HTTP client."""
import json
import os
import subprocess
import tempfile
import time
import threading
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent / 'build' / 'web'


class Receiver(SimpleHTTPRequestHandler):
    def __init__(self, *args):
        super().__init__(*args, directory=str(ROOT))

    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path != '/api/v0/events':
            self.send_error(404)
            return
        batch = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.server.events.extend((e['eventName'], e['source'], e['eventVersion']) for e in batch)
        self.send_response(202)
        self.end_headers()


def check(context, manual):
    with ThreadingHTTPServer(('127.0.0.1', 0), Receiver) as server:
        server.events = []
        threading.Thread(target=server.serve_forever, daemon=True).start()
        origin = f'http://127.0.0.1:{server.server_port}'
        page = context.pages[0]
        other = context.new_page()
        page.bring_to_front()
        page.route('**/*', lambda route: route.continue_() if route.request.url.startswith(origin + '/') else route.abort())
        page.on('pageerror', lambda error: print(error))
        try:
            with page.expect_response(lambda res: res.url.endswith('/api/v0/events') and
                                      any(e['eventName'] == 'smoke_ready' for e in res.request.post_data_json)):
                page.goto(origin + ('/?manual' if manual else '/'))
            page.wait_for_function('!document.hidden && window.probeState() === "resumed"', timeout=5000)
            pair = [('app_background', 'automatic', 1), ('app_foreground', 'automatic', 1)]
            expected = []
            for consent in (True, True, False, True):
                page.evaluate('granted => window.probeConsent(granted)', consent)
                other.bring_to_front()
                page.wait_for_function('document.hidden && window.probeState() === "hidden"', polling=100, timeout=5000)
                page.bring_to_front()
                page.wait_for_function('!document.hidden && window.probeState() === "resumed"', timeout=5000)
                page.evaluate('window.flushProbe()')
                actual = [e for e in server.events if e[0] in ('app_foreground', 'app_background')]
                if consent and not manual:
                    expected.extend(pair)
                print('manual' if manual else 'automatic', 'consent', consent, 'visibility events', len(actual))
                if actual != expected:
                    raise AssertionError(f'Unexpected tab visibility sequence {actual}')
        finally:
            page.unroute_all()
            page.goto('about:blank')
            other.close()
            server.shutdown()


if __name__ == '__main__':
    with sync_playwright() as playwright, tempfile.TemporaryDirectory() as profile:
        binary = os.environ.get('CHROME_PATH', playwright.chromium.executable_path)
        proc = subprocess.Popen([binary, '--headless=new', '--no-first-run', '--no-default-browser-check',
                                 '--disable-background-networking', '--remote-debugging-port=0',
                                 f'--user-data-dir={profile}', 'about:blank'])
        try:
            endpoint = Path(profile) / 'DevToolsActivePort'
            deadline = time.monotonic() + 15
            while not endpoint.exists():
                if proc.poll() is not None or time.monotonic() > deadline:
                    raise RuntimeError('Chrome did not start')
                time.sleep(0.1)
            port = int(endpoint.read_text().splitlines()[0])
            # Default Playwright focus emulation keeps background tabs visible.
            chrome = playwright.chromium.connect_over_cdp(f'http://127.0.0.1:{port}', no_defaults=True)
            check(chrome.contexts[0], False)
            check(chrome.contexts[0], True)
        finally:
            proc.terminate()
            proc.wait(timeout=10)
