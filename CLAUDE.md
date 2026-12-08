# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
flutter pub get          # install dependencies
flutter run              # run on connected device/emulator
flutter build apk        # build Android APK
flutter analyze          # lint (flutter_lints)
flutter test             # run tests
```

## Architecture

Single-screen Flutter app — no routing library, no state management package. Everything flows through `HomeScreen` in `lib/home_screen.dart` (settings and task detail are pushed as plain routes).

**State lives in `_HomeScreenState`** — `_tasks` is a plain Dart lists mutated directly and re-persisted via `SharedPreferences` on every change (`tasks_json`). No streams, no ChangeNotifier. Habits were removed; there is no habit model or tab.

**Tabs** (index → builder in `_buildMain()`): 0 งาน (`_todayContent`, inbox merged in), 2 ไอเดีย (`_ideaContent`), 3 ประวัติ (`_historyContent`), 4 เก็บถาวร (`_archivedContent`), 5 แจ้งเตือน (`_notifContent`).

**GTD flow** — the + button captures text into the inbox (`type: 'inbox'`). Moving an inbox item to a task (`_moveToTask`) requires a `nextAction` and optionally an `area` (สอน/ส่วนตัว/บ้าน). Other types: `idea` (archived after 60 idle days; long-press an idea for AI tags / move to task), `waiting` (flagged "ติดตาม" after 7 idle days). Rules run in `_runRules()` on load. `NotificationService.scheduleWeeklyReview()` posts a weekly reminder (id 9999).

**วันนี้ tab** — pending tasks are ranked by `_rankForFocus` (overdue → due today → due within 2 days → priority). The top 5 are shown as "โฟกัสวันนี้"; the rest sit behind a toggle. The morning plan (`_openMorningPlan`, `home_plan.dart`) lists every pending task with no selection; the user tags tasks `kUrgentTag` ("สำคัญเร่งด่วน", 🔥, which also sets `plannedFor` to today) and picks a 🐸 frog. Urgent tasks sort to the top of the task list after the frog.

**Android home-screen widgets** — Kotlin AppWidgets (`MtbTasksWidget`, add-task activity) communicate with Flutter via `home_widget` + `SharedPreferences` (app group `group.com.example.mtb`). The Kotlin side reads and rewrites `flutter.tasks_json` itself (checkbox toggle and inbox buttons in `MtbTasksWidget.onReceive`) and addresses tasks **by `id`** (`EXTRA_ID`, `mtb://task?id=` / `idea?id=` / `idea-del?id=`); New tasks from Kotlin go through `MtbTasksWidget.addTask()` (assigns `id`, sets `aiTodo` so the app AI-triages them on next load/resume): `AddTaskActivity` (widget +, a task planned for today) and `ShareToInboxActivity` (Android share sheet, `text/plain` → inbox item: first line = title, full text = `meta`). After any state change, call `_updateWidget()`.

**Task ids** — every `TaskItem` has a persistent `id` (generated in `models.dart`, or in Kotlin for widget-added tasks; back-filled on load for old data). Use `task.id` for notification ids (`NotificationService.scheduleDeadline(task.id, task)` / `.cancel(task.id)`; priority-1 tasks also use `id + 10000`) and for any UI keys. Never use the list index for either — deleting a task shifts indices. When ids are missing on load, `_migrateNotificationIds()` cancels everything and reschedules.

**Recurrence** — when a recurring task (`TaskItem.recurrence != null`) is toggled done, `_HomeScreenState._toggle()` appends a cloned task (keeping priority, area, nextAction) with the next deadline. No separate recurring-task model.

**AI (Claude Haiku 5.5)** — `lib/ai_service.dart` calls the Messages API over raw HTTP (`dart:io`, no Dart SDK) with `output_config.format` JSON schemas; the API key is entered in Settings and stored in SharedPreferences (`settings_ai_key`). Entry points: "ให้ AI ช่วยติดแท็ก" in the morning plan (`home_plan.dart`), "✨ AI จัด" on inbox cards (`_aiTriage` in `home_inbox.dart`), "ให้ AI แตกขั้นตอน" in task detail, and "วิเคราะห์สัปดาห์" in the weekly summary. Task titles (including student names) are sent to the API only when the user taps these buttons.

**Backup** — `AutoBackup.run()` (`lib/backup.dart`) runs on load and whenever the app is paused: one file per day, `Download/MTB/mtb-backup-YYYY-MM-DD.json` (overwritten during the day, last 7 kept), with attachments embedded as base64 under `files`. If Download isn't writable it falls back to `<app external>/backups`. Settings restores from a picked file or from the clipboard (the clipboard copy has no attachments).

**Voice capture** — `MainActivity` exposes MethodChannel `mtb/voice` (`listen`) using the system `RecognizerIntent` (th-TH, no mic permission). In-app mic (add sheet) → `splitSpokenTasks()` (AI) → one inbox item per task, each AI-triaged. The widget's 🎤 saves the raw text as an inbox item with `aiSplit`; `_triageAiTodo()` splits it on next load/resume.

**Derived notifications** — `NotificationService.rescheduleDerived()` (ids 20000–29999) rebuilds class reminders (`classReminders()`, 10 min before each `WeeklyBlock`, open tasks matched by room like `ม.2/3`) and last-year reminders (`lastYearReminders()`) for the next 14 days; called on load, on pause and after the schedule screen closes. Every scheduled notification is also recorded in `NotifLog` (`lib/notif_log.dart`), which backs the แจ้งเตือน tab (index 5).

**Laundry (ซักผ้า)** — `lib/laundry.dart` (logic + `Laundry` store, prefs `laundry_state2` = `{pos, at, off}`: the index in `laundryRows` of the step last started and when; transitions serialized) and `lib/laundry_screen.dart` (opened from the header 🧺 icon, the Saturday card on the งาน tab, or a `laundry` notification). `laundryStatus(pos, at, now)` derives the phase. Steps never start on their own: when a step's time is up the phase becomes `waitWaterOff` (fill), `waitNext` (other steps) or `betweenRounds` (end of round 1), and the user taps start in the app or on the notification (`Laundry.next()`). "ปิดน้ำแล้ว" (in-app, may be pressed early, or the notification's `water_off` action) only calls `Laundry.confirmWaterOff()`: it sets `off: true` in the state, stops the fill's countdown and nags, and the phase becomes `waitNext`, so the next step still waits for its own start tap. Rows: round 1 fill 5 → soak 20 → spin 10 → drain 3; round 2 fill + fabric softener 5 → spin 10 → drain 3. Notification ids: 9990 the current step's end + 9991–9993 nags every 2 min until the next step is started (action `water_off` → `Laundry.confirmWaterOff()` via `onLaundryWaterOff`; `next_round` / `next_step` → `Laundry.next()` via `onLaundryNextRound`/`onLaundryNextStep`; all `showsUserInterface: true`, and `launchPayload()` maps them when the app was closed), 9988 a silent ongoing countdown (chronometer, `timeoutAfter` the step end) on channel `laundry_progress` so the time left shows in the status bar, 9997 weekly laundry-day reminder. Tapping any step row (confirm dialog) calls `Laundry.jumpTo(pos)` to start that step now. Every duration, the nag interval and the reminder weekday/time are user-editable in `LaundrySettingsScreen` (⚙ on the laundry screen), stored in prefs `laundry_times` via `LaundrySettings` (defaults: the minutes in `laundryRounds`, Saturday 08:00, nag every 2 min); changes call `Laundry.settingsChanged()`, which reschedules the current run and the weekly reminder. `scheduleWeeklyReview()` also calls `Laundry.resync()`, so a run in progress gets its future alerts back after `cancelAll()`. Laundry alerts are scheduled as `alarmClock` (falls back to exact, then inexact; `USE_EXACT_ALARM` makes Android 13+ allow it) with `fullScreenIntent` (MainActivity shows over the lock screen only when opened from a `laundry` notification). `Laundry.startWatch()` posts the alert itself if the app is open when a step ends and the scheduled one didn't show. The laundry screen checks notification/channel/exact-alarm/full-screen/battery/alarm-volume via `mtb/alarm` `health` and opens the matching system setting (`open`), plus a 5-second test alert (id 9989). They use channel `laundry_alarm2` (created at startup; the old `laundry_alarm` is deleted) (alarm audio usage, so they ring in silent mode, plus `FLAG_INSISTENT`, so the sound loops until tapped or dismissed); while a run is active the alarm stream is set to `NotificationService.laundryAlarmVolume` (80%) through MethodChannel `mtb/alarm` in `MainActivity`, and the previous volume is restored on reset or when `resync()` finds the run idle/done.

## Models (`lib/models.dart`)

- `TaskItem` — serializable to/from JSON, including `id` and `subTasks`.
- Color constants (`kC*`) and font constant (`kMono = 'IBM Plex Mono'`) live here and are imported everywhere.

## Key wiring points

- Widget → Flutter: `HomeWidget.widgetClicked` stream → `_handleWidgetLaunch` in `HomeScreen`
- Flutter → Widget: `HomeWidget.saveWidgetData(key, value)` then `HomeWidget.updateWidget(androidName:)`
- Notifications: called from `_toggle()`, `TaskDetailScreen._save()` / `_pickDeadline()` / `_clearDeadline()`, and the delete handlers

## Release signing

Release APKs are signed with a fixed key so updates install over each other: `android/app/build.gradle.kts` uses `MTB_KEYSTORE_PATH` + `MTB_KEYSTORE_PASSWORD` (alias `mtb`) when set, else the debug key. CI (`.github/workflows/build-apk.yml`) decodes the `MTB_KEYSTORE` secret (base64 PKCS12) and refuses to build without it. Never commit the keystore. R8 strips classes that libraries create by reflection (WorkManager's `WorkDatabase_Impl` constructor crashed every launch); `android/app/proguard-rules.pro` keeps them. `MtbApp` logs uncaught exceptions to `files/mtb-crash.txt`, and `CrashReportActivity` (own process) shows Android's exit records after an unexpected exit.
