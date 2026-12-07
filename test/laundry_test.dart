import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mtb/laundry.dart';
import 'package:mtb/laundry_screen.dart';
import 'package:mtb/notif_log.dart';

void main() {
  test('laundry: each step ends then waits for the user to start the next one', () {
    final t0 = DateTime(2026, 11, 21, 8, 0); // เสาร์
    LaundryStatus st(int pos, int startMin, int nowMin) =>
        laundryStatus(pos, t0.add(Duration(minutes: startMin)), t0.add(Duration(minutes: nowMin)));
    LaundryPhase at(int pos, int startMin, int nowMin) => st(pos, startMin, nowMin).phase;

    expect(laundryStatus(-1, null, t0).phase, LaundryPhase.idle);
    expect(at(0, 0, 0), LaundryPhase.filling);
    expect(st(0, 0, 3).left(t0.add(const Duration(minutes: 3))), const Duration(minutes: 2));
    expect(at(0, 0, 5), LaundryPhase.waitWaterOff); // ไม่เริ่มแช่เองจนกว่าจะกดปิดน้ำ
    expect(at(0, 0, 5 + 180), LaundryPhase.idle); // ค้างนานเกิน = เริ่มใหม่
    expect(at(1, 7, 26), LaundryPhase.soak);
    expect(at(1, 7, 27), LaundryPhase.waitNext); // แช่ครบ → รอกดเริ่มปั่น ไม่ปั่นเอง
    expect(st(1, 7, 60).next!.label, 'ปั่น');
    expect(at(2, 30, 39), LaundryPhase.spin);
    expect(at(2, 30, 40), LaundryPhase.waitNext);
    expect(at(3, 41, 44), LaundryPhase.betweenRounds); // จบรอบ 1 → รอเริ่มรอบ 2
    expect([st(3, 41, 44).round, st(3, 41, 44).pos], [1, 4]);
    expect(at(4, 45, 50), LaundryPhase.waitWaterOff);
    expect(st(5, 51, 51).step!.label, 'ปั่นกับน้ำยาปรับผ้านุ่ม');
    expect(at(5, 51, 61), LaundryPhase.waitNext);
    expect(at(6, 62, 65), LaundryPhase.done);
    expect(st(6, 62, 65).pos, laundryRows.length);
    expect(at(6, 62, 65 + 60), LaundryPhase.idle);
    expect(laundryRows.length, 7);
    expect(laundryEndText(1).$2, contains('เริ่มปั่น'));
    expect(laundryEndText(3).$1, contains('รอบ 2'));
    expect(laundryEndText(6).$1, contains('เสร็จ'));
  });

  test('laundry: pressing water-off stops the fill but waits for the user to start the next step', () {
    final t0 = DateTime(2026, 11, 21, 8, 0);
    LaundryStatus st(int nowMin) => laundryStatus(0, t0, t0.add(Duration(minutes: nowMin)), waterOff: true);
    expect(st(2).phase, LaundryPhase.waitNext); // กดก่อนครบ = หยุดนับ ไม่เริ่มแช่เอง
    expect(st(2).endsAt, isNull);
    expect(st(2).next!.label, 'แช่ผ้า');
    expect(st(60).phase, LaundryPhase.waitNext); // ไม่เริ่มเองแม้รอนาน
    expect(st(5 + 180).phase, LaundryPhase.idle);
    // waterOff ใช้กับขั้นปล่อยน้ำเข้าเท่านั้น
    expect(laundryStatus(1, t0, t0.add(const Duration(minutes: 3)), waterOff: true).phase, LaundryPhase.soak);
  });

  test('next laundry day', () {
    const sat = DateTime.saturday;
    expect(nextLaundryDay(DateTime(2026, 11, 15, 12), sat, 8), DateTime(2026, 11, 21, 8)); // อาทิตย์ → เสาร์หน้า
    expect(nextLaundryDay(DateTime(2026, 11, 21, 7), sat, 8), DateTime(2026, 11, 21, 8)); // เสาร์ก่อน 8 โมง = วันนี้
    expect(nextLaundryDay(DateTime(2026, 11, 21, 8), sat, 8), DateTime(2026, 11, 28, 8));
    expect(nextLaundryDay(DateTime(2026, 11, 15, 12), DateTime.sunday, 18, 30), DateTime(2026, 11, 15, 18, 30));
  });

  test('custom laundry times change the timeline and notification text', () {
    LaundrySettings.fromJson({'steps': {'fill1': 7, 'soak1': 30}, 'weekday': 7, 'hour': 9, 'minute': 15, 'nag': 3});
    final fill = DateTime(2026, 11, 22, 9);
    expect(laundryStatus(0, fill, fill.add(const Duration(minutes: 6))).phase, LaundryPhase.filling);
    expect(laundryStatus(0, fill, fill.add(const Duration(minutes: 7))).phase, LaundryPhase.waitWaterOff);
    expect(laundryStatus(1, fill, fill.add(const Duration(minutes: 29))).phase, LaundryPhase.soak);
    expect(laundryEndText(0).$2, contains('แช่ผ้า 30 นาที'));
    expect(laundryDayLabel(), 'วันอาทิตย์ 09:15');
    final back = LaundrySettings.toJson();
    LaundrySettings.fromJson({});
    expect(laundryRounds[0].fill.minutes, 5);
    LaundrySettings.fromJson(back);
    expect([LaundrySettings.minutes['soak1'], LaundrySettings.nagEvery, LaundrySettings.weekday], [30, 3, 7]);
    LaundrySettings.fromJson({});
  });

  test('notification log backfills the Saturday laundry reminder', () {
    NotifLog.entries = [];
    NotifLog.seen = DateTime(2026, 11, 20, 12);
    NotifLog.backfillRepeating(DateTime(2026, 11, 21, 9), planHour: 7);
    expect(NotifLog.entries.where((e) => e.payload == 'laundry').single.at, DateTime(2026, 11, 21, 8));
  });

  testWidgets('laundry screen: start fill, confirm water off', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: LaundryScreen()));
    await tester.pump();
    await tester.tap(find.text('เริ่มปล่อยน้ำเข้า (5 นาที)'));
    await tester.pump();
    expect(Laundry.status().phase, LaundryPhase.filling);
    expect(find.text('รอบ 1 · ซัก · กำลังปล่อยน้ำเข้า'), findsOneWidget);
    await tester.tap(find.text('ปิดน้ำแล้ว — เริ่มแช่ผ้า'));
    await tester.pump();
    expect(Laundry.status().phase, LaundryPhase.soak);
    expect(find.text('รอบ 1 · ซัก · กำลังแช่ผ้า'), findsOneWidget);

    // แช่ครบ → รอกด ไม่ปั่นเอง
    Laundry.at = DateTime.now().subtract(const Duration(minutes: 21));
    await tester.pump(const Duration(seconds: 1)); // หน้าจอนับเวลาใหม่ทุกวินาที
    expect(Laundry.status().phase, LaundryPhase.waitNext);
    await tester.tap(find.text('เริ่มปั่น (10 นาที)'));
    await tester.pump();
    expect(Laundry.status().phase, LaundryPhase.spin);

    // แตะขั้นในรายการ = ข้ามไปขั้นนั้น
    await tester.tap(find.text('ปล่อยน้ำออก').first);
    await tester.pump();
    await tester.tap(find.text('เริ่มขั้นนี้'));
    await tester.pump();
    expect([Laundry.status().phase, Laundry.pos], [LaundryPhase.drain, 3]);

    // จบรอบ 1 แล้ว → ปุ่มเริ่มรอบ 2
    Laundry.at = DateTime.now().subtract(const Duration(minutes: 4));
    await tester.pump(const Duration(seconds: 1));
    expect(Laundry.status().phase, LaundryPhase.betweenRounds);
    await tester.tap(find.text('เริ่มรอบ 2 — ปล่อยน้ำเข้า (5 นาที)'));
    await tester.pump();
    expect([Laundry.status().phase, Laundry.status().round], [LaundryPhase.filling, 1]);
    await tester.tap(find.text('ปิดน้ำแล้ว — เริ่มปั่นกับน้ำยาปรับผ้านุ่ม'));
    await tester.pump();
    expect(Laundry.status().phase, LaundryPhase.spin);
    await Laundry.reset();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('laundry settings: + raises a step, reset restores defaults', (tester) async {
    SharedPreferences.setMockInitialValues({});
    LaundrySettings.fromJson({});
    await tester.pumpWidget(const MaterialApp(home: LaundrySettingsScreen()));
    await tester.tap(find.byIcon(Icons.add_rounded).first); // ปล่อยน้ำเข้า รอบ 1
    await tester.pump();
    expect(laundryRounds[0].fill.minutes, 6);
    expect(find.text('6 นาที'), findsOneWidget);
    await tester.tap(find.text('คืนค่าเริ่มต้น'));
    await tester.pump();
    expect(laundryRounds[0].fill.minutes, 5);
    await tester.pumpWidget(const SizedBox());
  });
}
