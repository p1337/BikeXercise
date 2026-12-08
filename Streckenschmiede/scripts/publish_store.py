#!/usr/bin/env python3
"""Render a verified release into a static, self-contained OTA store.

Full builds call publish_store only after Apple codesign verification.
A one-time repository migration may reuse an independently pinned SHA-256
of an already verified signed IPA; it never changes the IPA itself.
"""
import argparse
import hashlib
import html
import json
import plistlib
import re
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote, urljoin, urlsplit

def publish_store(output: Path, template: Path, base_url: str, *, version: str,
                  build: str, bundle_id: str, expected_sha256: str) -> None:
    base = urlsplit(base_url)
    if base.scheme != "https" or not base.hostname or base.username or base.password or base.query or base.fragment or not base_url.endswith("/"):
        raise ValueError("Invalid public Pages URL")
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,3}", version) or not re.fullmatch(r"[0-9]+", build):
        raise ValueError("Invalid signed release version")
    if not re.fullmatch(r"[A-Za-z0-9.-]+", bundle_id):
        raise ValueError("Invalid bundle identifier")
    if not re.fullmatch(r"[0-9a-f]{64}", expected_sha256):
        raise ValueError("Invalid verified IPA digest")
    ipa_name = f"BikeXercise-{version}-{build}.ipa"
    ipa = output / ipa_name
    digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
    if digest != expected_sha256:
        raise ValueError("Signed IPA digest differs from verified release")
    with zipfile.ZipFile(ipa) as archive:
        apps = [name for name in archive.namelist()
                if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        if len(apps) != 1:
            raise ValueError("Expected one signed iPhone app")
        info_path = apps[0]
        info = plistlib.loads(archive.read(info_path))
        if (info.get("CFBundleIdentifier"), str(info.get("CFBundleShortVersionString")),
            str(info.get("CFBundleVersion"))) != (bundle_id, version, build):
            raise ValueError("IPA metadata differs from verified release")
        app_path = info_path.rsplit("/", 1)[0]
        for name in ("_CodeSignature/CodeResources", "embedded.mobileprovision"):
            if f"{app_path}/{name}" not in archive.namelist():
                raise ValueError("Missing embedded signature material")

    manifest = {"items": [{
        "assets": [{"kind": "software-package", "url": urljoin(base_url, ipa_name)}],
        "metadata": {"bundle-identifier": bundle_id, "bundle-version": version,
                     "kind": "software", "title": "BikeXercise"}
    }]}
    # Unique manifest per build avoids stale install metadata in iOS caches.
    manifest_name = f"manifest-{build}.plist"
    for name in (manifest_name, "manifest.plist"):
        (output / name).write_bytes(plistlib.dumps(manifest))
    release = {"ready": True, "version": version, "build": build,
               "bundleId": bundle_id, "manifest": manifest_name, "ipa": ipa_name,
               "sha256": digest, "publishedAt": datetime.now(timezone.utc).isoformat()}
    (output / "release.json").write_text(json.dumps(release, indent=2) + "\n", encoding="utf-8")
    install_url = "itms-services://?action=download-manifest&url=" + quote(urljoin(base_url, manifest_name), safe="")
    source = template.read_text(encoding="utf-8")
    substitutions = {
        "@@INSTALL_ATTRIBUTES@@": 'href="' + html.escape(install_url, quote=True) + '"',
        "@@INSTALL_LABEL@@": "Installieren / Aktualisieren",
        "@@VERSION_LABEL@@": "Version " + html.escape(version) + " · Build " + html.escape(build),
        "@@DIRECT_DOWNLOAD@@": '<a class="direct-download" download href="' + html.escape(ipa_name, quote=True) + '">IPA herunterladen</a>',
    }
    for key, value in substitutions.items():
        if source.count(key) != 1:
            raise ValueError("Invalid store template: " + key)
        source = source.replace(key, value)
    source = source.replace("@@BUILD_VERSION@@", html.escape(version))
    preview = ""
    if (output / "ui-outdoor.png").is_file():
        preview = ('<section><h2>Vorschau</h2><div class="preview-scroll"><figure>'
                   '<img src="ui-outdoor.png" alt="BikeXercise Outdoor-Fahransicht">'
                   '<figcaption>Outdoor · iPhone-Simulator</figcaption></figure></div></section>')
    source = source.replace("@@PREVIEW_SECTION@@", preview)
    if "@@" in source or "aria-disabled=\"true\"" in source:
        raise ValueError("Unresolved or disabled installation link")
    if source.count("<script>") != 1 or source.count("</script>") != 1 or "Date.now() + 30000" not in source:
        raise ValueError("Missing or unexpected OTA activity script")
    (output / "index.html").write_text(source, encoding="utf-8")
    if not (output / "app-icon.png").is_file():
        raise ValueError("Missing app icon")
    print("Verified IPA SHA-256: " + digest)
    print("Store: " + base_url)
    print("Manifest: " + urljoin(base_url, manifest_name))
    print("IPA: " + urljoin(base_url, ipa_name))

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--template", type=Path, required=True)
    parser.add_argument("--base-url", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--expected-sha256", required=True)
    args = parser.parse_args()
    publish_store(args.out, args.template, args.base_url, version=args.version,
                  build=args.build, bundle_id=args.bundle_id, expected_sha256=args.expected_sha256)
