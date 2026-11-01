#!/bin/zsh
# Nimmt die Rohaufnahmen fürs iPhone Duo auf, je Display ein Lauf – mit denselben Demo-Daten wie capture-screenshots.sh.
# Aufruf im Repo-Wurzelverzeichnis: AppStore/Tools/capture-duo-screenshots.sh aussen|innen <Simulator-UDID> [Motive]
# Motive schränken den Lauf ein, z. B. "foryou welcome". Zugeklappt nötig: Der Simulator öffnet sich nach gut einer Minute
# von selbst wieder, sieben Motive in zwei Sprachen schafft er deshalb nicht immer am Stück.
# Danach: swift AppStore/Tools/compose-screenshots.swift AppStore/Screenshots/raw AppStore/Screenshots duo
#
# Das Duo braucht einen laufenden Simulator mit der eigenen Runtime (iOS-27-2-iPhone19-4, die normale schließt es aus).
# Falten lässt sich nicht per Skript steuern: Vorher im Device Hub zu- bzw. aufklappen, sonst bleibt das Bild schwarz.
# Die Sprache gilt nur für die App: Ein Neustart des Simulators würde das Falten zurücksetzen.

set -e
KIND=$1
UDID=$2
ONLY_SHOTS=(${=3})
[[ $KIND == (aussen|innen) && -n $UDID ]] || { echo "Aufruf: $0 aussen|innen <Simulator-UDID>"; exit 1 }
cd "$(dirname "$0")/../.."
RAW=$PWD/AppStore/Screenshots/raw
BUILD=.build/screenshots
BUNDLE=app.auslese.Auslese
if [[ $KIND == aussen ]]; then SCREEN=primary PREFIX=duo-outer WIDTH=1398
else SCREEN=primary-1 PREFIX=duo-inner WIDTH=2007; fi

echo "Baue …"
xcodebuild -project Auslese.xcodeproj -scheme Auslese -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath $BUILD build -quiet
xcrun simctl install $UDID "$(find $BUILD/Build/Products/Debug-iphonesimulator -maxdepth 1 -name '*.app' | head -1)"

shot() { # Dateiname, Design, Ansicht, hell/dunkel, Wartezeit – Sprache aus $LANG_CODE
  [[ -z $ONLY_SHOTS || ${ONLY_SHOTS[(ie)$1]} -le ${#ONLY_SHOTS} ]] || return 0
  xcrun simctl ui $UDID appearance $4
  xcrun simctl terminate $UDID $BUNDLE >/dev/null 2>&1 || true
  xcrun simctl launch $UDID $BUNDLE -screenshotDemo -demoDesign $2 -demoScreen $3 \
    -AppleLanguages "($LANG_CODE)" -AppleLocale $LOCALE >/dev/null
  sleep $5
  mkdir -p $RAW/$LANG_CODE
  rm -f $RAW/$LANG_CODE/$PREFIX-$1.png
  xcrun simctl io $UDID screenshot --display=$SCREEN $RAW/$LANG_CODE/$PREFIX-$1.png >/dev/null 2>&1
  # Falsch gehalten oder gefaltet: quer oder schwarz – dann lieber gleich abbrechen als schwarze Bilder sammeln.
  local width=$(sips -g pixelWidth $RAW/$LANG_CODE/$PREFIX-$1.png | tail -1 | awk '{print $2}')
  local bytes=$(stat -f %z $RAW/$LANG_CODE/$PREFIX-$1.png)
  if [[ $width != $WIDTH || $bytes -lt 100000 ]]; then
    echo "Abbruch: $PREFIX-$1 ist $width px breit und $bytes Bytes groß. Duo im Device Hub falten und hochkant halten."
    exit 1
  fi
  echo $RAW/$LANG_CODE/$PREFIX-$1.png
}

# Nur die Uhrzeit: Weitere Angaben lehnt der Duo-Simulator mit einer irreführenden Meldung zum Datum ab.
xcrun simctl status_bar $UDID override --time "$(date +%H:%M)"

for LANG_CODE LOCALE in de de_DE en en_US; do
  if [[ $KIND == aussen ]]; then
    shot briefing-calm       calm  briefing     light 6
    shot reader              calm  reader       light 8
    shot foryou              calm  forYou       light 10
    shot briefing-vivid-dark vivid briefing     dark  6
    shot topics              calm  topics       light 6
    shot interests           calm  interests    light 5
    shot welcome             calm  welcome      light 5
  else
    shot briefing-vivid      vivid briefing     light 7
    shot reader              calm  readerForYou light 9
    shot foryou              calm  forYou       light 10
    shot briefing-vivid-dark vivid briefing     dark  7
    shot topics              calm  topics       light 7
    shot interests           calm  interests    light 5
  fi
done

xcrun simctl status_bar $UDID clear
