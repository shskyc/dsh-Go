// 带自动切换的 DSH Web 入口：按 局域网 → 云服务器 → zeronews → natapp 的顺序探测，
// 当前入口挂了就换下一个能通的；网络变化（比如开关 WiFi）后从列表头重扫，
// 高优先级入口恢复了就切回去。
//
// 入口列表来自扫码时电脑给的 `endpoints` 数组（顺序即优先级）。

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/settings_state.dart';
import '../web/web_view_page.dart';

/// 探一个入口是否可达：2 秒超时，有响应且非 5xx 就算通（401 也算——说明 DSH 在那儿）。
Future<bool> probeEndpoint(Uri uri, {Duration timeout = const Duration(seconds: 2)}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    return response.statusCode < 500;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// 按顺序探测，返回第一个能通的入口在 [endpoints] 里的下标；全不通返回 null。
Future<int?> pickReachableIndex(List<({String kind, String url})> endpoints) async {
  for (var i = 0; i < endpoints.length; i++) {
    final uri = Uri.tryParse(endpoints[i].url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) continue;
    if (await probeEndpoint(uri)) return i;
  }
  return null;
}

/// 带自动切换的 DSH Web 页面。
class EndpointWebView extends ConsumerStatefulWidget {
  const EndpointWebView({super.key, required this.endpoints, required this.initialIndex});

  final List<({String kind, String url})> endpoints;
  final int initialIndex;

  static Route<void> route({
    required List<({String kind, String url})> endpoints,
    required int initialIndex,
  }) =>
      MaterialPageRoute<void>(
        builder: (_) => EndpointWebView(endpoints: endpoints, initialIndex: initialIndex),
      );

  @override
  ConsumerState<EndpointWebView> createState() => _EndpointWebViewState();
}

class _EndpointWebViewState extends ConsumerState<EndpointWebView> {
  static const _checkInterval = Duration(seconds: 15);
  static const _switchCooldown = Duration(seconds: 20);

  late int _index = widget.initialIndex;
  bool _checking = false;
  DateTime _lastSwitch = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _networkSub;
  Timer? _networkDebounce;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_checkInterval, (_) => unawaited(_tick()));
    try {
      _networkSub = Connectivity().onConnectivityChanged.listen((_) => _onNetworkChanged());
    } catch (_) {
      // 没有网络插件/权限时退化为只做定时探测
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _networkDebounce?.cancel();
    unawaited(_networkSub?.cancel());
    super.dispose();
  }

  Uri? _uriAt(int index) {
    final raw = widget.endpoints[index].url;
    final uri = Uri.tryParse(raw);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
    return uri;
  }

  /// 定时检查当前入口；不通就换下一个。
  Future<void> _tick() async {
    if (_checking || !mounted) return;
    _checking = true;
    try {
      final current = _uriAt(_index);
      if (current == null || !await probeEndpoint(current)) {
        await _failover();
      }
    } finally {
      _checking = false;
    }
  }

  /// 网络变化：等 800ms 稳定后从列表头重扫，能连上更高优先级的就切回去。
  void _onNetworkChanged() {
    _networkDebounce?.cancel();
    _networkDebounce = Timer(const Duration(milliseconds: 800), () => unawaited(_rescan()));
  }

  Future<void> _rescan() async {
    if (_checking || !mounted) return;
    _checking = true;
    try {
      for (var i = 0; i < widget.endpoints.length; i++) {
        final uri = _uriAt(i);
        if (uri == null) continue;
        if (await probeEndpoint(uri)) {
          if (i != _index) _switchTo(i, reason: '网络变化');
          return;
        }
      }
      // 一个都不通：保持现状，等下次探测
    } finally {
      _checking = false;
    }
  }

  /// 当前入口不通时，按顺序找下一个能通的。
  Future<void> _failover() async {
    final count = widget.endpoints.length;
    for (var step = 1; step < count; step++) {
      final i = (_index + step) % count;
      final uri = _uriAt(i);
      if (uri == null) continue;
      if (await probeEndpoint(uri)) {
        _switchTo(i, reason: '当前入口不通');
        return;
      }
    }
  }

  void _switchTo(int index, {required String reason}) {
    if (!mounted || index == _index) return;
    final now = DateTime.now();
    if (now.difference(_lastSwitch) < _switchCooldown) return;
    _lastSwitch = now;
    setState(() => _index = index);
    final label = widget.endpoints[index].kind;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('已切换到 $label（$reason）')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uri = _uriAt(_index);
    if (uri == null) {
      return Scaffold(body: Center(child: Text(context.l10n.remoteErrInvalidServer)));
    }
    return WebViewPage(
      // 换入口时换 key：WebViewPage 不会在 url 变化时自己重载
      key: ValueKey(uri.toString()),
      url: uri,
      title: context.l10n.webTitle,
      subtitle: widget.endpoints[_index].kind,
      dshWeb: true,
      phoneLayout: ref.read(settingsProvider).webPhoneLayout,
      reloadAfterBackground: const Duration(seconds: 60),
    );
  }
}
