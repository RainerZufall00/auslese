#!/usr/bin/env python3
"""Prüft die Quellen der Reiseziele (`destinations` in App/Resources/catalog.json) und neue Kandidaten aus
candidates.tsv: erreichbar, parsebar, aktuell. Dazu die Kennungen der Reisehinweise des Auswärtigen Amts.

Läuft in GitHub Actions (`.github/workflows/feedcheck.yml`), weil Cloud-Sessions Nachrichtenseiten nicht erreichen.
Ausgabe: eine Zeile pro Feed (OK/FAIL), danach je Land die Zahl funktionierender Feeds.
Manche Seiten sperren Rechenzentren (403, Cloudflare-Seite statt XML) und gehen auf dem iPhone trotzdem –
einzelne Fehlschläge also vor dem Entfernen noch einmal prüfen. GOV.UK-Reisehinweise ändern sich selten und gelten
deshalb auch mit älterem letzten Eintrag als OK.
"""
import calendar, concurrent.futures as cf, sys, time, urllib.request, json
import feedparser

UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1 Auslese/1.0"

def rows(path):
    for line in open(path, encoding="utf-8"):
        if line.strip() and not line.startswith("#"):
            yield line.rstrip("\n").split("\t")

def order(stamps):
    """Redaktionell oder chronologisch sortiert? Anteil der Paare, bei denen ein älterer Eintrag über einem neueren
    steht – chronologische Feeds liegen bei 0 %, redaktionelle (Startseite, Top-Meldungen) deutlich darüber.
    Dazu, wie alt die ersten fünf Einträge sind."""
    pairs = [(a, b) for i, a in enumerate(stamps) for b in stamps[i + 1:]]
    inverted = sum(1 for a, b in pairs if a < b)
    ratio = inverted / len(pairs) if pairs else 0
    kind = "EDITORIAL" if ratio >= 0.1 else "chrono"
    top = ",".join(f"{(time.time() - t) / 3600:.0f}" for t in stamps[:5])
    return f"order {kind} {ratio:.0%} (top5 ages h: {top})"

def check(row):
    cc, lang, title, url = row
    try:
        req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, */*"})
        with urllib.request.urlopen(req, timeout=20) as r:
            body, final = r.read(), r.geturl()
        feed = feedparser.parse(body)
        entries = feed.entries
        if not entries:
            return ("FAIL", cc, lang, title, url, "no entries" + (f" ({feed.bozo_exception})" if feed.bozo else ""))
        titled = sum(1 for e in entries if e.get("title"))
        stamps = [calendar.timegm(t) for e in entries for t in [e.get("published_parsed") or e.get("updated_parsed")] if t]
        age = (time.time() - max(stamps)) / 3600 if stamps else None
        info = f"{len(entries)} items, {len(stamps)} dated, newest {age:.0f} h" if age is not None else f"{len(entries)} items, undated"
        info += f", {order(stamps)}"
        if final != url:
            info += f", -> {final}"
        fresh = age is not None and (age < 24 * 30 or "gov.uk/foreign-travel-advice" in url)
        ok = titled >= len(entries) / 2 and len(stamps) >= len(entries) / 2 and fresh
        return ("OK" if ok else "FAIL", cc, lang, title, url, info + ("" if ok else f", titled {titled}"))
    except Exception as e:
        return ("FAIL", cc, lang, title, url, f"{type(e).__name__}: {e}"[:200])

def main():
    catalog = json.load(open("../../App/Resources/catalog.json", encoding="utf-8"))
    destinations = catalog.get("destinations", [])
    candidates = [(d["id"], s["language"], s["title"], s["feedURL"]) for d in destinations for s in d["sources"]]
    candidates += list(rows("candidates.tsv"))
    with cf.ThreadPoolExecutor(16) as pool:
        results = list(pool.map(check, candidates))
    good = {}
    for r in results:
        print("\t".join(r))
        if r[0] == "OK" and not r[3].startswith("GOV.UK"):
            good.setdefault(r[1], []).append(r[3])
    print("\n== Funktionierende Nachrichtenfeeds je Land ==")
    for cc in sorted({r[1] for r in results}):
        print(cc, len(good.get(cc, [])), ", ".join(good.get(cc, [])))
    aa_probe([d["id"] for d in destinations if "advisory" not in d])

def aa_probe(codes):
    """Kennungen der Reisehinweise des Auswärtigen Amts für Ziele ohne `advisory` (Link: …/de/service/laender/-/<Kennung>)."""
    def get(url):
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.read(), r.geturl()
    try:
        body, _ = get("https://www.auswaertiges-amt.de/opendata/travelwarning")
        items = {v["countryCode"].lower(): (k, v) for k, v in json.loads(body)["response"].items() if isinstance(v, dict)}
    except Exception as e:
        print("AA opendata:", e); return
    print("\n== Auswärtiges Amt ==")
    for cc in codes:
        if cc not in items:
            print("AA", cc, "fehlt"); continue
        cid, v = items[cc]
        flags = [f for f in ("warning", "partialWarning", "situationWarning", "situationPartWarning") if v.get(f)]
        line = f"AA\t{cc}\t{cid}\t{v['countryName']}\t{','.join(flags)}"
        print(line)

if __name__ == "__main__":
    main()
