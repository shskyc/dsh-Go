// 扫码登录自建服务器：二维码里带「服务器地址 + 邮箱 + 密码」三个参数
// （由电脑端 DSH 的 Remote 插件「App 登录」生成），扫一次直接登录，
// 手机上不再手输这三项。
//
// 二维码内容（JSON）：
//   {"dsh":"app-login","v":1,"server":"…","email":"…","password":"…","endpoints":[…]}
// 登录成功即结束：回到「远程主机」，由 App 自己的中继客户端（ds-harness-remote 的
// Relay / WebRTC）连接主机、打开原生会话界面。**不**在这里打开网页版 DSH——
// `endpoints` 是电脑顺带给的入口地址，本流程不再使用。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/hosts_state.dart';
import '../../state/remote_tunnels_state.dart';
import '../shell/page_frame.dart';
import 'pairing_page.dart' show pairingScannerProvider;

/// 电脑端「App 登录」二维码的内容。
@immutable
class AppLoginPayload {
  const AppLoginPayload({required this.server, required this.email, required this.password, this.endpoints = const []});

  final String server;
  final String email;
  final String password;

  /// 电脑给的入口地址，按优先级排列（局域网 → 云服务器 → zeronews）。
  final List<({String kind, String url})> endpoints;

  /// 解析二维码文本；不是本应用的登录二维码时返回 null。
  static AppLoginPayload? tryParse(String text) {
    final Object? raw;
    try {
      raw = jsonDecode(text.trim());
    } catch (_) {
      return null;
    }
    if (raw is! Map) return null;
    if (raw['dsh'] != 'app-login' || raw['v'] != 1) return null;
    final server = raw['server'];
    final email = raw['email'];
    final password = raw['password'];
    if (server is! String || email is! String || password is! String) return null;
    if (server.trim().isEmpty || email.trim().isEmpty || password.isEmpty) return null;
    final endpoints = <({String kind, String url})>[];
    final list = raw['endpoints'];
    if (list is List) {
      for (final item in list) {
        if (item is Map && item['kind'] is String && item['url'] is String) {
          endpoints.add((kind: item['kind'] as String, url: item['url'] as String));
        }
      }
    }
    return AppLoginPayload(server: server, email: email, password: password, endpoints: endpoints);
  }
}

/// 扫一次二维码就登录；返回 true 表示已登录成功。
class ScanLoginPage extends ConsumerStatefulWidget {
  const ScanLoginPage({super.key});

  static Route<bool> route() => MaterialPageRoute<bool>(builder: (_) => const ScanLoginPage());

  @override
  ConsumerState<ScanLoginPage> createState() => _ScanLoginPageState();
}

class _ScanLoginPageState extends ConsumerState<ScanLoginPage> {
  bool _busy = false;
  String? _error;

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      setState(() => _error = context.l10n.remotePairPasteEmpty);
      return;
    }
    unawaited(_submit(text));
  }

  Future<void> _submit(String text) async {
    if (_busy) return;
    final payload = AppLoginPayload.tryParse(text);
    if (payload == null) {
      setState(() => _error = context.l10n.remotePairErrUnsupported);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(relayServerProvider.notifier)
          .loginWithPassword(server: payload.server, email: payload.email, password: payload.password);
      if (!mounted) return;
      // 记住电脑给的访问入口（隧道），供「远程主机」页的「隧道」区展示健康状况。
      // 这些是 DSH Web 的地址，不是 Remote Server，不拿它们重新登录。
      unawaited(ref.read(remoteTunnelsProvider.notifier).remember(endpoints: payload.endpoints));
      // 账号另存一份：删除主机时要用它向 Remote Server 换 token 吊销设备。
      unawaited(saveTunnelCredentials(email: payload.email, password: payload.password));
      // 扫码只是登录。登录后直接回到远程主机列表：账号状态已刷新，主机列表与
      // 连接都走 App 自己的原生远程界面，不再跳转网页版 DSH。
      Navigator.of(context).pop(true);
    } on HostLinkError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = context.l10n.remoteErrSignIn;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scanner = ref.watch(pairingScannerProvider);
    return AppPage.list(
      title: l10n.remoteSelfHostedServer,
      subtitle: Text(l10n.remoteSelfHostedSignInHelp),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_busy)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: scanner(context, (code) => unawaited(_submit(code))),
                  ),
                ),
              const SizedBox(height: 14),
              Text(
                l10n.remotePairScanHint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.5),
              ),
              if (_error case final e?) ...[
                const SizedBox(height: 10),
                Text(
                  e,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                ),
              ],
              const SizedBox(height: 6),
              Center(
                child: TextButton.icon(
                  onPressed: _busy ? null : () => unawaited(_paste()),
                  icon: const Icon(Icons.content_paste, size: 18),
                  label: Text(l10n.remotePairPasteLink),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 打开扫码登录页；返回 true 表示已登录成功。
Future<bool?> showScanLogin(BuildContext context) => Navigator.of(context).push(ScanLoginPage.route());
