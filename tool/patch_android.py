#!/usr/bin/env python3
"""Patch the Flutter-generated android/ project for ShamOrder.

Runs in CI right after `flutter create`. Idempotent. Fails loudly (exit 1) if an
expected pattern is missing, so a broken APK is never produced silently.

Does: permissions + manifest hardening, Google Maps key injection
(manifestPlaceholders MAPS_API_KEY <- env GOOGLE_MAPS_API_KEY), minSdk 23
(flutter_secure_storage), applicationId, and release signing from key.properties.
"""
import os
import re
import sys

APP_ID = "com.shamorder.app"
LABEL = "شام أوردر"
ROOT = sys.argv[1] if len(sys.argv) > 1 else "."


def fail(msg):
    print(f"PATCH ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def read(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def write(p, s):
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


# ---------------------------------------------------------------- manifest
def patch_manifest(path):
    s = read(path)
    if "ShamOrder-patched" in s:
        return
    perms = [
        "android.permission.INTERNET",
        "android.permission.ACCESS_NETWORK_STATE",
        "android.permission.ACCESS_FINE_LOCATION",
        "android.permission.ACCESS_COARSE_LOCATION",
        "android.permission.CAMERA",
    ]
    block = "    <!-- ShamOrder-patched -->\n"
    for p in perms:
        if p not in s:
            block += f'    <uses-permission android:name="{p}"/>\n'
    block += '    <uses-feature android:name="android.hardware.camera" android:required="false"/>\n'
    m = re.search(r"<application\b", s)
    if not m:
        fail("<application> not found in AndroidManifest.xml")
    s = s[: m.start()] + block + "    " + s[m.start():]

    # application attributes (operate on the full opening tag)
    def app_attrs(match):
        tag = match.group(0)
        for attr in ("label", "usesCleartextTraffic", "allowBackup"):
            tag = re.sub(r'\s+android:' + attr + r'="[^"]*"', "", tag)
        closing = ">"
        if tag.endswith("/>"):
            closing, tag = "/>", tag[:-2]
        else:
            tag = tag[:-1]
        return (tag.rstrip() + f'\n        android:label="{LABEL}"'
                '\n        android:usesCleartextTraffic="false"'
                '\n        android:allowBackup="false"' + closing)

    s, n = re.subn(r"<application\b[^>]*>", app_attrs, s, count=1)
    if n != 1:
        fail("could not patch <application> attributes")

    meta = ('    <meta-data android:name="com.google.android.geo.API_KEY"\n'
            '        android:value="${MAPS_API_KEY}"/>\n')
    if "com.google.android.geo.API_KEY" not in s:
        i = s.rfind("</application>")
        if i < 0:
            fail("</application> not found")
        s = s[:i] + meta + "    " + s[i:]
    write(path, s)


# ------------------------------------------------------------------ gradle
def patch_kts(path):
    s = read(path)
    if "ShamOrder-patched" in s:
        return
    if "import java.util.Properties" not in s:
        s = "import java.util.Properties\nimport java.io.FileInputStream\n\n" + s
    ks = (
        "// ShamOrder-patched\n"
        "val keystoreProperties = Properties()\n"
        'val keystorePropertiesFile = rootProject.file("key.properties")\n'
        "if (keystorePropertiesFile.exists()) {\n"
        "    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n"
        "}\n\n"
    )
    s, n = re.subn(r"(?m)^android\s*\{", lambda m: ks + "android {", s, count=1)
    if n != 1:
        fail("android { block not found in build.gradle.kts")

    s, n = re.subn(r'applicationId\s*=\s*"[^"]*"', f'applicationId = "{APP_ID}"', s, count=1)
    if n != 1:
        fail("applicationId not found")
    s, n = re.subn(r"minSdk\s*=\s*[^\n]+", "minSdk = 23", s, count=1)
    if n != 1:
        fail("minSdk not found")
    s = s.replace(
        f'applicationId = "{APP_ID}"',
        f'applicationId = "{APP_ID}"\n'
        '        manifestPlaceholders["MAPS_API_KEY"] = System.getenv("GOOGLE_MAPS_API_KEY") ?: ""',
        1,
    )
    signing = (
        "    signingConfigs {\n"
        '        create("release") {\n'
        "            if (keystorePropertiesFile.exists()) {\n"
        '                keyAlias = keystoreProperties["keyAlias"] as String\n'
        '                keyPassword = keystoreProperties["keyPassword"] as String\n'
        '                storeFile = file(keystoreProperties["storeFile"] as String)\n'
        '                storePassword = keystoreProperties["storePassword"] as String\n'
        "            }\n"
        "        }\n"
        "    }\n\n"
    )
    s, n = re.subn(r"(?m)^(\s*)buildTypes\s*\{", lambda m: signing + m.group(0), s, count=1)
    if n != 1:
        fail("buildTypes not found")
    s, n = re.subn(
        r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
        'signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") '
        'else signingConfigs.getByName("debug")',
        s,
        count=1,
    )
    if n != 1:
        fail("release signingConfig line not found")
    write(path, s)


def patch_groovy(path):
    s = read(path)
    if "ShamOrder-patched" in s:
        return
    ks = (
        "// ShamOrder-patched\n"
        "def keystoreProperties = new Properties()\n"
        "def keystorePropertiesFile = rootProject.file('key.properties')\n"
        "if (keystorePropertiesFile.exists()) {\n"
        "    keystoreProperties.load(new FileInputStream(keystorePropertiesFile))\n"
        "}\n\n"
    )
    s, n = re.subn(r"(?m)^android\s*\{", lambda m: ks + "android {", s, count=1)
    if n != 1:
        fail("android { block not found in build.gradle")
    s, n = re.subn(r'applicationId\s*=?\s*"[^"]*"', f'applicationId "{APP_ID}"', s, count=1)
    if n != 1:
        fail("applicationId not found")
    s, n = re.subn(r"minSdkVersion\s+[^\n]+", "minSdkVersion 23", s, count=1)
    if n != 1:
        fail("minSdkVersion not found")
    s = s.replace(
        f'applicationId "{APP_ID}"',
        f'applicationId "{APP_ID}"\n'
        '        manifestPlaceholders = [MAPS_API_KEY: System.getenv("GOOGLE_MAPS_API_KEY") ?: ""]',
        1,
    )
    signing = (
        "    signingConfigs {\n"
        "        release {\n"
        "            if (keystorePropertiesFile.exists()) {\n"
        "                keyAlias keystoreProperties['keyAlias']\n"
        "                keyPassword keystoreProperties['keyPassword']\n"
        "                storeFile file(keystoreProperties['storeFile'])\n"
        "                storePassword keystoreProperties['storePassword']\n"
        "            }\n"
        "        }\n"
        "    }\n\n"
    )
    s, n = re.subn(r"(?m)^(\s*)buildTypes\s*\{", lambda m: signing + m.group(0), s, count=1)
    if n != 1:
        fail("buildTypes not found")
    s, n = re.subn(
        r"signingConfig\s+signingConfigs\.debug",
        "signingConfig keystorePropertiesFile.exists() ? signingConfigs.release : signingConfigs.debug",
        s,
        count=1,
    )
    if n != 1:
        fail("release signingConfig line not found")
    write(path, s)


def main():
    app = os.path.join(ROOT, "android", "app")
    manifest = os.path.join(app, "src", "main", "AndroidManifest.xml")
    if not os.path.isfile(manifest):
        fail(f"{manifest} not found (run flutter create first)")
    patch_manifest(manifest)
    kts = os.path.join(app, "build.gradle.kts")
    groovy = os.path.join(app, "build.gradle")
    if os.path.isfile(kts):
        patch_kts(kts)
    elif os.path.isfile(groovy):
        patch_groovy(groovy)
    else:
        fail("no app build.gradle(.kts) found")
    print("Android project patched OK")


if __name__ == "__main__":
    main()
