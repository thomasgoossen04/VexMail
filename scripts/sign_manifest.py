#!/usr/bin/env python3
"""
Builds a Vex `update.manifest` JSON (stable.json) from packaged release archives,
and optionally signs it into a `signed.Envelope` using Ed25519 when
VEXMAIL_RELEASE_KEY (vxrelease JSON: {"key_id": "...", "secret_key": "<base64>"}) is set.
"""

import argparse
import base64
import hashlib
import json
import os
import sys
import time


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def sign_envelope(payload_bytes: bytes, key_json: str) -> str:
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

    kf = json.loads(key_json)
    key_id = kf["key_id"]
    raw = base64.b64decode(kf["secret_key"])
    # vxrelease / std.crypto.ed25519 stores a 64-byte secret (32-byte seed + 32-byte pubkey) or 32-byte seed.
    seed = raw[:32]
    priv = Ed25519PrivateKey.from_private_bytes(seed)
    sig = priv.sign(payload_bytes)
    envelope = {
        "payload": base64.b64encode(payload_bytes).decode("ascii"),
        "signatures": [
            {
                "key_id": key_id,
                "sig": base64.b64encode(sig).decode("ascii"),
            }
        ],
    }
    return json.dumps(envelope, separators=(",", ":")) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--product", required=True)
    ap.add_argument("--channel", default="stable")
    ap.add_argument("--version", required=True)
    ap.add_argument("--repo", required=True, help="owner/repo, e.g. thomasgoossen04/VexMail")
    ap.add_argument("--tag", required=True, help="GitHub release tag, e.g. v0.1.0")
    ap.add_argument("--expires-days", type=int, default=90)
    ap.add_argument("--asset", action="append", default=[], help="os:arch:format:filepath")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    assets = []
    for spec in args.asset:
        os_name, arch, fmt, filepath = spec.split(":", 3)
        if not os.path.isfile(filepath):
            print(f"[sign_manifest] Skipping missing asset: {filepath}", file=sys.stderr)
            continue
        filename = os.path.basename(filepath)
        assets.append({
            "os": os_name,
            "arch": arch,
            "url": f"https://github.com/{args.repo}/releases/download/{args.tag}/{filename}",
            "sha256": sha256_file(filepath),
            "size": os.path.getsize(filepath),
            "format": fmt,
        })

    if not assets:
        print("[sign_manifest] Error: no assets found to include in manifest", file=sys.stderr)
        return 1

    manifest = {
        "kind": "vex.update",
        "product": args.product,
        "channel": args.channel,
        "version": args.version,
        "not_after": int(time.time()) + args.expires_days * 86400,
        "notes_url": f"https://github.com/{args.repo}/releases/tag/{args.tag}",
        "assets": assets,
    }
    payload_bytes = json.dumps(manifest, separators=(",", ":")).encode("utf-8")

    key_json = os.environ.get("VEXMAIL_RELEASE_KEY", "").strip()
    if key_json:
        output_text = sign_envelope(payload_bytes, key_json)
        print(f"[sign_manifest] Wrote signed update manifest to {args.out} ({len(assets)} assets)")
    else:
        output_text = json.dumps(manifest, indent=2) + "\n"
        print(f"[sign_manifest] WARNING: VEXMAIL_RELEASE_KEY not set — wrote unsigned manifest to {args.out}")

    with open(args.out, "w", encoding="utf-8") as f:
        f.write(output_text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
