package com.controlloremoto.mobile_controller_app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Path
import android.os.Bundle
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import kotlin.math.hypot

/**
 * Servizio di accessibilità usato quando il telefono è l'host controllato:
 * riceve tocchi, trascinamenti, rotella e testo dal controller (PC) e li
 * esegue sul telefono con dispatchGesture / ACTION_SET_TEXT.
 */
class RemoteControlAccessibilityService : AccessibilityService() {
    companion object {
        @Volatile
        var instance: RemoteControlAccessibilityService? = null
    }

    private var downX = -1f
    private var downY = -1f
    private var downAt = 0L
    private var lastX = 0.5f
    private var lastY = 0.5f

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        if (instance === this) instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Non serve ascoltare gli eventi: eseguiamo solo azioni richieste.
    }

    override fun onInterrupt() {}

    private fun screenPoint(nx: Int, ny: Int): Pair<Float, Float> {
        val m = resources.displayMetrics
        val fx = nx.coerceIn(0, 65535) / 65535f
        val fy = ny.coerceIn(0, 65535) / 65535f
        return Pair(fx * m.widthPixels, fy * m.heightPixels)
    }

    /** kind: 1 move, 2 down, 3 up, 4 wheel (stessi codici del protocollo). */
    fun onPointer(kind: Int, nx: Int, ny: Int, code: Int) {
        val (x, y) = screenPoint(nx, ny)
        when (kind) {
            1 -> {
                lastX = x
                lastY = y
            }
            2 -> {
                if (code == 1) {
                    downX = x
                    downY = y
                    downAt = SystemClock.uptimeMillis()
                }
                lastX = x
                lastY = y
            }
            3 -> {
                when (code) {
                    1 -> {
                        if (downX >= 0f) {
                            val dist = hypot(x - downX, y - downY)
                            val duration = (SystemClock.uptimeMillis() - downAt)
                                .coerceIn(40L, 900L)
                            if (dist < 24f) {
                                tap(downX, downY)
                            } else {
                                swipe(downX, downY, x, y, duration)
                            }
                        }
                        downX = -1f
                        lastX = x
                        lastY = y
                    }
                    2 -> {
                        // Tasto destro: tap nel punto (utile per menu contestuali).
                        tap(x, y)
                    }
                }
            }
            4 -> {
                // Rotella: code = delta in unità da 120 (positivo = verso l'alto).
                val notches = (code / 120).coerceIn(-6, 6)
                if (notches != 0) {
                    val m = resources.displayMetrics
                    val span = m.heightPixels * 0.28f
                    val dir = if (notches > 0) 1f else -1f
                    val startY = (lastY + dir * span / 2f)
                        .coerceIn(m.heightPixels * 0.08f, m.heightPixels * 0.92f)
                    val endY = (lastY - dir * span / 2f)
                        .coerceIn(m.heightPixels * 0.08f, m.heightPixels * 0.92f)
                    swipe(lastX, startY, lastX, endY, 220L)
                }
            }
        }
    }

    /** kind == 5 (keydown); i keyup vengono ignorati. */
    fun onKey(kind: Int, code: Int) {
        if (kind != 5) return
        when (code) {
            0x1B -> performGlobalAction(GLOBAL_ACTION_BACK) // Esc -> Indietro
            0x08 -> deleteLastChar() // Backspace
            0x0D -> appendText("\n") // Invio
            0x7F -> deleteLastChar()
        }
    }

    fun onText(text: String) {
        if (text.isNotEmpty()) appendText(text)
    }

    private fun focusedInput(): AccessibilityNodeInfo? {
        return try {
            findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: rootInActiveWindow?.findFocus(
                AccessibilityNodeInfo.FOCUS_INPUT
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun appendText(text: String) {
        val node = focusedInput() ?: return
        val current = node.text?.toString() ?: ""
        setNodeText(node, current + text)
    }

    private fun deleteLastChar() {
        val node = focusedInput() ?: return
        val current = node.text?.toString() ?: return
        if (current.isEmpty()) return
        var end = current.length - 1
        if (end > 0 && Character.isLowSurrogate(current[end]) &&
            Character.isHighSurrogate(current[end - 1])
        ) {
            end--
        }
        setNodeText(node, current.substring(0, end))
    }

    private fun setNodeText(node: AccessibilityNodeInfo, value: String) {
        val args = Bundle().apply {
            putCharSequence(
                AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value
            )
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, value.length)
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, value.length)
        }
        if (node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) return
        // Fallback: appunti + incolla (per campi che non accettano ACTION_SET_TEXT).
        try {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            cm.setPrimaryClip(ClipData.newPlainText("remote", value))
            node.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
            node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        } catch (_: Exception) {
        }
    }

    private fun tap(x: Float, y: Float) {
        val path = Path().apply { moveTo(x, y) }
        val stroke = GestureDescription.StrokeDescription(path, 0, 60)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        try {
            dispatchGesture(gesture, null, null)
        } catch (_: Exception) {
        }
    }

    private fun swipe(x1: Float, y1: Float, x2: Float, y2: Float, durationMs: Long) {
        val path = Path().apply {
            moveTo(x1, y1)
            lineTo(x2, y2)
        }
        val dur = durationMs.coerceIn(30L, 1200L)
        val stroke = GestureDescription.StrokeDescription(path, 0, dur)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        try {
            dispatchGesture(gesture, null, null)
        } catch (_: Exception) {
        }
    }
}
