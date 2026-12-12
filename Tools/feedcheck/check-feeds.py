#!/usr/bin/env python3
"""Prüft Feed-Kandidaten für den Urlaubsmodus: erreichbar, parsebar, aktuell.

Läuft in GitHub Actions (`.github/workflows/feedcheck.yml`), weil Cloud-Sessions Nachrichtenseiten nicht erreichen.
Ausgabe: eine Zeile pro Feed (OK/FAIL), danach je Land die Zahl funktionierender Feeds.
"""
import calendar, concurrent.futures as cf, sys, time, urllib.request, json
import feedparser

UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1 Auslese/1.0"

def rows(path):
    for line in open(path, encoding="utf-8"):
        if line.strip() and not line.startswith("#"):
            yield line.rstrip("\n").split("\t")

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
        if final != url:
            info += f", -> {final}"
        ok = titled >= len(entries) / 2 and len(stamps) >= len(entries) / 2 and age is not None and age < 24 * 30
        return ("OK" if ok else "FAIL", cc, lang, title, url, info + ("" if ok else f", titled {titled}"))
    except Exception as e:
        return ("FAIL", cc, lang, title, url, f"{type(e).__name__}: {e}"[:200])

def main():
    candidates = list(rows("candidates.tsv"))
    candidates += [(cc, "en", "GOV.UK Travel Advice", f"https://www.gov.uk/foreign-travel-advice/{slug}.atom") for cc, slug in rows("advisories.tsv")]
    with cf.ThreadPoolExecutor(16) as pool:
        results = list(pool.map(check, candidates))
    good = {}
    for r in results:
        print("\t".join(r))
        if r[0] == "OK" and r[3] != "GOV.UK Travel Advice":
            good.setdefault(r[1], []).append(r[3])
    print("\n== Funktionierende Nachrichtenfeeds je Land ==")
    for cc in sorted({r[1] for r in results}):
        print(cc, len(good.get(cc, [])), ", ".join(good.get(cc, [])))
    try:
        req = urllib.request.Request("https://www.auswaertiges-amt.de/opendata/travelwarning", headers={"User-Agent": UA})
        data = json.load(urllib.request.urlopen(req, timeout=20))
        items = data.get("response", data)
        print("\n== Auswärtiges Amt opendata ==")
        sample = next(iter(v for k, v in items.items() if isinstance(v, dict)), None)
        print(json.dumps(sample, ensure_ascii=False)[:1500])
        for k, v in items.items():
            if isinstance(v, dict):
                print(k, v.get("countryCode"), v.get("iso3CountryCode"), v.get("countryName"), v.get("title"))
    except Exception as e:
        print("AA opendata:", e)

if __name__ == "__main__":
    main()
