"""Isolated source-pinned browser map verification, no real provider/API calls."""
import os, subprocess, sys
from pathlib import Path
from functools import partial
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from tempfile import TemporaryDirectory
from threading import Thread
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parent.parent
def main():
    with TemporaryDirectory() as tmp:
        subprocess.run([sys.executable,str(ROOT/"preview/build.py"),tmp],check=True)
        server=ThreadingHTTPServer(("127.0.0.1",0),partial(SimpleHTTPRequestHandler,directory=tmp))
        Thread(target=server.serve_forever,daemon=True).start()
        url=f"http://127.0.0.1:{server.server_port}/"
        try:
            with sync_playwright() as p:
                exe=os.environ.get("CHROMIUM_EXECUTABLE")
                args=["--no-sandbox","--disable-dev-shm-usage"]
                if os.environ.get("MAP_ENGINE")=="Leaflet":
                    args+=["--disable-webgl"]
                else:
                    args+=["--use-gl=angle","--use-angle=swiftshader","--enable-unsafe-swiftshader"]
                b=p.chromium.launch(**({"executable_path":exe} if exe else {}),args=args)
                context=b.new_context(viewport={"width":390,"height":844},has_touch=True, is_mobile=True,device_scale_factor=1,color_scheme="light")
                page=context.new_page()
                requests=[];errors=[];violations=[]
                page.on("request",lambda r:requests.append((r.method,r.url)))
                page.on("pageerror",lambda e:errors.append(str(e)))
                page.on("console",lambda m:violations.append(m.text) if "Content Security Policy" in m.text or "Refused to" in m.text else None)
                page.goto(url)
                page.locator("#map-frame").wait_for(state="visible")
                page.locator(".track-marker.provider").wait_for(state="visible",timeout=20000)
                engine=page.locator("#map-engine").inner_text()
                print("Renderer:",engine,flush=True)
                if os.environ.get("MAP_ENGINE"):assert engine==os.environ["MAP_ENGINE"],engine
                assert page.locator(".track-marker.destination").count()==1
                assert "Fictional observation 3/8" in page.locator("#map-state").inner_text()
                assert page.evaluate("() => {const ids=[...document.querySelectorAll('[id]')].map(n=>n.id);return ids.length===new Set(ids).size;}")
                assert "OpenStreetMap contributors" in page.locator(".map-credit").inner_text()
                assert page.locator("#dispatch-map canvas").count()>0
                for mode in ["openbridge","evangelion"]:
                    if page.locator("html").get_attribute("data-ui-theme")!=mode:page.locator("[data-biz-theme-toggle]").click()
                    assert page.locator("#t-id").inner_text()=="Request #DEMO-018"
                    for width in [320,390,768,1100]:
                        page.set_viewport_size({"width":width,"height":900})
                        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"),(width,mode)
                        assert page.locator("#dispatch-map").bounding_box()["width"]>200
                        page.locator("#map-fit").click()
                        assert page.locator(".track-marker.provider").count()==1
                page.set_viewport_size({"width":390,"height":844})
                page.locator("#map-fit").click()
                def marker_xy():
                    marker=page.locator(".track-marker.provider").bounding_box()
                    frame=page.locator("#dispatch-map").bounding_box()
                    return (marker["x"]-frame["x"],marker["y"]-frame["y"])
                initial=marker_xy()
                page.locator("#map-play").click()
                page.locator("#map-state").filter(has_text="4/8").wait_for(timeout=6000)
                moved=marker_xy()
                assert max(abs(a-b) for a,b in zip(initial,moved))>1, (initial,moved)
                page.locator("#map-play").click()
                before=page.locator("#map-state").inner_text()
                page.wait_for_timeout(1600)
                assert page.locator("#map-state").inner_text()==before
                assert max(abs(a-b) for a,b in zip(marker_xy(),moved))<1
                def choose(case):
                    page.locator("#scenario-"+case).evaluate("el=>el.click()")
                choose("stale")
                assert "Last known" in page.locator("#map-state").inner_text()
                assert page.locator(".track-marker.provider.stale").count()==1
                assert page.locator("#map-play").is_hidden()
                choose("complete")
                assert page.locator(".track-marker.provider").count()==0
                assert page.locator(".track-marker.destination").count()==1
                assert "no current provider location" in page.locator("#map-state").inner_text()
                for case in ["pending","hold","escalated","coverage","empty","unavailable"]:
                    choose(case)
                    assert page.locator("#map-frame").is_hidden(),case
                    assert page.locator(".track-marker.provider").count()==0,case
                    assert page.locator(".track-marker.destination").count()==0,case
                choose("normal")
                assert page.locator(".track-marker.provider").count()==1
                assert not errors,errors
                assert not violations,violations
                assert all(m=="GET" and u.startswith(url) and "/api/" not in u for m,u in requests),requests
                if os.environ.get("MAP_SCREENSHOT"):
                    page.screenshot(path=os.environ["MAP_SCREENSHOT"],full_page=True)
                print("PASS: both themes, four widths, play/pause sample, stale, complete, all refusal/empty states, local requests only.")
                b.close()
        finally:server.shutdown();server.server_close()
if __name__=="__main__":main()
