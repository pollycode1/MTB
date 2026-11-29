package com.example.mtb

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.app.AlarmManager
import android.app.NotificationManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.speech.RecognizerIntent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingVoice: MethodChannel.Result? = null

    // บันทึกแอพเด้งลง Download/MTB/mtb-crash.txt (และในโฟลเดอร์แอพ) เพื่อส่งให้ดูได้โดยไม่ต้องต่อคอม
    override fun onCreate(savedInstanceState: Bundle?) {
        // ครั้งก่อนปิดไปเอง → เปิดหน้ารายงาน (คนละ process) ให้คัดลอกส่งได้
        try {
            CrashReportActivity.pending(this)?.let {
                startActivity(Intent(this, CrashReportActivity::class.java)
                    .putExtra(CrashReportActivity.EXTRA_TEXT, it)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
        } catch (_: Throwable) {}
        super.onCreate(savedInstanceState)
        showOverLockIfAlarm(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        showOverLockIfAlarm(intent)
    }

    // เปิดจากแจ้งเตือนซักผ้า (เต็มจอ) → ขึ้นทับจอล็อกและเปิดจอ · ครั้งอื่นไม่ทับจอล็อก (มีชื่อนักเรียนในงาน)
    private fun showOverLockIfAlarm(i: Intent?) {
        val alarm = i?.action == "SELECT_NOTIFICATION" && i.getStringExtra("payload") == "laundry"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(alarm)
            setTurnScreenOn(alarm)
        }
    }

    override fun onStop() {
        super.onStop()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(false)
            setTurnScreenOn(false)
        }
    }

    // สิทธิ์ที่ทำให้แจ้งเตือนซักผ้าดัง/เด้งขึ้นมา (หน้าซักผ้าโชว์ปุ่มแก้ให้ถ้าขาด)
    private fun alarmHealth(channel: String): Map<String, Any> {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val out = mutableMapOf<String, Any>("notif" to nm.areNotificationsEnabled())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = nm.getNotificationChannel(channel)
            // ต่ำกว่า HIGH = ไม่เด้ง/ไม่มีเสียง
            out["channel"] = ch == null || (ch.importance >= NotificationManager.IMPORTANCE_HIGH && ch.sound != null)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            out["exact"] = (getSystemService(Context.ALARM_SERVICE) as AlarmManager).canScheduleExactAlarms()
        }
        if (Build.VERSION.SDK_INT >= 34) out["fsi"] = nm.canUseFullScreenIntent()
        out["battery"] = (getSystemService(Context.POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(packageName)
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        out["alarmVolume"] = am.getStreamVolume(AudioManager.STREAM_ALARM) > 0
        return out
    }

    private fun openSetting(what: String, channel: String) {
        val pkg = Uri.parse("package:$packageName")
        val i = when (what) {
            "notif" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            "channel" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName).putExtra(Settings.EXTRA_CHANNEL_ID, channel)
                else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg)
            "exact" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, pkg) else null
            "fsi" -> if (Build.VERSION.SDK_INT >= 34)
                Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, pkg) else null
            "battery" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, pkg)
            "app" -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg)
            else -> null
        } ?: Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg)
        try {
            startActivity(i)
        } catch (_: Throwable) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg))
        }
    }

    // ระหว่างซักผ้า: ตั้งเสียงปลุกเป็น x% (จำค่าเดิม) · restore = คืนค่าเดิม
    private fun alarmVolume(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val prefs = getSharedPreferences("mtb_alarm", Context.MODE_PRIVATE)
            val max = am.getStreamMaxVolume(AudioManager.STREAM_ALARM)
            when (call.method) {
                "boost" -> {
                    if (!prefs.contains("saved")) prefs.edit().putInt("saved", am.getStreamVolume(AudioManager.STREAM_ALARM)).apply()
                    val pct = (call.arguments as? Int) ?: 80
                    am.setStreamVolume(AudioManager.STREAM_ALARM, Math.round(max * pct / 100f).coerceIn(1, max), 0)
                }
                "restore" -> if (prefs.contains("saved")) {
                    am.setStreamVolume(AudioManager.STREAM_ALARM, prefs.getInt("saved", max).coerceIn(0, max), 0)
                    prefs.edit().remove("saved").apply()
                }
                "health" -> return result.success(alarmHealth(call.arguments as String))
                "open" -> {
                    openSetting(call.argument<String>("what") ?: "app", call.argument<String>("channel") ?: "")
                    return result.success(null)
                }
                else -> return result.notImplemented()
            }
            result.success(null)
        } catch (e: Throwable) {
            result.error("volume", e.toString(), null)
        }
    }

    // พิมพ์ด้วยเสียง: ใช้หน้าฟังเสียงของระบบ (Google) ไม่ต้องขอสิทธิ์ไมค์เอง · คืนข้อความหรือ null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mtb/alarm").setMethodCallHandler(::alarmVolume)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mtb/voice").setMethodCallHandler { call, result ->
            if (call.method != "listen") return@setMethodCallHandler result.notImplemented()
            pendingVoice?.success(null)
            pendingVoice = result
            try {
                startActivityForResult(voiceIntent(), VOICE_REQUEST)
            } catch (_: ActivityNotFoundException) {
                pendingVoice = null
                result.error("no_recognizer", "เครื่องนี้ไม่มีระบบรับเสียงพูด", null)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != VOICE_REQUEST) return
        pendingVoice?.success(if (resultCode == Activity.RESULT_OK) spokenText(data) else null)
        pendingVoice = null
    }

    companion object {
        const val VOICE_REQUEST = 7301
        fun voiceIntent() = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "th-TH")
            putExtra(RecognizerIntent.EXTRA_PROMPT, "พูดงานที่ต้องทำ (หลายงานได้)")
        }

        fun spokenText(data: Intent?): String? =
            data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.trim()?.ifEmpty { null }
    }
}
