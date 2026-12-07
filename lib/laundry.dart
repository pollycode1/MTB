import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'notification_service.dart';

// ── ซักผ้า (ทุกวันเสาร์ หรือกดเองวันไหนก็ได้) ─────────────────────────────────────
// รอบ 1 ซัก: ปล่อยน้ำเข้า 5 → (กด "ปิดน้ำแล้ว") → (กด "เริ่มแช่ผ้า") → แช่ผ้า 20 → ปั่น 10 → ปล่อยน้ำออก 3
// รอบ 2 น้ำยาปรับผ้านุ่ม: (กด "เริ่มรอบ 2") ปล่อยน้ำเข้า 5 → (กด "ปิดน้ำแล้ว") → (กด "เริ่มปั่น…") → ปั่นกับน้ำยา 10 → ปล่อยน้ำออก 3
// (นาทีคือค่าเริ่มต้น ปรับเองได้ในหน้าตั้งค่าซักผ้า → LaundrySettings)
// ทุกขั้นครบแล้วรอกดเริ่มขั้นต่อไปเอง (ในแอพหรือในแจ้งเตือน)
// เก็บแค่ขั้นที่ + เวลาเริ่มขั้นนั้น ที่เหลือคิดจากเวลาปัจจุบัน → ปิดแอพไปแล้วกลับมาก็ยังนับถูก

// waitWaterOff / waitNext / betweenRounds = ขั้นครบแล้ว รอผู้ใช้กดเริ่มขั้นต่อไป (ไม่เริ่มเอง)
enum LaundryPhase { idle, filling, waitWaterOff, soak, spin, drain, waitNext, betweenRounds, done }

class LaundryStep {
  final String key; // ใช้เก็บเวลาที่ผู้ใช้ปรับเอง
  final LaundryPhase phase;
  final String label;
  final int defaultMinutes;
  final String emoji;
  final bool nextRound; // แจ้งเตือนตอนครบมีปุ่ม "เริ่มรอบ 2"
  const LaundryStep(this.key, this.phase, this.label, this.defaultMinutes, this.emoji, {this.nextRound = false});
  int get minutes => LaundrySettings.minutesFor(this);
}

class LaundryRound {
  final String name;
  final LaundryStep fill;
  final List<LaundryStep> wash; // ครบแต่ละขั้นแล้วรอกดเริ่มขั้นต่อไป
  const LaundryRound(this.name, this.fill, this.wash);
}

const laundryRounds = [
  LaundryRound('รอบ 1 · ซัก',
    LaundryStep('fill1', LaundryPhase.filling, 'ปล่อยน้ำเข้า', 5, '🚰'),
    [
      LaundryStep('soak1', LaundryPhase.soak, 'แช่ผ้า', 20, '🧺'),
      LaundryStep('spin1', LaundryPhase.spin, 'ปั่น', 10, '🌀'),
      LaundryStep('drain1', LaundryPhase.drain, 'ปล่อยน้ำออก', 3, '🚿', nextRound: true),
    ]),
  LaundryRound('รอบ 2 · น้ำยาปรับผ้านุ่ม',
    LaundryStep('fill2', LaundryPhase.filling, 'ปล่อยน้ำเข้า + น้ำยาปรับผ้านุ่ม', 5, '🚰'),
    [
      LaundryStep('spin2', LaundryPhase.spin, 'ปั่นกับน้ำยาปรับผ้านุ่ม', 10, '🌀'),
      LaundryStep('drain2', LaundryPhase.drain, 'ปล่อยน้ำออก', 3, '✅'),
    ]),
];

// ข้อความแจ้งเตือนตอนขั้นที่ [pos] (ลำดับใน laundryRows) ครบ (คิดจากเวลาที่ตั้งไว้ตอนนี้)
(String, String) laundryEndText(int pos) {
  final s = laundryRows[pos].$2;
  if (pos == laundryRows.length - 1) {
    return ('${s.emoji} ซักผ้าเสร็จแล้ว', '${s.label}ครบ ${s.minutes} นาที เอาผ้าไปตากได้เลย');
  }
  final next = laundryRows[pos + 1].$2;
  if (s.phase == LaundryPhase.filling) {
    return ('${s.emoji} ครบ ${s.minutes} นาทีแล้ว — ปิดน้ำหรือยัง?', 'ปิดน้ำแล้วกด "ปิดน้ำแล้ว" แล้วค่อยกดเริ่ม${next.label}เองเมื่อพร้อม');
  }
  if (laundryRows[pos + 1].$1 != laundryRows[pos].$1) {
    return ('${s.emoji} ${s.label}ครบ — ต่อรอบ 2', 'เปิดน้ำเข้า ใส่น้ำยาปรับผ้านุ่ม แล้วกด "เริ่มรอบ 2"');
  }
  return ('${s.emoji} ${s.label}ครบ ${s.minutes} นาที', 'กด "เริ่ม${next.label}" เมื่อพร้อม (${next.minutes} นาที)');
}

// เวลาที่ผู้ใช้ปรับเอง (หน้าตั้งค่าซักผ้า) · prefs laundry_times
class LaundrySettings {
  static const _pref = 'laundry_times';
  static const defaultWeekday = DateTime.saturday, defaultHour = 8, defaultMinute = 0, defaultNag = 2;
  static Map<String, int> minutes = {};
  static int weekday = defaultWeekday, hour = defaultHour, minute = defaultMinute;
  static int nagEvery = defaultNag; // ยังไม่ปิดน้ำ → ถามซ้ำทุกกี่นาที

  static int minutesFor(LaundryStep s) => minutes[s.key] ?? s.defaultMinutes;

  static void fromJson(Map<String, dynamic> j) {
    minutes = {
      for (final e in ((j['steps'] as Map?) ?? {}).entries)
        if (e.value is num && (e.value as num) > 0) e.key as String: (e.value as num).toInt(),
    };
    weekday = ((j['weekday'] as num?)?.toInt() ?? defaultWeekday).clamp(1, 7);
    hour = ((j['hour'] as num?)?.toInt() ?? defaultHour).clamp(0, 23);
    minute = ((j['minute'] as num?)?.toInt() ?? defaultMinute).clamp(0, 59);
    nagEvery = ((j['nag'] as num?)?.toInt() ?? defaultNag).clamp(1, 30);
  }

  static Map<String, dynamic> toJson() =>
      {'steps': minutes, 'weekday': weekday, 'hour': hour, 'minute': minute, 'nag': nagEvery};

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      fromJson(jsonDecode(p.getString(_pref) ?? '{}') as Map<String, dynamic>);
    } catch (_) {
      fromJson({});
    }
  }

  static Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_pref, jsonEncode(toJson()));
  }
}

// ทุกขั้นเรียงต่อกัน (ใช้แสดงรายการขั้นในหน้าซักผ้า)
final laundryRows = [
  for (final (r, round) in laundryRounds.indexed) ...[(r, round.fill), for (final s in round.wash) (r, s)],
];

class LaundryStatus {
  final LaundryPhase phase;
  final int round; // 0 = รอบซัก, 1 = รอบน้ำยาปรับผ้านุ่ม
  final int pos; // ลำดับใน laundryRows ของขั้นปัจจุบัน/ขั้นที่เพิ่งครบ (-1 = ยังไม่เริ่ม, laundryRows.length = เสร็จ)
  final DateTime? endsAt; // ขั้นปัจจุบันครบเมื่อไร (null = ไม่ได้นับอยู่)
  const LaundryStatus(this.phase, {this.round = 0, this.pos = -1, this.endsAt});
  LaundryStep? get step => pos >= 0 && pos < laundryRows.length ? laundryRows[pos].$2 : null;
  bool get waiting => phase == LaundryPhase.waitWaterOff || phase == LaundryPhase.waitNext;
  // ขั้นที่จะเริ่มเมื่อกด (ตอนรอ)
  LaundryStep? get next => waiting && pos + 1 < laundryRows.length ? laundryRows[pos + 1].$2 : null;
  Duration left(DateTime now) => endsAt == null || !endsAt!.isAfter(now) ? Duration.zero : endsAt!.difference(now);
}

// [pos] = ขั้นที่เริ่มล่าสุด, [at] = เวลาที่กดเริ่มขั้นนั้น
// [waterOff] = ขั้นปล่อยน้ำเข้านี้กด "ปิดน้ำแล้ว" แล้ว → หยุดนับ รอกดเริ่มขั้นต่อไปเอง (waitNext)
LaundryStatus laundryStatus(int pos, DateTime? at, DateTime now, {bool waterOff = false}) {
  if (at == null || pos < 0 || pos >= laundryRows.length) return const LaundryStatus(LaundryPhase.idle);
  final (r, s) = laundryRows[pos];
  final end = at.add(Duration(minutes: s.minutes));
  final off = waterOff && s.phase == LaundryPhase.filling;
  if (off) {
    final since = now.isAfter(end) ? end : now;
    if (now.difference(since) >= const Duration(hours: 3)) return const LaundryStatus(LaundryPhase.idle);
    return LaundryStatus(LaundryPhase.waitNext, round: r, pos: pos);
  }
  if (now.isBefore(end)) return LaundryStatus(s.phase, round: r, pos: pos, endsAt: end);
  final last = pos == laundryRows.length - 1;
  // ทิ้งไว้นานเกิน (เสร็จแล้ว 1 ชม. / ลืมกด 3 ชม. เช่นจากสัปดาห์ก่อน) = เริ่มใหม่
  if (now.difference(end) >= Duration(hours: last ? 1 : 3)) return const LaundryStatus(LaundryPhase.idle);
  if (last) return LaundryStatus(LaundryPhase.done, round: r, pos: laundryRows.length);
  if (s.phase == LaundryPhase.filling) return LaundryStatus(LaundryPhase.waitWaterOff, round: r, pos: pos);
  final nextRound = laundryRows[pos + 1].$1;
  if (nextRound != r) return LaundryStatus(LaundryPhase.betweenRounds, round: nextRound, pos: pos + 1);
  return LaundryStatus(LaundryPhase.waitNext, round: r, pos: pos);
}

// วันซักผ้าครั้งถัดไป (ถ้าวันนี้ใช่และยังไม่ถึงเวลา = วันนี้)
DateTime nextLaundryDay(DateTime now, int weekday, int hour, [int minute = 0]) {
  var d = DateTime(now.year, now.month, now.day, hour, minute);
  while (d.weekday != weekday || !d.isAfter(now)) {
    d = DateTime(d.year, d.month, d.day + 1, hour, minute);
  }
  return d;
}

const laundryWeekdays = ['จันทร์', 'อังคาร', 'พุธ', 'พฤหัส', 'ศุกร์', 'เสาร์', 'อาทิตย์'];
String laundryDayLabel() =>
    'วัน${laundryWeekdays[LaundrySettings.weekday - 1]} ${LaundrySettings.hour.toString().padLeft(2, '0')}:${LaundrySettings.minute.toString().padLeft(2, '0')}';

class Laundry {
  static const _pref = 'laundry_state2'; // {"pos": ลำดับขั้น, "at": iso เวลาเริ่มขั้นนั้น, "off": กดปิดน้ำแล้ว} (laundry_state เดิมเลิกใช้)
  static int pos = -1;
  static DateTime? at;
  static bool waterOff = false; // ขั้นปล่อยน้ำเข้าที่ pos กด "ปิดน้ำแล้ว" แล้ว (รอกดเริ่มขั้นต่อไป)
  static final changed = ValueNotifier<int>(0); // หน้าซักผ้าฟังไว้ (กดปุ่มในแจ้งเตือนตอนเปิดหน้าอยู่)
  static Future<void> _queue = Future.value();

  // ทำทีละคำสั่ง: กดเริ่ม/ปิดน้ำ/ยกเลิกซ้อนกัน (เช่นกดในแจ้งเตือนกับในแอพพร้อมกัน) ไม่ให้สถานะกับแจ้งเตือนเพี้ยน
  static Future<void> _serial(Future<void> Function() f) => _queue = _queue.then((_) => f()).catchError((_) {});

  // ── เฝ้าตอนเปิดแอพอยู่: ขั้นที่นับอยู่ครบเวลา → ถ้าแจ้งเตือนที่ตั้งไว้ไม่ขึ้นภายในไม่กี่วินาที แจ้งเองเลย ──
  static Timer? _watch;
  static (int, DateTime)? _counting; // ขั้น · ครบเมื่อไร ของขั้นที่กำลังนับ

  static void startWatch() {
    _watch ??= Timer.periodic(const Duration(seconds: 3), (_) => _check());
  }

  static void _check() {
    final now = DateTime.now();
    final prev = _counting;
    final st = status(now);
    _counting = st.endsAt != null ? (st.pos, st.endsAt!) : null;
    if (prev == null || _counting != null) return;
    final (p, end) = prev;
    // เพิ่งครบ (ไม่ใช่กดยกเลิก/กดข้ามก่อนเวลา) · รอ 4 วิให้แจ้งเตือนที่ตั้งไว้ขึ้นก่อน
    if (pos != p || now.isBefore(end) || now.difference(end) > const Duration(minutes: 1)) return;
    final startedAt = at;
    Future.delayed(const Duration(seconds: 4), () {
      if (pos != p || at != startedAt) return; // กดไปต่อแล้ว
      NotificationService.ensureLaundryShown(p);
    });
  }

  static LaundryStatus status([DateTime? now]) => laundryStatus(pos, at, now ?? DateTime.now(), waterOff: waterOff);

  static Future<void> load() async {
    await LaundrySettings.load();
    final p = await SharedPreferences.getInstance();
    try {
      final j = jsonDecode(p.getString(_pref) ?? '{}') as Map<String, dynamic>;
      pos = (j['pos'] as num?)?.toInt() ?? -1;
      at = DateTime.tryParse(j['at'] as String? ?? '');
      waterOff = j['off'] == true;
    } catch (_) {
      pos = -1;
      at = null;
      waterOff = false;
    }
    changed.value++;
  }

  static Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_pref, jsonEncode({'pos': pos, if (at != null) 'at': at!.toIso8601String(), if (waterOff) 'off': true}));
    changed.value++;
  }

  // เริ่มนับขั้นที่ [p] ตั้งแต่ตอนนี้ + ตั้งแจ้งเตือนตอนครบ
  static Future<void> _start(int p) async {
    pos = p;
    at = DateTime.now();
    waterOff = false;
    await _save();
    await NotificationService.cancelLaundry();
    await NotificationService.laundryVolume(true);
    await _schedule(at!);
  }

  static Future<void> _schedule(DateTime now) async {
    final st = status(now);
    if (st.phase == LaundryPhase.idle || st.phase == LaundryPhase.done || waterOff) return; // ปิดน้ำแล้ว = ไม่ต้องเตือน รอกดเอง
    final end = at!.add(Duration(minutes: laundryRows[pos].$2.minutes));
    await NotificationService.scheduleLaundryStep(pos, end, now: now);
  }

  // ปุ่มใหญ่ตอนยังไม่เริ่ม/เสร็จแล้ว/รอรอบ 2: รอรอบ 2 อยู่ = เริ่มรอบ 2 · นอกนั้น = เริ่มรอบ 1 ใหม่
  static Future<void> startFill() => _serial(() async {
    final st = status();
    await _start(st.phase == LaundryPhase.betweenRounds ? st.pos : 0);
  });

  /// กด "ปิดน้ำแล้ว" (ในแอพ กดก่อนครบได้ หรือปุ่มในแจ้งเตือน): แค่หยุดนับ/หยุดเตือนขั้นปล่อยน้ำเข้า
  /// ไม่เริ่มขั้นต่อไปเอง → รอกด "เริ่ม…" อีกที
  static Future<void> confirmWaterOff() => _serial(() async {
    final st = status();
    if (st.phase != LaundryPhase.filling && st.phase != LaundryPhase.waitWaterOff) return; // แจ้งเตือนเก่าที่ค้าง/กดซ้ำ
    waterOff = true;
    await _save();
    await NotificationService.cancelLaundry();
  });

  /// กดเริ่มขั้นต่อไป (ปุ่มในแอพ หรือ "เริ่ม…"/"เริ่มรอบ 2" ในแจ้งเตือน)
  /// รับเฉพาะตอนขั้นปัจจุบันครบแล้ว (หรือปิดน้ำแล้ว) รอกดอยู่ · ยังไม่ได้ปิดน้ำ = ต้องกด "ปิดน้ำแล้ว" ก่อน
  static Future<void> next() => _serial(() async {
    final st = status();
    if (st.phase != LaundryPhase.waitNext && st.phase != LaundryPhase.betweenRounds) return; // กดแจ้งเตือนเก่าที่ค้าง/กดซ้ำ
    if (pos + 1 < laundryRows.length) await _start(pos + 1);
  });

  /// แตะขั้นในรายการ = ข้ามไปเริ่มขั้นนั้นเลย · [p] = ลำดับใน laundryRows
  static Future<void> jumpTo(int p) => _serial(() async {
    if (p >= 0 && p < laundryRows.length) await _start(p);
  });

  // เปลี่ยนเวลาในหน้าตั้งค่า → ตั้งแจ้งเตือนของขั้นที่กำลังซักใหม่ตามเวลาใหม่ + วันซักผ้าประจำสัปดาห์
  static Future<void> settingsChanged() async {
    await LaundrySettings.save();
    changed.value++;
    await _serial(NotificationService.cancelLaundry);
    await resync();
    await NotificationService.rescheduleLaundryDay();
  }

  static Future<void> reset() => _serial(() async {
    pos = -1;
    at = null;
    waterOff = false;
    await _save();
    await NotificationService.cancelLaundry();
    await NotificationService.laundryVolume(false);
  });

  // ตั้งแจ้งเตือนที่ยังไม่ถึงเวลาของขั้นที่ค้างอยู่ใหม่ (หลังล้างแจ้งเตือนทั้งหมด/เปิดแอพ)
  static Future<void> resync() => _serial(() async {
    final now = DateTime.now();
    final st = status(now);
    if (st.phase == LaundryPhase.idle || st.phase == LaundryPhase.done) {
      await NotificationService.laundryVolume(false); // ซักเสร็จแล้ว → คืนเสียงปลุกเดิม
      return;
    }
    await _schedule(now);
  });
}
