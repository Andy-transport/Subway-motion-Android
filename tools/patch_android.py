#!/usr/bin/env python3
"""Patch the flutter-create generated Android project (CI scaffold step).

- applicationId / namespace -> com.andytransport.metro (matches the iOS
  bundle id; Android and iOS namespaces are independent)
- app label -> "Subway tools"
- versionName -> "1.0.5beta" (the user's Android version string, set
  2026-11-22; pubspec keeps the semver core 1.0.0+1, the template's
  flutter.versionName assignment is replaced below)
- AGP is deliberately NOT pinned here: it comes from the
  `flutter create` template of the Flutter version pinned in the
  workflow (3.50.1 -> AGP 9.3.1, Gradle 9.5.0, Kotlin 2.4.20;
  Java 17, already set in the workflow). History: an 8.9.3 AGP
  pin was once rejected because the newest Flutter requires
  AGP >= 9.1.1, and flutter_inappwebview_android 1.1.3 called
  getDefaultProguardFile('proguard-android.txt'), which AGP 9
  removed - so the workflow was pinned to Flutter 3.35.7 whose
  template AGP 8.7.x still had that API. That plugin was removed
  2026-11-22, so the pin is no longer needed.
- <queries> for the store schemes (mimarket / oppomarket / vivomarket /
  market), so Android 11+ package visibility lets the shell open the
  phone's app store for the transit-app jump.
- add location permissions (the web core's nearby-stations feature uses
  HTML5 geolocation; the prompt itself is handled in lib/main.dart)
Fails loudly if an expected pattern is missing.
"""
import pathlib
import re

root = pathlib.Path("android")

gradle = root / "app" / "build.gradle.kts"
if not gradle.exists():
    gradle = root / "app" / "build.gradle"
text = gradle.read_text(encoding="utf-8")
new, n1 = re.subn(r'namespace\s*=\s*"[^"]+"', 'namespace = "com.andytransport.metro"', text)
if n1 == 0:
    new, n1 = re.subn(r"namespace\s+'[^']+'", "namespace 'com.andytransport.metro'", text)
assert n1 == 1, "namespace pattern not found in app gradle file"
new, n2 = re.subn(r'applicationId\s*=\s*"[^"]+"', 'applicationId = "com.andytransport.metro"', new)
if n2 == 0:
    new, n2 = re.subn(r"applicationId\s+'[^']+'", "applicationId 'com.andytransport.metro'", new)
assert n2 == 1, "applicationId pattern not found in app gradle file"
# versionName: pin to the Android version string (kept in step with
# ANDROID_VERSION in strip_apple_features.py, which sets the in-app
# displayed version). The Flutter template assigns
# versionName = flutter.versionName (pubspec's "1.0.0"), so replace
# that assignment; the old insert-after-applicationId approach never
# fired because the template already contains the word versionName.
# Fall back to inserting when no versionName line exists at all.
new, nvn = re.subn(
    r"versionName\s*=\s*flutter\.versionName", 'versionName = "1.0.5beta"', new
)
if nvn == 0:
    new, nvn = re.subn(
        r"versionName\s+flutter\.versionName", 'versionName "1.0.5beta"', new
    )
if nvn == 0 and "versionName" not in new:
    new = new.replace(
        'applicationId = "com.andytransport.metro"',
        'applicationId = "com.andytransport.metro"\n        versionName = "1.0.5beta"',
        1,
    )
gradle.write_text(new, encoding="utf-8")

# Release lint gate off (2026-12-02, build #40): AGP 9.3's lint
# (lintVitalAnalyzeRelease) crashes on JDK 17 with
# NoSuchMethodError List.removeLast() (a Java 21 API) while
# analysing webview_flutter_android's generated Kotlin. The
# workflow now uses JDK 21, but the release lint gate adds no
# value for this sideloaded app, so disable it outright rather
# than let a lint-toolchain bug block the build again.
new = new.replace(
    'namespace = "com.andytransport.metro"',
    'namespace = "com.andytransport.metro"\n\n    lint {\n        checkReleaseBuilds = false\n    }',
    1,
)
gradle.write_text(new, encoding="utf-8")

# Release build type: disable R8 minify/shrink, and sign with the
# STABLE release key when CI provides one.
# - R8 ran on the scaffolded project and, combined with the
#   MainActivity package mismatch below, stripped the launcher
#   activity and most of the Flutter embedding out of the APK
#   (builds #3-#6: installs fine, crashes instantly, no UI). Even
#   with the package fixed, this sideloaded app gains nothing from
#   shrinking.
# - Signing: the template signs release with the debug key, which
#   every ephemeral CI runner generates FRESH - so every build had a
#   different signature and Android refused to install builds over
#   each other (INSTALL_FAILED_UPDATE_INCOMPATIBLE, error -7, hit by
#   the user on build #29). CI now decodes one fixed keystore from a
#   repo secret and passes ANDROID_KEYSTORE_FILE /
#   ANDROID_KEYSTORE_PASSWORD / ANDROID_KEY_ALIAS as env vars; when
#   present, release uses the "releaseStable" config below, otherwise
#   it falls back to the debug key (local scaffolds).
if gradle.suffix == ".kts":
    pat = 'signingConfig = signingConfigs.getByName("debug")'
    assert pat in new, "release signingConfig line not found in gradle template"
    if "isMinifyEnabled" not in new:
        new = new.replace(
            pat,
            pat + "\n            isMinifyEnabled = false\n            isShrinkResources = false",
            1,
        )
        print("patch_android: release minify/shrink disabled")
    if "releaseStable" not in new:
        block = (
            "    signingConfigs {\n"
            '        create("releaseStable") {\n'
            '            val ksFile = System.getenv("ANDROID_KEYSTORE_FILE")\n'
            "            if (ksFile != null) {\n"
            "                storeFile = file(ksFile)\n"
            '                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")\n'
            '                keyAlias = System.getenv("ANDROID_KEY_ALIAS")\n'
            '                keyPassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")\n'
            "            }\n"
            "        }\n"
            "    }\n"
        )
        anchor = "    buildTypes {"
        assert anchor in new, "buildTypes anchor not found in gradle template"
        new = new.replace(anchor, block + anchor, 1)
    new = new.replace(
        pat,
        'signingConfig = if (System.getenv("ANDROID_KEYSTORE_FILE") != null) '
        'signingConfigs.getByName("releaseStable") else signingConfigs.getByName("debug")',
        1,
    )
    gradle.write_text(new, encoding="utf-8")
    print("patch_android: stable release signing wired (env keystore, debug fallback)")

manifest = root / "app" / "src" / "main" / "AndroidManifest.xml"
mtext = manifest.read_text(encoding="utf-8")
queries = (
    "    <queries>\n"
    '        <intent><action android:name="android.intent.action.VIEW"/>\n'
    '        <data android:scheme="mimarket"/></intent>\n'
    '        <intent><action android:name="android.intent.action.VIEW"/>\n'
    '        <data android:scheme="oppomarket"/></intent>\n'
    '        <intent><action android:name="android.intent.action.VIEW"/>\n'
    '        <data android:scheme="vivomarket"/></intent>\n'
    '        <intent><action android:name="android.intent.action.VIEW"/>\n'
    '        <data android:scheme="market"/></intent>\n'
    "    </queries>\n"
)
if "mimarket" not in mtext:
    # The flutter scaffold already ships a <queries> block (PROCESS_TEXT),
    # so guard on the scheme itself; a second <queries> element is legal
    # and the manifest merger unions them.
    mtext = mtext.replace("<application", queries + "    <application", 1)
mtext, n3 = re.subn(r'android:label="[^"]*"', 'android:label="城轨通"', mtext)
assert n3 == 1, "android:label pattern not found in manifest"
perms = (
    '    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>\n'
    '    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>\n'
)
if "ACCESS_FINE_LOCATION" not in mtext:
    mtext = mtext.replace("<application", perms + "    <application", 1)
# INTERNET: the flutter scaffold's release manifest does NOT declare
# it (only the debug/profile manifests do), and nothing in the app
# fetched remote content until the station-structure images went
# on-demand (CDN fetch from the WebView). Without it every structure
# download failed on device with the page's generic load-failed
# message (user report on build #29, Shenzhen Luohu). Add it always.
if "android.permission.INTERNET" not in mtext:
    mtext = mtext.replace(
        "<application",
        '    <uses-permission android:name="android.permission.INTERNET"/>\n'
        "    <application",
        1,
    )
    print("patch_android: INTERNET permission added")
# Renderer: Impeller (Flutter's new renderer) is left at the Flutter
# default, i.e. ENABLED, at the user's explicit request (2026-11-22)
# for the load-reduction round. An EnableImpeller=false meta-data
# used to be injected here, but that was an untested leftover from
# the flutter_inappwebview era - the builds that "tested" it never
# launched at all (missing MainActivity), and webview_flutter was
# only ever verified with it off by inheritance, not by need. If the
# WebView shows a black/white screen on device with Impeller on,
# re-add the meta-data here to fall back to Skia.
manifest.write_text(mtext, encoding="utf-8")
print("patch_android: applicationId, label and permissions set")

# --- MainActivity package fix (THE launch-crash root cause) ---
# flutter create --org com.andytransport generates MainActivity.kt under
# package com.andytransport.subway_tools, but namespace/applicationId were
# rewritten to com.andytransport.metro above, so the merged manifest's
# ".MainActivity" expands to com.andytransport.metro.MainActivity - a class
# that does not exist. R8 then treats the real MainActivity (and the
# embedding it alone references) as dead code and strips it: the shipped
# APKs contained NO MainActivity and NO FlutterActivity at all, so Android
# died with ClassNotFound the instant the launcher was tapped.
kt_root = root / "app" / "src" / "main" / "kotlin"
found = list(kt_root.rglob("MainActivity.kt"))
assert len(found) == 1, f"expected exactly 1 MainActivity.kt, found {found}"
src = found[0]
ktext = src.read_text(encoding="utf-8")
ktext, n_pkg = re.subn(
    r"^package\s+\S+", "package com.andytransport.metro", ktext, count=1, flags=re.M
)
assert n_pkg == 1, "MainActivity package line not rewritten"
dest_dir = kt_root / "com" / "andytransport" / "metro"
dest_dir.mkdir(parents=True, exist_ok=True)
dest = dest_dir / "MainActivity.kt"
dest.write_text(ktext, encoding="utf-8")
if dest.resolve() != src.resolve():
    src.unlink()
print("patch_android: MainActivity moved to com.andytransport.metro")
