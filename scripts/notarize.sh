#!/usr/bin/env bash
# Has Apple notarize Moire.app or a Moire DMG, then staples Apple's ticket to it, so Gatekeeper
# opens it without asking, also offline.
#
#   scripts/notarize.sh PATH
#
#   PATH            build/Moire.app, or a DMG that is already signed with the Developer ID
#   APPLE_ID        the Apple Account that submits
#   APPLE_PASSWORD  an app-specific password of that account
#   APPLE_TEAM_ID   the team whose Developer ID signed PATH
#
# Stops with an error when Apple does not accept it, and prints Apple's log of what was wrong.
set -euo pipefail

if [ "$#" -ne 1 ]; then
    echo "usage: $0 PATH" >&2
    exit 2
fi
target="$1"
for name in APPLE_ID APPLE_PASSWORD APPLE_TEAM_ID; do
    [ -n "${!name:-}" ] || { echo "notarize: $name is not set" >&2; exit 1; }
done
[ -e "$target" ] || { echo "notarize: $target does not exist" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The notary service takes a zip, a DMG or a package; an app goes in as a zip.
case "$target" in
    *.app)
        upload="$work/$(basename "$target" .app).zip"
        ditto -c -k --sequesterRsrc --keepParent "$target" "$upload"
        ;;
    *) upload="$target" ;;
esac

credentials=(--apple-id "$APPLE_ID" --password "$APPLE_PASSWORD" --team-id "$APPLE_TEAM_ID")
result="$work/result.json"
xcrun notarytool submit "$upload" "${credentials[@]}" --wait --output-format json > "$result"
id="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("id", ""))' "$result")"
status="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("status", ""))' "$result")"
echo "Notarization $id of $(basename "$target"): $status"
if [ "$status" != "Accepted" ]; then
    [ -n "$id" ] && xcrun notarytool log "$id" "${credentials[@]}" >&2 || true
    echo "notarize: Apple did not accept $(basename "$target")" >&2
    exit 1
fi

xcrun stapler staple "$target"
xcrun stapler validate "$target"
case "$target" in
    *.app) spctl --assess --type execute --verbose=2 "$target" ;;
    *) spctl --assess --type open --context context:primary-signature --verbose=2 "$target" ;;
esac
