"""Static-only Chromium regression for the checked-in Dispatch preview."""
import os
import subprocess
import sys
import re
import time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from playwright.sync_api import sync_playwright, expect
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
                browser = p.chromium.launch(**({"executable_path": executable} if executable else {}), args=["--disable-webgl"])
                context = browser.new_context(viewport={"width": 1100, "height": 900}, color_scheme="light", reduced_motion="reduce")
                page = context.new_page()
                requests, errors = [], []
                page.on("request", lambda r: requests.append((r.method, r.url)))
                page.on("pageerror", lambda e: errors.append(str(e)))
                page.goto(url)
                page.locator("#t-status").wait_for()
                page.locator(".track-marker.provider").wait_for(state="visible")
                toggle = page.locator("[data-biz-theme-toggle]")
                assert toggle.get_attribute("aria-pressed") == "false"
                page.evaluate("""() => {
                    window.nodes = [...document.querySelectorAll('#track, #track *, [data-biz-theme-toggle]')].filter(n => !n.closest('#dispatch-map'));
                    window.trackText = [...document.querySelectorAll('#t-status,#t-id,#t-eta,#t-trade,#t-quote,#t-pro')].map(n => n.innerText).join('|');
                }""")
                page.locator("#track summary").click()
                assert page.locator("#decision-history .history-close").is_visible()
                assert not page.locator("#decision-history .history-chevron").is_visible()
                toggle.focus()
                page.keyboard.press("Space")
                assert toggle.get_attribute("aria-pressed") == "true"
                assert page.evaluate("""() => nodes.every(n => n.isConnected) &&
                    document.activeElement === document.querySelector('[data-biz-theme-toggle]') &&
                    document.querySelector('#track details').open""")
                page.locator("#decision-history .history-close").click()
                assert page.locator("#decision-history .history-chevron").is_visible()
                assert page.locator("#decision-history .history-close").is_hidden()
                assert page.evaluate("() => [...document.querySelectorAll('#t-status,#t-id,#t-eta,#t-trade,#t-quote,#t-pro')].map(n => n.innerText).join('|') === trackText")
                roller = page.locator("#scenario")
                def choose(scenario):
                    # Deterministic selection for the matrix. Real keyboard, click,
                    # wheel, pointer and browser-native touch are exercised below.
                    page.locator("#scenario-" + scenario).evaluate("(option) => option.click()")
                    assert roller.get_attribute("aria-activedescendant") == "scenario-" + scenario
                    assert page.locator("#scenario-" + scenario).get_attribute("aria-selected") == "true"
                    assert roller.locator('[aria-selected="true"]').count() == 1

                for mode in ["openbridge", "evangelion"]:
                    if page.locator("html").get_attribute("data-ui-theme") != mode:
                        toggle.click()
                    for scenario, tone in [("pending", "neutral"), ("normal", "info"), ("hold", "bad"), ("escalated", "warn"), ("complete", "ok"), ("coverage", "warn")]:
                        choose(scenario)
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
                        choose(scenario)
                        assert page.evaluate("""() => trace === document.querySelector('#t-trace ol') &&
                            steps === document.querySelector('#t-steps i') &&
                            notice === document.querySelector('#t-banners .bk-alert')""")
                    for case in ["empty", "unavailable"]:
                        choose(case)
                        assert not page.locator("#track").is_visible()
                        assert page.locator("#availability").is_visible()
                        assert page.locator("#scenario-" + case).get_attribute("aria-selected") == "true"
                    choose("stale")
                    assert page.locator("#track").is_visible()
                    assert "not verified" in page.locator("#availability").inner_text()
                    assert "Last known" in page.locator("#t-eta").inner_text()
                    assert "Last known" in page.locator("#t-status").inner_text()
                    choose("normal")
                    assert not page.locator("#availability").is_visible()
                    for width in [320, 390, 768, 1100]:
                        page.set_viewport_size({"width": width, "height": 900})
                        for scenario in ["pending", "normal", "hold", "escalated", "complete", "coverage", "empty", "unavailable", "stale"]:
                            choose(scenario)
                            assert page.evaluate("() => document.documentElement.scrollWidth <= innerWidth"), (mode, width, scenario)
                        choose("normal")
                        assert page.evaluate("""() => {
                            const roller = document.querySelector('#scenario');
                            const option = document.querySelector('#scenario-normal');
                            const guide = getComputedStyle(roller.parentElement, '::after');
                            const theme = document.querySelector('[data-biz-theme-toggle]');
                            const title = document.querySelector('h1').getBoundingClientRect();
                            const toggleRect = theme.getBoundingClientRect();
                            return toggleRect.width === 48 && toggleRect.height >= 44 &&
                                toggleRect.left >= title.right &&
                                option.offsetHeight === 46 && guide.height === '46px' &&
                                guide.top === '47px' &&
                                Math.abs(roller.scrollTop - option.offsetHeight) <= 1 &&
                                getComputedStyle(roller).touchAction.includes('pan-y') &&
                                getComputedStyle(option).filter === 'none' &&
                                getComputedStyle(document.querySelector('#scenario-complete')).filter.includes('blur') &&
                                ['#t-status', '#t-eta'].every(id => document.querySelector(id).getBoundingClientRect().bottom < 480);
                        }"""), (mode, width, "roller geometry and primary readouts")
                    # Keyboard selection, real adjacent click and mouse drag.
                    roller.focus()
                    for key, case in [("Home", "pending"), ("End", "stale"), ("ArrowUp", "unavailable"), ("PageUp", "escalated"), ("Home", "pending"), ("ArrowDown", "normal")]:
                        roller.press(key)
                        assert roller.get_attribute("aria-activedescendant") == "scenario-" + case
                        assert page.evaluate("document.activeElement.id") == "scenario"
                    page.locator("#scenario-complete").click()
                    assert roller.get_attribute("aria-activedescendant") == "scenario-complete"
                    choose("normal")
                    box = roller.bounding_box()
                    x, y = box["x"] + box["width"]/2, box["y"] + 105
                    page.mouse.move(x, y)
                    page.mouse.down()
                    page.mouse.move(x, y-100, steps=8)
                    page.mouse.up()
                    assert roller.get_attribute("aria-activedescendant") == "scenario-hold"
                    choose("normal")
                    page.mouse.move(x, y)
                    page.mouse.wheel(0, 100)
                    expect(roller).to_have_attribute("aria-activedescendant", "scenario-hold", timeout=5000)
                    choose("normal")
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
                # Chromium's actual touch input path (not a synthetic DOM event).
                # Device emulation verifies movement and commit; hardware haptics
                # and physical-device feel remain outside this browser test.
                touch_context = browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True, device_scale_factor=1)
                touch = touch_context.new_page()
                touch_requests, touch_errors = [], []
                touch.on("request", lambda r: touch_requests.append((r.method, r.url)))
                touch.on("pageerror", lambda e: touch_errors.append(str(e)))
                touch.goto(url)
                touch.locator("#t-status").wait_for()
                mobile_roller = touch.locator("#scenario")
                cdp = touch_context.new_cdp_session(touch)
                for mode in ["openbridge", "evangelion"]:
                    if touch.locator("html").get_attribute("data-ui-theme") != mode:
                        touch.locator("[data-biz-theme-toggle]").tap()
                    touch.locator("#scenario-normal").evaluate("(option) => option.click()")
                    box = mobile_roller.bounding_box()
                    x, y = round(box["x"] + box["width"]/2), round(box["y"] + 120)
                    before = mobile_roller.evaluate("el => el.scrollTop")
                    cdp.send("Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": [{"x": x, "y": y}]})
                    for offset in range(10, 111, 10):
                        cdp.send("Input.dispatchTouchEvent", {"type": "touchMove", "touchPoints": [{"x": x, "y": y-offset}]})
                        touch.wait_for_timeout(17)
                    assert mobile_roller.evaluate("el => el.scrollTop") > before + 46, "native pan barely moved"
                    assert not mobile_roller.evaluate("el => el.classList.contains('is-rolling')")
                    cdp.send("Input.dispatchTouchEvent", {"type": "touchEnd", "touchPoints": []})
                    # Use locator assertions and utility-world DOM reads, not
                    # wait_for_function's string eval under strict page CSP.
                    expect(mobile_roller).to_have_attribute("aria-activedescendant", re.compile(r"scenario-(hold|escalated|coverage|empty|unavailable|stale)$"), timeout=5000)
                    deadline = time.monotonic() + 2
                    while not mobile_roller.evaluate("""el => {
                        const options = [...el.querySelectorAll('[role="option"]')];
                        const index = options.indexOf(el.querySelector('[aria-selected="true"]'));
                        return index >= 3 && Math.abs(el.scrollTop - index * 46) <= 1;
                    }"""):
                        assert time.monotonic() < deadline, "native touch did not settle on its detent"
                        touch.wait_for_timeout(50)
                    assert mobile_roller.locator('[aria-selected="true"]').count() == 1
                assert not touch_errors, touch_errors
                assert all(m == "GET" and u.startswith(url) and "/api/" not in u for m, u in touch_requests), touch_requests
                touch_context.close()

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
                assert live.locator("#tracking-map").count() == 0
                real_toggle=live.locator("[data-biz-theme-toggle]")
                assert real_toggle.bounding_box()["width"] == 48
                real_toggle.focus()
                real_toggle.press("Space")
                assert real_toggle.get_attribute("aria-pressed") == "false"
                real_toggle.press("Space")
                assert real_toggle.get_attribute("aria-pressed") == "true"
                live.locator("#decision-history summary").click()
                assert live.locator("#decision-history .history-close").is_visible()
                live.locator("#decision-history .history-close").click()
                assert live.locator("#decision-history .history-chevron").is_visible()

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
    print("PASS: themes, keyboard, focus, DOM, scenario parity, unchanged refresh, contrast, four widths, persistence, native touch pan, roller keyboard/click/drag/wheel, zero preview API requests, exported hub stale/read-only recovery")

if __name__ == "__main__":
    main()
