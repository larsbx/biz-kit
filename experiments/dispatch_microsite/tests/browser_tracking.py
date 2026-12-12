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
# Import source without requiring the package to be installed.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from relay.sites import build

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
                    document.querySelector('#track details').open""")
                page.locator("#track summary").click()
                assert page.evaluate("() => document.querySelector('#track').innerText === trackText")
                for mode in ["openbridge", "evangelion"]:
                    if page.locator("html").get_attribute("data-ui-theme") != mode:
                        toggle.click()
                    for scenario, tone in [("pending", "neutral"), ("normal", "info"), ("hold", "bad"), ("escalated", "warn"), ("complete", "ok"), ("coverage", "warn")]:
                        page.locator("#" + scenario).click()
                        assert page.locator("#t-status").get_attribute("data-bk-tone") == tone
                        assert page.locator("#t-trace ol li").count() > 0
                        if page.locator("#decision-history").get_attribute("open") is None:
                            page.locator("#decision-history summary").click()
                        assert "<test>" in page.locator("#t-trace").inner_text()
                        assert page.locator("#t-trace test").count() == 0
                        if scenario == "hold":
                            assert "no dispatch authorized" in page.locator("#t-banners").inner_text()
                            assert page.locator("#t-pro").inner_text() == "Not dispatched"
                        page.evaluate("""() => {window.trace = document.querySelector('#t-trace ol');
                            window.steps = document.querySelector('#t-steps i');
                            window.notice = document.querySelector('#t-banners .bk-alert');}""")
                        page.locator("#" + scenario).click()
                        assert page.evaluate("""() => trace === document.querySelector('#t-trace ol') &&
                            steps === document.querySelector('#t-steps i') &&
                            notice === document.querySelector('#t-banners .bk-alert')""")
                    page.locator("#availability-controls summary").click()
                    for case in ["empty", "unavailable"]:
                        page.locator("#" + case).click()
                        assert not page.locator("#track").is_visible()
                        assert page.locator("#availability").is_visible()
                        assert page.locator("#" + case).get_attribute("aria-pressed") == "true"
                    page.locator("#stale").click()
                    assert page.locator("#track").is_visible()
                    assert "not verified" in page.locator("#availability").inner_text()
                    assert "Last known" in page.locator("#t-eta").inner_text()
                    assert "Last known" in page.locator("#t-status").inner_text()
                    page.locator("#normal").click()
                    assert not page.locator("#availability").is_visible()
                    page.locator("#availability-controls summary").click()
                    for width in [320, 390, 768, 1100]:
                        page.set_viewport_size({"width": width, "height": 900})
                        for scenario in ["pending", "normal", "hold", "escalated", "complete", "coverage"]:
                            page.locator("#" + scenario).click()
                            assert page.evaluate("() => document.documentElement.scrollWidth <= innerWidth"), (mode, width, scenario)
                        page.locator("#availability-controls summary").click()
                        for scenario in ["empty", "unavailable", "stale"]:
                            page.locator("#" + scenario).click()
                            assert page.evaluate("() => document.documentElement.scrollWidth <= innerWidth"), (mode, width, scenario)
                        page.locator("#normal").click()
                        page.locator("#availability-controls summary").click()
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
                # Real exported hub markup with fictional intercepted responses:
                # failure cannot imply current status and retry is a GET only.
                build(Path(tmp)/"hub", url.rstrip("/"))
                live = context.new_page()
                calls = []
                received = {"type":"received","agent":"Intake","at":1797000000,
                            "data":{"zip":"00000","text":"Fictional pipe repair"}}
                j = {"id":"SIM-01","status":"assigned","service":"pipe-repair",
                     "service_name":"Pipe repair","urgency":"urgent","eta_min":0,
                     "provider":{"name":"Demo","rating":4.8},"trace":[received,
                              {"type":"safety_advice","agent":"Safety","at":1797000001,
                               "data":{"notes":["Fictional safety advice."]}}],
                     "next":{"type":"en_route","in_s":10}}
                def mock(route):
                    calls.append(route.request.method)
                    if route.request.method == "POST":
                        route.fulfill(status=200, json=j)
                    elif calls.count("GET") == 1:
                        route.fulfill(status=503, json={"error":"fixture unavailable"})
                    else:
                        route.fulfill(status=200, json={**j,"status":"completed",
                                      "arrived_at":1797000010,"next":None})
                live.route("**/api/**", mock)
                live.goto(url+"hub/")
                live.locator("#text").fill("Fictional pipe repair")
                live.locator("#zip").fill("00000")
                live.locator("#go").click()
                live.locator("#t-status").wait_for()
                assert live.locator("#t-eta").inner_text() == "0 min"
                assert live.locator("#t-banners strong").inner_text() == "Safety advice"
                live.locator("#availability").wait_for(state="visible")
                assert "not verified" in live.locator("#availability").inner_text()
                assert "Last known" in live.locator("#t-status").inner_text()
                live.locator("#t-status").filter(has_text="Job complete").wait_for(timeout=5000)
                assert live.locator("#availability").is_hidden()
                assert calls == ["POST","GET","GET"], calls

                # A delayed old-job read may not replace the newer projection.
                live.unroute("**/api/**", mock)
                delayed = []
                submissions = []
                def late(route):
                    if route.request.method == "GET":
                        delayed.append(route)
                    else:
                        submissions.append(route.request.method)
                        if len(submissions) == 1:
                            route.fulfill(status=200, json=j)
                        else:
                            route.fulfill(status=200, json={**j,"id":"SIM-02","status":"completed",
                                          "arrived_at":1797000010,"next":None})
                live.route("**/api/**", late)
                live.locator("#go").click()
                live.locator("#t-status").filter(has_text="Pro assigned").wait_for()
                with live.expect_request(lambda req: req.method == "GET" and "/api/jobs/" in req.url):
                    pass
                live.locator("#go").click()
                live.locator("#t-id").filter(has_text="SIM-02").wait_for()
                assert len(delayed) == 1
                with live.expect_response(lambda resp: "/api/jobs/" in resp.url):
                    delayed[0].fulfill(status=200, json={**j,"status":"en_route","next":None})
                live.wait_for_timeout(100)  # Allow the intercepted fetch continuation to settle.
                live.locator("#t-id").filter(has_text="SIM-02").wait_for()
                assert live.locator("#t-status").inner_text() == "Job complete"
                assert submissions == ["POST", "POST"]
                # A definitive refusal hides the old record and stops retrying.
                live.unroute("**/api/**", late)
                denied = []
                def refuse(route):
                    denied.append(route.request.method)
                    if route.request.method == "POST":
                        route.fulfill(status=200, json=j)
                    else:
                        route.fulfill(status=403, body="fixture refusal", content_type="text/plain")
                live.route("**/api/**", refuse)
                live.locator("#go").click()
                live.locator("#t-id").filter(has_text="SIM-01").wait_for()
                live.locator("#availability").filter(has_text="unavailable").wait_for()
                assert live.locator("#track").is_hidden()
                live.wait_for_timeout(1200)  # A retry would have fired at the existing one-second cadence.
                assert denied == ["POST","GET"], denied
                browser.close()
        finally:
            server.shutdown()
            server.server_close()
    print("PASS: themes, keyboard, focus, DOM, scenario parity, unchanged refresh, contrast, four widths, persistence, zero preview API requests, exported hub stale/read-only recovery")

if __name__ == "__main__":
    main()
