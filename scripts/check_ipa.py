"""Stops a broken or leaking IPA: check_ipa.py <ipa>. Reads ADDON_CLIENT_SECRET from the environment, never prints it."""
import os
import pathlib
import plistlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
GROUPS = "com.apple.security.application-groups"
BUNDLES = {
    "Payload/LastWave.app": "in.clashprojects.lastwave",
    "Payload/LastWave.app/PlugIns/LastWaveWidgets.appex": "in.clashprojects.lastwave.widgets",
}


def files_with(secret, folder):
    """Files that hold the secret as plain UTF-8 or UTF-16 text."""
    forms = [secret.encode(), secret.encode("utf-16-le")]
    return [
        path.relative_to(folder).as_posix() for path in sorted(folder.rglob("*"))
        if path.is_file() and any(form in path.read_bytes() for form in forms)
    ]


def main(ipa):
    problems = []

    def expect(what, got, wanted):
        print(f"{what}: {got}")
        if got != wanted:
            problems.append(f"{what} is {got}, expected {wanted}")

    version = re.search(r'MARKETING_VERSION: "(.+?)"', (ROOT / "project.yml").read_text())[1]
    with tempfile.TemporaryDirectory() as temporary:
        folder = pathlib.Path(temporary)
        subprocess.run(["unzip", "-q", ipa, "-d", folder], check=True)
        for path, bundle_id in BUNDLES.items():
            bundle = folder / path
            info = plistlib.loads((bundle / "Info.plist").read_bytes())
            expect(f"{bundle.name} bundle ID", info["CFBundleIdentifier"], bundle_id)
            expect(f"{bundle.name} version", info["CFBundleShortVersionString"], version)
            expect(f"{bundle.name} platform", info["CFBundleSupportedPlatforms"], ["iPhoneOS"])
            binary = bundle / info["CFBundleExecutable"]
            expect(f"{bundle.name} architecture", subprocess.check_output(["lipo", "-archs", binary], text=True).split(), ["arm64"])
            subprocess.run(["codesign", "--verify", "--strict", bundle], check=True)
            signed = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", bundle])
            expect(f"{bundle.name} App Groups", plistlib.loads(signed).get(GROUPS) if signed else None, ["group.in.clashprojects.lastwave"])
        app_info = plistlib.loads((folder / "Payload/LastWave.app/Info.plist").read_bytes())
        alternates = app_info.get("CFBundleIcons", {}).get("CFBundleAlternateIcons", {})
        expect("Alternate icons in Info.plist", sorted(alternates), ["AppIconBlack", "AppIconBlue", "AppIconGreen", "AppIconOrange", "AppIconPink", "AppIconPurple", "AppIconRed", "AppIconTeal", "AppIconWhite"])
        # As embed_secrets.py cleans it.
        secret = os.environ.get("ADDON_CLIENT_SECRET", "").strip().translate(str.maketrans("", "", '\r\n"\\'))
        if secret:
            expect("Files with the plain addon secret", files_with(secret, folder), [])
        else:
            print("::warning::ADDON_CLIENT_SECRET is not set, so the IPA was not searched for it.")
    for problem in problems:
        print(f"::error title=IPA check::{problem}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
