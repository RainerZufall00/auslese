"""Ruft Artikelseiten aus Feeds ab und zeigt, was der Lesemodus dort vorfindet.

Eine Feed-URL je Zeile in pages.txt. Je Feed werden die ersten Artikel geladen (wie die App: ohne Cookies,
mit Safari-Kennung) und beschrieben: Status, Umleitung, Größe, Text in <p>, JSON-LD-articleBody, Hinweise auf
Einwilligung oder per JavaScript nachgeladene Inhalte.
"""
import html, json, re, sys, urllib.request
import feedparser

UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1 Auslese/1.0"
PER_FEED = 4


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "text/html,application/xhtml+xml;q=0.9,*/*;q=0.5"})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status, r.geturl(), r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.geturl(), e.read() if hasattr(e, "read") else b""
    except Exception as e:  # noqa: BLE001
        return None, url, str(e).encode()


def text_len(fragment):
    return len(html.unescape(re.sub(r"<[^>]+>", " ", fragment)).split())


def describe(url):
    status, final, body = fetch(url)
    page = body.decode("utf-8", "replace")
    paragraphs = re.findall(r"<p[\s>].*?</p>", page, flags=re.S | re.I)
    p_words = sum(text_len(p) for p in paragraphs)
    bodies = re.findall(r'"articleBody"\s*:\s*"((?:[^"\\]|\\.)*)"', page)
    ld_words = max((len(json.loads('"' + b + '"').split()) for b in bodies), default=0)
    free = re.findall(r'"isAccessibleForFree"\s*:\s*"?(\w+)', page)
    hints = [h for h in ("__NEXT_DATA__", "__NUXT__", "consent", "cmp", "sourcepoint", "usercentrics", "didomi",
                         "privacy-gate", "zustimmung", "paywall", "noscript") if h in page.lower()]
    article = "<article" in page.lower()
    redirect = "" if final == url else f" -> {final}"
    print(f"  {status} {len(body)//1024} KB{redirect}")
    print(f"     <p>-Wörter {p_words} in {len(paragraphs)} <p>, articleBody {ld_words}, <article> {article}, free {free[:2]}, Hinweise {hints}")
    snippet = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", max(paragraphs, key=text_len, default=""))))[:160]
    print(f"     längster Absatz: {snippet}")


def main():
    for line in open("pages.txt"):
        feed_url = line.strip()
        if not feed_url or feed_url.startswith("#"):
            continue
        print(f"== {feed_url}")
        status, _, data = fetch(feed_url)
        feed = feedparser.parse(data)
        for entry in feed.entries[:PER_FEED]:
            link = entry.get("link")
            summary = entry.get("summary", "")
            print(f"- {entry.get('title', '')[:90]}  (Feed: {text_len(summary)} Wörter)")
            print(f"  {link}")
            if link:
                describe(link)
        sys.stdout.flush()


if __name__ == "__main__":
    main()
