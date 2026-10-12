#!/bin/zsh
# Nimmt die Rohaufnahmen für den App Store im Simulator auf – mit festen Demo-Daten (siehe App/Debug/ScreenshotDemo.swift).
# Aufruf im Repo-Wurzelverzeichnis: AppStore/Tools/capture-screenshots.sh [iphone|ipad] – ohne Angabe beide Geräte.
# Danach: swift AppStore/Tools/compose-screenshots.swift AppStore/Screenshots/raw AppStore/Screenshots
#
# Nimmt jede Ansicht auf Deutsch und Englisch auf (raw/de, raw/en) – dafür wechselt auch die Systemsprache der
# Simulatoren, damit Statusleiste und Uhrzeitformat zur App passen.
# Legt eigene Simulatoren an („Auslese Shots iPhone/iPad“), damit laufende Simulatoren unberührt bleiben.
# Die Uhrzeit in der Statusleiste ist die aktuelle – so passt sie zu „Stand …“ im Briefing. Immer im 24-Stunden-
# Format: Der Simulator formatiert sie selbst nach Sprache („20:15“ → „8:15 PM“), „8:15“ wäre auf Englisch „AM“.
# Ein ISO-Zeitpunkt setzt auch das Datum – mit falschem Wochentag.
# iPad im Hochformat: Das Briefing ist dort ein Magazin über die volle Breite (2 Spalten), der Reader öffnet im Vollbild.

set -e
ONLY=$1
cd "$(dirname "$0")/../.."
RAW=$PWD/AppStore/Screenshots/raw
BUILD=.build/screenshots
BUNDLE=app.auslese.Auslese
mkdir -p $RAW

runtime=$(xcrun simctl list runtimes | grep -E '^iOS' | tail -1 | sed -E 's/.*\) - (.*)$/\1/')

device() { # Name, Gerätetyp
  local id=$(xcrun simctl list devices | grep "$1 (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
  [[ -z $id ]] && id=$(xcrun simctl create "$1" "$2" "$runtime")
  xcrun simctl boot $id 2>/dev/null || true
  xcrun simctl bootstatus $id >/dev/null
  echo $id
}

echo "Baue …"
xcodebuild -project Auslese.xcodeproj -scheme Auslese -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath $BUILD build -quiet
APP=$(find $BUILD/Build/Products/Debug-iphonesimulator -maxdepth 1 -name '*.app' | head -1)

DEVICES=()
[[ $ONLY != ipad ]] && IPHONE=$(device "Auslese Shots iPhone" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max) && DEVICES+=$IPHONE
[[ $ONLY != iphone ]] && IPAD=$(device "Auslese Shots iPad" "iPad Pro 13-inch (M5)") && DEVICES+=$IPAD
for id in $DEVICES; do xcrun simctl install $id $APP; done
sleep 5

language() { # Gerät, Sprache, Locale – braucht einen Neustart des Simulators
  xcrun simctl spawn $1 defaults write -g AppleLanguages -array $2
  xcrun simctl spawn $1 defaults write -g AppleLocale $3
  xcrun simctl shutdown $1 2>/dev/null || true
  xcrun simctl boot $1
  xcrun simctl bootstatus $1 >/dev/null
}

shot() { # Gerät, Dateiname, Design, Ansicht, hell/dunkel, Wartezeit – Sprache aus $LANG_CODE
  [[ -z $1 ]] && return # Gerät nicht gewählt
  xcrun simctl ui $1 appearance $5
  xcrun simctl terminate $1 $BUNDLE >/dev/null 2>&1 || true
  xcrun simctl status_bar $1 override --time "$(date +%H:%M)" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  xcrun simctl launch $1 $BUNDLE -screenshotDemo -demoDesign $3 -demoScreen $4 \
    -AppleLanguages "($LANG_CODE)" -AppleLocale $LOCALE >/dev/null
  sleep $6
  mkdir -p $RAW/$LANG_CODE
  rm -f $RAW/$LANG_CODE/$2.png
  xcrun simctl io $1 screenshot $RAW/$LANG_CODE/$2.png >/dev/null 2>&1
  echo $RAW/$LANG_CODE/$2.png
}

for LANG_CODE LOCALE in de de_DE en en_US; do
  for id in $DEVICES; do language $id $LANG_CODE $LOCALE; done
  sleep 5
  shot "$IPHONE" iphone-briefing-calm       calm  briefing     light 6
  shot "$IPHONE" iphone-reader              calm  reader       light 8
  shot "$IPHONE" iphone-foryou              calm  forYou       light 10
  shot "$IPHONE" iphone-briefing-vivid-dark vivid briefing     dark  6
  shot "$IPHONE" iphone-topics              calm  topics       light 6
  shot "$IPHONE" iphone-interests           calm  interests    light 5
  shot "$IPHONE" iphone-welcome             calm  welcome      light 5

  shot "$IPAD"   ipad-briefing-vivid        vivid briefing     light 7
  shot "$IPAD"   ipad-reader                calm  readerForYou light 9
  shot "$IPAD"   ipad-foryou                calm  forYou       light 10
  shot "$IPAD"   ipad-briefing-vivid-dark   vivid briefing     dark  7
  shot "$IPAD"   ipad-topics                calm  topics       light 7
  shot "$IPAD"   ipad-interests             calm  interests    light 5
done

for id in $DEVICES; do xcrun simctl status_bar $id clear; done
