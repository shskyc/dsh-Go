// 本构建的分支特性开关。
//
// 这是一个**纯远程控制**版本：手机上不跑本机引擎，也没有伙伴小屋、宠物、
// 鲸屿 3D 小屋，启动画面不发声也不震动。只保留「连接电脑/服务器上的 DSH」
// 这一条路。
//
// 所有开关都是编译期常量：改这里就同时改掉 UI 入口、后台服务和资源打包。
// 没有运行时开关，也没有设置项可以把它们打开。

/// 手机端不提供本机引擎（不装 PRoot/Node/DSH 运行时），只连远程主机。
const bool kRemoteOnly = true;

/// 去掉伙伴小屋、宠物、鲸屿 3D 小屋。
const bool kNoCompanionSide = true;

/// 启动画面不播放声音、不震动。
const bool kSilentLaunch = true;

/// 去掉酒馆（「和角色聊天」）：首次运行的选项、模式里的一档、页面链接。
const bool kNoTavern = true;

/// 去掉求 Star 的弹窗（满月提示、使用时长提示）。
const bool kNoStarPrompt = true;

/// 去掉自动更新：不查更新、不弹更新窗，设置里也没有「检查更新」。
const bool kNoAutoUpdate = true;

/// 手机端不产生任何振动：Feel 的触感、界面上的 performHapticFeedback、
/// 以及原生层直接调用 Vibrator 的地方全部关掉。
const bool kNoVibration = true;

/// 去掉「来过 x 天」与来过的日历。
const bool kNoVisits = true;

/// 去掉「语音通话」：对话顶栏的电话图标和 ＋ 面板里的那一项。
const bool kNoVoiceCall = true;
