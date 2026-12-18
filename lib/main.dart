// Subway tools - Android (Flutter shell).
//
// The app is a full-screen WebView over the same offline web core as
// the iOS app (Andy-transport/Subway-motion, web/template.html built
// by web/build_offline.py). CI clones that repo's test branch, builds
// the self-contained offline page and drops it into assets/web/ (see
// tools/prepare_web.sh); the Android packaging strips the Apple-only
// features and the Structure tab (tools/strip_apple_features.py).
//
// WebView engine: the OFFICIAL webview_flutter. History (all verified
// on the user's phones, 2026-11-22): flutter_inappwebview's platform
// view never attached - onWebViewCreated never fired in hybrid or
// virtual-display mode, with Impeller on or off, on two devices,
// while plain Flutter widgets rendered fine; its localhost server
// start() also hangs on device. webview_flutter created, navigated
// and painted on the same devices in the same build, so the shell was
// rebuilt on it. Renderer: Impeller is enabled (Flutter default) at
// the user's request since the 2026-11-22 load-reduction round - see
// tools/patch_android.py for how to fall back to Skia if the WebView
// ever shows black/white on device.
//
// The page is loaded with loadFlutterAsset, which serves it from the
// appassets origin: localStorage persists and the page's relative
// fetch('trains.json') is served from the bundled assets too.
//
// Native bridge: the web page detects the iOS shell through
// window.webkit.messageHandlers.cityMenu. Android deliberately does
// NOT provide cityMenu, so the page stays in its own-UI mode (web city
// menu, web search, web settings). The packaging step bakes a small
// shim into the page (tools/strip_apple_features.py) that defines
// window._metroSystemLang / window._metroIsPad and forwards seven
// webkit handlers plus the 'openStore' callHandler to JavaScript
// channels of the same names registered below:
//   tabChanged  -> keep the Flutter glass tab bar in sync
//   cityChanged -> tint the glass bar with the current city's colour
//   themeState  -> switch the glass bar between light / dark glass
//   langChanged -> relabel the glass bar (zh-Hans / zh-Hant / en)
//   openStore   -> open a transit app in the phone's own app store
//   openURL     -> open an external URL / app scheme (airlines,
//                  12306, Douyin, GitHub) outside the WebView
//   requestLocation -> native one-shot location fix for the page's
//                  nearby-stations / Home City flows (permission
//                  + fix here, result back via showNearbyStations /
//                  nearbyError); requestLocationPermission answers
//                  the page's launch-time permission-state query
//                  (locPermStatus) without prompting
// Siri / Apple Intelligence: the Android build strips the Siri
// Shortcuts settings row and sub-page from the web page at packaging
// time, and no addShortcut channel exists here.

import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:liquid_glass_fx/liquid_glass_fx.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'native_map.dart';
import 'tab_icons.dart';
import 'theme/glass_tokens.dart';
import 'theme/hyper_theme.dart';
import 'widgets/glass_surface.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SubwayToolsApp());
}

class SubwayToolsApp extends StatelessWidget {
  const SubwayToolsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Subway tools',
      debugShowCheckedModeBanner: false,
      theme: HyperTheme.light,
      darkTheme: HyperTheme.dark,
      home: const HomePage(),
    );
  }
}

class _TabSpec {
  const _TabSpec(this.key, this.iconKey, this.labels);
  final String key;
  // Key into tabIconBytes (lib/tab_icons.dart): the iOS bar's own
  // glyphs, at the user's request (2026-11-23).
  final String iconKey;
  // [zh-Hans, zh-Hant, en] - same wording as the web tab bar.
  final List<String> labels;
}

const List<_TabSpec> _tabs = [
  _TabSpec('transfer', 'transfer', ['换乘', '換乘', 'Transfer']),
  _TabSpec('map', 'map', ['线路图', '線路圖', 'Map']),
  _TabSpec('stations', 'search', ['车站', '車站', 'Stations']),
  _TabSpec('timetable', 'timetable', ['时刻表', '時刻表', 'Timetable']),
  // No Structure tab on Android (user, 2026-11-22): the iOS test
  // version has it, but Android stays at five tabs; the structure
  // panel and its image data are stripped from the page at packaging
  // time (tools/strip_apple_features.py).
  _TabSpec('more', 'settings', ['更多', '更多', 'More']),
];

// City theme colours (same values as the web core per-city themes).
/// City display names for the native map's capsule replica,
/// [zh-Hans, zh-Hant, English] like the tab labels.
const Map<String, List<String>> _cityNames = {
  'bj': ['北京', '北京', 'Beijing'],
  'sy': ['沈阳', '瀋陽', 'Shenyang'],
  'sh': ['上海', '上海', 'Shanghai'],
  'hb': ['哈尔滨', '哈爾濱', 'Harbin'],
  'dl': ['大连', '大連', 'Dalian'],
  'jh': ['金华', '金華', 'Jinhua'],
  'cz': ['常州', '常州', 'Changzhou'],
  'cq': ['重庆', '重慶', 'Chongqing'],
  'cc': ['长春', '長春', 'Changchun'],
  'sz': ['深圳', '深圳', 'Shenzhen'],
  'cd': ['成都', '成都', 'Chengdu'],
  'qd': ['青岛', '青島', 'Qingdao'],
  'sjz': ['石家庄', '石家莊', 'Shijiazhuang'],
  'tj': ['天津', '天津', 'Tianjin'],
  'wx': ['无锡', '無錫', 'Wuxi'],
  'ly': ['洛阳', '洛陽', 'Luoyang'],
  'gz': ['广州', '廣州', 'Guangzhou'],
  'nj': ['南京', '南京', 'Nanjing'],
  'wh': ['武汉', '武漢', 'Wuhan'],
  'hz': ['杭州', '杭州', 'Hangzhou'],
  'zz': ['郑州', '鄭州', 'Zhengzhou'],
  'xa': ['西安', '西安', 'Xi’an'],
  'su': ['苏州', '蘇州', 'Suzhou'],
  'hf': ['合肥', '合肥', 'Hefei'],
  'jn': ['济南', '濟南', 'Jinan'],
  'cs': ['长沙', '長沙', 'Changsha'],
  'fz': ['福州', '福州', 'Fuzhou'],
  'km': ['昆明', '昆明', 'Kunming'],
  'nc': ['南昌', '南昌', 'Nanchang'],
};

const List<String> _searchLabels = ['搜车站', '搜車站', 'Search stations'];
const List<String> _startLabels = ['设为出发站', '設為出發站', 'Set as start'];
const List<String> _destLabels = ['设为到达站', '設為到達站', 'Set as destination'];

const Map<String, Color> _cityAccents = {
  'bj': Color(0xFF003380),
  'sy': Color(0xFFD4B686),
  'sh': Color(0xFFE60012),
  'hb': Color(0xFFC00030),
  'dl': Color(0xFF0D579A),
  'jh': Color(0xFFD8273D),
  'cz': Color(0xFF0D579A),
  'cq': Color(0xFF007A5E),
  'cc': Color(0xFFE50011),
  'sz': Color(0xFF00A051),
  'cd': Color(0xFF00A3A3),
  'qd': Color(0xFF317C5B),
  'sjz': Color(0xFFE53E30),
  'tj': Color(0xFFCB333B), // 天津 (.tj-theme accent in template.html)
  'wx': Color(0xFFEE2737), // 无锡 (.wx-theme accent in template.html)
  'ly': Color(0xFFC4608C), // 洛阳 (.ly-theme accent in template.html)
  'gz': Color(0xFFBBA32E), // 广州 (.gz-theme button accent in template.html)
  'nj': Color(0xFF009ACE), // 南京 (.nj-theme search gradient top in template.html)
  'wh': Color(0xFF0067A4), // 武汉 (.wh-theme search gradient top in template.html)
  'hz': Color(0xFFDF4661), // 杭州 (.hz-theme search gradient top in template.html)
  'zz': Color(0xFFE60012), // 郑州 (.zz-theme search gradient top in template.html)
  'xa': Color(0xFF0077C8), // 西安 (.xa-theme search gradient top in template.html)
  'su': Color(0xFF64B735), // 苏州 (.su-theme search gradient top in template.html)
  'hf': Color(0xFFE71F24), // 合肥 (.hf-theme search gradient top in template.html)
  'jn': Color(0xFF0079C3), // 济南 (.jn-theme search gradient top in template.html)
  'cs': Color(0xFFE60012), // 长沙 (.cs-theme search gradient top in template.html)
  'fz': Color(0xFFCB333B), // 福州 (.fz-theme search gradient top in template.html)
  'km': Color(0xFFDA322A), // 昆明 (.km-theme search gradient top in template.html)
  'nc': Color(0xFFE60039), // 南昌 (.nc-theme search gradient top in template.html)
};

// Transit-app store jump: the web page's openTransitApp() knows each
// city's transit app by its Apple App Store id; the Android build
// patches its fallback to call the shell's 'openStore' handler with
// that id (tools/strip_apple_features.py). Apple id -> Android
// package name. Every package name was verified against a real store
// / listing page on 2026-11-20 (Xiaomi store, APKPure, 360, listing
// mirrors) - do not add or change one without a source. The 16
// entries added 2026-11-29 (12 new cities + tj/wx/ly/gz) were
// verified the same way (Xiaomi store, 应用宝, APKPure) on 2026-11-29.
// Chengdu note:
// cderg.cocc.cocc_cdids is the official 成都地铁; com.zhongren.
// metrochengdu is a third-party app.
// Wuxi/Fuzhou note: the template gives both cities the SAME Apple id
// (1213366120 - both apps are called 码上行), so the id below can
// only name one of them (Wuxi's, the original); Fuzhou is resolved
// by city in _transitPackagesByCity, which _openStore checks first.
const Map<String, String> _transitPackages = {
  '1071038870': 'cn.com.bmac.nfc', // 北京一卡通
  '1441271928': 'com.nsmetro.shengjingtong', // 盛京通
  '1202750238': 'com.app.shanghai.metro', // Metro大都会
  '1448467024': 'com.bm.nfccitycard', // 哈尔滨城市通
  '1383655806': 'com.dlmetro.app', // 大连交通e出行
  '6503238645': 'com.bwton.msx.jinhuametro', // 任我行 (金华)
  '1474201266': 'com.bwton.msx.czb', // 常州地铁
  '1491110313': 'com.bwton.msx.cqb', // 渝畅行
  '1481796811': 'com.bwton.msx.ccb', // 长春E出行
  '848926994': 'com.iss.shenzhenmetro', // 深圳地铁
  '1303414976': 'cderg.cocc.cocc_cdids', // 成都地铁
  '1373547573': 'com.sdjictec.qdmetro', // 青岛地铁
  '6444716093': 'com.bwton.sjzmetro', // 石慧行（石家庄）
  '1445111714': 'com.bwton.tjmetro', // 天津地铁 (2026-11-29)
  '1213366120': 'cn.com.thit.wxmetro', // 码上行（无锡）(2026-11-29; shared id, see note above)
  '1533912596': 'com.bwton.msx.lyb', // 洛易行（洛阳）(2026-11-29)
  '580097761': 'com.infothinker.gzmetro', // 广州地铁官方APP (2026-11-29)
  '1600886078': 'com.njmetro.njb', // 与宁同行（南京）(2026-11-29)
  '1121139634': 'com.wimetro.iafc', // Metro新时代（武汉）(2026-11-29)
  '1131121104': 'com.dtdream.hzmetro', // 杭州地铁 (2026-11-29)
  '1451953437': 'org.zzmetro.eticket', // 商易行（郑州）(2026-11-29)
  '1325483350': 'com.ixiaoma.xiansubway', // 西安地铁 (2026-11-29)
  '1444380764': 'com.bwton.szfreego', // 苏e行（苏州）(2026-11-29)
  '1305647279': 'com.hfgdjt.hfmetro', // 合肥轨道 (2026-11-29)
  '1450891769': 'com.chinasofti.shanghaihuateng.jnmetroapp', // 济南地铁 (2026-11-29)
  '1437869733': 'com.chinasofti.shanghaihuateng.metroapp', // 长沙地铁 (2026-11-29)
  '1567723215': 'com.bwton.msx.kmdt', // 昆明地铁APP (2026-11-29)
  '1434799948': 'com.bwton.msx.ncb', // 鹭鹭行（南昌）(2026-11-29)
  // Alignment batch 3 new cities, verified 2026-12-13 (never invent
  // a package): HK from Google Play (MTR Corporation), Xiamen and
  // Wuhu from Android download listings naming the package outright
  // (Wuhu's developer matches the iOS publisher Bwton). Still
  // unverified, left out rather than guessed: dg/ty/nt/lz/hhht/tz
  // and fs/gy/nn/nb/sx/wlmq/wz/xz - their store jump falls back to
  // the shell default until a real store listing is confirmed.
  // Chuzhou shares Nanjing's id 1600886078, so it already resolves.
  '369295276': 'com.mtr.mtrmobile', // MTR Mobile（香港）(2026-12-13, Google Play)
  '1320551178': 'com.luqiao.xmmetro', // 厦门地铁 (2026-12-13)
  '1569014620': 'com.bwton.msx.whgj', // 芜湖轨道 (2026-12-13)
};

// City-keyed transit packages, checked before _transitPackages.
// Only the cities whose Apple id collides in the template need it:
// Wuxi and Fuzhou share id 1213366120 (see note above), so the strip
// patch passes 'city:id' and the city decides. Verified 2026-11-29
// (应用宝 / APKPure), same rule as the rest.
const Map<String, String> _transitPackagesByCity = {
  'wx': 'cn.com.thit.wxmetro', // 码上行（无锡）
  'fz': 'com.bwton.msx.fzb', // 码上行（福州）
};

String _systemLangCode() {
  final locale = PlatformDispatcher.instance.locale;
  if (locale.languageCode == 'zh') {
    return locale.scriptCode == 'Hant' ? 'zh-Hant' : 'zh-Hans';
  }
  if (locale.languageCode == 'en') return 'en';
  return 'zh-Hans';
}

// The baked page shim JSON-encodes every bridged message; decode it
// back, falling back to the raw string for non-JSON senders.
Object? _decodeMessage(String message) {
  try {
    return jsonDecode(message);
  } catch (_) {
    return message;
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final WebViewController _web;
  // The web page lands on the transfer tab at mount (and after
  // every city switch). Starting the shell on 'map' let the
  // native-map overlay cover the transfer page whenever
  // onPageFinished beat the Vue mount (2026-12-18 device
  // report: page loading broken / taps dead).
  String _tab = 'transfer';
  bool _dark = false;
  String _lang = _systemLangCode();
  Color _accent = _cityAccents['bj']!;
  bool _loaded = false;
  String? _loadError;
  String _city = 'bj';
  // Beijing has two maps (track layout / schematic); the page owns
  // the choice (More page, persisted) and the shim reports it on the
  // mapState channel. Other cities have a single map.
  String _bjMapType = 'track';
  Map<String, MapAsset>? _mapAssets;

  // Liquid glass master switch (2026-12-02, default OFF): the web
  // settings page owns the toggle (localStorage 'metro-liquid-glass',
  // Settings -> Liquid Glass); the shell mirrors it here so the
  // native tab bar and the load-failure dialog can go glass. Read
  // on page load + on every tab change via plain JS evaluation —
  // the JS bridge is untouched (no new channel, no handler change).
  bool _liquidGlass = false;

  // Shader quality tier for the tab bar's LiquidGlass: medium for
  // every device (2026-12-18: flagship models no longer auto-upgrade
  // to high — the GPU also carries map rendering, and medium is the
  // safer default). The package itself degrades to blur-only if the
  // shader fails to compile, so a wrong tier is a perf issue, not
  // a crash.
  final LiquidGlassQuality _glassQuality = LiquidGlassQuality.medium;

  // Native raster map (route 2, 2026-11-24) was switched off on
  // 2026-11-29 (#35, user: vector map) and re-enabled 2026-12-18
  // (stage-0 pilot, user-approved): WebView SVG pinch/pan lag is the
  // main jank source, so the 29 cities with packaged rasters render
  // natively (lib/native_map.dart); cities without a raster fall
  // back to the WebView vector map automatically. The Settings
  // switch 'metro-native-map' (default OFF since the stage-0
  // pilot lagged on device; explicit opt-in only) is the escape
  // hatch back to all-vector; see _syncSwitches.
  static const bool _kUseNativeMap = true;

  // Mirror of the web Settings native-map switch (localStorage
  // 'metro-native-map', default OFF — only an explicit '1'
  // enables, so installs that never toggled the default-on pilot
  // come up vector). Same pattern as _liquidGlass: the web
  // settings page is the single source of truth, read on page
  // load + tab change, so toggling takes effect when the user
  // leaves Settings. While off, the native layer is zero-cost:
  // no NativeMapView is built, no raster is decoded, the asset
  // manifest is not even loaded, and nothing intercepts touches.
  bool _nativeMapOn = false;

  // The page resolves its "system" theme from the WebView's
  // prefers-color-scheme, which an Android WebView derives from the
  // host app theme - the Flutter scaffold theme is not night-aware,
  // so it reports light forever. The baked-in shim replaces that
  // query with a controllable one; the shell pushes the real
  // platform brightness here (user 2026-11-24: adapt light/dark).
  void _pushSystemDark() {
    final dark =
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
    unawaited(
      _web
          .runJavaScript(
            'window._metroSetSystemDark && '
            'window._metroSetSystemDark(${dark ? 'true' : 'false'})',
          )
          .catchError((Object _) {}),
    );
  }

  // Mirror the web Liquid Glass + native-map switches into the
  // shell in ONE JS evaluation (the toggles live in the web
  // settings page, the single source of truth — no
  // SharedPreferences, no new bridge channel). Called on page
  // load and on every tab change; the native tab bar / map
  // overlay then re-render. Both reads are unawaited and never
  // block the UI. Note: while the settings sheet itself is open,
  // the shell lags one navigation behind a toggle — the web UI
  // reacts instantly, the shell updates when the user leaves
  // Settings.
  Future<void> _syncSwitches() async {
    bool glass = false;
    bool native = false;
    try {
      final v = await _web.runJavaScriptReturningResult(
        "JSON.stringify([localStorage.getItem('metro-liquid-glass') === '1',"
        " localStorage.getItem('metro-native-map') === '1'])",
      );
      var decoded = _decodeMessage(v.toString());
      // Android returns the JS string JSON-encoded, so the array
      // can arrive double-encoded; decode once more if so.
      if (decoded is String) decoded = _decodeMessage(decoded);
      if (decoded is List && decoded.length == 2) {
        glass = decoded[0] == true;
        native = decoded[1] == true;
      }
    } catch (_) {}
    if (!mounted) return;
    if (glass != _liquidGlass || native != _nativeMapOn) {
      setState(() {
        _liquidGlass = glass;
        _nativeMapOn = native;
      });
    }
    if (native && _mapAssets == null) {
      // First opt-in: load the raster manifest now (never at
      // startup while the switch is off). _loadMapAssets pushes
      // the authoritative key set when it lands; until then the
      // page's baked coverage list keeps the web SVG skipped.
      unawaited(_loadMapAssets());
    } else {
      _pushNativeMapKeys();
    }
  }

  // Tell the page which map keys have a packaged native raster
  // (window._metroNativeMapKeys), so it can skip installing /
  // downloading the web SVG exactly where the overlay covers it
  // — and keep rendering vector everywhere else (Beijing plan
  // map, cities without rasters, switch off).
  void _pushNativeMapKeys() {
    final keys = (_nativeMapOn && _mapAssets != null)
        ? jsonEncode({for (final k in _mapAssets!.keys) k: true})
        : '{}';
    unawaited(
      _web
          .runJavaScript(
            'window._metroNativeMapKeys = $keys;'
            'window.metroApp && window.metroApp.nativeMapShellChanged &&'
            'window.metroApp.nativeMapShellChanged()',
          )
          .catchError((Object _) {}),
    );
  }

  @override
  void didChangePlatformBrightness() {
    _pushSystemDark();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      // The map's pinch zoom is handled inside the page (svg-pan-zoom).
      // Leaving the WebView's own zoom enabled makes the two fight
      // over every pinch, which felt laggy on device (2026-11-22).
      ..enableZoom(false)
      ..setBackgroundColor(const Color(0xFF0C0F16))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            _pushSystemDark();
          },
          onPageFinished: (url) {
            _pushSystemDark();
            unawaited(_syncSwitches());
            if (!_loaded || _loadError != null) {
              setState(() {
                _loaded = true;
                _loadError = null;
              });
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame ?? false) {
              setState(() => _loadError = error.description);
            }
          },
        ),
      )
      ..addJavaScriptChannel(
        'tabChanged',
        onMessageReceived: (message) {
          final key = _decodeMessage(message.message);
          if (key is String && _tabs.any((t) => t.key == key)) {
            if (key != _tab) setState(() => _tab = key);
            unawaited(_syncSwitches());
          }
        },
      )
      ..addJavaScriptChannel(
        'cityChanged',
        onMessageReceived: (message) {
          final v = _decodeMessage(message.message);
          if (v is Map) {
            final c = v['city'];
            if (c is String && c != _city) {
              setState(() => _city = c);
            }
            final accent = _cityAccents[v['city']];
            if (accent != null && accent != _accent) {
              setState(() => _accent = accent);
            }
          }
        },
      )
      ..addJavaScriptChannel(
        'mapState',
        onMessageReceived: (message) {
          final v = _decodeMessage(message.message);
          if (v is Map) {
            final t = v['bjType'];
            if (t is String &&
                (t == 'track' || t == 'line' || t == 'plan') &&
                t != _bjMapType) {
              setState(() => _bjMapType = t);
            }
          }
        },
      )
      ..addJavaScriptChannel(
        'themeState',
        onMessageReceived: (message) {
          final v = _decodeMessage(message.message);
          if (v is Map) {
            final d = v['dark'];
            if (d is bool && d != _dark) {
              setState(() => _dark = d);
            }
          }
        },
      )
      ..addJavaScriptChannel(
        'langChanged',
        onMessageReceived: (message) {
          final v = _decodeMessage(message.message);
          if (v is Map) {
            var l = v['lang'];
            if (l == 'system' || l == null) l = _systemLangCode();
            if (l is String &&
                ['zh-Hans', 'zh-Hant', 'en'].contains(l) &&
                l != _lang) {
              setState(() => _lang = l);
            }
          }
        },
      )
      ..addJavaScriptChannel(
        'openStore',
        onMessageReceived: (message) {
          final v = _decodeMessage(message.message);
          _openStore(v.toString());
        },
      )
      ..addJavaScriptChannel(
        'openURL',
        onMessageReceived: (message) {
          final v = _decodeMessage(message.message);
          unawaited(_openExternal(v));
        },
      )
      ..addJavaScriptChannel(
        'requestLocation',
        onMessageReceived: (message) {
          unawaited(_requestLocation());
        },
      )
      ..addJavaScriptChannel(
        'requestLocationPermission',
        onMessageReceived: (message) {
          unawaited(_reportLocPerm());
        },
      );
    final platform = _web.platform;
    if (platform is AndroidWebViewController) {
      platform.setGeolocationPermissionsPromptCallbacks(
        onShowPrompt: (request) async {
          final status = await Permission.location.request();
          return GeolocationPermissionsResponse(
            allow: status.isGranted,
            retain: false,
          );
        },
      );
      // File inputs (the profile page's avatar picker) do nothing in
      // webview_flutter unless the shell answers the file selector;
      // route it to the system picker via file_picker.
      platform.setOnShowFileSelector((params) async {
        final wantImage = params.acceptTypes.any(
          (t) => t.startsWith('image'),
        );
        // file_picker 13.x (2026-12-02): FilePicker.platform is gone;
        // static FilePicker.pickFiles / pickFile instead. pickFiles
        // returns List<PlatformFile> (empty = cancel), pickFile
        // returns PlatformFile? (null = cancel); allowMultiple was
        // removed, so single mode uses pickFile.
        final type = wantImage ? FileType.image : FileType.any;
        final uris = <String>[];
        if (params.mode == FileSelectorMode.openMultiple) {
          final files = await FilePicker.pickFiles(type: type);
          for (final file in files) {
            final path = file.path;
            if (path != null) uris.add(Uri.file(path).toString());
          }
        } else {
          final file = await FilePicker.pickFile(type: type);
          final path = file?.path;
          if (path != null) uris.add(Uri.file(path).toString());
        }
        // The plugin's callback type is Future<List<String>> (not
        // nullable): an empty list is the cancel signal.
        return uris;
      });
    }
    _web.loadFlutterAsset('assets/web/index.html');
    // Native-map manifest loads lazily on first opt-in
    // (_syncSwitches); with the switch off (the default) the
    // native layer costs nothing at startup.
  }

  // Native map rasters (assets/maps/, rendered from the same source
  // SVGs as the web maps). A missing or unreadable manifest simply
  // leaves the native map off; the web map remains as the fallback.
  Future<void> _loadMapAssets() async {
    try {
      final raw = await rootBundle.loadString('assets/maps/maps.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final out = <String, MapAsset>{};
        decoded.forEach((k, v) {
          final a = MapAsset.fromJson(v);
          if (a != null) out[k.toString()] = a;
        });
        if (mounted && out.isNotEmpty) {
          setState(() => _mapAssets = out);
          _pushNativeMapKeys();
          return;
        }
      }
    } catch (_) {
      // No native maps in this build; fall through so the page
      // re-enables its vector map instead of skipping it for an
      // overlay that will never appear.
    }
    _mapAssets = const {};
    _pushNativeMapKeys();
  }

  String get _mapKey => _city == 'bj'
      ? (_bjMapType == 'line'
          ? 'bj-line'
          : (_bjMapType == 'plan' ? 'bj-plan' : 'bj-track'))
      : _city;

  Future<String?> _nativeMapTap(double x, double y, double rz) async {
    try {
      final r = await _web.runJavaScriptReturningResult(
        'JSON.stringify(window.metroApp && window.metroApp.mapTapAt ? '
        'window.metroApp.mapTapAt(${x.toStringAsFixed(1)}, '
        '${y.toStringAsFixed(1)}, ${rz.toStringAsFixed(3)}) : null)',
      );
      final v = _decodeMessage(r.toString());
      return v is String ? v : null;
    } catch (_) {
      return null;
    }
  }

  int get _langIndex => _lang == 'zh-Hant' ? 1 : (_lang == 'en' ? 2 : 0);

  // Composition mode history (all on-device, 2026-11-22): builds up
  // to #24 used TLHC (displayWithHybridComposition: false). Two
  // separate symptoms were traced to that path: (1) page scrolling
  // dead - fixed by the EagerGestureRecognizer below, which applies
  // in both modes; (2) map pinch/pan still "特别卡" on #24 - the
  // page coalesces transforms to one per frame, so the cost is
  // rasterising the multi-MB SVG per frame plus TLHC's texture
  // round-trip. Build #25 switches to full Hybrid Composition so
  // the WebView renders to its own surface (see the inline comment
  // at the parameter). Awaiting the user's on-device comparison.
  Widget _buildWebView() {
    final controllerPlatform = _web.platform;
    if (controllerPlatform is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(
          controller: controllerPlatform,
          // Hybrid Composition (2026-11-22, on-device report on
          // 1.0.4beta: map pinch/pan "特别卡"). The page already
          // coalesces pan/zoom to one transform per animation frame;
          // the cost is rasterising the multi-MB city SVG every frame.
          // Under TLHC each of those frames also makes a texture
          // round-trip through Flutter's compositor, which is the
          // bottleneck for full-screen continuous animation. HC gives
          // the WebView its own Android surface, so frames go straight
          // to SurfaceFlinger. The tab bar / chips are Flutter widgets
          // composited above the surface, which HC supports.
          displayWithHybridComposition: true,
          // Input fix (2026-11-22, on-device report on 1.0.4beta:
          // the transfer results screen would not scroll - taps worked,
          // drags never reached the WebView's own scroller). In TLHC
          // the platform view only receives a pointer sequence after
          // the gesture arena settles; with no recognizers registered
          // the WebView lost vertical drags, so the page's fixed
          // overflow scrollers never moved. An EagerGestureRecognizer
          // makes the WebView claim every pointer that starts on it
          // immediately, restoring native in-page scrolling. The tab
          // bar and top chips are separate widgets above the WebView,
          // so pointers starting on them are unaffected.
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<OneSequenceGestureRecognizer>(
              () => EagerGestureRecognizer(),
            ),
          },
        ),
      );
    }
    return WebViewWidget(controller: _web);
  }

  Future<void> _setTab(String key) async {
    setState(() => _tab = key);
    await _web.runJavaScript(
      "window.metroApp && window.metroApp.setTab('$key')",
    );
  }

  // Swipe the tab bar sideways to switch pages (user 2026-11-24).
  // The drag recognizer sits on the bar itself; item taps keep
  // working because the arena only hands the gesture to the drag
  // once it moves horizontally past the touch slop. Swipe left goes
  // to the next tab, right to the previous, clamped at both ends.
  double _tabDragDx = 0;

  void _onTabBarDragUpdate(DragUpdateDetails d) {
    _tabDragDx += d.delta.dx;
  }

  void _onTabBarDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    var dir = 0;
    if (_tabDragDx <= -40 || v <= -300) {
      dir = 1;
    } else if (_tabDragDx >= 40 || v >= 300) {
      dir = -1;
    }
    _tabDragDx = 0;
    if (dir == 0 || !_loaded || _loadError != null) return;
    final i = _tabs.indexWhere((t) => t.key == _tab);
    if (i < 0) return;
    final j = (i + dir).clamp(0, _tabs.length - 1);
    if (j != i) unawaited(_setTab(_tabs[j].key));
  }

  void _onTabBarDragCancel() {
    _tabDragDx = 0;
  }

  // Open the transit app (by Apple id from the web page) in this
  // phone's own app store: Xiaomi -> mimarket://, OPPO ->
  // oppomarket:// (its parameter is `packagename`, not `id`), vivo ->
  // vivomarket://, any other brand -> the generic market:// intent,
  // which the phone's default store answers. If the vendor scheme
  // fails, fall back to the generic market intent, then to the app's
  // 应用宝 web page. The strip patch passes 'city:appleId'
  // (tools/strip_apple_features.py); a bare Apple id from an older
  // page still works. The city is checked first: Wuxi and Fuzhou
  // share one Apple id in the template (see _transitPackagesByCity).
  Future<void> _openStore(String cityAndId) async {
    var city = '';
    var appleId = cityAndId;
    final sep = cityAndId.indexOf(':');
    if (sep >= 0) {
      city = cityAndId.substring(0, sep);
      appleId = cityAndId.substring(sep + 1);
    }
    final pkg = _transitPackagesByCity[city] ?? _transitPackages[appleId];
    if (pkg == null) return;
    var brand = '';
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      brand = '${info.brand} ${info.manufacturer}'.toLowerCase();
    } catch (_) {}
    final candidates = <String>[];
    if (brand.contains('xiaomi') ||
        brand.contains('redmi') ||
        brand.contains('poco')) {
      candidates.add('mimarket://details?id=$pkg');
    } else if (brand.contains('oppo') ||
        brand.contains('realme') ||
        brand.contains('oneplus')) {
      candidates.add('oppomarket://details?packagename=$pkg');
    } else if (brand.contains('vivo') || brand.contains('iqoo')) {
      candidates.add('vivomarket://details?id=$pkg');
    }
    candidates.add('market://details?id=$pkg');
    for (final url in candidates) {
      try {
        if (await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        )) {
          return;
        }
      } catch (_) {}
    }
    try {
      await launchUrl(
        Uri.parse('https://sj.qq.com/appdetail/$pkg'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
  }

  // Location (Android #36, 2026-11-29): the web core's nearby-stations
  // flow first looks for a native 'requestLocation' webkit handler
  // (the iOS shell provides one); the Android shim defines it too
  // (tools/strip_apple_features.py), so the page posts here instead
  // of using HTML5 geolocation. The old HTML5 path depended on the
  // WebView geolocation prompt callback requesting the Android
  // permission from inside the callback - on the user's Xiaomi 15
  // Ultra (Android 16) that request never raises the system dialog
  // (once denied, Android stops showing it and the permission can
  // only be changed in App Settings), so the page could only show
  // its "enable in Settings" message - whose "go to Settings"
  // button was itself dead (openExternal('app-settings') had no
  // handler, see _openExternal). The native bridge fixes both: the
  // permission is requested from a clean Flutter-side user gesture,
  // one fix is fetched here and handed back through the page's own
  // showNearbyStations(lat, lng) / nearbyError(msg) callbacks (which
  // also route the Home City recommendation flow via _locPurpose),
  // and a permanently-denied grant is reported honestly instead of
  // hanging the spinner. Position data is used only on-device for
  // the nearest-station computation and is never sent anywhere.
  Future<void> _requestLocation() async {
    void error(String msg) {
      unawaited(
        _web
            .runJavaScript(
              'window.metroApp && window.metroApp.nearbyError('
              '${jsonEncode(msg)})',
            )
            .catchError((Object _) {}),
      );
    }

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        error('请先开启系统定位服务');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        error('需要定位权限才能查找附近车站，请在系统设置中开启');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      unawaited(
        _web
            .runJavaScript(
              'window.metroApp && window.metroApp.showNearbyStations('
              '${pos.latitude}, ${pos.longitude})',
            )
            .catchError((Object _) {}),
      );
    } catch (_) {
      // No fix (no Play Services on some China-ROM Xiaomis, GPS
      // timeout, ...): report it through the page's own error path
      // instead of leaving the nearby spinner running. The page
      // falls back to its manual list.
      error('无法获取位置，请检查定位服务与权限');
    }
  }

  // Answer the page's launch-time permission query (queryLocPerm):
  // report the current state without prompting, so the Settings
  // 定位 row shows the right state. Called on launch; never
  // requests anything.
  Future<void> _reportLocPerm() async {
    final status = await Permission.location.status;
    final state = status.isGranted
        ? 'granted'
        : (status.isPermanentlyDenied ? 'denied' : 'unknown');
    unawaited(
      _web
          .runJavaScript(
            'window.metroApp && window.metroApp.locPermStatus('
            '${jsonEncode(state)})',
          )
          .catchError((Object _) {}),
    );
  }

  // Open an external URL / app scheme outside the WebView. The page's
  // openExternal() posts {url, fallback} here once the shim defines
  // the openURL handler: airline apps and 12306 (the strip patch
  // rewrites their Apple Store URLs to market:// intents - the
  // cn.12306:// scheme is still tried first), Douyin author profiles
  // (scheme first, https fallback), the GitHub repo link, PDF links.
  // Tries the URL, then the fallback; a market:// URL no store
  // answers falls back to the app's 应用宝 web page. data: URLs (the
  // structure PDF export) have no external handler - leave them
  // alone, as the WebView did before.
  Future<void> _openExternal(Object? message) async {
    if (message is! Map) return;
    final url = message['url']?.toString() ?? '';
    final fallback = message['fallback']?.toString() ?? '';
    // 'app-settings' (Android #36, 2026-11-29): the page's Settings
    // 定位 row and the map's location message use this pseudo-URL
    // to open the app's system Settings page (where the location
    // permission lives on Android). url_launcher cannot open it -
    // the bare scheme fails silently, which is why the row "点不开"
    // and the permission prompt "无法拉起" on the user's Xiaomi 15
    // Ultra: the only recovery path was dead. Route it to the
    // system's app-settings screen instead.
    if (url == 'app-settings') {
      try {
        await openAppSettings();
      } catch (_) {}
      return;
    }
    if (url.startsWith('data:')) return;
    final candidates = <String>[];
    if (url.isNotEmpty) candidates.add(url);
    if (fallback.isNotEmpty && fallback != url) candidates.add(fallback);
    if (url.startsWith('market://')) {
      final pkg = Uri.parse(url).queryParameters['id'];
      if (pkg != null && pkg.isNotEmpty) {
        candidates.add('https://sj.qq.com/appdetail/$pkg');
      }
    }
    for (final candidate in candidates) {
      try {
        if (await launchUrl(
          Uri.parse(candidate),
          mode: LaunchMode.externalApplication,
        )) {
          return;
        }
      } catch (_) {}
    }
  }

  Future<bool> _handleBack() async {
    try {
      final handled = await _web.runJavaScriptReturningResult(
        'window.metroApp ? window.metroApp.goBack() : false',
      );
      return handled == true || handled == 'true';
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final systemDark =
        MediaQuery.of(context).platformBrightness == Brightness.dark;
    final dark = _dark || (systemDark && !_loaded);
    // Load-failure card body, shared by the plain and glass versions
    // of the error dialog below (_loadError is null only when the
    // dialog is not shown, so the '' fallback never renders).
    final loadErrorBody = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          '页面加载失败',
          style: TextStyle(color: Colors.amber, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Text(
          _loadError ?? '',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
          ),
        ),
        TextButton(
          onPressed: () {
            setState(() {
              _loadError = null;
              _loaded = false;
            });
            _web.loadFlutterAsset('assets/web/index.html');
          },
          child: const Text('重试'),
        ),
      ],
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (!await _handleBack()) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        // Page background colour: visible only in the status-bar
        // strip (below) and while the page loads.
        backgroundColor: dark ? const Color(0xFF0C0F16) : Colors.white,
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                dark ? Brightness.light : Brightness.dark,
            statusBarBrightness: dark ? Brightness.dark : Brightness.light,
          ),
          child: Stack(
            children: [
              // The WebView starts BELOW the system status bar
              // (2026-11-23, user's screenshot: '和状态栏冲突'). The
              // web core positions its top UI with
              // env(safe-area-inset-top), which is always 0 in an
              // Android WebView, so the page's header row (city
              // capsule + search pill) slid under the status bar and
              // collided with the clock/icons. iOS reports the real
              // inset to WKWebView; on Android the shell insets the
              // view instead - same visual result. The strip above
              // shows the Scaffold's page-coloured background and the
              // status icons take the matching brightness.
              Positioned(
                left: 0,
                right: 0,
                top: MediaQuery.of(context).padding.top,
                bottom: 0,
                child: _buildWebView(),
              ),
              // Native raster overlay (opt-in, default OFF): only
              // built while the user enabled it in Settings, the
              // map tab is showing, and a packaged raster exists
              // for the city / Beijing map type. Otherwise the map
              // tab is the WebView's own vector map (jsDelivr fetch,
              // IndexedDB cache, smooth-zoom shim) and this layer
              // does not exist at all — no decode, no touch
              // interception. While active, the page skips
              // installing its SVG (nativeMapActive in the web
              // core), so the two never render stacked.
              if (_kUseNativeMap &&
                  _nativeMapOn &&
                  _loaded &&
                  _loadError == null &&
                  _tab == 'map' &&
                  _mapAssets != null &&
                  _mapAssets![_mapKey] != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: MediaQuery.of(context).padding.top,
                  bottom: 0,
                  child: NativeMapView(
                    key: ValueKey('nativemap-$_mapKey'),
                    asset: _mapAssets![_mapKey]!,
                    dark: dark,
                    accent: _accent,
                    cityLabel:
                        (_cityNames[_city] ?? _cityNames['bj']!)[_langIndex],
                    searchLabel: _searchLabels[_langIndex],
                    startLabel: _startLabels[_langIndex],
                    destLabel: _destLabels[_langIndex],
                    // Open the web city list directly: showCityMenu
                    // is the iOS-shell entry (its no-handler web
                    // fallback is patched by the strip script, but
                    // naming the destination here keeps the capsule
                    // correct regardless of that patch).
                    onCapsuleTap: () => unawaited(
                      _web.runJavaScript(
                        'window.metroApp && (window.metroApp.setTab(\'more\'),'
                        'window.metroApp.openSubPage(\'showCitySub\'))',
                      ),
                    ),
                    onSearchTap: () => unawaited(
                      _web.runJavaScript(
                        'window.metroApp && window.metroApp.openStations()',
                      ),
                    ),
                    onTapSvg: _nativeMapTap,
                    onSetEndpoint: (which) => unawaited(
                      _web.runJavaScript(
                        "window.metroApp && window.metroApp.mapSetEndpoint('$which')",
                      ),
                    ),
                    onDismissCard: () => unawaited(
                      _web.runJavaScript(
                        'window.metroApp && (window.metroApp.mapCard = null)',
                      ),
                    ),
                  ),
                ),
            if (!_loaded && _loadError == null)
              const Center(
                child: CircularProgressIndicator(color: Colors.white70),
              ),
            // Shown only if the main frame fails to load: the error
            // text and a retry button, instead of an endless spinner.
            if (_loadError != null)
              Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 32),
                  child: _liquidGlass
                      ? GlassSurface(
                          borderRadius: GlassTokens.panelRadius,
                          blurSigma: GlassTokens.panelBlur,
                          tint: Colors.black,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: loadErrorBody,
                          ),
                        )
                      : Container(
                          padding: const EdgeInsets.all(16),
                          color: const Color(0xCC000000),
                          child: loadErrorBody,
                        ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  behavior: HitTestBehavior.deferToChild,
                  onHorizontalDragUpdate: _onTabBarDragUpdate,
                  onHorizontalDragEnd: _onTabBarDragEnd,
                  onHorizontalDragCancel: _onTabBarDragCancel,
                  child: _GlassTabBar(
                    tabs: _tabs,
                    current: _tab,
                    langIndex: _langIndex,
                    dark: dark,
                    accent: _accent,
                    liquidGlass: _liquidGlass,
                    quality: _glassQuality,
                    onTap: _setTab,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Floating Liquid-Glass-style tab bar.
///
/// Android has no system Liquid Glass (that material is Apple's), so
/// this reproduces its look with Flutter's compositor: a capsule
/// floating over the content, real-time backdrop blur + saturation, a
/// translucent tint, a bright top edge highlight and a soft drop
/// shadow.
///
/// Two render paths, one switch: when the Liquid Glass switch in
/// Settings is OFF (default), the bar is the near-opaque 0.88 fill
/// from the 2026-11-22 load-reduction round (no filter, no shader).
/// When it is ON, the bar is wrapped in `liquid_glass_fx`'s
/// LiquidGlass, which adds real edge refraction — the custom
/// specular edge and the opaque fill are dropped, since the shader
/// draws the rim itself.
class _GlassTabBar extends StatelessWidget {
  const _GlassTabBar({
    required this.tabs,
    required this.current,
    required this.langIndex,
    required this.dark,
    required this.accent,
    required this.liquidGlass,
    required this.quality,
    required this.onTap,
  });

  final List<_TabSpec> tabs;
  final String current;
  final int langIndex;
  final bool dark;
  final Color accent;
  final bool liquidGlass;
  final LiquidGlassQuality quality;
  final void Function(String key) onTap;

  @override
  Widget build(BuildContext context) {
    final tint = dark ? const Color(0xFF1C1C1E) : Colors.white;
    final labelColor = dark ? Colors.white70 : Colors.black54;
    final tabRow = Row(
      children: [
        for (final tab in tabs)
          Expanded(
            child: _GlassTabItem(
              spec: tab,
              label: tab.labels[langIndex],
              selected: tab.key == current,
              accent: accent,
              labelColor: labelColor,
              onTap: () => onTap(tab.key),
            ),
          ),
      ],
    );
    if (liquidGlass) {
      // Liquid glass ON: one shader surface in the whole shell
      // (62px strip). The shader provides refraction + rim, so the
      // custom specular edge and the 0.88 fill are not rendered.
      return SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.45 : 0.22),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: GlassSurface(
            borderRadius: 32,
            blurSigma: GlassTokens.barBlur,
            tint: tint,
            liquid: true,
            quality: quality,
            child: SizedBox(height: 62, child: tabRow),
          ),
        ),
      );
    }
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.45 : 0.22),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          // Load reduction (2026-11-22): no BackdropFilter here. The
          // live blur re-sampled the WebView backdrop on every frame
          // the map moved - a steady GPU tax that contributed to the
          // freeze on the user's low-end phone. A near-opaque
          // translucent fill keeps the floating-bar look at a
          // fraction of the cost.
          child: Container(
              height: 62,
              decoration: BoxDecoration(
                color: tint.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(
                  color: Colors.white.withValues(alpha: dark ? 0.22 : 0.55),
                  width: 1,
                ),
              ),
              child: Stack(
                children: [
                  // Specular top edge - the bright rim that sells the
                  // glass look.
                  Positioned(
                    top: 0,
                    left: 24,
                    right: 24,
                    child: Container(
                      height: 1.2,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.white.withValues(alpha: 0),
                            Colors.white.withValues(alpha: dark ? 0.35 : 0.8),
                            Colors.white.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                  tabRow,
                ],
              ),
            ),
        ),
      ),
    );
  }
}

class _GlassTabItem extends StatelessWidget {
  const _GlassTabItem({
    required this.spec,
    required this.label,
    required this.selected,
    required this.accent,
    required this.labelColor,
    required this.onTap,
  });

  final _TabSpec spec;
  final String label;
  final bool selected;
  final Color accent;
  final Color labelColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? accent : labelColor;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.16)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.memory(
              tabIconBytes[spec.iconKey]!,
              width: 24,
              height: 24,
              color: color,
              colorBlendMode: BlendMode.srcIn,
              filterQuality: FilterQuality.medium,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
