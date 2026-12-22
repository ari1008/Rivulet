#!/usr/bin/env python3
"""Sign Rivulet with your own Apple Developer team: your team, app ids, iCloud container and app group.

    python3 Scripts/own-team.py --team ABCDE12345 --bundle-id com.example.rivulet
    git restore Rivulet.xcodeproj "*.entitlements"   # and the other files it lists, to go back

The ids in the project belong to Rivulet's own team, and Apple lets nobody else register them.
Touches files only: Xcode registers the ids with Apple when it first signs a build with
"Automatically manage signing". Run it again after switching branches. Don't commit the result.

All your devices must be signed with the same ids, or they won't share one iCloud.
Needs a paid account: a free one has no iCloud, and the app then hides iCloud Sync.
Leave --team out for a build that is not signed here (.github/workflows/build-ipa.yml).
"""
import argparse
import pathlib
import re
import subprocess

APP_ID = "com.gstudios.rivulet"
CONTAINER = "iCloud.com.gstudios.rivulet.sync"
GROUP = "group.com.bain.Rivulet"
TEAM = "ZHB786H6YN"

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("--team", default=TEAM, help="the 10 characters shown in Xcode > Settings > Accounts")
parser.add_argument("--bundle-id", required=True, help="an id of your own, such as com.example.rivulet")
args = parser.parse_args()
if not re.fullmatch(r"[A-Z0-9]{10}", args.team):
    parser.error("a team id is 10 capital letters and digits")
if not re.fullmatch(r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+", args.bundle_id) or args.bundle_id.startswith("com.gstudios."):
    parser.error("a bundle id looks like com.example.rivulet, and must be your own")

root = pathlib.Path(__file__).resolve().parent.parent
tracked = subprocess.run(["git", "ls-files"], cwd=root, capture_output=True, text=True, check=True).stdout.splitlines()
changed = []


def rewrite(name, edit):
    path = root / name
    old = path.read_text()
    new = edit(old)
    if new != old:
        path.write_text(new)
        changed.append(name)


def project(text):
    text = text.replace(f"DEVELOPMENT_TEAM = {TEAM};", f"DEVELOPMENT_TEAM = {args.team};")
    return text.replace(f"PRODUCT_BUNDLE_IDENTIFIER = {APP_ID}", f"PRODUCT_BUNDLE_IDENTIFIER = {args.bundle_id}")


def shared_ids(text):
    text = text.replace(CONTAINER, f"iCloud.{args.bundle_id}").replace(GROUP, f"group.{args.bundle_id}")
    # iOS refuses a continued background task (downloads, recordings) whose name doesn't start with the app's id.
    return re.sub(re.escape(APP_ID) + r"(\.[a-z]+\.activity)", args.bundle_id + r"\1", text)


def without_carplay(text):
    # Apple grants CarPlay video per team, on request.
    return re.sub(r"\t<!-- CarPlay video[^\n]*\n\t<key>com\.apple\.developer\.carplay-video</key>\n\t<true/>\n", "", text)


rewrite("Rivulet.xcodeproj/project.pbxproj", project)
for name in tracked:
    if name.endswith((".swift", ".plist", ".entitlements")) and "Tests/" not in name:
        rewrite(name, shared_ids)
rewrite("RivuletiOS/RivuletiOS.entitlements", without_carplay)

print("\n".join(changed) if changed else "Nothing to change: these ids are already yours.")
