import 'dart:async';
import 'package:flutter/material.dart';
import 'laundry.dart';
import 'models.dart';
import 'notification_service.dart';

class LaundryScreen extends StatefulWidget {
  const LaundryScreen({super.key});
  @override
  State<LaundryScreen> createState() => _LaundryScreenState();
}

class _LaundryScreenState extends State<LaundryScreen> with WidgetsBindingObserver {
  Timer? _tick;
  Map<String, dynamic>? _health; // สิทธิ์ที่ทำให้แจ้งเตือนดัง/เด้ง (เช็กใหม่ทุกครั้งที่กลับเข้าหน้านี้)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Laundry.changed.addListener(_refresh);
    Laundry.load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
    _checkHealth();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    Laundry.changed.removeListener(_refresh);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkHealth(); // กลับมาจากหน้าตั้งค่าของระบบ
  }

  Future<void> _checkHealth() async {
    final h = await NotificationService.alarmHealth();
    if (mounted) setState(() => _health = h);
  }

  // (key, ข้อความ, ปุ่มเปิดหน้าตั้งค่าไหน) ที่ยังไม่ผ่าน
  static const _checks = [
    ('notif', 'แอพนี้ถูกปิดการแจ้งเตือนอยู่', 'notif'),
    ('channel', 'ช่อง "ซักผ้า (เสียงปลุก)" ไม่มีเสียงหรือไม่เด้ง · เปิดเสียง + แบนเนอร์/แจ้งเตือนแบบลอย', 'channel'),
    ('exact', 'ยังไม่ได้อนุญาต "การปลุกและการช่วยเตือน" แจ้งเตือนอาจช้าหลายนาที', 'exact'),
    ('fsi', 'ยังไม่ได้อนุญาตแจ้งเตือนแบบเต็มหน้าจอ', 'fsi'),
    ('battery', 'แอพถูกจำกัดแบตเตอรี่ ระบบอาจเลื่อนแจ้งเตือน · เลือก "ไม่จำกัด"', 'battery'),
    ('alarmVolume', 'เสียงปลุกของเครื่องปิดอยู่ (0)', 'app'),
  ];

  Widget _healthCard() {
    final h = _health;
    final bad = [for (final c in _checks) if (h != null && h[c.$1] == false) c];
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: bad.isEmpty ? kCSurf : kCRed.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: bad.isEmpty ? kCText.withValues(alpha: .07) : kCRed.withValues(alpha: .5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(bad.isEmpty ? '🔔 เสียงแจ้งเตือนซักผ้า' : '⚠️ แจ้งเตือนอาจไม่ดัง — แตะเพื่อแก้',
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: kCText)),
        for (final c in bad)
          InkWell(
            onTap: () => NotificationService.openAlarmSetting(c.$3),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(child: Text(c.$2, style: TextStyle(fontSize: 12.5, height: 1.4, color: kCText.withValues(alpha: .85)))),
                const Icon(Icons.chevron_right_rounded, size: 18, color: kCGoldDark),
              ]),
            ),
          ),
        Wrap(spacing: 4, children: [
          TextButton.icon(
            onPressed: () {
              NotificationService.testLaundryAlarm();
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('อีก 5 วินาทีจะดัง · ลองปิดจอรอก็ได้'), duration: Duration(seconds: 3)));
            },
            icon: const Icon(Icons.notifications_active_outlined, size: 18, color: kCGoldDark),
            label: const Text('ทดสอบเสียง (5 วิ)', style: TextStyle(color: kCGoldDark, fontWeight: FontWeight.w600)),
          ),
          TextButton(
            onPressed: () => NotificationService.openAlarmSetting('channel'),
            child: Text('ตั้งค่าเสียง/เด้ง', style: TextStyle(color: kCText.withValues(alpha: .6))),
          ),
        ]),
      ]),
    );
  }

  void _refresh() { if (mounted) setState(() {}); }

  static String _mmss(Duration d) =>
      '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final st = Laundry.status(now);
    final isSat = now.weekday == LaundrySettings.weekday;
    final nx = st.next;
    final (headline, sub) = switch (st.phase) {
      LaundryPhase.idle => (isSat ? 'วันนี้วันซักผ้า 🧺' : 'ซักผ้า', 'เริ่มได้ทุกวัน กดตอนเปิดน้ำเข้าเครื่อง'),
      LaundryPhase.waitWaterOff => ('ปิดน้ำหรือยัง?', 'ครบ ${st.step!.minutes} นาทีแล้ว ปิดน้ำแล้วกดปุ่มด้านล่าง'),
      LaundryPhase.waitNext when st.step!.phase == LaundryPhase.filling =>
        ('ปิดน้ำแล้ว ✓', 'กดปุ่มด้านล่างเมื่อพร้อมเริ่ม${nx?.label ?? ''}'),
      LaundryPhase.waitNext => ('${st.step!.label}ครบแล้ว', 'กดปุ่มด้านล่างเมื่อพร้อมเริ่ม${nx?.label ?? ''}'),
      LaundryPhase.betweenRounds => ('ต่อรอบ 2', 'เปิดน้ำเข้า ใส่น้ำยาปรับผ้านุ่ม แล้วกดเริ่ม'),
      LaundryPhase.done => ('เสร็จแล้ว ✅', 'เอาผ้าไปตากได้เลย'),
      _ => (_mmss(st.left(now)), '${laundryRounds[st.round].name} · กำลัง${st.step?.label ?? ''}'),
    };
    final waiting = st.waiting;
    // ปุ่ม "ปิดน้ำแล้ว" (กดได้ก่อนครบ) แค่หยุดนับ แล้วรอกดเริ่มขั้นต่อไปเอง
    final filling = st.phase == LaundryPhase.filling || st.phase == LaundryPhase.waitWaterOff;
    return Scaffold(
      backgroundColor: kCBg,
      appBar: AppBar(
        backgroundColor: kCBg, elevation: 0,
        title: const Text('ซักผ้า', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kCText)),
        actions: [
          IconButton(
            tooltip: 'ตั้งเวลา',
            icon: const Icon(Icons.tune_rounded, color: kCGoldDark),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LaundrySettingsScreen())),
          ),
          if (st.phase != LaundryPhase.idle)
            TextButton(
              onPressed: Laundry.reset,
              child: Text(st.phase == LaundryPhase.done ? 'เริ่มใหม่' : 'ยกเลิก',
                style: const TextStyle(color: kCGoldDark, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 32), children: [
        Center(child: Text(headline, style: TextStyle(
          fontSize: headline.contains(':') ? 56 : 28, fontWeight: FontWeight.w700,
          fontFamily: headline.contains(':') ? kMono : null,
          color: waiting ? kCRed : kCText))),
        const SizedBox(height: 6),
        Center(child: Text(sub, textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: kCText.withValues(alpha: .55)))),
        const SizedBox(height: 24),
        if (st.phase == LaundryPhase.idle || st.phase == LaundryPhase.done)
          _bigButton('เริ่มปล่อยน้ำเข้า (${laundryRounds.first.fill.minutes} นาที)', Icons.water_drop_outlined, kCGreen, Laundry.startFill),
        if (st.phase == LaundryPhase.betweenRounds)
          _bigButton('เริ่มรอบ 2 — ปล่อยน้ำเข้า (${laundryRounds[st.round].fill.minutes} นาที)', Icons.water_drop_outlined, kCGreen, Laundry.startFill),
        if (filling)
          _bigButton('ปิดน้ำแล้ว', Icons.check_rounded, waiting ? kCRed : kCSurf, Laundry.confirmWaterOff),
        if (st.phase == LaundryPhase.waitNext && nx != null)
          _bigButton('เริ่ม${nx.label} (${nx.minutes} นาที)', Icons.play_arrow_rounded, kCRed, Laundry.next),
        const SizedBox(height: 24),
        for (final (i, (r, s)) in laundryRows.indexed) ...[
          if (i == 0 || laundryRows[i - 1].$1 != r)
            Padding(
              padding: EdgeInsets.only(left: 4, bottom: 8, top: i == 0 ? 0 : 10),
              child: Text(laundryRounds[r].name, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kCGoldDark)),
            ),
          _stepRow(i, s, st, now),
        ],
        _healthCard(),
        const SizedBox(height: 16),
        Text('กดเริ่มเองได้ทุกวัน (ปุ่ม 🧺 มุมบนของหน้าแรก) · ทุก${laundryDayLabel()} มีแจ้งเตือนวันซักผ้าด้วย · แต่ละขั้นครบเวลาจะแจ้งเตือน '
            'แล้วรอคุณกดเริ่มขั้นต่อไป (กด "ปิดน้ำแล้ว" แค่หยุดเตือน ยังไม่เริ่มขั้นต่อไป · ในแอพหรือปุ่มในแจ้งเตือน ถ้ายังไม่กดจะถามซ้ำทุก ${LaundrySettings.nagEvery} นาที) · ระหว่างนับ ดูเวลาที่เหลือได้บนแถบแจ้งเตือนด้านบน · '
            'แตะขั้นไหนก็ได้เพื่อข้ามไปเริ่มขั้นนั้น · ปรับเวลาทุกขั้นได้ที่ปุ่ม ⚙ มุมขวาบน',
          style: TextStyle(fontSize: 11.5, height: 1.5, color: kCText.withValues(alpha: .4))),
      ]),
    );
  }

  Widget _bigButton(String label, IconData icon, Color bg, Future<void> Function() onTap) => FilledButton.icon(
    style: FilledButton.styleFrom(backgroundColor: bg, padding: const EdgeInsets.symmetric(vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    onPressed: onTap,
    icon: Icon(icon, color: Colors.white),
    label: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
  );

  // i = ลำดับใน laundryRows · ก่อนขั้นปัจจุบัน = เสร็จ (ขั้นปล่อยน้ำเข้าถือว่าเสร็จตั้งแต่รอปิดน้ำ)
  Widget _stepRow(int i, LaundryStep s, LaundryStatus st, DateTime now) {
    final fillDone = st.waiting && i == st.pos; // ครบแล้ว รอกดขั้นต่อไป
    final done = i < st.pos || fillDone;
    final active = i == st.pos && !fillDone && st.endsAt != null;
    final next = (i == st.pos && st.phase == LaundryPhase.betweenRounds) || (st.waiting && i == st.pos + 1);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: active ? null : () => _confirmJump(i, s),
      child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: active || next ? kCGold.withValues(alpha: .1) : kCSurf,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: active || next ? kCGoldDark.withValues(alpha: .5) : kCText.withValues(alpha: .07)),
      ),
      child: Row(children: [
        Icon(done ? Icons.check_circle_rounded : active ? Icons.timelapse_rounded : Icons.radio_button_unchecked_rounded,
          size: 18, color: done ? kCGreenDk : kCText.withValues(alpha: active ? .8 : .35)),
        const SizedBox(width: 10),
        Expanded(child: Text(s.label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600,
          color: kCText.withValues(alpha: done ? .45 : .9)))),
        Text(active ? _mmss(st.left(now)) : '${s.minutes} นาที',
          style: TextStyle(fontSize: 12.5, fontFamily: active ? kMono : null, color: kCText.withValues(alpha: .5))),
      ]),
    ));
  }

  Future<void> _confirmJump(int i, LaundryStep s) async {
    final r = laundryRows[i].$1;
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      backgroundColor: kCSurf,
      title: Text('ข้ามไป "${s.label}"?', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kCText)),
      content: Text('${laundryRounds[r].name} · เริ่มนับ ${s.minutes} นาทีตั้งแต่ตอนนี้ ขั้นก่อนหน้าถือว่าเสร็จแล้ว',
        style: TextStyle(fontSize: 13.5, height: 1.4, color: kCText.withValues(alpha: .75))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text('ยกเลิก', style: TextStyle(color: kCText.withValues(alpha: .6)))),
        FilledButton(onPressed: () => Navigator.pop(c, true), style: FilledButton.styleFrom(backgroundColor: kCGreen),
          child: const Text('เริ่มขั้นนี้', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
      ],
    ));
    if (ok == true) await Laundry.jumpTo(i);
  }
}

// การ์ดบนแท็บงาน: วันซักผ้า (ค่าเริ่มต้นเสาร์) หรือกำลังซักอยู่ · นับเวลาเองทุก 15 วิ (หน้าแรกไม่ได้ rebuild ตามเวลา)
class LaundryCard extends StatefulWidget {
  final VoidCallback onTap;
  const LaundryCard({super.key, required this.onTap});
  @override
  State<LaundryCard> createState() => _LaundryCardState();
}

class _LaundryCardState extends State<LaundryCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    Laundry.changed.addListener(_refresh);
    _tick = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
  }

  @override
  void dispose() {
    _tick?.cancel();
    Laundry.changed.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() { if (mounted) setState(() {}); }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final st = Laundry.status(now);
    if (st.phase == LaundryPhase.idle && now.weekday != LaundrySettings.weekday) return const SizedBox.shrink();
    final mins = (st.left(now).inSeconds / 60).ceil();
    final text = switch (st.phase) {
      LaundryPhase.idle => 'วันนี้วันซักผ้า · กดเพื่อเริ่มปล่อยน้ำเข้า',
      LaundryPhase.waitWaterOff => 'ปิดน้ำหรือยัง? กดเพื่อยืนยัน',
      LaundryPhase.waitNext => '${st.step?.phase == LaundryPhase.filling ? 'ปิดน้ำแล้ว' : '${st.step?.label ?? ''}ครบแล้ว'} · กดเพื่อเริ่ม${st.next?.label ?? ''}',
      LaundryPhase.betweenRounds => 'ต่อรอบ 2 · เปิดน้ำ ใส่น้ำยาปรับผ้านุ่ม แล้วกดเริ่ม',
      LaundryPhase.done => 'ซักผ้าเสร็จแล้ว ✅',
      _ => '${st.round == 1 ? 'รอบ 2 · ' : ''}กำลัง${st.step?.label ?? ''} · อีก $mins นาที',
    };
    final alert = st.waiting || st.phase == LaundryPhase.betweenRounds;
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: alert ? kCRed.withValues(alpha: .15) : kCSurf,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: alert ? kCRed.withValues(alpha: .5) : kCText.withValues(alpha: .08)),
        ),
        child: Row(children: [
          Icon(Icons.local_laundry_service_outlined, size: 18, color: kCText.withValues(alpha: .7)),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: kCText.withValues(alpha: .9)))),
          Icon(Icons.chevron_right_rounded, size: 18, color: kCText.withValues(alpha: .35)),
        ]),
      ),
    );
  }
}

// ── ตั้งเวลาซักผ้า: นาทีของทุกขั้น · ถามปิดน้ำซ้ำทุกกี่นาที · วัน/เวลาเตือนวันซักผ้า ──────────
class LaundrySettingsScreen extends StatefulWidget {
  const LaundrySettingsScreen({super.key});
  @override
  State<LaundrySettingsScreen> createState() => _LaundrySettingsScreenState();
}

class _LaundrySettingsScreenState extends State<LaundrySettingsScreen> {
  void _changed(VoidCallback f) {
    setState(f);
    Laundry.settingsChanged();
  }

  void _setStep(LaundryStep s, int v) => _changed(() {
    if (v == s.defaultMinutes) {
      LaundrySettings.minutes.remove(s.key);
    } else {
      LaundrySettings.minutes[s.key] = v;
    }
  });

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: LaundrySettings.hour, minute: LaundrySettings.minute),
    );
    if (t != null) _changed(() { LaundrySettings.hour = t.hour; LaundrySettings.minute = t.minute; });
  }

  void _resetAll() => _changed(() {
    LaundrySettings.fromJson({});
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kCBg,
      appBar: AppBar(
        backgroundColor: kCBg, elevation: 0,
        title: const Text('ตั้งเวลาซักผ้า', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kCText)),
        actions: [
          TextButton(onPressed: _resetAll,
            child: const Text('คืนค่าเริ่มต้น', style: TextStyle(color: kCGoldDark, fontWeight: FontWeight.w600))),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        for (final (i, (r, s)) in laundryRows.indexed) ...[
          if (i == 0 || laundryRows[i - 1].$1 != r) _label(laundryRounds[r].name, top: i == 0 ? 0 : 12),
          _stepper(s.label, s.minutes, (v) => _setStep(s, v), max: 120,
            changed: s.minutes != s.defaultMinutes),
        ],
        _label('ระหว่างรอปิดน้ำ', top: 12),
        _stepper('ถามซ้ำว่าปิดน้ำหรือยัง ทุก', LaundrySettings.nagEvery,
          (v) => _changed(() => LaundrySettings.nagEvery = v), max: 30,
          changed: LaundrySettings.nagEvery != LaundrySettings.defaultNag),
        _label('แจ้งเตือนวันซักผ้า (ทุกสัปดาห์)', top: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (var d = 1; d <= 7; d++)
            ChoiceChip(
              label: Text(laundryWeekdays[d - 1]),
              selected: LaundrySettings.weekday == d,
              onSelected: (_) => _changed(() => LaundrySettings.weekday = d),
            ),
        ]),
        const SizedBox(height: 10),
        _box(Row(children: [
          const Expanded(child: Text('เวลาแจ้งเตือน', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kCText))),
          TextButton(onPressed: _pickTime, child: Text(
            '${LaundrySettings.hour.toString().padLeft(2, '0')}:${LaundrySettings.minute.toString().padLeft(2, '0')}',
            style: const TextStyle(fontSize: 16, fontFamily: kMono, fontWeight: FontWeight.w700, color: kCText))),
        ])),
        const SizedBox(height: 14),
        Text('ปรับระหว่างกำลังซักอยู่ก็ได้ ขั้นที่ยังไม่ครบจะนับตามเวลาใหม่ทันที',
          style: TextStyle(fontSize: 11.5, height: 1.5, color: kCText.withValues(alpha: .4))),
      ]),
    );
  }

  Widget _label(String t, {double top = 0}) => Padding(
    padding: EdgeInsets.only(left: 4, bottom: 8, top: top),
    child: Text(t, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kCGoldDark)),
  );

  Widget _box(Widget child) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
    decoration: BoxDecoration(
      color: kCSurf, borderRadius: BorderRadius.circular(14),
      border: Border.all(color: kCText.withValues(alpha: .07)),
    ),
    child: child,
  );

  Widget _stepper(String label, int value, void Function(int) onSet, {required int max, bool changed = false}) => _box(Row(children: [
    Expanded(child: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kCText))),
    IconButton(
      onPressed: value > 1 ? () => onSet(value - 1) : null,
      icon: const Icon(Icons.remove_rounded, size: 18), color: kCText,
    ),
    SizedBox(width: 64, child: Text('$value นาที', textAlign: TextAlign.center,
      style: TextStyle(fontSize: 13.5, fontFamily: kMono, fontWeight: FontWeight.w700,
        color: changed ? kCGreenDk : kCText))),
    IconButton(
      onPressed: value < max ? () => onSet(value + 1) : null,
      icon: const Icon(Icons.add_rounded, size: 18), color: kCText,
    ),
  ]));
}
