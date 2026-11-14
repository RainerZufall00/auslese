#!/usr/bin/env python3
"""Baut die öffentlichen Seiten für den App Store: Datenschutz (de/en) und Support (de/en).

Quelle der Datenschutztexte sind AppStore/Datenschutz.md und AppStore/Privacy.md. Kontaktdaten kommen aus
AppStore/Website/contact.json (nicht im Repo, falls privat) bzw. bleiben als Platzhalter stehen.

Aufruf im Repo-Wurzelverzeichnis: python3 AppStore/Tools/make-website.py
Ergebnis: docs/ – GitHub Pages veröffentlicht den Ordner direkt aus main (/docs).
"""
import html
import json
import os
import re

ROOT = os.path.join(os.path.dirname(__file__), "..")
SITE = os.path.join(ROOT, "..", "docs")  # GitHub Pages: main, /docs

contact_path = os.path.join(ROOT, "Website", "contact.json")
contact = json.load(open(contact_path)) if os.path.exists(contact_path) else {}
EMAIL = contact.get("email", "")
NAME = contact.get("name", "")
ADDRESS = contact.get("address", "")
# Ohne E-Mail-Adresse läuft der Kontakt über die Issues des öffentlichen Website-Repos.
ISSUES = contact.get("issues", "")
GITHUB = contact.get("github", "")


def inline(text):
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"`(.+?)`", r"<code>\1</code>", text)
    text = re.sub(r"(https://[^\s<]+[^\s<.,;:)])", r'<a href="\1">\1</a>', text)
    return text


def markdown(source):
    """Genug Markdown für die Datenschutztexte: Überschriften, Absätze, Listen, fett, Code."""
    out, items, para = [], [], []

    def flush():
        if para:
            out.append("<p>" + inline(" ".join(para)) + "</p>")
            para.clear()
        if items:
            out.append("<ul>" + "".join(f"<li>{inline(i)}</li>" for i in items) + "</ul>")
            items.clear()

    for line in source.splitlines():
        if line.startswith("# "):
            flush(); out.append(f"<h1>{inline(line[2:])}</h1>")
        elif line.startswith("## "):
            flush(); out.append(f"<h2>{inline(line[3:])}</h2>")
        elif line.startswith("- "):
            if para:
                out.append("<p>" + inline(" ".join(para)) + "</p>"); para.clear()
            items.append(line[2:])
        elif not line.strip():
            flush()
        else:
            para.append(line.strip())
    flush()
    return "\n".join(out)


def fill(text, lang):
    """Setzt die Kontaktdaten in die Platzhalter der Markdown-Texte ein."""
    responsible = ", ".join(x for x in [NAME, ADDRESS] if x)
    reach = EMAIL or ISSUES
    if lang == "de":
        if reach: text = text.replace("**[E-Mail-Adresse eintragen]**", reach)
        if responsible: text = text.replace("**[Name und ladungsfähige Anschrift eintragen]**", responsible)
        elif GITHUB: text = text.replace("**[Name und ladungsfähige Anschrift eintragen]**", f"der Entwickler von Auslese (GitHub: {GITHUB})")
    else:
        if reach: text = text.replace("**[enter email address]**", reach)
        if responsible: text = text.replace("**[enter name and postal address]**", responsible)
        elif GITHUB: text = text.replace("**[enter name and postal address]**", f"the developer of Auslese (GitHub: {GITHUB})")
    return text


STYLE = """
:root { --bg: #faf6f0; --ink: #2a0a1e; --muted: #6e5b66; --line: #e7dcd2; --accent: #6b1d45; --gold: #b9861c; }
@media (prefers-color-scheme: dark) {
  :root { --bg: #1b0d16; --ink: #f6ece4; --muted: #b9a5b0; --line: #3d2533; --accent: #e7a6c6; --gold: #f2c14e; color-scheme: dark; }
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--ink); font: 17px/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; padding: 0 20px; }
main { max-width: 42rem; margin: 0 auto; padding-block: 48px 72px; }
header { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; margin-bottom: 32px; }
.brand { font: 700 1.25rem Georgia, "Iowan Old Style", serif; color: var(--accent); text-decoration: none; }
nav { display: flex; gap: 14px; flex-wrap: wrap; font-size: .95rem; }
nav a, a { color: var(--accent); }
h1 { font: 700 2.2rem/1.15 Georgia, "Iowan Old Style", serif; margin: 0 0 12px; text-wrap: balance; }
h2 { font: 700 1.3rem/1.3 Georgia, "Iowan Old Style", serif; margin: 36px 0 8px; }
ul { padding-left: 1.2em; }
li { margin: 4px 0; }
code { font-family: ui-monospace, Menlo, monospace; font-size: .9em; }
.lead { color: var(--muted); font-size: 1.1rem; }
.mail { font-size: 1.15rem; font-weight: 600; }
.todo { background: #fbefcf; color: #2a0a1e; padding: 1px 6px; border-radius: 4px; }
footer { margin-top: 56px; padding-top: 16px; border-top: 1px solid var(--line); color: var(--muted); font-size: .9rem; display: flex; gap: 16px; flex-wrap: wrap; }
"""


def page(lang, title, body, other):
    nav = {
        "de": '<a href="../support/">Support</a><a href="../datenschutz/">Datenschutz</a>',
        "en": '<a href="../support/en/">Support</a><a href="../privacy/">Privacy</a>',
    }[lang]
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)} – Auslese</title>
<link rel="stylesheet" href="{'../' * other[1]}style.css">
</head>
<body>
<main>
<header><a class="brand" href="{'../' * other[1]}">Auslese</a><nav>{nav}<a href="{other[0]}" hreflang="{'en' if lang == 'de' else 'de'}">{'English' if lang == 'de' else 'Deutsch'}</a></nav></header>
{body}
<footer><span>Auslese – RSS-Reader für iPhone und iPad</span></footer>
</main>
</body>
</html>
"""


def contact_line(lang):
    if EMAIL:
        return f'<p class="mail"><a href="mailto:{html.escape(EMAIL)}">{html.escape(EMAIL)}</a></p>'
    if ISSUES:
        label = "Frage oder Fehler melden (GitHub)" if lang == "de" else "Ask a question or report a bug (GitHub)"
        return f'<p class="mail"><a href="{html.escape(ISSUES)}">{label}</a></p>'
    return '<p class="mail"><span class="todo">' + ("E-Mail-Adresse eintragen" if lang == "de" else "enter email address") + "</span></p>"


SUPPORT = {
    "de": ("Support", """<h1>Hilfe zu Auslese</h1>
<p class="lead">Fragen, Fehler oder Wünsche? Schreib mir einfach – ich antworte so schnell ich kann.</p>
{contact}
<h2>Häufige Fragen</h2>
<h3>Wie füge ich eigene Quellen hinzu?</h3>
<p>Einstellungen → Quellen → „Quelle hinzufügen“. Gib eine Website oder direkt die Adresse des Feeds ein. Auslese findet den Feed selbst, auch für YouTube-Kanäle, Mastodon- und Bluesky-Profile oder Subreddits.</p>
<h3>Wie übertrage ich meine Abos aus einem anderen RSS-Reader?</h3>
<p>Exportiere dort eine OPML-Datei und importiere sie unter Einstellungen → Quellen → „Abonnements übertragen“. Dort kannst du deine Abos auch selbst als OPML exportieren.</p>
<h3>Warum sehe ich keine Zusammenfassungen („Kurz gesagt“)?</h3>
<p>Zusammenfassungen entstehen mit Apple Intelligence direkt auf dem Gerät. Dafür braucht es ein unterstütztes iPhone oder iPad, und Apple Intelligence muss in den Systemeinstellungen eingeschaltet sein. Sehr kurze Artikel und Bezahlartikel ohne Volltext werden nicht zusammengefasst.</p>
<h3>Wie bekomme ich meine Quellen auf ein neues Gerät?</h3>
<p>Schalte unter Einstellungen → iCloud „In iCloud sichern“ ein. Auf dem neuen Gerät bietet Auslese beim ersten Start an, das Backup wiederherzustellen.</p>
<h3>Werden meine Daten irgendwo gespeichert?</h3>
<p>Nein. Auslese hat keinen Server und kein Konto. Mehr dazu in der <a href="../datenschutz/">Datenschutzerklärung</a>.</p>"""),
    "en": ("Support", """<h1>Auslese Help</h1>
<p class="lead">Questions, bugs or ideas? Just get in touch – I’ll get back to you as soon as I can.</p>
{contact}
<h2>Frequently asked questions</h2>
<h3>How do I add my own sources?</h3>
<p>Settings → Sources → “Add Source”. Enter a website or the feed address itself. Auslese finds the feed on its own, even for YouTube channels, Mastodon and Bluesky profiles or subreddits.</p>
<h3>How do I move my subscriptions from another RSS reader?</h3>
<p>Export an OPML file there and import it under Settings → Sources → “Transfer Subscriptions”. You can also export your own subscriptions as OPML there.</p>
<h3>Why don’t I see summaries (“In Short”)?</h3>
<p>Summaries are created with Apple Intelligence right on your device. This requires a supported iPhone or iPad with Apple Intelligence turned on in Settings. Very short articles and paywalled articles without full text aren’t summarized.</p>
<h3>How do I get my sources onto a new device?</h3>
<p>Turn on “Back Up to iCloud” under Settings → iCloud. On the new device, Auslese offers to restore the backup the first time you open it.</p>
<h3>Is my data stored anywhere?</h3>
<p>No. Auslese has no server and no account. More in the <a href="../../privacy/">privacy policy</a>.</p>"""),
}


def write(path, text):
    full = os.path.join(SITE, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    open(full, "w").write(text)
    print(os.path.relpath(full))


write("style.css", STYLE)
de = fill(open(os.path.join(ROOT, "Datenschutz.md")).read(), "de")
en = fill(open(os.path.join(ROOT, "Privacy.md")).read(), "en")
write("datenschutz/index.html", page("de", "Datenschutz", markdown(de), ("../privacy/", 1)))
write("privacy/index.html", page("en", "Privacy", markdown(en), ("../datenschutz/", 1)))
title, body = SUPPORT["de"]
write("support/index.html", page("de", title, body.format(contact=contact_line("de")), ("en/", 1)))
title, body = SUPPORT["en"]
# Englische Support-Seite liegt eine Ebene tiefer (support/en/) – Links entsprechend anpassen.
en_page = page("en", title, body.format(contact=contact_line("en")), ("../", 2))
en_page = en_page.replace('href="../support/en/"', 'href="./"').replace('href="../privacy/"', 'href="../../privacy/"')
write("support/en/index.html", en_page)
write("index.html", f"""<!doctype html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Auslese – RSS-Reader für iPhone und iPad</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<main>
<header><span class="brand">Auslese</span><nav><a href="support/">Support</a><a href="datenschutz/">Datenschutz</a><a href="privacy/">Privacy</a></nav></header>
<h1>Dein Briefing. Nicht deine Inbox.</h1>
<p class="lead">Auslese ist ein kostenloser RSS-Reader für iPhone und iPad: jeden Tag ein ruhiges, begrenztes Briefing aus deinen Quellen – ohne Ungelesen-Zähler, ohne Konto, ohne Tracking.</p>
<p lang="en" class="lead">Auslese is a free RSS reader for iPhone and iPad: a calm, limited daily briefing from your sources – no unread counts, no account, no tracking.</p>
<footer><a href="support/">Support</a><a href="support/en/">Support (English)</a><a href="datenschutz/">Datenschutz</a><a href="privacy/">Privacy</a></footer>
</main>
</body>
</html>
""")
