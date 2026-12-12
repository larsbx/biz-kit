"""Static-only Chromium regression for the checked-in Dispatch preview."""
import os
import subprocess
import sys
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent

def main():
    with TemporaryDirectory() as tmp:
        subprocess.run([sys.executable, str(ROOT / "preview/build.py"), tmp], check=True)
        server = ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=tmp))
        Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_port}/"
        try:
            with sync_playwright() as p:
                executable = os.environ.get("CHROMIUM_EXECUTABLE")
                browser = p.chromium.launch(**({"executable_path": executable} if executable else {}))
                context = browser.new_context(viewport={"width": 1100, "height": 900}, color_scheme="light", reduced_motion="reduce")
                page = context.new_page()
                requests, errors = [], []
                page.on("request", lambda r: requests.append((r.method, r.url)))
                page.on("pageerror", lambda e: errors.append(str(e)))
                page.goto(url)
                page.locator("#t-status").wait_for()
                toggle = page.locator("[data-biz-theme-toggle]")
                assert toggle.get_attribute("aria-pressed") == "false"
                page.evaluate("""() => {
                    window.nodes = [...document.querySelectorAll('#track, #track *, [data-biz-theme-toggle]')];
                    window.trackText = document.querySelector('#track').innerText;
                }""")
                page.locator("#track summary").click()
                toggle.focus()
                page.keyboard.press("Space")
                assert toggle.get_attribute("aria-pressed") == "true"
                assert page.evaluate("""() => nodes.every(n => n.isConnected) &&
                    document.activeElement === document.querySelector('[data-biz-theme-toggle]') &&
                    !document.querySelector('#track details').open""")
                page.locator("#track summary").click()
                assert page.evaluate("() => document.querySelector('#track').innerText === trackText")
                for mode in ["openbridge", "evangelion"]:
                    if page.locator("html").get_attribute("data-ui-theme") != mode:
                        toggle.click()
                    for scenario, tone in [("normal", "info"), ("hold", "bad"), ("escalated", "warn"), ("complete", "ok")]:
                        page.locator("#" + scenario).click()
                        assert page.locator("#t-status").get_attribute("data-bk-tone") == tone
                        assert page.locator("#t-trace ol li").count() > 0
                        assert "<test>" in page.locator("#t-trace").inner_text()
                        assert page.locator("#t-trace test").count() == 0
                        if scenario == "hold":
                            assert "no dispatch authorized" in page.locator("#t-banners").inner_text()
                            assert page.locator("#t-pro").inner_text() == "–"
                        page.evaluate("""() => {window.trace = document.querySelector('#t-trace ol');
                            window.steps = document.querySelector('#t-steps i');
                            window.notice = document.querySelector('#t-banners .bk-alert');}""")
                        page.locator("#" + scenario).click()
                        assert page.evaluate("""() => trace === document.querySelector('#t-trace ol') &&
                            steps === document.querySelector('#t-steps i') &&
                            notice === document.querySelector('#t-banners .bk-alert')""")
                    for width in [320, 390, 768, 1100]:
                        page.set_viewport_size({"width": width, "height": 900})
                        assert page.evaluate("() => document.documentElement.scrollWidth <= innerWidth"), (mode, width)
                    # Verify readable text and operational tones against canonical surface.
                    assert page.evaluate("""() => {
                        const root = getComputedStyle(document.documentElement);
                        const lum = s => {const c=s.trim().match(/[0-9a-f]{2}/gi).map(x=>parseInt(x,16)/255)
                            .map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4);return .2126*c[0]+.7152*c[1]+.0722*c[2];};
                        const contrast=(a,b)=>{const x=lum(root.getPropertyValue(a)),y=lum(root.getPropertyValue(b));
                            return (Math.max(x,y)+.05)/(Math.min(x,y)+.05);};
                        return ['--bk-ink','--bk-muted','--bk-ok','--bk-bad','--bk-warn','--bk-info']
                            .every(t=>contrast(t,'--bk-panel')>=4.5);
                    }""")
                page.reload()
                assert toggle.get_attribute("aria-pressed") == "true"
                assert not errors, errors
                assert all(m == "GET" and u.startswith(url) and "/api/" not in u for m, u in requests), requests
                browser.close()
        finally:
            server.shutdown()
            server.server_close()
    print("PASS: themes, keyboard, focus, DOM, scenario parity, unchanged refresh, contrast, four widths, persistence and zero API requests")

if __name__ == "__main__":
    main()
