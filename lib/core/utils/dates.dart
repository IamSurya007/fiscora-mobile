import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// Day and month boundaries are Indian time everywhere, as on the web and the
/// server. A wall-clock date returned here is flagged UTC only so that no
/// other time zone (or its daylight saving) can shift it.
const _istOffset = Duration(hours: 5, minutes: 30);

/// The current instant. Tests replace it.
@visibleForTesting
DateTime Function() clockForTesting = DateTime.now;
DateTime appNow() => clockForTesting();

/// [d] as the clock on a wall in India shows it.
DateTime ist(DateTime d) => d.toUtc().add(_istOffset);

/// The Indian calendar day of [d], at midnight.
DateTime istDay(DateTime d) {
  final i = ist(d);
  return DateTime.utc(i.year, i.month, i.day);
}

DateTime istToday() => istDay(appNow());

/// The instant when clocks in India show these figures.
DateTime fromIst(int year, int month, int day, [int hour = 0, int minute = 0]) =>
    DateTime.utc(year, month, day, hour, minute).subtract(_istOffset).toLocal();

/// First day of this month in India, as a plain local date (a month key).
DateTime currentMonth() {
  final t = istToday();
  return DateTime(t.year, t.month);
}

/// Whether [d] falls in the calendar month of [month] (a month key).
bool inMonth(DateTime d, DateTime month) {
  final i = ist(d);
  return i.year == month.year && i.month == month.month;
}

/// The Indian day of [d] as the server takes it: "2026-12-30".
String dayText(DateTime d) => DateFormat('yyyy-MM-dd').format(ist(d));

/// Whole days from today to [d]: 0 today, negative when past.
int daysUntil(DateTime d) => istDay(d).difference(istToday()).inDays;

/// "28 Dec", with the year only when it is not the current one.
String shortDate(DateTime d) {
  final i = ist(d);
  return DateFormat(i.year == istToday().year ? 'd MMM' : 'd MMM yyyy').format(i);
}

/// "Mon, 28 Dec".
String dayHeader(DateTime d) {
  final i = ist(d);
  return DateFormat(i.year == istToday().year ? 'EEE, d MMM' : 'EEE, d MMM yyyy').format(i);
}

/// "28 December", for screen readers.
String spokenDate(DateTime d) {
  final i = ist(d);
  return DateFormat(i.year == istToday().year ? 'd MMMM' : 'd MMMM yyyy').format(i);
}

String timeOfDay(DateTime d) => DateFormat('h:mm a').format(ist(d)).toLowerCase();

/// "Overdue by 2 days", "Due today", "Due tomorrow", "Due 2 Jan".
String dueLabel(DateTime due) {
  final days = daysUntil(due);
  if (days < 0) return 'Overdue by ${-days} day${days == -1 ? '' : 's'}';
  if (days == 0) return 'Due today';
  if (days == 1) return 'Due tomorrow';
  return 'Due ${shortDate(due)}';
}

/// A date from the server: "2026-12-30" is that day in India.
DateTime parseDay(String text) {
  final d = DateTime.parse(text);
  return text.length <= 10 ? fromIst(d.year, d.month, d.day) : d;
}
