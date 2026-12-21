import threading
from http.server import ThreadingHTTPServer

from selenium import webdriver
from selenium.webdriver.support.ui import WebDriverWait
from test_web_lifecycle import Receiver


with ThreadingHTTPServer(('127.0.0.1', 0), Receiver) as server, webdriver.Safari() as driver:
    server.events = []
    threading.Thread(target=server.serve_forever, daemon=True).start()
    wait = WebDriverWait(driver, 30)
    driver.get(f'http://127.0.0.1:{server.server_port}/')
    wait.until(lambda _: ('smoke_ready', 'manual', 1) in server.events)
    original = driver.current_window_handle
    driver.switch_to.new_window('tab')
    wait.until(lambda _: ('app_background', 'automatic', 1) in server.events)
    driver.switch_to.window(original)
    wait.until(lambda _: ('app_foreground', 'automatic', 1) in server.events)
    events = [e for e in server.events if e[0] in ('app_background', 'app_foreground')]
    print(events)
    assert events == [('app_background', 'automatic', 1), ('app_foreground', 'automatic', 1)]
