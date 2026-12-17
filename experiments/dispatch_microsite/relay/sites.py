"""Render the hub and one microsite per service, served live or exported static.

Every page comes from the same templates (``templates/``). A ``Links``
value is the only difference between serving (``/s/<slug>``) and a static
export (one directory, or one domain, per service).
"""
from __future__ import annotations

import json
import re
import shutil
from dataclasses import dataclass
from html import escape as e
from pathlib import Path
from typing import Callable, Optional

from .agents import list_price
from .catalog import METROS, SAFETY_RULES, TRADES
from .network import NETWORK
from .services import SERVICES, Service, by_trade

ROOT = Path(__file__).resolve().parent.parent
TEMPLATES = {p.stem: p.read_text() for p in (ROOT / "templates").glob("*.html")}
ASSETS = ("site.css", "app.js", "presentation.css", "presentation.js", "components.css", "components.js")


@dataclass(frozen=True)
class Links:
    api: str                          # API origin ("" = same origin)
    assets: Callable[[str], str]      # page slug ("" = hub) → asset base
    page: Callable[[str], str]        # page slug ("" = hub) → URL


SERVED = Links(api="", assets=lambda _: "/static/", page=lambda s: f"/s/{s}" if s else "/")


def fill(tpl: str, **vals: object) -> str:
    """``{{key}}`` substitution. Values are already HTML-safe; a missing key raises."""
    return re.sub(r"\{\{(\w+)\}\}", lambda m: str(vals[m.group(1)]), tpl)


def _href(links: Links, here: str, target: str, relative: bool) -> str:
    if not relative:
        return links.page(target)
    up = "../" if here else "./"
    return f"{up}{target}/" if target else up


def _jsonld(svc: Service, q: dict) -> str:
    doc = {
        "@context": "https://schema.org", "@type": "Service", "name": svc.name,
        "serviceType": TRADES[svc.trade].label, "description": svc.blurb,
        "areaServed": [f"{m.name}, {m.state}" for m in METROS],
        "provider": {"@type": "Organization", "name": "Relay (proof of concept)"},
        "offers": {"@type": "Offer", "priceCurrency": "USD",
                   "priceSpecification": {"@type": "PriceSpecification", "minPrice": q["low"], "maxPrice": q["high"]}},
    }
    safe = json.dumps(doc).replace("</", "<\\/")
    return f'<script type="application/ld+json">{safe}</script>'


def _intake(title: str, cta: str, placeholder: str, chips: list[tuple[str, str]]) -> str:
    return fill(TEMPLATES["_intake"], intake_title=e(title), cta=e(cta), placeholder=e(placeholder),
                chips="".join(f'<button type="button" class="chip" data-example="{e(ex)}">{e(label)}</button>'
                              for label, ex in chips))


def _page(*, title: str, description: str, canonical: str, assets: str, api: str, page: str,
          service: str, home: str, brand_suffix: str, body: str, jsonld: str = "") -> str:
    return fill(TEMPLATES["base"], title=e(title), description=e(description), canonical=e(canonical),
                assets=e(assets), api=e(api), page=page, service=e(service), home=e(home),
                brand_suffix=brand_suffix, body=body, jsonld=jsonld)


def render_service(svc: Service, links: Links = SERVED, relative: bool = False) -> str:
    tr, q = TRADES[svc.trade], list_price(svc)
    href = lambda s: _href(links, svc.slug, s, relative)  # noqa: E731
    hints = [c for c in svc.cues if c != svc.name.lower()][:4]
    ticks = [
        "Licensed in your state and insured" if tr.licensed else "Vetted, insured and rated pros",
        "Price band up front, before anyone rolls",
        "24/7 dispatch with live tracking" if svc.urgency != "scheduled" else "Book a time that suits you",
        "Every dispatch decision shown, step by step",
    ]
    notes = [r.note for r in SAFETY_RULES if svc.trade in r.trades]
    faq = [
        (f"How much does {svc.name.lower()} cost?",
         f"Most jobs fall between ${q['low']} and ${q['high']} ({q['basis']}). Emergency and same-day "
         f"work carries a disclosed uplift, and you see the band before anyone is dispatched."),
        ("How fast can someone get here?",
         "We offer the job to the nearest, best-rated partner the moment you submit. You see who accepted and their ETA "
         "live; if nobody accepts quickly, a human dispatcher takes over."),
        ("Who will do the work?",
         f"A {'licensed ' if tr.licensed else ''}{tr.label.lower()} partner from our vetted network"
         + (", licensed in your state; partners without a licence for your state are never offered the job." if tr.licensed else ".")),
    ]
    body = fill(
        TEMPLATES["service"],
        home=e(href("")), name=e(svc.name), blurb=e(svc.blurb), trade_label=e(tr.label),
        trade_label_lower=e(tr.label.lower()), n_metros=len(METROS),
        urgency_pill={"emergency": "24/7 emergency", "urgent": "same day", "scheduled": "scheduled"}[svc.urgency],
        low=q["low"], high=q["high"], basis=e(q["basis"]),
        ticks="".join(f"<li>{e(t)}</li>" for t in ticks),
        intake=_intake(f"Book {svc.name.lower()}", f"Dispatch {svc.name.lower()}",
                       f"e.g. {hints[0] if hints else svc.name.lower()}…",
                       [(h.capitalize(), f"{h.capitalize()} — need help") for h in hints[:3]]),
        track=TEMPLATES["_track"] + TEMPLATES["_how"],
        safety=("<h2>Safety first</h2><div class='card'>" + "".join(f"<div class='banner {'halt' if r.action == 'halt' else 'advise'}'>{e(r.note)}</div>"
                for r in SAFETY_RULES if svc.trade in r.trades) + "</div>") if notes else "",
        faq="".join(f"<details><summary>{e(qn)}</summary><p>{e(a)}</p></details>" for qn, a in faq),
        related="".join(f'<a href="{e(href(o.slug))}">{e(o.name)}</a>' for o in by_trade(svc.trade) if o is not svc),
    )
    return _page(title=f"{svc.name} — {tr.label}, 24/7 in {len(METROS)} metros | Relay",
                 description=f"{svc.blurb} Typically ${q['low']}–${q['high']}.",
                 canonical=links.page(svc.slug) if not relative else "./", assets=links.assets(svc.slug),
                 api=links.api, page="service", service=svc.slug, home=href(""),
                 brand_suffix=f" <span style='color:var(--mute);font-weight:500'>{e(tr.label)}</span>",
                 body=body, jsonld=_jsonld(svc, q))


def render_hub(links: Links = SERVED, relative: bool = False) -> str:
    href = lambda s: _href(links, "", s, relative)  # noqa: E731
    directory = "".join(
        f"<h3>{e(tr.label)} <span class='muted'>· {len(by_trade(k))}</span></h3><ul>"
        + "".join(f'<li><a href="{e(href(s.slug))}">{e(s.name)}</a></li>' for s in by_trade(k)) + "</ul>"
        for k, tr in TRADES.items())
    body = fill(
        TEMPLATES["hub"], n_services=len(SERVICES), n_trades=len(TRADES), n_metros=len(METROS), n_partners=len(NETWORK),
        intake=_intake("What's going on?", "Dispatch help", "e.g. Pipe burst under the kitchen sink, water on the floor",
                       [("Flat tire", "Flat tire on the shoulder of the interstate"),
                        ("Burst pipe", "Pipe burst under the kitchen sink, water everywhere"),
                        ("No heat", "Furnace stopped, no heat tonight"),
                        ("Dead outlets", "Breaker keeps tripping and two outlets are dead"),
                        ("Locked out", "Locked out of my apartment, lost key")]),
        track=TEMPLATES["_track"] + TEMPLATES["_how"], directory=directory,
        metros="".join(f"<div>{e(m.name)}, {m.state}</div>" for m in METROS),
    )
    return _page(title="Relay — one request, any fix, coast to coast",
                 description=f"{len(SERVICES)} roadside and home services dispatched 24/7 across {len(METROS)} US metros.",
                 canonical=links.page("") if not relative else "./", assets=links.assets(""), api=links.api,
                 page="hub", service="", home=href(""), brand_suffix="", body=body)


def render_ops(links: Links = SERVED) -> str:
    return _page(title="Relay — ops board", description="Live dispatch board", canonical="/ops",
                 assets=links.assets(""), api=links.api, page="ops", service="", home=links.page(""),
                 brand_suffix=" <span style='color:var(--mute);font-weight:500'>ops</span>", body=TEMPLATES["ops"])


def build(dist: Path, api: str, domain: Optional[str] = None) -> list[dict]:
    """Write the hub and one self-contained site per service. Each ``dist/<slug>/``
    holds its own assets, so it can be deployed alone (its own host, bucket or domain)."""
    relative = domain is None
    links = Links(api, lambda _: "./",
                  (lambda s: f"https://{s}.{domain}/" if s else f"https://{domain}/") if domain else (lambda s: s))
    manifest = []
    for slug, html in [("", render_hub(links, relative)),
                       *((s.slug, render_service(s, links, relative)) for s in SERVICES.values())]:
        out = dist / slug
        out.mkdir(parents=True, exist_ok=True)
        (out / "index.html").write_text(html)
        for a in ASSETS:
            shutil.copyfile(ROOT / "static" / a, out / a)
        if slug:
            s = SERVICES[slug]
            manifest.append({"slug": slug, "name": s.name, "trade": s.trade, "path": f"{slug}/",
                             "host": f"{slug}.{domain}" if domain else None})
    (dist / "sites.json").write_text(json.dumps(manifest, indent=1))
    if domain:
        urls = [f"https://{domain}/", *(f"https://{m['host']}/" for m in manifest)]
        (dist / "sitemap.xml").write_text(
            '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
            + "".join(f"<url><loc>{u}</loc></url>\n" for u in urls) + "</urlset>\n")
    return manifest


def catalog_markdown() -> str:
    """CATALOG.md: the enumerated services, for review outside the code."""
    rows = [f"# Service catalog\n\n{len(SERVICES)} services across {len(TRADES)} trades. "
            "Generated from `relay/services.py` by `python3 -m relay catalog`; do not edit by hand.\n"]
    for k, tr in TRADES.items():
        rows.append(f"\n## {tr.label} ({len(by_trade(k))})\n\n| Service | Site | Urgency | List price | What it is |\n| --- | --- | --- | --- | --- |")
        rows += [f"| {s.name} | `/s/{s.slug}` | {s.urgency} | ${q['low']}–${q['high']} | {s.blurb} |"
                 for s in by_trade(k) for q in [list_price(s)]]
    return "\n".join(rows) + "\n"
