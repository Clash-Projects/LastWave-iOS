"""Writes LastWave/Generated/Secrets.swift from ADDON_CLIENT_SECRET, masked so it is not a plain string in the binary."""
import os
import pathlib
import secrets

value = os.environ.get("ADDON_CLIENT_SECRET", "").encode()
if not value:
    print("::warning::ADDON_CLIENT_SECRET is not set; signed addons will refuse this build.")
    raise SystemExit(0)

mask = secrets.token_bytes(len(value))
masked = bytes(a ^ b for a, b in zip(value, mask))
out = pathlib.Path(__file__).resolve().parent.parent / "LastWave/Generated/Secrets.swift"
out.write_text(
    "enum Secrets {\n"
    f"    private static let a: [UInt8] = {list(masked)}\n"
    f"    private static let b: [UInt8] = {list(mask)}\n"
    "    static let addonClientSecret: String? = String(decoding: zip(a, b).map { $0 ^ $1 }, as: UTF8.self)\n"
    "}\n"
)
print("Embedded the addon signing secret.")
