import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'models.dart';
import 'notif_log.dart';
import 'schedule_data.dart';
import 'last_year_screen.dart' show lastYearReminders;
import 'laundry.dart';

class NotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  // HomeScreen ตั้งไว้ให้เปิดหน้าสรุปสัปดาห์เมื่อกดแจ้งเตือนรีวิว
  static void Function()? onWeeklyTap;
  static void Function()? onPlanTap;
  static void Function()? onLastYearTap;
  static void Function()? onLaundryTap;
  static void Function()? onLaundryWaterOff; // กด "ปิดน้ำแล้ว" ในแจ้งเตือน (แค่หยุดเตือน ไม่เริ่มขั้นต่อไป)
  static void Function()? onLaundryNextStep; // กด "เริ่ม…" ในแจ้งเตือน
  static void Function()? onLaundryNextRound; // กด "เริ่มรอบ 2" ในแจ้งเตือน
  static const planReminderHour = 7; // เตือนวางแผนทุกวัน 07:00

  static Future<void> init() async {
    tz.initializeTimeZones();
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _plugin.initialize(
      const InitializationSettings(android: android),
      onDidReceiveNotificationResponse: (r) {
        if (r.actionId == _waterOffAction) {
          onLaundryWaterOff?.call();
          return;
        }
        if (r.actionId == _nextStepAction) {
          onLaundryNextStep?.call();
          return;
        }
        if (r.actionId == _nextRoundAction) {
          onLaundryNextRound?.call();
          return;
        }
        if (r.payload == 'laundry') onLaundryTap?.call();
        if (r.payload == 'weekly') onWeeklyTap?.call();
        if (r.payload == 'plan') onPlanTap?.call();
        if (r.payload == 'lastyear') onLastYearTap?.call();
      },
    );
    final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.requestNotificationsPermission();
    for (final old in ['laundry_timer', 'laundry_alarm']) {
      // แทนด้วย $laundryChannel (ช่องเดิมอาจถูกระบบ/ผู้ผลิตเครื่องตั้งเป็นเงียบไว้ แก้จากแอพไม่ได้)
      try { await androidImpl?.deleteNotificationChannel(old); } catch (_) {}
    }
    try {
      // สร้างช่องไว้ก่อนเลย จะได้เช็ก/เปิดหน้าตั้งค่าของช่องนี้ได้ตั้งแต่ยังไม่เคยแจ้ง
      await androidImpl?.createNotificationChannel(const AndroidNotificationChannel(
        laundryChannel, _laundryChannelName,
        description: _laundryChannelDesc,
        importance: Importance.max,
        audioAttributesUsage: AudioAttributesUsage.alarm,
      ));
    } catch (_) {}
    await NotifLog.load();
    NotifLog.backfillRepeating(DateTime.now(), planHour: planReminderHour);
    await NotifLog.save();
    _ready = true;
  }

  // payload ของแจ้งเตือนที่เปิดแอพขึ้นมาตอนปิดอยู่ ('weekly' | 'plan' | 'lastyear' | 'laundry' | 'laundry_water_off' | 'laundry_next_step' | 'laundry_next_round' | null)
  static Future<String?> launchPayload() async {
    final d = await _plugin.getNotificationAppLaunchDetails();
    if (d?.didNotificationLaunchApp != true) return null;
    final r = d!.notificationResponse;
    return switch (r?.actionId) {
      _waterOffAction => 'laundry_water_off',
      _nextStepAction => 'laundry_next_step',
      _nextRoundAction => 'laundry_next_round',
      _ => r?.payload,
    };
  }

  // priority 1=สูง → แจ้ง 24h+1h ก่อน, 2=กลาง → 3h ก่อน, 3=ต่ำ → 1h ก่อน
  static Future<void> scheduleDeadline(int id, TaskItem task) async {
    if (!_ready || task.deadline == null || task.done) return;
    final deadline = task.deadline!;
    final now = DateTime.now();

    final leadHours = task.priority == 1 ? 24 : task.priority == 3 ? 1 : 3;
    final notifyAt = deadline.subtract(Duration(hours: leadHours));
    if (notifyAt.isAfter(now)) {
      NotifLog.add(NotifEntry(id, notifyAt, 'กำหนดส่งงานใกล้แล้ว', task.title, taskId: task.id));
      await _plugin.zonedSchedule(
        id,
        'กำหนดส่งงานใกล้แล้ว',
        task.title,
        tz.TZDateTime.from(notifyAt, tz.local),
        const NotificationDetails(android: AndroidNotificationDetails(
          'task_deadline', 'กำหนดส่งงาน',
          channelDescription: 'แจ้งเตือนเมื่องานใกล้ถึงกำหนด',
          importance: Importance.high, priority: Priority.high,
        )),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
    // priority สูง: แจ้งอีกครั้ง 1h ก่อนด้วย (id offset +10000)
    if (task.priority == 1) {
      final notifyAt1h = deadline.subtract(const Duration(hours: 1));
      if (notifyAt1h.isAfter(now)) {
        NotifLog.add(NotifEntry(id + 10000, notifyAt1h, '⚠️ งานสำคัญ — ใกล้ถึงกำหนดแล้ว', task.title, taskId: task.id));
        await _plugin.zonedSchedule(
          id + 10000,
          '⚠️ งานสำคัญ — ใกล้ถึงกำหนดแล้ว',
          task.title,
          tz.TZDateTime.from(notifyAt1h, tz.local),
          const NotificationDetails(android: AndroidNotificationDetails(
            'task_deadline', 'กำหนดส่งงาน',
            importance: Importance.max, priority: Priority.max,
          )),
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        );
      }
    }
    await NotifLog.save();
  }

  static Future<void> cancel(int id) async {
    if (!_ready) return;
    await _plugin.cancel(id);
    await _plugin.cancel(id + 10000); // priority-1 extra reminder
    NotifLog.removeFuture((x) => x == id || x == id + 10000);
    await NotifLog.save();
  }

  static Future<void> cancelAll() async {
    if (!_ready) return;
    await _plugin.cancelAll();
    NotifLog.removeFuture((_) => true);
    await NotifLog.save();
  }

  // ── แจ้งเตือนที่คิดจากข้อมูล (ก่อนคาบ ฯลฯ) id 20000–29999 · ลบของเดิมแล้วตั้งใหม่ทั้งชุด ─────
  // เรียกตอนเปิดแอพ/กลับเข้าแอพ/ออกจากแอพ/ปิดหน้าตาราง ข้อความจะได้ตรงกับงานค้างล่าสุด
  static const _derivedBase = 20000;

  static Future<void> rescheduleDerived(List<TaskItem> tasks) async {
    if (!_ready) return;
    for (final p in await _plugin.pendingNotificationRequests()) {
      if (p.id >= _derivedBase && p.id < _derivedBase + 10000) await _plugin.cancel(p.id);
    }
    NotifLog.removeFuture((x) => x >= _derivedBase && x < _derivedBase + 10000);
    var id = _derivedBase;
    for (final r in classReminders(ScheduleStore.blocks, tasks, DateTime.now())) {
      NotifLog.add(NotifEntry(id, r.at, r.title, r.body));
      await _plugin.zonedSchedule(
        id++, r.title, r.body,
        tz.TZDateTime.from(r.at, tz.local),
        const NotificationDetails(android: AndroidNotificationDetails(
          'class_reminder', 'เตือนก่อนคาบ',
          channelDescription: 'แจ้งก่อนเริ่มคาบสอน/งานพิเศษ 10 นาที พร้อมงานค้างของห้อง',
          importance: Importance.high, priority: Priority.high,
        )),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
    for (final r in lastYearReminders(tasks, DateTime.now())) {
      NotifLog.add(NotifEntry(id, r.at, r.title, r.body, payload: 'lastyear'));
      await _plugin.zonedSchedule(
        id++, r.title, r.body,
        tz.TZDateTime.from(r.at, tz.local),
        const NotificationDetails(android: AndroidNotificationDetails(
          'last_year', 'ปีที่แล้ววันนี้',
          channelDescription: 'งานที่ทำในวัน/เดือนเดียวกันของปีที่แล้ว',
          importance: Importance.defaultImportance, priority: Priority.defaultPriority,
        )),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        payload: 'lastyear',
      );
    }
    await NotifLog.save();
  }

  // ตั้งแจ้งเตือนประจำ 3 อย่าง: รีวิวรายสัปดาห์ (9999) วางแผนทุกเช้า (9998) และวันซักผ้าทุกเสาร์ (9997)
  static Future<void> scheduleWeeklyReview() async {
    if (!_ready) return;
    await _schedulePlanReminder();
    await _scheduleLaundryDay();
    await Laundry.resync(); // ล้างแจ้งเตือนทั้งหมดมา → ตั้งของรอบซักผ้าที่ค้างอยู่กลับ
    await _plugin.cancel(9999);
    final now = DateTime.now();
    final daysUntil = (7 - now.weekday) % 7;
    var next = now.add(Duration(days: daysUntil == 0 ? 7 : daysUntil));
    next = DateTime(next.year, next.month, next.day, 9, 0);
    await _plugin.zonedSchedule(
      9999,
      'Weekly Review',
      'ดูสรุปสัปดาห์ + เคลียร์กล่องรับ',
      tz.TZDateTime.from(next, tz.local),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'weekly_review', 'Weekly Review',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
      payload: 'weekly',
    );
  }

  static Future<void> _schedulePlanReminder() async {
    await _plugin.cancel(9998);
    final now = DateTime.now();
    var next = DateTime(now.year, now.month, now.day, planReminderHour);
    if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
    await _plugin.zonedSchedule(
      9998,
      'วางแผนวันนี้',
      'เลือกงานที่จะทำวันนี้ และงานกบ 🐸',
      tz.TZDateTime.from(next, tz.local),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'plan_reminder', 'วางแผนทุกเช้า',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: 'plan',
    );
  }

  // ── ซักผ้า ─────────────────────────────────────────────────────────────────
  // ครบแต่ละขั้นแล้วรอกดเริ่มขั้นต่อไป (ไม่เริ่มเอง): 9990 = ขั้นปัจจุบันครบ (มีปุ่มเริ่มขั้นต่อไป)
  // 9991–9993 = ถามซ้ำทุก nagEvery นาทีถ้ายังไม่กด · 9988 = นับถอยหลังค้างบนแถบแจ้งเตือน · 9997 = เตือนวันซักผ้าทุกเสาร์
  static const _waterOffAction = 'water_off', _nextRoundAction = 'next_round', _nextStepAction = 'next_step';
  static const _laundryFillId = 9990, _laundryNagCount = 3, laundryDayId = 9997, _laundryProgressId = 9988;
  static const laundryAlarmVolume = 80; // % ของเสียงปลุก ระหว่างซักผ้า
  static const _alarm = MethodChannel('mtb/alarm');
  static const _insistent = 4; // Notification.FLAG_INSISTENT: เสียงวนจนกว่าจะกด/ปัดทิ้ง

  /// ระหว่างซักผ้า ตั้งเสียงปลุกของเครื่องเป็น [laundryAlarmVolume]% (จำค่าเดิมไว้) · [on]=false คืนค่าเดิม
  static Future<void> laundryVolume(bool on) async {
    if (!_ready) return;
    try {
      await _alarm.invokeMethod(on ? 'boost' : 'restore', on ? laundryAlarmVolume : null);
    } catch (_) {} // ทดสอบ/เครื่องไม่รองรับ
  }

  static const laundryChannel = 'laundry_alarm2';
  static const _laundryChannelName = 'ซักผ้า (เสียงปลุก)';
  static const _laundryChannelDesc = 'แจ้งเมื่อปล่อยน้ำ/แช่/ปั่นครบเวลา ดังแม้ปิดเสียง วนจนกว่าจะกด';
  static const laundryTestId = 9989;

  // ปุ่มในแจ้งเตือนตอนขั้นที่ [pos] ครบ: ปิดน้ำแล้ว / เริ่มรอบ 2 / เริ่มขั้นถัดไป (ขั้นสุดท้าย = ไม่มีปุ่ม)
  static AndroidNotificationAction? _nextAction(int pos) {
    if (pos < 0 || pos >= laundryRows.length - 1) return null;
    final (r, s) = laundryRows[pos];
    final (nr, ns) = laundryRows[pos + 1];
    if (s.phase == LaundryPhase.filling) {
      return const AndroidNotificationAction(_waterOffAction, 'ปิดน้ำแล้ว ✓', showsUserInterface: true, cancelNotification: true);
    }
    if (nr != r) {
      return const AndroidNotificationAction(_nextRoundAction, 'เริ่มรอบ 2 (เปิดน้ำแล้ว)', showsUserInterface: true, cancelNotification: true);
    }
    return AndroidNotificationAction(_nextStepAction, 'เริ่ม${ns.label} ✓', showsUserInterface: true, cancelNotification: true);
  }

  static NotificationDetails _laundryDetails({AndroidNotificationAction? action}) =>
      NotificationDetails(android: AndroidNotificationDetails(
        // ช่องเสียงปลุก: ดังแม้ปิดเสียง/โหมดสั่น และวนจนกว่าจะกด
        laundryChannel, _laundryChannelName,
        channelDescription: _laundryChannelDesc,
        importance: Importance.max, priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        audioAttributesUsage: AudioAttributesUsage.alarm,
        visibility: NotificationVisibility.public,
        // เด้งเต็มจอ/เด้งหัวจอ แม้เครื่องปิดแบนเนอร์ไว้ · จอล็อกอยู่ก็เปิดจอขึ้นมา
        fullScreenIntent: true,
        additionalFlags: Int32List.fromList(const [_insistent]),
        actions: [if (action != null) action],
      ));

  static Future<void> _laundryAt(int id, DateTime at, String title, String body, AndroidNotificationAction? action) async {
    NotifLog.add(NotifEntry(id, at, title, body, payload: 'laundry'));
    final details = _laundryDetails(action: action);
    Future<void> schedule(AndroidScheduleMode mode) => _plugin.zonedSchedule(
      id, title, body, tz.TZDateTime.from(at, tz.local), details,
      androidScheduleMode: mode,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      payload: 'laundry',
    );
    // alarmClock = แบบนาฬิกาปลุก ระบบประหยัดแบตเลื่อน/ตัดทิ้งไม่ได้ (exactAllowWhileIdle บางยี่ห้อยังเลื่อนไปหลายนาที)
    for (final mode in [AndroidScheduleMode.alarmClock, AndroidScheduleMode.exactAllowWhileIdle]) {
      try {
        return await schedule(mode);
      } on PlatformException {
        // ยังไม่ได้อนุญาต "การปลุกและการช่วยเตือน"
      }
    }
    await schedule(AndroidScheduleMode.inexactAllowWhileIdle); // ทางสุดท้าย อาจช้าไปบ้าง
  }

  /// ปุ่ม "ทดสอบเสียง" ในหน้าซักผ้า: แจ้งแบบเดียวกับตอนครบเวลา อีก [seconds] วินาที
  static Future<void> testLaundryAlarm({int seconds = 5}) async {
    if (!_ready) return;
    await _plugin.cancel(laundryTestId);
    try {
      await _plugin.zonedSchedule(
        laundryTestId, '🔔 ทดสอบเสียงซักผ้า', 'ถ้าได้ยินเสียงและเห็นแจ้งเตือนเด้งขึ้นมา = ใช้ได้ กดเพื่อปิด',
        tz.TZDateTime.now(tz.local).add(Duration(seconds: seconds)), _laundryDetails(),
        androidScheduleMode: AndroidScheduleMode.alarmClock,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        payload: 'laundry',
      );
    } on PlatformException {
      await _plugin.show(laundryTestId, '🔔 ทดสอบเสียงซักผ้า', 'ยังไม่ได้อนุญาตการปลุก จึงแจ้งทันทีแทน', _laundryDetails(), payload: 'laundry');
    }
  }

  /// เปิดแอพอยู่ตอนขั้นนี้ครบเวลา แต่แจ้งเตือนที่ตั้งไว้ไม่ขึ้น (ระบบเลื่อน/ตัดทิ้ง) → แจ้งเองเดี๋ยวนี้
  static Future<void> ensureLaundryShown(int pos) async {
    if (!_ready) return;
    try {
      final active = await _plugin.getActiveNotifications();
      if (active.any((n) => (n.id ?? -1) >= _laundryFillId && (n.id ?? -1) < laundryDayId)) return;
    } catch (_) {}
    final (title, body) = laundryEndText(pos);
    await _plugin.show(_laundryFillId, title, body, _laundryDetails(action: _nextAction(pos)), payload: 'laundry');
  }

  /// สถานะสิทธิ์ที่ทำให้แจ้งเตือนซักผ้าดัง/เด้ง (null = เช็กไม่ได้)
  static Future<Map<String, dynamic>?> alarmHealth() async {
    try {
      return (await _alarm.invokeMapMethod<String, dynamic>('health', laundryChannel));
    } catch (_) {
      return null;
    }
  }

  /// เปิดหน้าตั้งค่าของระบบที่แก้เรื่องนั้น: notif | channel | exact | fsi | battery
  static Future<void> openAlarmSetting(String what) async {
    try {
      await _alarm.invokeMethod('open', {'what': what, 'channel': laundryChannel});
    } catch (_) {}
  }

  /// ขั้นที่ [pos] ครบตอน [end]: แจ้งเตือน + ถามซ้ำทุก nagEvery นาทีจนกว่าจะกดเริ่มขั้นต่อไป
  /// + นับถอยหลังค้างไว้บนแถบแจ้งเตือนจนครบ · [now] = ข้ามอันที่เลยเวลาไปแล้ว (ตอนตั้งใหม่ให้ขั้นที่ค้างอยู่)
  static Future<void> scheduleLaundryStep(int pos, DateTime end, {DateTime? now}) async {
    if (!_ready) return;
    final n = now ?? DateTime.now();
    final (r, s) = laundryRows[pos];
    final (title, body) = laundryEndText(pos);
    final action = _nextAction(pos);
    final every = LaundrySettings.nagEvery;
    final nags = action == null ? 0 : _laundryNagCount; // ขั้นสุดท้าย = เสร็จ ไม่ต้องถามซ้ำ
    final fill = s.phase == LaundryPhase.filling;
    final next = pos + 1 < laundryRows.length ? laundryRows[pos + 1].$2.label : '';
    for (var i = 0; i <= nags; i++) {
      final at = end.add(Duration(minutes: every * i));
      if (!at.isAfter(n)) continue;
      await _laundryAt(_laundryFillId + i, at,
          i == 0 ? title : fill ? '🚰 ยังไม่ได้ปิดน้ำ?' : '⏰ ยังไม่ได้เริ่ม$next',
          i == 0 ? body : fill ? 'ปล่อยน้ำเข้าเกินมา ${every * i} นาทีแล้ว' : '${s.label}ครบมา ${every * i} นาทีแล้ว',
          action);
    }
    await NotifLog.save();
    if (end.isAfter(n)) await _showProgress(r, s, end, n);
  }

  // แจ้งเตือนเงียบค้างบนแถบด้านบน: นับถอยหลังของระบบเอง (ไม่ต้องเปิดแอพ) หายเองตอนครบ
  static Future<void> _showProgress(int round, LaundryStep s, DateTime end, DateTime now) async {
    try {
      await _plugin.show(
        _laundryProgressId,
        '${s.emoji} กำลัง${s.label}',
        '${laundryRounds[round].name} · ครบ ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}',
        NotificationDetails(android: AndroidNotificationDetails(
          'laundry_progress', 'ซักผ้า (นับถอยหลัง)',
          channelDescription: 'เวลาที่เหลือของขั้นที่กำลังซัก แสดงค้างบนแถบแจ้งเตือน',
          importance: Importance.low, priority: Priority.low,
          playSound: false, enableVibration: false, onlyAlertOnce: true,
          ongoing: true, autoCancel: false,
          category: AndroidNotificationCategory.progress,
          visibility: NotificationVisibility.public,
          showWhen: true,
          when: end.millisecondsSinceEpoch,
          usesChronometer: true,
          chronometerCountDown: true,
          timeoutAfter: end.difference(now).inMilliseconds, // ครบแล้วหายไปเอง
        )),
        payload: 'laundry',
      );
    } catch (_) {}
  }

  // ยกเลิกตัวจับเวลาซักผ้าทั้งหมด (ไม่รวมเตือนวันเสาร์) + ปิดแจ้งเตือนที่ค้างอยู่บนเครื่อง
  static Future<void> cancelLaundry() async {
    if (!_ready) return;
    await _plugin.cancel(_laundryProgressId);
    for (var id = _laundryFillId; id < laundryDayId; id++) {
      await _plugin.cancel(id);
    }
    NotifLog.removeFuture((x) => x >= _laundryFillId && x < laundryDayId);
    await NotifLog.save();
  }

  // เปลี่ยนวัน/เวลาวันซักผ้าในหน้าตั้งค่า → ตั้งใหม่
  static Future<void> rescheduleLaundryDay() async {
    if (!_ready) return;
    await _plugin.cancel(laundryDayId);
    await _scheduleLaundryDay();
  }

  static Future<void> _scheduleLaundryDay() async {
    // ตั้งไว้แล้วไม่ต้องตั้งใหม่ — ยกเลิกแล้วคิดจากตอนนี้ จะข้ามวันนี้ถ้าเปิดแอพหลังเวลาเตือน ก่อน Android ส่งแจ้งเตือน
    if ((await _plugin.pendingNotificationRequests()).any((p) => p.id == laundryDayId)) return;
    await _plugin.zonedSchedule(
      laundryDayId,
      '🧺 วันนี้วันซักผ้า',
      'กดเพื่อเริ่มปล่อยน้ำเข้า ${laundryRounds.first.fill.minutes} นาที',
      tz.TZDateTime.from(nextLaundryDay(DateTime.now(), LaundrySettings.weekday, LaundrySettings.hour, LaundrySettings.minute), tz.local),
      const NotificationDetails(android: AndroidNotificationDetails(
        'laundry_day', 'วันซักผ้าประจำสัปดาห์',
        importance: Importance.defaultImportance, priority: Priority.defaultPriority,
      )),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
      payload: 'laundry',
    );
  }
}
