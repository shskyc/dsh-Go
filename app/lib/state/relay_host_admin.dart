// 删除 DSH Remote 主机。
//
// 服务器提供 `DELETE /api/v1/account/devices/<id>`（账号登录后可用），删除后这台
// 主机的设备凭据被吊销，账号的主机列表里不再出现。App 没有保存账号 token，但扫码
// 登录时把邮箱/密码存进了系统安全存储（remote_tunnels_state.dart），这里用它换一个
// 账号会话去吊销。
//
// 如果拿不到凭据（比如账号是用知乎登录的托管服务器），或者请求失败，就退而求其次：
// 把主机 id 记进本机的隐藏列表，界面不再显示它（服务器上仍然存在）。同时无论哪种
// 结果，都会调用 [RelayBackend.forgetHost] 清掉这台主机在本机的密钥固定记录。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'remote_tunnels_state.dart' show readTunnelCredentials;

/// 本机隐藏的 DSH Remote 主机 id。
class HiddenRelayHostsController extends Notifier<Set<String>> {
  static const _key = 'relay_hidden_hosts_v1';

  @override
  Set<String> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_key);
      if (list != null && list.isNotEmpty) state = Set.unmodifiable(list);
    } catch (_) {
      // 读不到就当没有隐藏过。
    }
  }

  Future<void> hide(String hostId) async {
    if (state.contains(hostId)) return;
    final next = {...state, hostId};
    state = Set.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, next.toList());
    } catch (_) {
      // 存不下也只在本次会话生效。
    }
  }

  Future<void> unhide(String hostId) async {
    if (!state.contains(hostId)) return;
    final next = {...state}..remove(hostId);
    state = Set.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, next.toList());
    } catch (_) {}
  }
}

final hiddenRelayHostsProvider = NotifierProvider<HiddenRelayHostsController, Set<String>>(
  HiddenRelayHostsController.new,
);

/// 删除结果：服务器已吊销 / 仅本机隐藏 / 失败（理论上不会，失败也会退回隐藏）。
enum RelayHostDeleteOutcome { revoked, hidden }

String _originOf(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return url.trim().replaceAll(RegExp(r'/+$'), '');
  final scheme = uri.scheme.toLowerCase();
  final port = uri.hasPort ? ':${uri.port}' : '';
  return '$scheme://${uri.host}$port';
}

Future<String?> _loginAccount(String origin, String email, String password) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client.postUrl(Uri.parse('$origin/api/v1/auth/login')).timeout(const Duration(seconds: 10));
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'email': email, 'password': password}));
    final response = await request.close().timeout(const Duration(seconds: 10));
    final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(body);
    final token = decoded is Map ? decoded['token'] : null;
    return token is String && token.isNotEmpty ? token : null;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<bool> _revokeDevice(String origin, String token, String hostId) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final uri = Uri.parse('$origin/api/v1/account/devices/${Uri.encodeComponent(hostId)}');
    final request = await client.deleteUrl(uri).timeout(const Duration(seconds: 10));
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    final response = await request.close().timeout(const Duration(seconds: 10));
    await response.drain<void>().timeout(const Duration(seconds: 10));
    return response.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// 删除一台 DSH Remote 主机：先尝试让服务器吊销；不行就只在本机隐藏。
Future<RelayHostDeleteOutcome> deleteRelayHost({required String server, required String hostId}) async {
  final origin = _originOf(server);
  final creds = await readTunnelCredentials();
  if (creds != null) {
    final token = await _loginAccount(origin, creds.email, creds.password);
    if (token != null && await _revokeDevice(origin, token, hostId)) {
      return RelayHostDeleteOutcome.revoked;
    }
  }
  return RelayHostDeleteOutcome.hidden;
}
