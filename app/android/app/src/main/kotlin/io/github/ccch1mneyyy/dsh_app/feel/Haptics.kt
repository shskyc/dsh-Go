package io.github.ccch1mneyyy.dsh_app.feel

import android.view.View

/**
 * 本构建（纯远程控制版）不产生任何振动。
 *
 * 界面上的触感反馈（宠物、手机操控悬浮层等）原来直接调
 * `View.performHapticFeedback`，这里统一换成一个永远不震的调用，
 * 免得每个调用点各写一次条件。
 */
fun View.hapticOff(): Boolean = false
