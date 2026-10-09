#!/bin/zsh
# Veröffentlicht die Seiten aus AppStore/Website/site auf GitHub Pages (öffentliches Repo RainerZufall00/auslese).
# Aufruf im Repo-Wurzelverzeichnis: AppStore/Tools/publish-website.sh
#
# Das Website-Repo enthält nur die Seiten, keinen App-Code. Commits laufen unter der anonymen noreply-Adresse von GitHub,
# damit weder Name noch private E-Mail in der öffentlichen Historie stehen.
# Adressen: https://rainerzufall00.github.io/auslese/datenschutz/ · /privacy/ · /support/ · /support/en/

set -e
cd "$(dirname "$0")/../.."
OWNER=RainerZufall00
REPO=auslese
AUTHOR="RainerZufall00 <143890973+RainerZufall00@users.noreply.github.com>"

python3 AppStore/Tools/make-website.py >/dev/null

if ! gh repo view $OWNER/$REPO >/dev/null 2>&1; then
  gh repo create $OWNER/$REPO --public --description "Auslese – Support und Datenschutz für die iOS-App" \
    --homepage "https://rainerzufall00.github.io/auslese/" >/dev/null
  NEW=1
fi

WORK=$(mktemp -d)
trap 'rm -rf $WORK' EXIT
if [[ -n $NEW ]]; then
  git -C $WORK init -q -b main
  git -C $WORK remote add origin https://github.com/$OWNER/$REPO.git
else
  git clone -q https://github.com/$OWNER/$REPO.git $WORK
fi

rsync -a --delete --exclude .git AppStore/Website/site/ $WORK/
touch $WORK/.nojekyll

git -C $WORK add -A
if git -C $WORK diff --cached --quiet; then
  echo "Keine Änderungen."
else
  git -C $WORK -c user.name="${AUTHOR% <*}" -c user.email="${${AUTHOR#*<}%>}" commit -q \
    -m "Seiten aktualisiert" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
  git -C $WORK push -q -u origin main
  echo "Gepusht."
fi

if ! gh api repos/$OWNER/$REPO/pages >/dev/null 2>&1; then
  gh api -X POST repos/$OWNER/$REPO/pages -f "source[branch]=main" -f "source[path]=/" >/dev/null
  echo "GitHub Pages eingeschaltet."
fi
echo "https://rainerzufall00.github.io/auslese/"
