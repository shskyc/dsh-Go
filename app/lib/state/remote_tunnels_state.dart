// 电脑端「扫码登录」二维码里随带的访问入口（隧道）列表。
//
// 二维码 payload 的 `endpoints` 形如 [{kind:"cloud", url:"http://…?token=…"}, …]，
// kind 目前有 lan / cloud / zeronews / natapp 四种。这些是电脑端 DSH Web 的访问
// 地址，不是 DSH Remote Server；这里只把列表存下来，给「远程主机」页的「隧道」区
// 显示名字与健康状况，不拿它们去登录或切换 Remote 服务器。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class RemoteTunnel {
  const RemoteTunnel({required this.kind, required this.url});

  /// lan / cloud / zeronews / natapp。
  final String kind;

  /// 完整 origin，例如 http://111.229.241.101:18471。
  final String url;

  /// 去掉路径/末尾斜杠的 origin，用于和当前服务器地址比较。
  String get origin {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url.replaceAll(RegExp(r'/+$'), '');
    final scheme = uri.scheme.toLowerCase();
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '$scheme://${uri.host}$port';
  }

  /// 展示用的链接：去掉 query / fragment。扫码给的登录 token 在 query 里，
  /// 详情弹框里不能把它露出来。
  String get safeUrl {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url.split('?').first.split('#').first;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
    ).toString();
  }

  Map<String, Object?> toJson() => {'kind': kind, 'url': url};

  static RemoteTunnel? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final url = raw['url'];
    if (kind is! String || url is! String) return null;
    if (kind.trim().isEmpty || url.trim().isEmpty) return null;
    return RemoteTunnel(kind: kind.trim(), url: url.trim());
  }
}

@immutable
class RemoteTunnelsState {
  const RemoteTunnelsState({this.tunnels = const [], this.loaded = false});

  final List<RemoteTunnel> tunnels;
  final bool loaded;
}

class RemoteTunnelsController extends Notifier<RemoteTunnelsState> {
  static const _key = 'remote_tunnels_v1';

  @override
  RemoteTunnelsState build() {
    unawaited(_load());
    return const RemoteTunnelsState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) {
        state = const RemoteTunnelsState(loaded: true);
        return;
      }
      final decoded = jsonDecode(raw);
      final list = <RemoteTunnel>[];
      if (decoded is Map) {
        final items = decoded['tunnels'];
        if (items is List) {
          for (final item in items) {
            final t = RemoteTunnel.tryParse(item);
            if (t != null) list.add(t);
          }
        }
        state = RemoteTunnelsState(tunnels: List.unmodifiable(list), loaded: true);
        return;
      }
      state = const RemoteTunnelsState(loaded: true);
    } catch (_) {
      state = const RemoteTunnelsState(loaded: true);
    }
  }

  Future<void> _persist(RemoteTunnelsState next) async {
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'tunnels': [for (final t in next.tunnels) t.toJson()],
        }),
      );
    } catch (_) {
      // 存不下也不影响当前会话使用。
    }
  }

  /// 扫码登录成功后调用：记住电脑给的入口。
  Future<void> remember({required List<({String kind, String url})> endpoints}) async {
    final list = <RemoteTunnel>[
      for (final e in endpoints)
        if (e.kind.trim().isNotEmpty && e.url.trim().isNotEmpty) RemoteTunnel(kind: e.kind.trim(), url: e.url.trim()),
    ];
    await _persist(RemoteTunnelsState(tunnels: List.unmodifiable(list), loaded: true));
  }
}

final remoteTunnelsProvider = NotifierProvider<RemoteTunnelsController, RemoteTunnelsState>(
  RemoteTunnelsController.new,
);

// ── 扫码时记住的账号（删除 DSH Remote 主机时向服务器换 token 用）────────────────

const _credentialKey = 'dsh_remote_tunnel_login_v1';
const _secure = FlutterSecureStorage();

Future<void> saveTunnelCredentials({required String email, required String password}) async {
  try {
    await _secure.write(key: _credentialKey, value: jsonEncode({'email': email, 'password': password}));
  } catch (_) {
    // 安全存储不可用时只影响「删除主机时让服务器吊销」。
  }
}

Future<({String email, String password})?> readTunnelCredentials() async {
  try {
    final raw = await _secure.read(key: _credentialKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final email = decoded['email'];
    final password = decoded['password'];
    if (email is! String || password is! String || email.isEmpty || password.isEmpty) return null;
    return (email: email, password: password);
  } catch (_) {
    return null;
  }
}

// ── 隧道健康状况 ──────────────────────────────────────────────────────────────

@immutable
class TunnelHealth {
  const TunnelHealth({required this.ok, this.ms});
  final bool ok;
  final int? ms;
}

/// 每隔 [interval] 对每个隧道做一次 HTTP 探测（拿到任何 HTTP 响应就算通）。
class TunnelHealthController extends Notifier<Map<String, TunnelHealth>> {
  static const interval = Duration(seconds: 15);

  Timer? _timer;
  int _generation = 0;

  @override
  Map<String, TunnelHealth> build() {
    final tunnels = ref.watch(remoteTunnelsProvider.select((s) => s.tunnels));
    _timer?.cancel();
    _timer = null;
    final generation = ++_generation;
    ref.onDispose(() {
      _generation++;
      _timer?.cancel();
      _timer = null;
    });
    if (tunnels.isEmpty) return const {};
    unawaited(_check(tunnels, generation));
    _timer = Timer.periodic(interval, (_) => unawaited(_check(tunnels, generation)));
    return const {};
  }

  Future<void> _check(List<RemoteTunnel> tunnels, int generation) async {
    final results = await Future.wait([for (final t in tunnels) _probe(t.url).then((h) => MapEntry(t.kind, h))]);
    if (generation != _generation) return;
    state = {for (final e in results) e.key: e.value};
  }

  static Future<TunnelHealth> _probe(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return const TunnelHealth(ok: false);
    final watch = Stopwatch()..start();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 4));
      final response = await request.close().timeout(const Duration(seconds: 4));
      await response.drain<void>().timeout(const Duration(seconds: 4));
      watch.stop();
      return TunnelHealth(ok: true, ms: watch.elapsedMilliseconds);
    } catch (_) {
      return const TunnelHealth(ok: false);
    } finally {
      client.close(force: true);
    }
  }
}

final tunnelHealthProvider = NotifierProvider<TunnelHealthController, Map<String, TunnelHealth>>(
  TunnelHealthController.new,
);
