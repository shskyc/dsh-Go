// 本构建的触感入口：`kNoVibration` 为真时全部变成空操作。
//
// Flutter 的 `HapticFeedback` 是静态类，没有运行时开关，所以凡是直接用它的
// 文件改成 import 这个 shim（同时用 `hide HapticFeedback` 挡掉 services 里的
// 同名类），这样一处改动就能覆盖所有调用点，不用在每个调用处写 if。

import 'package:flutter/services.dart' as services;

import '../state/build_profile.dart';

abstract final class HapticFeedback {
  static Future<void> selectionClick() => _run(services.HapticFeedback.selectionClick);

  static Future<void> lightImpact() => _run(services.HapticFeedback.lightImpact);

  static Future<void> mediumImpact() => _run(services.HapticFeedback.mediumImpact);

  static Future<void> heavyImpact() => _run(services.HapticFeedback.heavyImpact);

  static Future<void> vibrate() => _run(services.HapticFeedback.vibrate);

  static Future<void> _run(Future<void> Function() beat) async {
    if (kNoVibration) return;
    await beat();
  }
}
