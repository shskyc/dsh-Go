import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/link_status.dart' show RelayPath;
import '../../runtime/local_footprint.dart';
import '../../runtime/runtime_state.dart';
import '../../state/account_api.dart' show AccountProfile;
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/relay_host_admin.dart';
import '../../state/remote_tunnels_state.dart';
import '../account/account_widgets.dart' show AccountAvatar;
import '../common/app_dialog.dart';
import '../common/overview_card.dart';
import '../common/status_chip.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'host_key_dialog.dart';
import 'host_status.dart';
import 'link_progress.dart';
import 'network_details_sheet.dart';
import 'pairing_page.dart';
import 'relay_credit.dart';
import 'scan_login_page.dart';
import 'ssh_host_form.dart';

/// 远程主机 (a list page): the computers and servers this phone can drive.
///
/// From the top: the DSH Remote account (李国宝's ds-harness-remote,
/// end-to-end encrypted relay, no network setup) — who is signed in, or the
/// way to sign in; the host in use; the account's hosts; SSH hosts
/// (self-contained: dsh-app starts `dsh web` over SSH and tunnels to it);
/// then the connection settings and the rest. Picking a host makes it the
/// active one; the chat and the session list follow. A host's DSH Web opens
/// from 网页版, as on every host (dsh_web_launcher.dart).
class RemoteScreen extends ConsumerStatefulWidget {
  const RemoteScreen({super.key});

  @override
  ConsumerState<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends ConsumerState<RemoteScreen> {
  @override
  void initState() {
    super.initState();
    // The account's hosts as they are now: who came online since the list
    // was read (it is read once at start). Signed out: nothing to do. After
    // the first frame: providers can't change while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(hostsProvider.notifier).ready);
      unawaited(ref.read(relayAccountProvider.notifier).refresh());
    });
  }

  Future<void> _use(HostRef host) async {
    final navigator = Navigator.of(context);
    if (ref.read(activeHostProvider) == host) {
      // Tapping the active host after a failure: confirm trust if that was
      // the problem, then connect again.
      final failed = ref.read(hostLinkStatusProvider(host)).value?.phase == HostLinkPhase.failed;
      if (!failed) {
        navigator.maybePop();
        return;
      }
      if (await activateHost(context, ref, host)) {
        ref.read(remoteConnectionProvider(host).notifier).retry();
      }
      return;
    }
    final ok = await activateHost(context, ref, host);
    if (ok && navigator.mounted) navigator.maybePop();
  }

  /// An offline host may have come online since the list was read: look
  /// again, then connect, or say it is still offline — or that the look
  /// failed (the list then still holds the old entry).
  Future<void> _useOffline(RelayHost host) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await ref.read(relayAccountProvider.notifier).refresh();
    if (!mounted) return;
    final account = ref.read(relayAccountProvider).value;
    // Signed out meanwhile, or the host left the account: the page shows it.
    final now = account?.hostById(host.id);
    if (account == null || !account.signedIn || now == null) return;
    if (!account.hostsFailed && now.online) {
      await _use(HostRef.relay(now.id, name: now.name));
      return;
    }
    final l10n = context.l10n;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(account.hostsFailed ? l10n.remoteErrRefreshHosts : l10n.remoteHostOfflineHint(host.name)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = ref.watch(activeHostProvider);
    final (signedIn, refreshing) = ref.watch(
      relayAccountProvider.select((a) => (a.value?.signedIn ?? false, a.value?.refreshing ?? false)),
    );
    return AppPage.list(
      title: l10n.commonRemoteHost,
      subtitle: Text(l10n.remoteHostsIntro),
      actions: [
        if (signedIn)
          GlassIconButton(
            icon: AppIcons.refresh,
            tooltip: l10n.remoteRefreshHosts,
            onPressed: refreshing ? null : () => unawaited(ref.read(relayAccountProvider.notifier).refresh()),
          ),
      ],
      children: [
        const _AccountCard(),
        _ActiveCard(active: active),
        if (signedIn) _RelayHostsSection(onUse: (h) => unawaited(_use(h)), onOffline: _useOffline),
        const _TunnelsSection(),
        SettingsSection(
          title: l10n.remoteConnectionSettings,
          children: [
            // Only meaningful once there is a host to come back to.
            if (signedIn)
              SettingsSwitchTile(
                key: const ValueKey('remote-auto-connect'),
                spot: Spots.remoteAutoConnect,
                subtitle: l10n.remoteAutoConnectOnStartupHint,
                value: ref.watch(remoteAutoConnectProvider),
                onChanged: (value) => unawaited(ref.read(remoteAutoConnectProvider.notifier).set(value)),
              ),
            // Always here: settings search lands on it, signed in or not.
            SettingsSwitchTile(
              key: const ValueKey('remote-compact-history'),
              spot: Spots.remoteCompactHistory,
              subtitle: l10n.remoteCompactHistoryHint,
              value: ref.watch(remoteCompactHistoryProvider),
              onChanged: (value) => unawaited(ref.read(remoteCompactHistoryProvider.notifier).set(value)),
            ),
          ],
        ),
      ],
    );
  }
}

/// The DSH Remote account, first on the page and on its own: who is signed
/// in (and the way out), or the sign-in card.
class _AccountCard extends ConsumerWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(relayAccountProvider);
    final account = async.value ?? const RelayAccountState();
    final user = account.user;
    if (user == null) {
      // Known before the stored sign-in has been read.
      final available = ref.watch(relayBackendProvider).available;
      final server = account.server;
      return SettingsSection(
        title: 'DSH Remote',
        // The credit's link takes taps in the margin below it, so it carries it.
        margin: available ? RelayCredit.sectionMargin : kSettingsGroupMargin,
        footer: available
            ? RelayCredit(server: server.isEmpty || server == 'dsh.r2049.cn' ? null : server)
            : Text(l10n.remoteUnavailable),
        children: [_LoginCard(account: account, available: available)],
      );
    }
    return OverviewCard(
      key: const ValueKey('remote-account'),
      leading: AccountAvatar(
        profile: AccountProfile(id: user.id, name: user.displayName),
        size: OverviewCard.avatarSize,
      ),
      title: Text(user.displayName),
      subtitle: Text(
        [
          'DSH Remote',
          if (user.provider case final p?) _providerName(p),
          // A self-hosted server is worth naming; the official one goes without.
          if (account.server.isNotEmpty && account.server != 'dsh.r2049.cn') account.server,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: _EdgeTextButton(
        label: l10n.remoteSignOut,
        onPressed: () => _confirmLogout(context, ref.read(relayAccountProvider.notifier)),
      ),
    );
  }

  static String _providerName(String p) => switch (p) {
    'github' => 'GitHub',
    'zhihu' => appL10n.brandZhihu,
    'google' => 'Google',
    'password' => appL10n.remoteEmail,
    _ => p,
  };

  Future<void> _confirmLogout(BuildContext context, RelayAccountController notifier) async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.remoteRelaySignOutTitle),
        content: Text(l10n.remoteRelaySignOutBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.remoteSignOut)),
        ],
      ),
    );
    if (ok == true) await notifier.logout();
  }
}

/// What the chat is talking to right now (only for a remote host), with live
/// state, the way back to 本机, and the failure with its one fix.
class _ActiveCard extends ConsumerWidget {
  const _ActiveCard({required this.active});

  final HostRef active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    if (active.isLocal) return const SizedBox.shrink();
    final status = ref.watch(hostLinkStatusProvider(active)).value ?? HostLinkStatus.idle;
    final view = HostStatusView.ofLink(status);
    final name = ref.watch(hostNameProvider(active)) ?? l10n.commonRemoteHost;
    final ssh = active.kind == HostKind.ssh ? ref.watch(hostsProvider).sshById(active.id) : null;
    final error = status.error;
    // Errors a retry can't fix go to the host's settings (SSH) or the trust
    // check (relay) instead.
    final needsLogin = active.kind == HostKind.relay && error?.kind == HostLinkErrorKind.notLoggedIn;
    final needsSettings = ssh != null && error != null && !error.retryable;
    final needsTrust =
        active.kind == HostKind.relay &&
        (error?.kind == HostLinkErrorKind.hostKeyMismatch || error?.kind == HostLinkErrorKind.hostKeyUnverified);
    void reconnect() => ref.read(remoteConnectionProvider(active).notifier).retry();
    final failed = status.phase == HostLinkPhase.failed && error != null;
    // No runtime on this phone: 本机 is nowhere to go back to.
    final canGoLocal = ref.watch(localRuntimeProvider.select((s) => !s.status.runtimeMissing));
    return OverviewCard(
      leading: OverviewGlyph(hostKindIcon(active.kind), tint: hostKindTint(active.kind)),
      title: Text(l10n.remoteActiveHost(name)),
      subtitle: InkWell(
        onTap: active.kind == HostKind.relay && status.isConnected
            ? () => showRemoteNetworkDetails(context, active)
            : null,
        child: Row(
          children: [
            AnimatedStatusDot(tone: view.tone, size: 7),
            const SizedBox(width: 6),
            Flexible(
              child: Text(_statusLine(status, view, ssh?.address), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (active.kind == HostKind.relay && status.isConnected) ...[
              const SizedBox(width: 6),
              Tooltip(message: l10n.remoteNetworkDetails, child: const Icon(AppIcons.info, size: 16)),
            ],
          ],
        ),
      ),
      trailing: canGoLocal
          ? _EdgeTextButton(
              label: l10n.remoteSwitchToPhone,
              onPressed: () => ref.read(activeHostProvider.notifier).select(HostRef.local),
            )
          : null,
      footer: failed
          ? Padding(
              padding: const EdgeInsets.only(left: OverviewCard.inset, right: OverviewCard.inset - 12),
              child: LinkErrorBox(
                error: error,
                action: needsLogin
                    ? (
                        l10n.remoteSignInAgain,
                        () async {
                          if (ref.read(relayAccountProvider).value?.user?.provider == 'password') {
                            final backend = ref.read(relayBackendProvider);
                            final signedIn = await showScanLogin(context);
                            if (signedIn == true &&
                                context.mounted &&
                                ref.read(activeHostProvider) == active &&
                                identical(backend, ref.read(relayBackendProvider))) {
                              reconnect();
                            }
                            return;
                          }
                          await ref.read(relayAccountProvider.notifier).login();
                          if (context.mounted && (ref.read(relayAccountProvider).value?.signedIn ?? false)) reconnect();
                        },
                      )
                    : needsSettings
                    ? (
                        l10n.remoteHostSettings,
                        () =>
                            Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => SshHostFormPage(existing: ssh))),
                      )
                    : needsTrust
                    ? (
                        l10n.remoteHostKeyTrustAgain,
                        () async {
                          if (await activateHost(context, ref, active)) {
                            reconnect();
                          }
                        },
                      )
                    : (active.kind == HostKind.relay ? l10n.remoteReconnect : l10n.commonRetry, reconnect),
              ),
            )
          : null,
    );
  }

  static String _statusLine(HostLinkStatus status, HostStatusView view, String? address) {
    if (status.phase == HostLinkPhase.reconnecting) {
      final why = status.error?.message;
      return why == null ? appL10n.remoteReconnectingEllipsis : appL10n.remoteReconnectReason(why);
    }
    if (status.phase == HostLinkPhase.connected) {
      if (address != null) return appL10n.remoteConnectedSsh(address);
      final path = status.network?.path ?? status.path;
      return path == null ? appL10n.remoteConnectedEncrypted : appL10n.remoteConnectedVia(path.label);
    }
    return view.label;
  }
}

/// Dot + word on the right of a host row.
class _HostState extends StatelessWidget {
  const _HostState(this.view);

  final HostStatusView view;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedStatusDot(tone: view.tone, size: 7),
        const SizedBox(width: 6),
        Text(view.label),
      ],
    );
  }
}

/// A trailing text button whose label ends exactly at the row's 16dp edge.
class _EdgeTextButton extends StatelessWidget {
  const _EdgeTextButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  /// Horizontal padding inside the button.
  static const _pad = 8.0;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      // Row padding (12) + button padding (8) − nudge (4) = 16 to the label.
      offset: const Offset(SettingsMetrics.trailingPad + _pad - SettingsMetrics.inset, 0),
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: _pad),
          minimumSize: const Size(0, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }
}

// ── 隧道（电脑端扫码登录时给的 DSH Web 访问入口）──────────────────────────────

String _tunnelName(L10n l10n, String kind) => switch (kind) {
  'lan' => l10n.remoteTunnelLan,
  'cloud' => l10n.remoteTunnelCloud,
  'zeronews' => l10n.remoteTunnelZeronews,
  'natapp' => l10n.remoteTunnelNatapp,
  _ => kind,
};

/// 「隧道」：电脑在扫码登录时给的访问入口，显示名字与健康状况，并标出当前连接走的是哪条。
/// 原生连接里局域网直连对应「局域网」；其余（P2P / TURN / Relay）都靠云服务器
/// 协商或中转，统一标在「云服务器」上。页脚仍写实际路径（如 P2P 点对点）。
class _TunnelsSection extends ConsumerWidget {
  const _TunnelsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final tunnels = ref.watch(remoteTunnelsProvider.select((s) => s.tunnels));
    final health = ref.watch(tunnelHealthProvider);
    final active = ref.watch(activeHostProvider);
    final status = active.kind == HostKind.relay ? ref.watch(hostLinkStatusProvider(active)).value : null;
    final connected = status?.isConnected == true;
    final path = connected ? (status!.network?.path ?? status.path) : null;
    final currentKind = switch (path) {
      RelayPath.lan => 'lan',
      RelayPath.p2p || RelayPath.direct || RelayPath.turn || RelayPath.relay => 'cloud',
      _ => null,
    };
    return SettingsSection(
      title: l10n.remoteTunnels,
      footer: tunnels.isEmpty
          ? Text(l10n.remoteTunnelsEmpty)
          : path == null
          ? null
          : Text(l10n.remoteTunnelsCurrentConnection(path.label)),
      children: [
        for (final tunnel in tunnels)
          Builder(
            builder: (context) {
              final name = _tunnelName(l10n, tunnel.kind);
              final current = tunnel.kind == currentKind;
              final h = health[tunnel.kind];
              return _TunnelRow(
                name: name,
                current: current,
                health: h,
                onTap: () => _showTunnelDetails(context, tunnel: tunnel, name: name, health: h, current: current),
              );
            },
          ),
      ],
    );
  }
}

String _tunnelStateText(L10n l10n, TunnelHealth? health) => health == null
    ? l10n.remoteTunnelChecking
    : health.ok
    ? l10n.remoteTunnelOnline
    : l10n.remoteTunnelOffline;

String _tunnelStatusText(L10n l10n, TunnelHealth? health) =>
    health?.ok == true && health?.ms != null ? '${_tunnelStateText(l10n, health)} · ${health!.ms} ms' : _tunnelStateText(l10n, health);

/// 点隧道弹出详情：能拿到的都列出来，链接去掉 query（里面的 token 不显示）。
Future<void> _showTunnelDetails(
  BuildContext context, {
  required RemoteTunnel tunnel,
  required String name,
  required TunnelHealth? health,
  required bool current,
}) {
  final l10n = context.l10n;
  final theme = Theme.of(context);
  final colors = DshColors.of(context);
  Widget row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 76, child: Text(label, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary))),
        Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
      ],
    ),
  );
  return showAppDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.remoteTunnelDetailsTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            row(l10n.remoteTunnels, name),
            row(l10n.remoteTunnelDetailsKind, tunnel.kind),
            row(l10n.remoteTunnelDetailsStatus, _tunnelStateText(l10n, health)),
            row(
              l10n.remoteTunnelDetailsLatency,
              health?.ms == null ? '—' : '${health!.ms} ms',
            ),
            row(
              l10n.remoteTunnelDetailsCurrent,
              current ? l10n.remoteTunnelDetailsInUse : l10n.remoteTunnelDetailsNotInUse,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.remoteTunnelDetailsLink,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
            const SizedBox(height: 4),
            SelectableText(tunnel.safeUrl, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 12),
            Text(
              l10n.remoteTunnelDetailsNoteBody,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.5),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: Text(l10n.commonClose)),
      ],
    ),
  );
}

class _TunnelRow extends StatelessWidget {
  const _TunnelRow({required this.name, required this.current, required this.health, required this.onTap});

  final String name;
  final bool current;
  final TunnelHealth? health;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final primary = Theme.of(context).colorScheme.primary;
    final status = _tunnelStatusText(l10n, health);
    return Semantics(
      selected: current,
      inMutuallyExclusiveGroup: true,
      child: SettingsTile(
        icon: AppIcons.link,
        tinted: false,
        title: name,
        subtitle: status,
        onTap: onTap,
        value: current
            ? Text(l10n.remoteTunnelCurrent, style: TextStyle(color: primary))
            : null,
        trailing: current ? Icon(AppIcons.selected, size: 20, color: primary) : null,
      ),
    );
  }
}

// ── DSH Remote hosts ─────────────────────────────────────────────────────────

/// The signed-in account's hosts (the account itself is [_AccountCard]).
class _RelayHostsSection extends ConsumerWidget {
  const _RelayHostsSection({required this.onUse, required this.onOffline});

  final ValueChanged<HostRef> onUse;
  final ValueChanged<RelayHost> onOffline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final account = ref.watch(relayAccountProvider).value ?? const RelayAccountState();
    final active = ref.watch(activeHostProvider);
    final notifier = ref.read(relayAccountProvider.notifier);
    final hidden = ref.watch(hiddenRelayHostsProvider);
    final hosts = [
      for (final h in account.hosts)
        if (!hidden.contains(h.id)) h,
    ];
    return SettingsSection(
      title: 'DSH Remote',
      footer: account.hostsFailed && hosts.isNotEmpty
          ? Text(l10n.remoteErrRefreshHosts, style: TextStyle(color: DshColors.of(context).danger))
          : hosts.length > 1
          ? Text(l10n.remoteSwitchWarning)
          : null,
      children: [
        if (hosts.isEmpty && account.hostsFailed)
          SettingsTile(
            icon: AppIcons.refresh,
            tinted: false,
            title: l10n.remoteErrHostsRetry,
            onTap: () => unawaited(notifier.refresh()),
          )
        else if (hosts.isEmpty)
          SettingsTile(
            icon: AppIcons.computer,
            tinted: false,
            title: l10n.remoteNoHosts,
            subtitle: l10n.remoteRelaySetupHelp,
          )
        else
          for (final h in hosts)
            _RelayRow(
              host: h,
              active: active == HostRef.relay(h.id),
              onTap: h.online || active == HostRef.relay(h.id)
                  ? () => onUse(HostRef.relay(h.id, name: h.name))
                  : () => onOffline(h),
              onDelete: () => unawaited(_deleteRelayHost(context, ref, h)),
            ),
        if (ref.watch(relayPairingSupportProvider).value ?? false)
          SettingsTile(
            icon: AppIcons.qrCode,
            tinted: false,
            title: l10n.remotePairAddComputer,
            onTap: () => Navigator.of(context).push(RemotePairingPage.route()),
          ),
      ],
    );
  }
}

class _LoginCard extends ConsumerWidget {
  const _LoginCard({required this.account, required this.available});

  final RelayAccountState account;
  final bool available;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 12, SettingsMetrics.inset, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SettingsIcon(AppIcons.lock, tint: 1),
              const SizedBox(width: SettingsMetrics.iconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.remoteRelaySignInTitle, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 1),
                    Text(
                      l10n.remoteRelaySignInHelp,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // 只留扫码登录：扫电脑端 Remote 插件「App 登录」的二维码，
          // 服务器地址 / 邮箱 / 密码都在码里，不再走浏览器登录和配对流程。
          if (available) ...[
            FilledButton.tonalIcon(
              onPressed: () => showScanLogin(context),
              icon: const Icon(AppIcons.qrCode, size: 18),
              label: Text(l10n.remoteScanLogin),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 12),
              child: Text(
                l10n.remoteScanLoginHint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
            ),
          ],
          if (account.error case final e?) ...[
            const SizedBox(height: 10),
            Text(e, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
          ],
        ],
      ),
    );
  }
}

class _RelayRow extends ConsumerWidget {
  const _RelayRow({required this.host, required this.active, required this.onTap, required this.onDelete});

  final RelayHost host;
  final bool active;
  final VoidCallback? onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final colors = DshColors.of(context);
    final l10n = context.l10n;
    final hostRef = HostRef.relay(host.id, name: host.name);
    final status = active ? ref.watch(hostLinkStatusProvider(hostRef)).value : null;
    final view = status == null ? HostStatusView.ofRelayHost(host) : HostStatusView.ofLink(status);
    final connected = status?.isConnected == true;
    // 主机名、系统/版本各占一行；连接方式和状态放在下面一行，不再和标题抢宽度。
    final subtitleStyle = theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary);
    return Semantics(
      key: ValueKey('remote-row-${host.id}'),
      selected: active,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 10, 8, 10),
          child: Row(
            children: [
              SettingsLineIcon(hostKindIcon(HostKind.relay)),
              const SizedBox(width: SettingsMetrics.iconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      host.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: settingsTitleStyle(context)?.copyWith(color: scheme.onSurface),
                    ),
                    if (host.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(host.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: subtitleStyle),
                    ],
                    const SizedBox(height: 4),
                    KeyedSubtree(
                      key: ValueKey('remote-status-${host.id}'),
                      child: connected
                          ? Tooltip(
                              message: l10n.remoteNetworkDetails,
                              child: TextButton.icon(
                                key: ValueKey('remote-network-${host.id}'),
                                onPressed: () => showRemoteNetworkDetails(context, hostRef),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  minimumSize: const Size(0, 28),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                ),
                                icon: const Icon(AppIcons.info, size: 16),
                                label: Text((status!.network?.path ?? status.path)?.label ?? l10n.remoteNetworkDetails),
                              ),
                            )
                          : _HostState(view),
                    ),
                  ],
                ),
              ),
              if (active) ...[const SizedBox(width: 4), Icon(AppIcons.selected, size: 20, color: scheme.primary)],
              IconButton(
                key: ValueKey('remote-delete-${host.id}'),
                tooltip: l10n.remoteHostDeleteAction,
                icon: const Icon(AppIcons.delete, size: 18),
                visualDensity: VisualDensity.compact,
                color: colors.textTertiary,
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 删除一台 DSH Remote 主机：确认后先让服务器吊销（能的话），再清掉本机的固定记录并刷新列表。
Future<void> _deleteRelayHost(BuildContext context, WidgetRef ref, RelayHost host) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.remoteHostDeleteTitle(host.name)),
      content: Text(l10n.remoteHostDeleteBody),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: DshColors.of(dialog).danger,
            foregroundColor: DshColors.of(dialog).onDanger,
          ),
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(l10n.commonDelete),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final server = ref.read(relayServerProvider) ?? defaultRelayServer;
  final backend = ref.read(relayBackendProvider);
  final outcome = await deleteRelayHost(server: server, hostId: host.id);
  await backend.forgetHost(host);
  if (outcome == RelayHostDeleteOutcome.hidden) {
    await ref.read(hiddenRelayHostsProvider.notifier).hide(host.id);
  }
  if (ref.read(activeHostProvider) == HostRef.relay(host.id)) {
    ref.read(activeHostProvider.notifier).select(HostRef.local);
  }
  await ref.read(relayAccountProvider.notifier).refresh();
  messenger?.showSnackBar(
    SnackBar(
      content: Text(outcome == RelayHostDeleteOutcome.revoked ? l10n.remoteHostDeleted : l10n.remoteHostHiddenOnly),
    ),
  );
}
