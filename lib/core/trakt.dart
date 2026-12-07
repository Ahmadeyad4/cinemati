import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'models.dart';

/// تخزين جلسة Trakt محلياً (التوكنات + اسم المستخدم + وقت آخر مزامنة)
class TraktStore {
  static late Box _box;

  /// التوكنات (حسّاسة) تُخزَّن مشفّرة بـ Android Keystore عبر flutter_secure_storage،
  /// وتُحمَّل مرة وحدة بالذاكرة عند التشغيل حتى تبقى القراءة المتزامنة (getter) كما هي.
  /// باقي البيانات (قوائم، كاش، إعدادات) تبقى بـ Hive لأنها غير حسّاسة.
  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _kAccess = 'trakt_access';
  static const _kRefresh = 'trakt_refresh';
  static const _kExpires = 'trakt_expires_at';

  static String _access = '';
  static String _refresh = '';
  static int _expiresAt = 0;

  static Future<void> init() async {
    _box = await Hive.openBox('trakt');
    await _loadSecure();
    await _migrateFromHive();
  }

  static Future<void> _loadSecure() async {
    try {
      _access = await _secure.read(key: _kAccess) ?? '';
      _refresh = await _secure.read(key: _kRefresh) ?? '';
      _expiresAt = int.tryParse(await _secure.read(key: _kExpires) ?? '') ?? 0;
    } catch (_) {
      // مفتاح التشفير تالف أو غير متاح (مثلاً بعد استعادة نسخة احتياطية على جهاز جديد):
      // نمسح المخزن التالف ونطلب تسجيل دخول جديد بدل ما يسكّر التطبيق.
      _access = '';
      _refresh = '';
      _expiresAt = 0;
      try {
        await _secure.deleteAll();
      } catch (_) {}
    }
  }

  /// ترحيل لمرة وحدة: التوكنات القديمة كانت نصاً صريحاً بـ Hive، ننقلها للتخزين المشفّر ونمسحها.
  /// ما نمسحها من Hive إلا بعد ما نتأكد أن الكتابة بالمخزن المشفّر نجحت.
  static Future<void> _migrateFromHive() async {
    final oldAccess = _box.get('access') as String?;
    if (oldAccess == null) return;
    if (_access.isEmpty && oldAccess.isNotEmpty) {
      final oldRefresh = (_box.get('refresh') as String?) ?? '';
      final oldExp = ((_box.get('expiresAt') as num?) ?? 0).toInt();
      try {
        await _secure.write(key: _kAccess, value: oldAccess);
        await _secure.write(key: _kRefresh, value: oldRefresh);
        await _secure.write(key: _kExpires, value: '$oldExp');
        _access = oldAccess;
        _refresh = oldRefresh;
        _expiresAt = oldExp;
      } catch (_) {
        return; // فشل: نترك النسخة القديمة ونعيد المحاولة بالتشغيل الجاي
      }
    }
    await _box.delete('access');
    await _box.delete('refresh');
    await _box.delete('expiresAt');
  }

  static String get accessToken => _access;
  static String get refreshToken => _refresh;
  static int get expiresAt => _expiresAt;
  static String get username => _box.get('user', defaultValue: '') as String;
  static int get lastSync => (_box.get('lastSync', defaultValue: 0) as num).toInt();
  static Future<void> setLastSync(int v) => _box.put('lastSync', v);
  static Future<void> setUsername(String v) => _box.put('user', v);

  /// آخر اسم/صورة سحبناهم من Trakt (حتى ما نمسح تعديلات المستخدم المحلية)
  static String get impName => _box.get('impName', defaultValue: '') as String;
  static Future<void> setImpName(String v) => _box.put('impName', v);
  static String get impPhotoUrl => _box.get('impPhotoUrl', defaultValue: '') as String;
  static Future<void> setImpPhotoUrl(String v) => _box.put('impPhotoUrl', v);
  static String get impPhotoPath => _box.get('impPhotoPath', defaultValue: '') as String;
  static Future<void> setImpPhotoPath(String v) => _box.put('impPhotoPath', v);

  /// القوائم المخصصة اللي تظهر بالشاشة الرئيسية (ids)، وصف ترشيحات Trakt
  static List<int> get homeLists {
    try {
      final r = getRaw('homeLists');
      if (r.isEmpty) return [];
      return [for (final e in (jsonDecode(r) as List)) (e as num).toInt()];
    } catch (_) {
      return [];
    }
  }

  static Future<void> setHomeLists(List<int> v) => putRaw('homeLists', jsonEncode(v));
  static bool get homeRecs => _box.get('homeRecs', defaultValue: false) as bool;
  static Future<void> setHomeRecs(bool v) => _box.put('homeRecs', v);
  static bool get homeCalendar => _box.get('homeCalendar', defaultValue: false) as bool;
  static Future<void> setHomeCalendar(bool v) => _box.put('homeCalendar', v);
  static bool get homeUpNext => _box.get('homeUpNext', defaultValue: true) as bool;
  static Future<void> setHomeUpNext(bool v) => _box.put('homeUpNext', v);
  static bool get homeHideWatched => _box.get('homeHide', defaultValue: true) as bool;
  static Future<void> setHomeHideWatched(bool v) => _box.put('homeHide', v);

  /// تخزين نصوص خام (كاش المشاهدة وطابور الإرسال). تنمسح كلها عند تسجيل الخروج.
  static String getRaw(String k) => _box.get(k, defaultValue: '') as String;
  static Future<void> putRaw(String k, String v) => _box.put(k, v);

  static Future<void> saveTokens(Map j) async {
    final created = (j['created_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final ttl = (j['expires_in'] as num?)?.toInt() ?? 7776000;
    // الذاكرة أولاً: الجلسة الحالية تشتغل حتى لو فشلت الكتابة المشفّرة
    _access = j['access_token'] as String;
    _refresh = j['refresh_token'] as String;
    _expiresAt = (created + ttl) * 1000;
    try {
      await _secure.write(key: _kAccess, value: _access);
      await _secure.write(key: _kRefresh, value: _refresh);
      await _secure.write(key: _kExpires, value: '$_expiresAt');
    } catch (_) {}
  }

  static Future<void> clear() async {
    _access = '';
    _refresh = '';
    _expiresAt = 0;
    try {
      await _secure.delete(key: _kAccess);
      await _secure.delete(key: _kRefresh);
      await _secure.delete(key: _kExpires);
    } catch (_) {}
    await _box.clear();
  }
}

class DeviceCode {
  final String deviceCode;
  final String userCode;
  final String url;
  final int expiresIn;
  final int interval;
  const DeviceCode(this.deviceCode, this.userCode, this.url, this.expiresIn, this.interval);
}

/// عنصر راجع من Trakt (فيلم أو مسلسل) بمعرّفاته
class TraktEntry {
  final String type; // movie | series (بنفس تسمية التطبيق)
  final String title;
  final int? year;
  final int? tmdb;
  final String? imdb;
  final int listedAt; // ms
  const TraktEntry(this.type, this.title, this.year, this.tmdb, this.imdb, this.listedAt);

  /// المفاتيح المحتملة لهذا العنصر بنفس صيغة WatchlistStore
  List<String> get keys => [
        if (tmdb != null) '$type:tmdb:$tmdb',
        if (imdb != null) '$type:id:$imdb',
      ];
}

/// حلقة قادمة من تقويم Trakt
class TraktCalendarItem {
  final TraktEntry show;
  final int season;
  final int number;
  final DateTime airs;
  const TraktCalendarItem(this.show, this.season, this.number, this.airs);
}

class TraktList {
  final int id;
  final String name;
  final int count;
  final String description;
  final String privacy; // private | friends | public
  const TraktList(this.id, this.name, this.count, [this.description = '', this.privacy = 'private']);
}

class TraktException implements Exception {
  final String message;
  TraktException(this.message);
  @override
  String toString() => message;
}

/// Trakt API. المفاتيح تتمرر وقت البناء:
/// --dart-define=TRAKT_CLIENT_ID=xxx --dart-define=TRAKT_CLIENT_SECRET=yyy
class Trakt {
  static const clientId = String.fromEnvironment('TRAKT_CLIENT_ID');
  static const clientSecret = String.fromEnvironment('TRAKT_CLIENT_SECRET');
  static const _redirectEnv = String.fromEnvironment('TRAKT_REDIRECT_URI');
  static const _base = 'https://api.trakt.tv';

  /// كل مسارات OAuth (device, token, revoke) تروح لـ auth.trakt.tv، والباقي لـ api.trakt.tv
  static const _authBase = 'https://auth.trakt.tv';

  /// التطبيقات الجديدة على Trakt ما عندها Client Secret (PKCE فقط)، فيكفي الـ Client ID.
  /// إذا التطبيق قديم وعنده secret نرسله، وإلا نتركه.
  static bool get configured => clientId.isNotEmpty;

  static String get _redirect => _redirectEnv.isEmpty ? 'urn:ietf:wg:oauth:2.0:oob' : _redirectEnv;
  static Map<String, String> get _secretField => clientSecret.isEmpty ? const {} : {'client_secret': clientSecret};
  static bool get loggedIn => TraktStore.accessToken.isNotEmpty;

  static Map<String, String> _headers({bool auth = true}) => {
        'Content-Type': 'application/json',
        'trakt-api-version': '2',
        'trakt-api-key': clientId,
        if (auth && loggedIn) 'Authorization': 'Bearer ${TraktStore.accessToken}',
      };

  static Future<http.Response> _send(String method, String path,
      {Object? body, bool auth = true, bool oauthHost = false}) async {
    final uri = Uri.parse('${oauthHost ? _authBase : _base}$path');
    final req = http.Request(method, uri)..headers.addAll(_headers(auth: auth));
    if (body != null) req.body = jsonEncode(body);
    // سحب كل المشاهَد (/sync/watched/*) رد كبير ويتأخر عند الأرشيف الطويل: مهلة أطول حتى ما يفشل بصمت
    final big = method == 'GET' && path.startsWith('/sync/watched');
    final wait = Duration(seconds: big ? 90 : 20);
    final streamed = await req.send().timeout(wait);
    final res = http.Response.fromStream(streamed);
    return big ? res.timeout(wait) : res;
  }

  // ───────────── تسجيل الدخول (Device Code) ─────────────

  static Future<DeviceCode> startLogin() async {
    if (!configured) throw TraktException('مفتاح Trakt (TRAKT_CLIENT_ID) غير موجود بالبناء');
    final r = await _send('POST', '/oauth/device/code', body: {'client_id': clientId}, auth: false, oauthHost: true);
    if (r.statusCode != 200) throw TraktException('Trakt ${r.statusCode}');
    final j = jsonDecode(r.body) as Map;
    return DeviceCode(
      j['device_code'] as String,
      j['user_code'] as String,
      j['verification_url'] as String? ?? 'https://auth.trakt.tv/activate',
      (j['expires_in'] as num).toInt(),
      (j['interval'] as num?)?.toInt() ?? 5,
    );
  }

  /// ينتظر المستخدم يفعّل الرمز. يرجع true عند النجاح، false عند الإلغاء.
  static Future<bool> pollLogin(DeviceCode c, {required bool Function() cancelled}) async {
    var interval = c.interval;
    final deadline = DateTime.now().add(Duration(seconds: c.expiresIn));
    while (DateTime.now().isBefore(deadline)) {
      await Future.delayed(Duration(seconds: interval));
      if (cancelled()) return false;
      final r = await _send(
        'POST',
        '/oauth/device/token',
        body: {'code': c.deviceCode, 'client_id': clientId, ..._secretField},
        auth: false,
        oauthHost: true,
      );
      switch (r.statusCode) {
        case 200:
          await TraktStore.saveTokens(jsonDecode(r.body) as Map);
          try {
            final u = await _send('GET', '/users/settings');
            final name = ((jsonDecode(u.body) as Map)['user'] as Map)['username'] as String?;
            if (name != null) await TraktStore.setUsername(name);
          } catch (_) {}
          return true;
        case 400: // لسا ما فعّل
          break;
        case 429: // بطّئ
          interval += 1;
          break;
        case 404:
        case 409:
          throw TraktException('الرمز غير صحيح أو مستخدم');
        case 410:
          throw TraktException('انتهت صلاحية الرمز، جرّب مرة ثانية');
        case 418:
          throw TraktException('تم رفض التفعيل');
        default:
          throw TraktException('Trakt ${r.statusCode}');
      }
    }
    throw TraktException('انتهت صلاحية الرمز، جرّب مرة ثانية');
  }

  static Future<void> logout() async {
    final t = TraktStore.accessToken;
    if (t.isNotEmpty) {
      try {
        await _send('POST', '/oauth/revoke',
            body: {'token': t, 'client_id': clientId, ..._secretField}, auth: false, oauthHost: true);
      } catch (_) {}
    }
    await TraktStore.clear();
  }

  static Future<void>? _refreshing;

  /// Refresh token يستخدم مرة وحدة بس: لازم طلب تجديد واحد بنفس الوقت،
  /// وإلا الطلب الثاني يفشل ويطلعنا من الحساب.
  static Future<void> _refreshIfNeeded() {
    if (!loggedIn) return Future.value();
    final soon = DateTime.now().millisecondsSinceEpoch + const Duration(days: 2).inMilliseconds;
    if (TraktStore.expiresAt > soon) return Future.value();
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  static Future<void> _doRefresh() async {
    final r = await _send(
      'POST',
      '/oauth/token',
      body: {
        'refresh_token': TraktStore.refreshToken,
        'client_id': clientId,
        ..._secretField,
        'redirect_uri': _redirect,
        'grant_type': 'refresh_token',
      },
      auth: false,
      oauthHost: true,
    );
    if (r.statusCode == 200) {
      await TraktStore.saveTokens(jsonDecode(r.body) as Map);
    } else if (r.statusCode == 401 || r.statusCode == 400) {
      await TraktStore.clear(); // انتهت الجلسة (أو توكن قديم)، لازم يسجل دخول من جديد
      throw TraktException('انتهت جلسة Trakt، سجّل الدخول مرة ثانية');
    }
  }

  static Future<dynamic> _api(String method, String path, {Object? body, String? limitMessage}) async {
    if (!loggedIn) throw TraktException('غير مسجّل دخول');
    await _refreshIfNeeded();
    final r = await _send(method, path, body: body);
    if (r.statusCode == 401) {
      await TraktStore.clear();
      throw TraktException('انتهت جلسة Trakt، سجّل الدخول مرة ثانية');
    }
    if (r.statusCode == 420 && limitMessage != null) throw TraktException(limitMessage);
    if (r.statusCode == 420 || r.statusCode == 429) throw TraktException('حدّ Trakt: انتظر قليلاً وجرّب');
    if (r.statusCode < 200 || r.statusCode >= 300) throw TraktException('Trakt ${r.statusCode}');
    if (r.body.isEmpty) return null;
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  /// طلبات عامة (تستخدمها مزامنة المشاهدة والـ scrobble)
  static Future<dynamic> get(String path) => _api('GET', path);
  static Future<dynamic> post(String path, Object body) => _api('POST', path, body: body);
  static Future<dynamic> put(String path, Object body) => _api('PUT', path, body: body);
  static Future<dynamic> delete(String path) => _api('DELETE', path);

  /// يسحب قائمة كاملة من Trakt. الطلب الأول بدون أي بارامتر (مثل قبل)، وإذا Trakt رجّع
  /// بالهيدر (X-Pagination-Page-Count) إن كو أكثر من صفحة، نجيب الباقي بنفس حجم الصفحة.
  static Future<List<dynamic>> getAll(String path) async {
    if (!loggedIn) throw TraktException('غير مسجّل دخول');
    await _refreshIfNeeded();
    final out = <dynamic>[];
    var pages = 1;
    var limit = 0;
    for (var page = 1; page <= pages && page <= 200; page++) {
      var p = path;
      if (page > 1) p = '$path${path.contains('?') ? '&' : '?'}page=$page&limit=$limit';
      final r = await _send('GET', p);
      if (r.statusCode == 401) {
        await TraktStore.clear();
        throw TraktException('انتهت جلسة Trakt، سجّل الدخول مرة ثانية');
      }
      if (r.statusCode == 420 || r.statusCode == 429) throw TraktException('حدّ Trakt: انتظر قليلاً وجرّب');
      if (r.statusCode < 200 || r.statusCode >= 300) throw TraktException('Trakt ${r.statusCode}');
      final j = r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
      if (j is List) out.addAll(j);
      if (page == 1) {
        pages = int.tryParse(r.headers['x-pagination-page-count'] ?? '') ?? 1;
        limit = int.tryParse(r.headers['x-pagination-limit'] ?? '') ?? (j is List ? j.length : 0);
        if (limit <= 0) break;
      }
    }
    return out;
  }

  // ───────────── مساعدات المعرّفات ─────────────

  static Map<String, dynamic>? _ids(MetaItem i) {
    if (i.isTmdb) {
      final n = int.tryParse(i.id);
      return n == null ? null : {'tmdb': n};
    }
    return i.id.startsWith('tt') ? {'imdb': i.id} : null;
  }

  static Map<String, List> _body(Iterable<MetaItem> items) {
    final movies = <Map>[], shows = <Map>[];
    for (final i in items) {
      final ids = _ids(i);
      if (ids == null) continue;
      (i.type == 'series' ? shows : movies).add({'ids': ids});
    }
    return {
      if (movies.isNotEmpty) 'movies': movies,
      if (shows.isNotEmpty) 'shows': shows,
    };
  }

  static List<TraktEntry> _entries(dynamic data) {
    final out = <TraktEntry>[];
    for (final x in (data as List? ?? const [])) {
      if (x is! Map) continue;
      final t = x['type'];
      if (t != 'movie' && t != 'show') continue;
      final m = x[t] as Map?;
      if (m == null) continue;
      final ids = (m['ids'] as Map?) ?? const {};
      out.add(TraktEntry(
        t == 'show' ? 'series' : 'movie',
        (m['title'] ?? '').toString(),
        (m['year'] as num?)?.toInt(),
        (ids['tmdb'] as num?)?.toInt(),
        ids['imdb'] as String?,
        DateTime.tryParse('${x['listed_at'] ?? ''}')?.millisecondsSinceEpoch ?? 0,
      ));
    }
    return out;
  }

  /// بيانات حساب Trakt (name, username, images.avatar.full)
  static Future<Map?> profile() async {
    final j = await _api('GET', '/users/settings');
    return (j as Map?)?['user'] as Map?;
  }

  // ───────────── المفضلة (Watchlist) ─────────────

  static Future<List<TraktEntry>> watchlist() async => _entries(await getAll('/sync/watchlist?extended=min'));

  static Future<void> addAllToWatchlist(Iterable<MetaItem> items) async {
    final b = _body(items);
    if (b.isNotEmpty) await _api('POST', '/sync/watchlist', body: b);
  }

  /// يرسل تغيير واحد بالخلفية. أي فشل يتجاهل (المزامنة القادمة تلحقه).
  static void pushWatchlist(MetaItem i, bool add) {
    if (!loggedIn) return;
    final b = _body([i]);
    if (b.isEmpty) return;
    _api('POST', add ? '/sync/watchlist' : '/sync/watchlist/remove', body: b).catchError((_) {});
  }

  // ───────────── القوائم المخصصة ─────────────

  static Future<List<TraktList>> lists() async {
    final data = await _api('GET', '/users/me/lists') as List;
    return [
      for (final x in data)
        TraktList(
          ((x['ids'] as Map)['trakt'] as num).toInt(),
          (x['name'] ?? '').toString(),
          (x['item_count'] as num?)?.toInt() ?? 0,
          (x['description'] ?? '').toString(),
          (x['privacy'] ?? 'private').toString(),
        )
    ];
  }

  static Future<List<TraktEntry>> listItems(int listId) async =>
      _entries(await _api('GET', '/users/me/lists/$listId/items?extended=min'));

  /// حلقات مسلسلاتك (اللي تتابعها) خلال الأيام الجاية، كل مسلسل مرة وحدة (أقرب حلقة)
  /// onePerShow=false: كل الحلقات القادمة بالمدة (للتنبيهات)، مو بس أقرب حلقة لكل مسلسل
  static Future<List<TraktCalendarItem>> calendar({int days = 7, bool onePerShow = true}) async {
    final n = DateTime.now().toUtc();
    final d = '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
    final data = await _api('GET', '/calendars/my/shows/$d/$days') as List? ?? const [];
    final out = <TraktCalendarItem>[];
    final seen = <String>{};
    for (final x in data) {
      if (x is! Map) continue;
      final show = x['show'] as Map?;
      final ep = x['episode'] as Map?;
      final airs = DateTime.tryParse('${x['first_aired'] ?? ''}');
      final s = (ep?['season'] as num?)?.toInt();
      final e = (ep?['number'] as num?)?.toInt();
      if (show == null || airs == null || s == null || e == null) continue;
      final ids = (show['ids'] as Map?) ?? const {};
      final key = '${ids['trakt'] ?? show['title']}';
      if (onePerShow && !seen.add(key)) continue;
      out.add(TraktCalendarItem(
        TraktEntry('series', (show['title'] ?? '').toString(), (show['year'] as num?)?.toInt(),
            (ids['tmdb'] as num?)?.toInt(), ids['imdb'] as String?, 0),
        s,
        e,
        airs,
      ));
    }
    out.sort((a, b) => a.airs.compareTo(b.airs));
    return out;
  }

  /// ترشيحات Trakt الشخصية. type: movie | series
  static Future<List<TraktEntry>> recommendations(String type) async {
    final data = await _api('GET', '/recommendations/${type == 'series' ? 'shows' : 'movies'}?limit=20') as List? ?? const [];
    final out = <TraktEntry>[];
    for (final m in data) {
      if (m is! Map) continue;
      final ids = (m['ids'] as Map?) ?? const {};
      out.add(TraktEntry(
        type,
        (m['title'] ?? '').toString(),
        (m['year'] as num?)?.toInt(),
        (ids['tmdb'] as num?)?.toInt(),
        ids['imdb'] as String?,
        0,
      ));
    }
    return out;
  }

  static Future<void> addToList(int listId, MetaItem i) async {
    final b = _body([i]);
    if (b.isEmpty) throw TraktException('هذا العنوان ما له معرّف يدعمه Trakt');
    await _api('POST', '/users/me/lists/$listId/items', body: b, limitMessage: 'وصلت للحد الأعلى لعدد العناصر بهذه القائمة (حدّ حسابك على Trakt)');
  }

  // ───────────── إدارة القوائم (إنشاء / تعديل / حذف) ─────────────

  static const _limitLists = 'وصلت للحد الأعلى لعدد القوائم بحسابك على Trakt';

  static Future<void> createList(String name, {String description = '', bool isPrivate = true}) async {
    final n = name.trim();
    if (n.isEmpty) throw TraktException('اكتب اسم القائمة');
    await _api('POST', '/users/me/lists',
        body: {
          'name': n,
          'description': description.trim(),
          'privacy': isPrivate ? 'private' : 'public',
          'display_numbers': false,
          'allow_comments': true,
        },
        limitMessage: _limitLists);
  }

  static Future<void> updateList(int listId, {required String name, String description = '', bool isPrivate = true}) async {
    final n = name.trim();
    if (n.isEmpty) throw TraktException('اكتب اسم القائمة');
    await _api('PUT', '/users/me/lists/$listId',
        body: {
          'name': n,
          'description': description.trim(),
          'privacy': isPrivate ? 'private' : 'public',
        });
  }

  /// يحذف القائمة من حسابك على Trakt (مع عناصرها)
  static Future<void> deleteList(int listId) => _api('DELETE', '/users/me/lists/$listId');

  /// يحذف عنصراً (فيلم أو مسلسل) من قائمة
  static Future<void> removeFromList(int listId, TraktEntry e) async {
    final ids = <String, dynamic>{
      if (e.imdb != null) 'imdb': e.imdb,
      if (e.tmdb != null) 'tmdb': e.tmdb,
    };
    if (ids.isEmpty) throw TraktException('هذا العنصر ما له معرّف يدعمه Trakt');
    await _api('POST', '/users/me/lists/$listId/items/remove', body: {
      e.type == 'series' ? 'shows' : 'movies': [
        {'ids': ids},
      ],
    });
  }
}
