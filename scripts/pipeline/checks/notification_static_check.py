#!/usr/bin/env python3
"""Static, code-level verification of the local daily reminder.

This does NOT claim runtime or physical-device delivery. It verifies the
manifest declarations and the scheduling/re-arm contract that can be checked
without ADB, an emulator or a phone.

Every check below is a STATEMENT ABOUT THE SOURCE, read out of the Java and
the manifest. A passing run means the code says what the contract says; it
does not mean a notification was ever delivered.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
JAVA = os.path.join(ROOT, "android", "build", "src", "main", "java", "com", "godot", "game")
MANIFEST = os.path.join(ROOT, "android", "build", "src", "main", "AndroidManifest.xml")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


checks = []


def check(name, cond, detail=""):
    checks.append((name, bool(cond), detail))


scheduler = read(os.path.join(JAVA, "ReminderScheduler.java"))
receiver = read(os.path.join(JAVA, "ReminderReceiver.java"))
boot = read(os.path.join(JAVA, "BootReceiver.java"))
app = read(os.path.join(JAVA, "GodotApp.java"))
manifest = read(MANIFEST)

# ---- manifest declarations ------------------------------------------------
check("POST_NOTIFICATIONS declared", "android.permission.POST_NOTIFICATIONS" in manifest)
check("RECEIVE_BOOT_COMPLETED declared", "android.permission.RECEIVE_BOOT_COMPLETED" in manifest)
check("ReminderReceiver declared", ".ReminderReceiver" in manifest)
check("BootReceiver declared", ".BootReceiver" in manifest)
check("receivers are not exported", manifest.count('android:exported="false"') >= 2)
check("BOOT_COMPLETED filter", 'android.intent.action.BOOT_COMPLETED' in manifest)
check("TIME_SET filter", 'android.intent.action.TIME_SET' in manifest)
check("TIMEZONE_CHANGED filter", 'android.intent.action.TIMEZONE_CHANGED' in manifest)
check("no exact-alarm permission is requested",
      "SCHEDULE_EXACT_ALARM" not in manifest and "USE_EXACT_ALARM" not in manifest)

# ---- scheduling rule ------------------------------------------------------
check("scheduler is one-shot (no setInexactRepeating)", "setInexactRepeating" not in scheduler)
check("scheduler does not use a fixed INTERVAL_DAY", "INTERVAL_DAY" not in scheduler)
check("scheduler uses setAndAllowWhileIdle", "setAndAllowWhileIdle" in scheduler)
check("scheduler computes local 09:00",
      "Calendar.HOUR_OF_DAY" in scheduler and "REMINDER_HOUR = 9" in scheduler)
check("scheduler zeroes the minute and second",
      "Calendar.MINUTE, 0" in scheduler and "Calendar.SECOND, 0" in scheduler)
check("scheduler zeroes the millisecond", "Calendar.MILLISECOND, 0" in scheduler)
check("a delivery re-arms for tomorrow, never the same day",
      "afterDelivery ||" in scheduler
      and "next.add(Calendar.DAY_OF_YEAR, 1)" in scheduler)
check("a time already past today rolls to tomorrow",
      "next.getTimeInMillis() <= System.currentTimeMillis()" in scheduler)
check("scheduler uses an immutable PendingIntent", "FLAG_IMMUTABLE" in scheduler)
check("the alarm request code is a single constant (one alarm, not many)",
      "ALARM_REQUEST = 4702" in scheduler
      and scheduler.count("PendingIntent.getBroadcast") == 1)

# ---- duplicate scheduling and cancellation --------------------------------
check("the alarm PendingIntent has a stable identity, so re-scheduling replaces it",
      "PendingIntent.FLAG_UPDATE_CURRENT" in scheduler
      and "PendingIntent.getBroadcast(context, ALARM_REQUEST, intent, flags)" in scheduler)
check("the receiver ignores a foreign intent",
      "!ReminderScheduler.ACTION_REMINDER.equals(intent.getAction())" in receiver)
check("the tapped notification dismisses itself", "setAutoCancel(true)" in receiver)
check("the alarm is re-armed even when notifications are unavailable",
      receiver.count("ReminderScheduler.scheduleAfterDelivery(context)") >= 2)

# ---- delivery -------------------------------------------------------------
check("receiver re-arms after delivery", "scheduleAfterDelivery" in receiver)
check("receiver opens GodotApp", "new Intent(context, GodotApp.class)" in receiver)
check("receiver opens the app as a new task", "FLAG_ACTIVITY_NEW_TASK" in receiver)
check("receiver has a notification channel", "createNotificationChannel" in receiver)
check("the notification names the science word the source asks for",
      "science word" in receiver)
check("the notification is posted with a stable id", "NOTIFICATION_ID" in receiver)

# ---- re-arming ------------------------------------------------------------
check("boot receiver re-arms", "scheduleDaily" in boot)
check("boot receiver handles BOOT_COMPLETED",
      "Intent.ACTION_BOOT_COMPLETED.equals(action)" in boot)
check("boot receiver handles a clock change", "Intent.ACTION_TIME_CHANGED.equals(action)" in boot)
check("boot receiver handles a time-zone change",
      "Intent.ACTION_TIMEZONE_CHANGED.equals(action)" in boot)
check("app schedules on create", "ReminderScheduler.scheduleDaily(this)" in app)
check("app requests Android 13 permission", "requestNotificationPermission(this)" in app)
check("permission uses API 33", "Build.VERSION.SDK_INT >= 33" in scheduler)
check("permission string is POST_NOTIFICATIONS",
      "android.permission.POST_NOTIFICATIONS" in scheduler)
check("the permission is only requested when it is not already granted",
      "checkSelfPermission" in scheduler
      and "!= PackageManager.PERMISSION_GRANTED" in scheduler)
check("no exact-alarm special access is requested",
      "ACTION_REQUEST_SCHEDULE_EXACT_ALARM" not in scheduler
      and "ACTION_REQUEST_SCHEDULE_EXACT_ALARM" not in app)

failed = [c for c in checks if not c[1]]
for name, ok, detail in checks:
    print(("PASS " if ok else "FAIL ") + name + ((" - " + detail) if detail and not ok else ""))
print("\n%d checks, %d failed" % (len(checks), len(failed)))
print("Scope: source-level only. The scheduling rule is exercised by a rule-level "
      "unit test (scripts/pipeline/checks/reminder_schedule_rule_test.py); runtime delivery, "
      "the permission dialog and reboot behaviour remain NOT VERIFIED until a "
      "device run.")
sys.exit(1 if failed else 0)
