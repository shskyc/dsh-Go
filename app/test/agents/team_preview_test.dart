// 预览用：用真实剧本杀场景的数据渲染「智能体团队」页，产出 PNG 供确认。
// 只用于出图，不是回归测试基线。
//
//   flutter test --update-goldens test/agents/team_preview_test.dart

import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/agents/team_page.dart';
import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
import 'package:dsh_app/ui/common/segmented_pill.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show FixedSession, fakeConnection, testCatalog;
import '../providers/support.dart' show settle;
import '../shell/golden_harness.dart' show goldenApp, loadGoldenFonts;
import 'support.dart' show FakeInstalled, agentsOverrides, parentId;

final _now = DateTime(2026, 12, 15, 23, 20);

const _butler = 'child-butler';
const _doctor = 'child-doctor';
const _star = 'child-star';

SessionSummary _row(
  String id, {
  String? parent,
  String title = '',
  bool running = false,
  Map<String, Object?> values = const {},
}) => SessionSummary(
  sessionId: id,
  updatedAt: _now,
  running: running,
  blank: false,
  agentAvailable: running,
  parentSessionId: parent,
  origin: parent == null ? null : 'subagent',
  projections: SessionProjections(40, {'title': title, ...values}),
);

Map<String, Object?> _identity(String label) => {'mode': 'continuable', 'label': label, 'seq': 0};

Map<String, SessionSummary> _sessions() {
  final rows = [
    _row(
      parentId,
      title: '研究开源项目编译APK',
      values: {
        'subagentCatalog': [
          {'id': _butler, 'mode': 'continuable', 'label': '剧本杀角色：沈管家'},
          {'id': _doctor, 'mode': 'continuable', 'label': '剧本杀角色：林医生'},
          {'id': _star, 'mode': 'continuable', 'label': '剧本杀角色：白露'},
        ],
        'agentTeam': {
          'members': [
            {'id': parentId, 'name': 'lead', 'role': 'lead', 'phase': 'active'},
          ],
          'tasks': [
            {
              'id': 'task-1',
              'revision': 1,
              'subject': '推理出剧本杀真正剧情',
              'description': '根据三人的开场与后续互动，推理真正剧情、人物关系与隐藏秘密，给出证据链与结论。',
              'status': 'pending',
              'blockedBy': [],
              'writeScopes': ['script-killer'],
              'ready': true,
              'writeScopeWarnings': [],
            },
          ],
        },
      },
    ),
    _row(_butler, parent: parentId, title: '剧本杀角色：沈管家', values: {'subagent': _identity('剧本杀角色：沈管家')}),
    _row(_doctor, parent: parentId, title: '剧本杀角色：林医生', values: {'subagent': _identity('剧本杀角色：林医生')}),
    _row(_star, parent: parentId, title: '剧本杀角色：白露', values: {'subagent': _identity('剧本杀角色：白露')}),
  ];
  return {for (final r in rows) r.sessionId: r};
}

List<TeamMessage> _messages() => [
  // 真实格式：lead 通过 subagent 发出的 prompt 在子代理日志里是 agent-message，
  // 抬头是 `Agent lead sent a message:`，DSH 还在末尾附加英文交付说明。
  TeamMessage.fromMessage(
    _butler,
    Message(
      id: 'm0',
      role: MessageRole.user,
      source: const MessageSource('agent-message', {'senderSessionId': parentId}),
      parts: const [
        TextPart('Agent lead sent a message: '),
        TextPart('你在玩一场民国山庄题材的剧本杀，扮演「沈管家」：在顾家老宅做了三十年管家，谨慎、客气、话里有话。今晚暴雨封山，六位客人被困在宅子里。请只用一句简短的开场白向另外两位客人打招呼：「留洋归来的外科医生 林晚」和「当红电影明星 白露」。只输出这句台词，不超过60个汉字，不要解释。'),
        TextPart(
          '\n\nYour final answer is delivered automatically if your parent is still online. '
          'Include the result and relevant evidence in that answer; the parent does not receive '
          'your full transcript, tool output, or reasoning.',
        ),
      ],
    ),
    time: _now.subtract(const Duration(minutes: 45)),
    seq: 0,
  )!,
  TeamMessage(
    recipientId: _butler,
    senderId: parentId,
    senderName: 'lead',
    text: '沈管家，林医生，白露小姐，夜深了，各自歇息吧。',
    time: _now.subtract(const Duration(minutes: 40)),
    seq: 1,
  ),
  TeamMessage(
    recipientId: _star,
    senderId: _butler,
    senderName: '沈管家',
    text: '白小姐说笑了，您这心病多半是戏里戏外分不清；雨夜路滑，您且在厅里歇着，莫往僻静处去。',
    time: _now.subtract(const Duration(minutes: 31)),
    seq: 2,
  ),
  TeamMessage(
    recipientId: _doctor,
    senderId: _butler,
    senderName: '沈管家',
    text: '林医生医者仁心，老朽佩服；只是这宅子里的心病，怕是比外伤更难治，今夜还请您多留神。',
    time: _now.subtract(const Duration(minutes: 30)),
    seq: 3,
  ),
  TeamMessage(
    recipientId: parentId,
    senderId: _star,
    text: '沈管家，这雷雨夜还把您忙得团团转；林医生，听说您留过洋，回头也给我瞧瞧心病吧！',
    time: _now.subtract(const Duration(minutes: 29)),
    seq: 4,
  ),
  TeamMessage(
    recipientId: parentId,
    senderId: _doctor,
    text: '沈管家，白露小姐。山路既断，人心可别乱。我是林晚，外科医生，见不得人在我眼前出事。',
    time: _now.subtract(const Duration(minutes: 28)),
    seq: 5,
  ),
  TeamMessage(
    recipientId: _star,
    senderId: _doctor,
    senderName: '林晚',
    text: '白小姐，心病不在我的手术刀下，在你自己心里。雷雨夜少照镜子，多睡一会儿。',
    time: _now.subtract(const Duration(minutes: 12)),
    seq: 6,
  ),
];

List<Override> _overrides() => [
  activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
  currentSessionProvider.overrideWith(() => FixedSession(parentId)),
  modelCatalogProvider.overrideWith((ref) async => testCatalog),
  localSafeModeProvider.overrideWithValue(false),
  ...agentsOverrides(
    _sessions(),
    team: TeamSnapshot(
      members: const [
        TeamMember(id: parentId, name: 'lead', lead: true, phase: 'active'),
      ],
      tasks: [
        TeamTask.fromJson(const {
          'id': 'task-1',
          'revision': 1,
          'subject': '推理出剧本杀真正剧情',
          'description': '根据三人的开场与后续互动，推理真正剧情、人物关系与隐藏秘密，给出证据链与结论。',
          'status': 'pending',
          'blockedBy': [],
          'writeScopes': ['script-killer'],
          'ready': true,
        })!,
      ],
    ),
    messages: _messages(),
    installed: FakeInstalled(const []),
  ),
];

Future<void> _pump(WidgetTester tester, {required Widget home}) async {
  await tester.runAsync(loadGoldenFonts);
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 1000 * 2);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    goldenApp(home: home, brightness: Brightness.light, overrides: _overrides()),
  );
  await settle(tester);
}

void main() {
  setUp(() => runClock = () => _now);
  tearDown(() => runClock = DateTime.now);

  testWidgets('preview members', (tester) async {
    await _pump(tester, home: const TeamPage());
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_team_members.png'));
  });

  testWidgets('preview tasks', (tester) async {
    await _pump(tester, home: const TeamPage());
    await tester.tap(find.descendant(of: find.byWidgetPredicate((w) => w is SegmentedPill), matching: find.text('任务')));
    await settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_team_tasks.png'));
  });

  testWidgets('preview messages', (tester) async {
    await _pump(tester, home: const TeamPage());
    await tester.tap(find.descendant(of: find.byWidgetPredicate((w) => w is SegmentedPill), matching: find.text('消息')));
    await settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_team_messages.png'));
  });
}
