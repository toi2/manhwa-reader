#!/bin/bash
# Installs an older version on a simulated iPhone, then the current one over it,
# and checks that the library database survives. Usage: test_upgrade.sh <old commit> <simulator id>
set -euo pipefail
OLD=$1; SIM=$2; APP=com.toi2.manhwareader; HERE=$PWD

build() { # folder to build, folder for the result
  (cd "$1" && xcodegen generate -q && xcodebuild build -project ManhwaReader.xcodeproj -scheme ManhwaReader \
    -destination "id=$SIM" -derivedDataPath "$2" CODE_SIGNING_ALLOWED=NO > "$2.log" 2>&1) || { grep "error:" "$2.log" | sort -u; exit 1; }
}
running() { xcrun simctl spawn "$SIM" launchctl list | grep -q "$APP"; }
start() {
  xcrun simctl install "$SIM" "$1/Build/Products/Debug-iphonesimulator/ManhwaReader.app"
  xcrun simctl launch "$SIM" "$APP"
  sleep 15
  running || { echo "error: the app stopped after starting"; exit 1; }
}

git fetch -q --depth 1 origin "$OLD"
git worktree add -f "$RUNNER_TEMP/old" "$OLD"
xcrun simctl bootstatus "$SIM" -b > /dev/null
xcrun simctl uninstall "$SIM" "$APP" || true

build "$RUNNER_TEMP/old" "$RUNNER_TEMP/build-old"
start "$RUNNER_TEMP/build-old"
xcrun simctl terminate "$SIM" "$APP"
DB="$(xcrun simctl get_app_container "$SIM" "$APP" data)/Library/Application Support/default.store"
# One series with a half-read chapter, as an older version would have saved it.
sqlite3 "$DB" ".schema ZCHAPTER" ".schema ZMANGA"
sqlite3 "$DB" "INSERT INTO ZCHAPTER (Z_PK,Z_ENT,Z_OPT,ZKEY,ZREMOTEID,ZNAME,ZNUMBER,ZSCANLATOR,ZDATEFETCHED,ZSOURCEORDER,ZREAD,ZBOOKMARKED,ZLASTPAGE,ZPAGECOUNT,ZDOWNLOADED,ZISUPDATE)
  SELECT 1,Z_ENT,1,'a|b|c','c','Chapter 1',1,'',0,0,0,1,7,20,0,0 FROM Z_PRIMARYKEY WHERE Z_NAME='Chapter'; UPDATE Z_PRIMARYKEY SET Z_MAX=1 WHERE Z_NAME='Chapter';"

build "$HERE" "$RUNNER_TEMP/build-new"
start "$RUNNER_TEMP/build-new"
xcrun simctl terminate "$SIM" "$APP"
DB="$(xcrun simctl get_app_container "$SIM" "$APP" data)/Library/Application Support/default.store"
FOUND=$(sqlite3 "$DB" "SELECT ZNAME,ZBOOKMARKED,ZLASTPAGE,ZLASTFRACTION FROM ZCHAPTER WHERE ZKEY='a|b|c'")
echo "After the update: $FOUND"
[[ "$FOUND" == "Chapter 1|1|7|0"* ]] || { echo "error: the saved chapter was lost"; exit 1; }
echo "Upgrade test passed"
