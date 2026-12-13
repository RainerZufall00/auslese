"""Wie viel in den Feeds der Reiseziele ist gar keine Nachricht von dort (Welt, Sport, Unterhaltung, Agenturen)?

Liest alle Quellen aus `destinations` in catalog.json, zählt Kategorien, Rubriken im Pfad und Agentur-Autoren
und zeigt, was die geplante Regel als „nicht lokal“ markieren würde – mit Beispielen zum Gegenlesen.
"""
import collections, json, re, sys, urllib.request
from concurrent.futures import ThreadPoolExecutor
import feedparser

UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1 Auslese/1.0"
CATALOG = "../../App/Resources/catalog.json"

WORLD = {"world", "world news", "international", "foreign", "global", "asia", "europe", "africa", "americas", "us",
         "middle east", "ausland", "welt", "mundo", "internacional", "monde", "international news", "mondo", "esteri",
         "wereld", "buitenland", "dunia", "antarabangsa", "world-news"}
SPORT = {"sport", "sports", "football", "soccer", "premier league", "f1", "formula 1", "tennis", "golf", "cricket",
         "rugby", "nba", "deportes", "fútbol", "futbol", "sports news", "calcio", "sukan", "voetbal", "spor", "esporte"}
ENTERTAINMENT = {"entertainment", "showbiz", "celebrity", "celebrities", "hollywood", "k-pop", "kpop", "movies",
                 "music", "tv", "gossip", "hiburan", "unterhaltung", "promi", "promis", "gente", "people"}
WIRE = re.compile(r"\b(afp|reuters|associated press|agence france-presse|bloomberg)\b|^ap$", re.I)


def path_flags(path):
    segments = [s for s in path.lower().split("/") if s]
    found = set()
    for s in segments[:3]:
        if s in WORLD or s.replace("-", " ") in WORLD:
            found.add("world")
        if s in SPORT or s.replace("-", " ") in SPORT:
            found.add("sport")
        if s in ENTERTAINMENT:
            found.add("entertainment")
    return found


def classify(entry):
    cats = {t.get("term", "").strip().lower() for t in entry.get("tags", []) if t.get("term")}
    path = urllib.parse.urlparse(entry.get("link", "")).path
    flags = path_flags(path)
    if cats & WORLD: flags.add("world")
    if cats & SPORT: flags.add("sport")
    if cats & ENTERTAINMENT: flags.add("entertainment")
    author = entry.get("author", "") or ""
    if WIRE.search(author.strip()): flags.add("wire")
    return flags, cats, path


def fetch(url):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=20) as r:
            return feedparser.parse(r.read())
    except Exception as e:  # noqa: BLE001
        return e


def main():
    catalog = json.load(open(CATALOG))
    feeds = [(d["id"], s["title"], s["feedURL"]) for d in catalog["destinations"] for s in d["sources"]
             if "gov.uk" not in s["feedURL"]]
    if len(sys.argv) > 1:
        feeds = [f for f in feeds if f[0] in sys.argv[1:]]
    with ThreadPoolExecutor(24) as pool:
        results = list(pool.map(lambda f: fetch(f[2]), feeds))
    total = collections.Counter()
    for (country, title, url), feed in zip(feeds, results):
        if isinstance(feed, Exception) or not getattr(feed, "entries", None):
            continue
        entries = feed.entries[:40]
        counts = collections.Counter()
        cat_counts = collections.Counter()
        seg_counts = collections.Counter()
        examples = []
        for e in entries:
            flags, cats, path = classify(e)
            cat_counts.update(cats)
            seg_counts.update([s for s in path.lower().split("/") if s][:1])
            for f in flags: counts[f] += 1
            if flags: counts["any"] += 1
            if flags and len(examples) < 3:
                examples.append(f"{'/'.join(sorted(flags))}: {e.get('title', '')[:80]}")
        total["items"] += len(entries); total["any"] += counts["any"]
        for k in ("world", "sport", "entertainment", "wire"): total[k] += counts[k]
        print(f"{country}\t{title}\t{len(entries)} items\tflagged {counts['any']} "
              f"(world {counts['world']}, sport {counts['sport']}, ent {counts['entertainment']}, wire {counts['wire']})")
        print(f"   cats: {cat_counts.most_common(8)}")
        print(f"   path: {seg_counts.most_common(6)}")
        for x in examples:
            print(f"   > {x}")
    print(f"== TOTAL {dict(total)}")


if __name__ == "__main__":
    import urllib.parse
    main()
