#!/usr/bin/env python3
"""Strip Apple-only features from the built offline page (Android build).

Changes, applied to the generated index.html only (the Subway-motion
source repo is never modified):
  1. Remove the "Siri 快捷指令" settings row (its icon is the Apple
     Intelligence icon, so this also removes the Apple Intelligence
     entry) and the Siri Shortcuts sub-page it opens. Both are dead ends
     on Android: tapping a shortcut posts to an iOS-only message handler
     that does not exist here. Removal uses a balanced-tag scan so nested
     <div>s inside the sub-page are handled. Also removed (2026-12-13,
     user: 快捷指令去掉，安卓不对齐): the "末班车通知" settings row
     (@click="requestNotif" -> webkit notifAuth handler, which Android
     does not implement, so the row was a dead entry), the dead
     requestNotif()/addShortcut() methods, the siri.* / more.siri
     language keys, the showSiriSub flag and every dead reference to
     it, the siriShortcuts data array, and the .siri-* CSS rules.
     No Android shortcut equivalent is added. Assertions below fail
     loudly if any of these tokens survive, so a future template that
     re-adds Siri in a new shape cannot silently ship it.
  2. Replace the displayed app version with the Android version
     (ANDROID_VERSION below). The web core hardcodes the iOS version in
     its About / What's New spots; Android shows its own.
  3. Store jump: openTransitApp()'s browser fallback opens the Apple
     App Store page. Replace it with a call to the Flutter shell's
     'openStore' handler, passing 'city:id' so the shell can tell
     Wuxi and Fuzhou apart - the template gives both the same Apple
     id 1213366120 (both apps are called 码上行). The handler opens
     the same transit app in the phone's own app store (Xiaomi /
     OPPO / vivo / default store).
  5. Structure diagrams -> construction map (2026-12-13 alignment
     batch 3, user: 结构图跟随 iOS 移除、换建设图): iOS removed the
     station structure feature in 26A40 and replaced it with the
     construction map （建设图， Beijing bjMapType 'plan' + 建设图检索
     switch) and construction transfer/search. The merged template
     therefore carries no structure panel/index; this script asserts
     the structure tokens are gone and the construction-map entry
     (more.plansearch switch / mapPlanState) survived, so a template
     that resurrects structure diagrams - or loses the construction
     map - fails loudly instead of shipping either silently.
  6. Bake the native-bridge shim into the page, right after <head> so
     it runs before every page script. The shell is the official
     webview_flutter (flutter_inappwebview never attached on the
     user's devices - see lib/main.dart), and webview_flutter has no
     document-start user scripts, so the shim ships inside the page:
     it defines window._metroSystemLang (from navigator.language, the
     same Hans/Hant/en mapping the old Dart shim computed from the OS
     locale) and window._metroIsPad = false, and forwards the seven
     webkit message handlers the page checks for (tabChanged /
     cityChanged / themeState / langChanged / openURL /
     requestLocation / requestLocationPermission) plus the
     flutter_inappwebview.callHandler surface (used by the patched
     openStore jump) to the shell's JavaScript channels of the same
     names, JSON-encoding each message. cityMenu is deliberately NOT
     defined - its presence is how the page detects the iOS shell.
     requestLocation / requestLocationPermission (#36, Android
     2026-11-29) are the native location bridge: the page posts
     there for its nearby-stations / Home City flows and for the
     launch-time permission-state query, instead of HTML5
     geolocation whose WebView prompt callback never raises the
     system dialog on the user's Xiaomi 15 Ultra (Android 16).
     The shell implements both channels (lib/main.dart) - keep
     this shim list in sync with the channels registered there,
     or the page posts into the void and the nearby spinner never
     resolves.
  7. City capsule fallback: showCityMenu() posts to the iOS shell's
     cityMenu handler when present; its no-handler fallback is a
     legacy two-city toggle (toggleCity: Beijing <-> Shenyang, from
     when those were the only cities). Android has no cityMenu
     handler, so without this patch the transfer/map city capsule can
     only ever bounce between those two cities (reported on device
     2026-11-22; the Settings city list was unaffected). Replace the
     fallback with opening the full web city list - the same
     showCitySub page Settings uses: setTab('more') + showCitySub.
  8. Smooth-zoom interception, appended to the shim (see the
     _metroSmoothZoom block): during a touch gesture on the map,
     svg-pan-zoom's per-frame zoomAtPoint/panBy calls are redirected
     to a virtual state rendered as a CSS transform on the <svg>
     (GPU bitmap move, the native ZoomImageView principle the user
     pointed at), and the final state is committed to the library
     once on finger-lift for a crisp resting render. Stock behaviour
     outside gestures; self-disables on any error.
     Picking a city there lands back on the transfer tab (the web
     core's switchCity behaviour), where the tap started.
  9. Redemption codes: Android uses its OWN tables (user, 2026-11-23:
     '安卓兑换码重新做'). The iOS creator arrays are emptied (the
     iOS creator codes must not redeem on Android, and no Android
     creator set exists yet), and when the page carries the tester
     arrays (26E123+) their contents are replaced with the Android
     tester set from tools/android_redeem.json (50 code/ID pairs,
     user-supplied 2026-11-23, verified unique). On a pre-123 page
     the tester swap is skipped with a loud note - the delivery
     verification must then not claim the codes are in.

  11. Airline apps + 12306 off the Apple Store (2026-11-29, #34):
      AIRLINE_APPS' 13 Apple Store URLs become market:// intents
      with each airline's verified Android package, and the 12306
      fallback becomes market://details?id=com.MobileTicket (the
      cn.12306:// scheme is still tried first). The shim also defines
      the openURL webkit handler, so the page's openExternal() posts
      to the shell's openURL channel, which opens the URL / scheme
      externally and falls back to the fallback URL, then to the app's
      应用宝 page (see lib/main.dart). All 13 packages were verified
      2026-11-29 (Xiaomi store / 应用宝 / APKPure) - same rule as the
      transit packages, never invent one.
Fails loudly if an expected block is not found, so a future web-core
change cannot silently ship the Siri UI or the iOS version again.
"""
import pathlib
import re
import sys

ANDROID_VERSION = "1.0.0"

path = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "assets/web/index.html")
html = path.read_text(encoding="utf-8")


def remove_balanced(text: str, start_marker: str, tag: str = "div") -> str:
    start = text.find(start_marker)
    assert start != -1, f"marker not found: {start_marker[:60]}"
    # Walk from the opening tag, tracking nesting depth of <tag> elements.
    i = text.find(f"<{tag}", start)
    assert i != -1, "opening tag not found"
    depth = 0
    j = i
    open_pat = f"<{tag}"
    close_pat = f"</{tag}>"
    while j < len(text):
        nxt_open = text.find(open_pat, j)
        nxt_close = text.find(close_pat, j)
        assert nxt_close != -1, "unbalanced block"
        if nxt_open != -1 and nxt_open < nxt_close:
            depth += 1
            j = nxt_open + len(open_pat)
        else:
            depth -= 1
            j = nxt_close + len(close_pat)
            if depth == 0:
                return text[:i] + text[j:]
    raise AssertionError("unbalanced block: ran off the end")


# 1. Settings row that opens the Siri sub-page. 26F128 removed the
# Siri shortcuts feature from the page entirely (user: 砍掉快捷指令
# 功能）, so from that build on there is nothing to strip — tolerate
# the markers being absent, but still assert absence afterwards so
# a page that brings Siri back in another shape fails loudly.
# 26H04+ change: the rows now open via openSubPage('showSiriSub')
# instead of showSiriSub = true, and 26H05/H06 restored the Siri
# page — so both markers must be handled.
if '<div class="more-row" @click="showSiriSub = true">' in html:
    html = remove_balanced(html, '<div class="more-row" @click="showSiriSub = true">')
if '<div class="more-row" @click="openSubPage(\'showSiriSub\')">' in html:
    html = remove_balanced(html, '<div class="more-row" @click="openSubPage(\'showSiriSub\')">')
# 2. The Siri sub-page itself. Its class list has changed before
# ("more-sub" -> "more-sub more-sub-siri"), so anchor on the v-show
# attribute and take the enclosing <div ...> as the marker.
anchor = html.find('v-show="showSiriSub"')
if anchor != -1:
    div_start = html.rfind('<div', 0, anchor)
    div_end = html.find('>', anchor)
    assert div_start != -1 and div_end != -1, "Siri sub-page div not found"
    html = remove_balanced(html, html[div_start:div_end + 1])

assert "showSiriSub = true" not in html, "Siri row still present"
assert "openSubPage('showSiriSub')" not in html, "Siri row still present (openSubPage form)"
assert 'v-show="showSiriSub"' not in html, "Siri sub-page still present"

# 1b. Siri / last-train-notification residue (2026-12-13, see header
# item 1). The settings "末班车通知" row survived the Siri row/sub-page
# removal above because it sits in the main settings list, not in the
# sub-page; its requestNotif() posts to the iOS-only notifAuth
# handler, so on Android it was a dead entry. Remove every such row
# (balanced scan), then the dead methods, language keys, flag
# references and CSS. Each removal tolerates absence (a template
# that already dropped Siri upstream), but the assertions at the end
# require total absence, so a new shape fails loudly.
while '<div class="more-row" @click="requestNotif">' in html:
    html = remove_balanced(html, '<div class="more-row" @click="requestNotif">')


def remove_js_method(text: str, signature: str) -> str:
    """Remove a Vue method `signature { ... },` by brace balancing,
    including its leading indentation and trailing comma/newline."""
    i = text.find(signature)
    if i == -1:
        return text
    brace = text.find("{", i)
    assert brace != -1, f"method body not found: {signature}"
    depth = 0
    j = brace
    while j < len(text):
        ch = text[j]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                break
        j += 1
    assert depth == 0, f"method braces unbalanced: {signature}"
    end = j + 1
    if end < len(text) and text[end] == ",":
        end += 1
    if end < len(text) and text[end] == "\n":
        end += 1
    start = text.rfind("\n", 0, i) + 1
    assert text[start:i].strip() == "", f"method not at line start: {signature}"
    return text[:start] + text[end:]


html = remove_js_method(html, "requestNotif() {")
html = remove_js_method(html, "addShortcut(id) {")
# Language keys: one per line, `'siri.xxx': [...],` plus 'more.siri'.
html, _n_siri_keys = re.subn(
    r"(?m)^[ \t]*'(?:siri\.[^']*|more\.siri)': \[[^\n]*\],\n", "", html
)
# Dead showSiriSub references, each in a known shape:
# more-main v-show conjunction, data flag, back-handler branch,
# native-strip title else-if branch, sub-page name arrays (x2),
# settingsSub disjunction, and the siriShortcuts data array.
for _dead in (
    "!showSiriSub && ",
    "showSiriSub: false, ",
    "'showSiriSub', ",
    "|| this.showSiriSub ",
):
    html = html.replace(_dead, "")
html, _n_siri_lines = re.subn(
    r"(?m)^[^\n]*\bthis\.showSiriSub\b[^\n]*\n", "", html
)
html, _n_siri_data = re.subn(r"siriShortcuts: \[[^\]]*\], ", "", html)
# .siri-* CSS rules (icon light/dark swap + row subtitle), one per line.
html, _n_siri_css = re.subn(r"(?m)^[^\n]*\.siri-[^\n]*\{[^\n]*\}\n", "", html)
# 26A71 template: the four new languages carry siri keys in the
# I18N_EXTRA JSON blob ("more.siri", "more.about.siriDiag*"), and the
# data object gained a siriFeatures array for the Siri sub-page.
# Both are dead once the row/sub-page are gone; remove and assert.
html, _n_siri_extra = re.subn(
    r'"(?:siri\.[^"]*|more\.siri|more\.about\.siriDiag[^"]*)":"(?:[^"\\]|\\.)*",',
    "", html,
)
html, _n_siri_feat = re.subn(r"siriFeatures: \[[^\]]*\], ", "", html)
for _tok in (
    "requestNotif",
    "notifAuth",
    "addShortcut",
    "showSiriSub",
    "siriShortcuts",
    "'siri.",
    '"siri.',
    "'more.siri'",
    "siri-ic-",
    "siri-row-sub",
    '"more.siri"',
    "siriDiag",
    "siriFeatures",
):
    assert _tok not in html, f"Siri/notification residue still present: {_tok}"
print(
    "siri residue: 末班车通知 row + requestNotif/addShortcut methods removed, "
    f"{_n_siri_keys} siri.*/more.siri language keys, {_n_siri_lines} showSiriSub "
    f"branch lines, {_n_siri_data} siriShortcuts array, {_n_siri_css} .siri-* CSS rules"
)

# 1c. Wall designer (MainSign / ViTool) residue (2026-12-13, user:
# 墙面设计器去掉、不对齐). The current template's toolbox carries a
# 设计工具 row opening the ViTool designer suite (which includes the
# wall designer) in an iframe from centralgo.site; iOS native-26h
# moved the designer to a native entry + web/mainsign assets, which
# Android does not sync. Remove the row and the iframe's ViTool
# branch (RMP stays), plus any future more-row that references
# MainSign directly, and assert the entry tokens are gone. The
# assertions deliberately do NOT ban the bare word MainSign/墙面:
# historical changelog lines and the cgoui component-library legal
# text (mainsign/cgoui/ path) legitimately mention it.
while '<div class="more-row" @click="pickTestTool(\'vitool\')">' in html:
    html = remove_balanced(html, '<div class="more-row" @click="pickTestTool(\'vitool\')">')
while True:
    _m = re.search(r'<div class="more-row"[^>]*[Mm]ain[Ss]ign[^>]*>', html)
    if not _m:
        break
    html = remove_balanced(html, html[_m.start():_m.end()])
_q = chr(39)
_old_frame = ':src="testTool === ' + _q + 'rmp' + _q + ' ? ' + _q + 'https://railmapgen.org/?app=rmp' + _q + ' : ' + _q + 'https://centralgo.site/vitool/vitool.html' + _q + '"'

if _old_frame in html:
    html = html.replace(_old_frame, 'src="https://railmapgen.org/?app=rmp"')
for _tok in (
    "pickTestTool('vitool')",
    "centralgo.site/vitool",
    "mainsign/vitool",
    "__SETICON_CGOSTUDIO__",
):
    assert _tok not in html, f"wall-designer residue still present: {_tok}"
assert not re.search(r'<div class="more-row"[^>]*[Mm]ain[Ss]ign', html), \
    "wall-designer settings row still present"
print("wall designer: 设计工具/ViTool row + iframe branch removed, entry tokens asserted absent")

# 3. Displayed version -> Android version. The 26A71 template dropped
# the verFull tap-to-expand ternary: the version is now a plain
# literal in three spots (What's New heading more.rel.title, settings
# appver row and About, both more.version) plus the What's New row
# value and the latest releaseNotes entry. Android follows the iOS
# 1.0.0 release number (2026-12-13, user), so this is currently an
# identity rewrite - kept as a rewrite + exact-count assertions so a
# future iOS version bump cannot silently leak into the Android page.
html, n_v = re.subn(
    r"(t\('more\.(?:version|rel\.title)', \{v: ')[^']+('\}\))",
    r"\g<1>" + ANDROID_VERSION + r"\g<2>", html,
)
assert n_v == 3, f"expected 3 version literals, found {n_v}"
# The What's New detail view renders releaseNotes[relSel].v as its heading
# (the old static badge span no longer exists), so retitle only the FIRST
# (latest) changelog entry to the Android version; its lines describe the
# shared update content, which Android syncs, so they stay.
rn = html.find("releaseNotes")
assert rn != -1, "releaseNotes not found"
head, tail = html[:rn], html[rn:]
tail, n_top = re.subn(r"\{ v: '[^']+'", "{ v: '" + ANDROID_VERSION + "'", tail, count=1)
assert n_top == 1, "latest releaseNotes entry not retitled"
html = head + tail
row = html.find("openSubPage('showWhatsNewSub')")
if row == -1:
    row = html.find("showWhatsNewSub = true")
assert row != -1, "What's New row not found"
val = html.find('<span class="more-row-value">', row)
assert val != -1, "What's New row value not found"
end = html.find("</span>", val)
html = html[:val] + '<span class="more-row-value">' + ANDROID_VERSION + html[end:]

# 4. Store jump -> Flutter 'openStore' handler (see header, item 3).
# Pass 'city:id': Wuxi and Fuzhou share Apple id 1213366120 in the
# template, so the id alone cannot tell them apart (lib/main.dart
# looks the city up first). This line sits inside openTransitApp(),
# so this.city is the Vue component's current city.
old_open = "window.open('https://apps.apple.com/cn/app/id' + id, '_blank');"
new_open = "if (window.flutter_inappwebview) { window.flutter_inappwebview.callHandler('openStore', this.city + ':' + id); }"
assert html.count(old_open) == 1, "openTransitApp App Store fallback not found exactly once"
html = html.replace(old_open, new_open)

# 11. Airline apps + 12306 off the Apple Store (see header, item 11).
# AIRLINE_APPS carries one Apple Store URL per airline; each becomes
# a market:// intent for the verified Android package (all verified
# 2026-11-29: Xiaomi store / 应用宝 / APKPure - same rule as the
# transit packages in lib/main.dart, never invent one). The 12306
# fallback becomes the market:// intent for com.MobileTicket; its
# cn.12306:// scheme stays first.
AIRLINE_PACKAGES = {
    '361964929': 'com.rytong.airchina',  # 中国国航
    '419275564': 'com.rytong.ceair',  # 东方航空
    '460310138': 'com.csair.mbp',  # 南方航空
    '465617429': 'com.rytong.hnair',  # 海南航空
    '903408156': 'com.ecommerce.xmnair',  # 厦门航空
    '1396362214': 'com.bw30.zsch',  # 四川航空
    '460033035': 'com.china3s.android',  # 春秋航空
    '639531062': 'org.zywx.wbpalmstar.widgetone.uex11296876',  # 吉祥航空
    '437502959': 'com.huicent',  # 山东航空
    '437741433': 'com.air.sz',  # 深圳航空
    '1048828178': 'cn.loongair.loongairapp',  # 长龙航空
    '1441284761': 'com.huicent.ns',  # 河北航空
    '1632863748': 'com.tibet.airlines',  # 西藏航空
}
for _aid, _pkg in AIRLINE_PACKAGES.items():
    _old = f"'https://apps.apple.com/cn/app/id{_aid}'"
    assert html.count(_old) == 1, f"airline App Store URL not found exactly once: {_aid}"
    html = html.replace(_old, f"'market://details?id={_pkg}'")
_old_12306 = "'https://apps.apple.com/cn/app/id564818797'"
assert html.count(_old_12306) == 1, "12306 App Store fallback not found exactly once"
html = html.replace(_old_12306, "'market://details?id=com.MobileTicket'")
assert "apps.apple.com" not in html, "Apple Store URLs still present"
print("airlines + 12306: 13 airline URLs + 12306 fallback -> market:// intents")

# 5. Structure diagrams removed, construction map kept (see header,
# item 5). The old structure panel/index/CDN assertions are replaced
# by absence assertions for structure tokens plus presence assertions
# for the construction-map entry points.
for _tok in (
    "setTab('structure')",
    'id="structurePanel"',
    "window.STRUCTURE_INDEX",
    "window.STRUCTURE_IMGS",
    "__STRUCTURE_INDEX__",
    "__SETICON_STRUCTURE__",
):
    assert _tok not in html, f"structure-diagram residue still present: {_tok}"
assert "more.plansearch" in html, "construction-map search switch missing"
assert "mapPlanState" in html, "construction map state missing"
assert "pickBjMapType('plan')" in html or 'pickBjMapType("plan")' in html or "bjMapType === 'plan'" in html, \
    "construction map mode missing"
print("structure diagrams: absent (asserted); construction map entry present")

# 7. City capsule fallback -> full web city list (see header, item 7).
old_toggle = "this.toggleCity();"
assert html.count(old_toggle) == 1, "city capsule toggle fallback not found exactly once"
html = html.replace(old_toggle, "this.setTab('more'); this.openSubPage('showCitySub');")
assert "this.toggleCity();" not in html, "city toggle fallback still present"

# 10. Map downloads (26E126+ download-on-use) -> Android behaviour.
# (b) downloadCityMap no longer awaits the fetch before switching
# (an offline first switch would otherwise dead-end even though
# the native map is already on the device).
# NOTE — step (a) is deliberately GONE (2026-12-02, white map pane,
# build #41): the old (a) rewrote the template's mapState init from
# all-'' to all-'ready' on the assumption that the Flutter shell
# bundles every city's map as a native raster. That premise died
# with #35 (_kUseNativeMap=false — the WebView vector SVG is now
# the ONLY map), and the rewrite is fatal under the 2026-12-01
# no-auto-download rule + the #36 cache-only fillMapPane():
# mapPromptShow() requires mapState[city] === '', and the launch
# IndexedDB scan only ever sets 'ready' — so with the rewrite no
# city could ever show the not-downloaded prompt, the error/loading
# states could never appear either, and a city whose line map was
# never downloaded rendered a dead white pane (Shenzhen, 2026-12-02:
# mapState 'ready', curr.svgDom '', zero .map-state divs). The
# template's all-'' init MUST stay honest: the scan marks cached
# cities 'ready' and the prompt is the only path that tells the
# user to go download the map. Guard the shape so a future
# upstream change fails loudly instead of silently re-killing
# the prompt.
_ms = html.find("mapState: {")
assert _ms != -1, "mapState init not found"
_ms_end = html.find("}", _ms)
assert _ms_end != -1, "mapState init not closed"
_ms_block = html[_ms:_ms_end]
assert "'bj'" not in _ms_block and "bj:" in _ms_block, "mapState init shape changed"
_n_keys = _ms_block.count(": ''")
assert _n_keys >= 15, f"mapState init has only {_n_keys} empty states"

_dc = html.find("downloadCityMap(key) {")
assert _dc != -1, "downloadCityMap not found"
_depth = 0
_j = _dc
while _j < len(html):
    _ch = html[_j]
    if _ch == "{":
        _depth += 1
    elif _ch == "}":
        _depth -= 1
        if _depth == 0:
            break
    _j += 1
assert _depth == 0, "downloadCityMap braces unbalanced"
_dc_new = (
    "downloadCityMap(key) {\n"
    "\t\t\t\t\t\t// Android (strip): the native shell bundles every\n"
    "\t\t\t\t\t\t// city's map as a raster, so a city switch never\n"
    "\t\t\t\t\t\t// waits for the page-level SVG download. Kick the\n"
    "\t\t\t\t\t\t// fetch off and switch at once \u2014 the page pane is\n"
    "\t\t\t\t\t\t// filled later, on the map tab, by fillMapPane()\n"
    "\t\t\t\t\t\t// (#36: a landing must never parse a multi-MB SVG\n"
    "\t\t\t\t\t\t// under the page the user is actually on).\n"
    "\t\t\t\t\t\tthis.ensureMap(key);\n"
    "\t\t\t\t\t\tif (this.city !== key) this.switchCityKeepSettings(key);\n"
    "\t\t\t\t\t\treturn Promise.resolve(true);\n"
    "\t\t\t\t\t}"
)
html = html[:_dc] + _dc_new + html[_j + 1:]
assert "Android (strip): the native shell bundles every" in html, "downloadCityMap patch missing"
print("map downloads: mapState init left honest ('' until the launch scan marks cached cities 'ready'), downloadCityMap non-blocking")

# 9. Redemption code tables -> Android's own (see header, item 9).
import json as _redeem_json

_redeem = _redeem_json.loads(
    pathlib.Path(__file__).with_name("android_redeem.json").read_text(encoding="utf-8")
)


def replace_array_body(text: str, varname: str, items: list) -> str:
    marker = f"var {varname} = ["
    i = text.find(marker)
    assert i != -1, f"{varname} array not found"
    j = text.find("]", i)
    assert j != -1, f"{varname} array not closed"
    body = ", ".join(f"'{v}'" for v in items)
    return text[: i + len(marker)] + body + text[j:]


def array_body(text: str, varname: str) -> list:
    marker = f"var {varname} = ["
    i = text.find(marker)
    assert i != -1, f"{varname} array not found"
    j = text.find("]", i)
    return re.findall(r"'([^']*)'", text[i + len(marker):j])


html = replace_array_body(html, "CREATOR_REDEEM_CODES", [])
html = replace_array_body(html, "CREATOR_IDS", [])
# Assert on the array bodies, not raw strings: a template comment
# legitimately quotes an iOS creator code as a normalization example.
assert array_body(html, "CREATOR_REDEEM_CODES") == [], "creator codes not emptied"
assert array_body(html, "CREATOR_IDS") == [], "creator IDs not emptied"
tester_swapped = False
if "var TESTER_REDEEM_CODES = [" in html:
    html = replace_array_body(html, "TESTER_REDEEM_CODES", _redeem["tester_codes"])
    html = replace_array_body(html, "TESTER_IDS", _redeem["tester_ids"])
    assert array_body(html, "TESTER_REDEEM_CODES") == _redeem["tester_codes"], "tester codes mismatch"
    assert array_body(html, "TESTER_IDS") == _redeem["tester_ids"], "tester IDs mismatch"
    tester_swapped = True
else:
    print("NOTE: no TESTER arrays in page (pre-26E123) - Android tester codes NOT included")

# 6. Bridge shim (see header, item 6).
SHIM = """<script>
(function () {
  window._metroAndroidShim = true;
  function send(name, m) {
    var ch = window[name];
    if (ch && typeof ch.postMessage === 'function') {
      try { ch.postMessage(JSON.stringify(m === undefined ? null : m)); } catch (e) {}
    }
  }
  window._metroSystemLang = (function () {
    var l = (navigator.language || 'zh-CN').toLowerCase();
    if (l.indexOf('zh') === 0) {
      return (l.indexOf('tw') >= 0 || l.indexOf('hk') >= 0 || l.indexOf('mo') >= 0 || l.indexOf('hant') >= 0) ? 'zh-Hant' : 'zh-Hans';
    }
    if (l.indexOf('en') === 0) return 'en';
    return 'zh-Hans';
  })();
  window._metroIsPad = false;
  window.webkit = window.webkit || {};
  window.webkit.messageHandlers = window.webkit.messageHandlers || {};
  // requestLocation / requestLocationPermission (#36): the page's
  // nearby-stations flow checks for these webkit handlers first
  // (iOS parity) — the shell implements both as JavaScript channels
  // (lib/main.dart _requestLocation / _reportLocPerm). Keep this list
  // in sync with the channels registered there.
  ['tabChanged', 'cityChanged', 'themeState', 'langChanged', 'openURL', 'requestLocation', 'requestLocationPermission'].forEach(function (n) {
    window.webkit.messageHandlers[n] = { postMessage: function (m) { send(n, m); } };
  });
  window.flutter_inappwebview = {
    callHandler: function (name, m) { send(name, m); return Promise.resolve(null); }
  };
})();
// System dark mode (user 2026-11-24: "安卓适配深浅模式"). The page
// resolves its "system" theme through
// matchMedia('(prefers-color-scheme: dark)') - applyTheme() reads it
// and a 'change' listener re-applies on flips. iOS injects the value
// natively (_metroInitDark); an Android WebView instead derives the
// color scheme from the host app theme, and the Flutter scaffold's
// theme is not night-aware, so the query reports light forever and
// the page never follows the phone's dark mode. Override the
// color-scheme query with a controllable MediaQueryList: it starts
// at the WebView's own answer and the Flutter shell pushes the real
// platform brightness via window._metroSetSystemDark() on page start
// and on every platform brightness change, which fires the page's
// 'change' listener exactly like a native flip.
(function () {
  window._metroThemeShim = true;
  var origMM = window.matchMedia ? window.matchMedia.bind(window) : null;
  var sysDark = false;
  try { sysDark = !!(origMM && origMM('(prefers-color-scheme: dark)').matches); } catch (e) {}
  var listeners = [];
  var cache = {};
  function makeMQL(q) {
    var isDarkQ = q.indexOf('dark') !== -1;
    var mql = {
      media: q,
      onchange: null,
      addEventListener: function (t, fn) { if (t === 'change' && fn) listeners.push({ q: q, fn: fn, mql: mql }); },
      removeEventListener: function (t, fn) { listeners = listeners.filter(function (L) { return L.fn !== fn; }); },
      addListener: function (fn) { if (fn) listeners.push({ q: q, fn: fn, mql: mql }); },
      removeListener: function (fn) { listeners = listeners.filter(function (L) { return L.fn !== fn; }); },
      dispatchEvent: function () { return false; }
    };
    Object.defineProperty(mql, 'matches', {
      get: function () { return isDarkQ ? sysDark : !sysDark; }
    });
    return mql;
  }
  window.matchMedia = function (q) {
    if (typeof q === 'string' && q.indexOf('prefers-color-scheme') !== -1) {
      if (!cache[q]) cache[q] = makeMQL(q);
      return cache[q];
    }
    if (origMM) return origMM(q);
    return { media: q, matches: false, addEventListener: function () {}, removeEventListener: function () {}, addListener: function () {}, removeListener: function () {} };
  };
  window._metroSetSystemDark = function (d) {
    d = !!d;
    if (d === sysDark) return;
    sysDark = d;
    var snapshot = listeners.slice();
    for (var i = 0; i < snapshot.length; i++) {
      var ev = { matches: snapshot[i].q.indexOf('dark') !== -1 ? sysDark : !sysDark, media: snapshot[i].q };
      try { snapshot[i].fn(ev); } catch (e) {}
      var oc = snapshot[i].mql && snapshot[i].mql.onchange;
      if (typeof oc === 'function') { try { oc(ev); } catch (e) {} }
    }
  };
})();
// Native map state (route 2, user 2026-11-24): the Flutter shell
// renders the map tab natively from bundled rasters and needs to
// know which Beijing map the page is set to - the track layout
// (配线图) or the schematic (线路图). pickBjMapType is the only
// writer of bjMapType; once the Vue app exists, wrap it and report
// the initial value + every change on the mapState channel.
(function () {
  window._metroMapShim = true;
  function post(t) {
    var ch = window.mapState;
    if (ch && typeof ch.postMessage === 'function') {
      try { ch.postMessage(JSON.stringify({ bjType: t === 'line' || t === 'plan' ? t : 'track' })); } catch (e) {}
    }
  }
  var tries = 0;
  var timer = setInterval(function () {
    tries++;
    var app = window.metroApp;
    if (app && typeof app.pickBjMapType === 'function' && app.bjMapType !== undefined) {
      clearInterval(timer);
      var orig = app.pickBjMapType;
      app.pickBjMapType = function (t) { var r = orig.call(app, t); post(app.bjMapType); return r; };
      post(app.bjMapType);
    } else if (tries > 60) {
      clearInterval(timer);
    }
  }, 500);
})();
// Android smooth zoom (user report 2026-11-22: map pinch/pan "很卡很
// 卡", asked for stepless zoom and supplied a native ZoomImageView
// reference - an ImageView whose gestures only move a Matrix over an
// already-rendered bitmap). Same principle here: svg-pan-zoom's
// per-frame calls during a touch gesture are intercepted and applied
// to a VIRTUAL (zoom, pan) state, rendered as a CSS transform on the
// <svg> element itself - the WebView keeps the map as one rasterised
// layer and the GPU moves/scales that bitmap, so the gesture is
// continuous instead of re-rasterising ~2000 SVG nodes (about 1000
// of them text) every frame. When the last finger lifts, the final
// state is committed to svg-pan-zoom exactly once (zoomAtPoint to
// the virtual zoom, then a panBy correction onto the virtual pan),
// which repaints the vector crisply at the resting position. Any
// error disables the interception for the session and restores the
// stock behaviour.
(function () {
  window._metroSmoothZoom = true;
  var MINZ = 0.5, MAXZ = 60; // page init: default minZoom, maxZoom: 60
  var patchedFor = null, orig = null, dead = false;
  var active = false, svgEl = null;
  var startZ = 0, startPan = null, vZ = 0, vPan = null;
  // The svg's layout rect, captured once when the gesture begins
  // (round 2, 2026-11-23: the user still felt slight lag on build
  // #27). Reading getBoundingClientRect() on every zoomAtPoint call
  // forced a synchronous layout pass over the ~17 MB page each frame,
  // and once the CSS transform is applied the live rect MOVES with
  // the gesture, which also skewed the zoom pivot. The rect cannot
  // change mid-gesture (the svg is fullscreen), so cache it.
  var gRect = null;

  function applyCss() {
    var k = vZ / startZ;
    svgEl.style.transform =
      'translate(' + (vPan.x - k * startPan.x) + 'px,' +
      (vPan.y - k * startPan.y) + 'px) scale(' + k + ')';
  }
  function relPoint(p) {
    var r = (active && gRect) ? gRect : svgEl.getBoundingClientRect();
    return { x: p.x - r.left, y: p.y - r.top };
  }
  function patch(inst) {
    if (patchedFor === inst) return;
    if (patchedFor && orig) {
      try {
        patchedFor.zoomAtPoint = orig.zoomAtPoint;
        patchedFor.panBy = orig.panBy;
      } catch (e) {}
    }
    orig = { zoomAtPoint: inst.zoomAtPoint, panBy: inst.panBy };
    inst.zoomAtPoint = function (z, p) {
      if (!active) return orig.zoomAtPoint.call(inst, z, p);
      var rp = relPoint(p);
      z = Math.min(MAXZ, Math.max(MINZ, z));
      var ox = (rp.x - vPan.x) / vZ, oy = (rp.y - vPan.y) / vZ;
      vPan = { x: rp.x - ox * z, y: rp.y - oy * z };
      vZ = z;
      applyCss();
    };
    inst.panBy = function (d) {
      if (!active) return orig.panBy.call(inst, d);
      vPan = { x: vPan.x + d.x, y: vPan.y + d.y };
      applyCss();
    };
    patchedFor = inst;
  }
  function begin() {
    if (active || dead) return;
    var inst = window.panzoom;
    svgEl = document.querySelector('#svg8');
    if (!inst || !svgEl) return;
    try {
      patch(inst);
      startZ = inst.getZoom();
      startPan = inst.getPan();
    } catch (e) { dead = true; return; }
    if (!isFinite(startZ) || !startPan || !isFinite(startPan.x)) return;
    vZ = startZ;
    vPan = { x: startPan.x, y: startPan.y };
    gRect = svgEl.getBoundingClientRect();
    svgEl.style.transformOrigin = '0 0';
    svgEl.style.transformBox = 'border-box';
    svgEl.style.willChange = 'transform';
    active = true;
  }
  function end() {
    if (!active) return;
    active = false;
    try {
      var inst = window.panzoom;
      if (inst && inst === patchedFor && orig) {
        // Single-commit (2026-12-02, SVG Plan A follow-up): the old
        // code committed with zoomAtPoint about the screen centre
        // and then a panBy correction - two full re-rasterisations
        // of the multi-MB SVG at every gesture end. Zoom about the
        // pivot that lands the pan exactly on the virtual pan
        // instead, so the commit is one setCTM / one repaint.
        // The pivot formula is the inverse of the one the patched
        // zoomAtPoint already uses during the gesture
        // (vPan = rp - (rp - vPan_old) * k): P = (vPan - k*startPan)
        // / (1-k), in px relative to the svg origin, then shifted
        // into client coords with the cached gRect (the svg does
        // not move mid-gesture). Pure-pan gestures (k === 1) have
        // no pivot - they commit with panBy alone (also one
        // repaint). The panBy below only fires for a >0.5px float
        // residual; a sub-pixel error is invisible, so it is left.
        var r = gRect || svgEl.getBoundingClientRect();
        var k = (startZ && isFinite(startZ)) ? vZ / startZ : 1;
        if (vZ !== startZ && Math.abs(1 - k) > 1e-9) {
          var px = (vPan.x - k * startPan.x) / (1 - k) + r.left;
          var py = (vPan.y - k * startPan.y) / (1 - k) + r.top;
          orig.zoomAtPoint.call(inst, vZ, { x: px, y: py });
        } else if (vZ !== startZ) {
          orig.zoomAtPoint.call(inst, vZ, {
            x: r.left + r.width / 2, y: r.top + r.height / 2
          });
        }
        var now = inst.getPan();
        var dx = vPan.x - now.x, dy = vPan.y - now.y;
        if (Math.abs(dx) > 0.5 || Math.abs(dy) > 0.5) {
          orig.panBy.call(inst, { x: dx, y: dy });
        }
      }
    } catch (e) { dead = true; }
    if (svgEl) {
      svgEl.style.transform = '';
      svgEl.style.willChange = '';
    }
    gRect = null;
  }
  document.addEventListener('touchstart', function (e) {
    var t = e.target;
    if (t && t.closest && t.closest('#svg8')) begin();
  }, { capture: true, passive: true });
  document.addEventListener('touchend', function (e) {
    if (e.touches.length === 0) end();
  }, { capture: true, passive: true });
  document.addEventListener('touchcancel', function (e) {
    if (e.touches.length === 0) end();
  }, { capture: true, passive: true });
})();
</script>
"""
assert "_metroAndroidShim" not in html, "shim already present"
head_pos = html.find("<head>")
assert head_pos != -1, "<head> not found"
insert_at = head_pos + len("<head>")
html = html[:insert_at] + "\n" + SHIM + html[insert_at:]
assert html.count("_metroAndroidShim") == 1, "shim not inserted exactly once"
assert html.count("window._metroSetSystemDark = function") == 1, "theme shim not inserted exactly once"

# 12. Native map opt-in guards (2026-12-18): the stage-0 pilot
# defaulted ON and lagged the whole app on device (full-size
# raster decode + web SVG rendering stacked under the overlay +
# overlay covering the transfer page at launch). The switch must
# stay default OFF (only an explicit '1' enables), and the page
# must keep skipping fillMapPane/autoDownload while the overlay
# is active, or the double render returns silently.
assert "localStorage.getItem('metro-native-map') === '1'" in html, \
    "native map switch is not default-off"
assert "localStorage.getItem('metro-native-map') !== '0'" not in html, \
    "native map switch regressed to default-on"
for _tok in ("nativeMapActive()", "nativeMapShellChanged()",
             "window._metroNativeMapKeys", "_nativeMapSvgSource()"):
    assert _tok in html, f"native-map guard missing: {_tok}"
assert html.count("if (this.nativeMapActive())") >= 4, \
    "native-map fill/download guards missing"
print("native map: default off + double-render guards present")

path.write_text(html, encoding="utf-8")
print(
    "strip_apple_features: Siri row + sub-page removed, store jump patched, version set to",
    ANDROID_VERSION,
    f"({n_v} version literals + changelog head + row), structure removed / construction map kept, "
    f"redeem tables: creator emptied, tester {'swapped to Android set' if tester_swapped else 'NOT swapped (pre-123 page)'} in",
    path,
)
