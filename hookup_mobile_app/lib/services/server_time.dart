/// Times from the API are UTC (ISO 8601 with "Z", e.g. 2026-11-28T19:05:38Z).
/// These helpers turn them into the phone's local time for display, so a
/// member in Nigeria sees West Africa Time (UTC+1) and others their own zone.
library;

const List<String> _months = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Parses an API timestamp and returns it in local time, or null.
///
/// A value without a zone ("2026-11-28 19:05:38") is a stored database time,
/// which is UTC, so it is read as UTC rather than as phone-local time.
DateTime? parseServerTime(dynamic value) {
  final raw = value?.toString().trim() ?? '';
  if (raw.isEmpty || raw.startsWith('0000-00-00')) {
    return null;
  }
  var text = raw.replaceFirst(' ', 'T');
  final hasZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(text);
  if (!hasZone && text.contains('T')) {
    text = '${text}Z';
  }
  return DateTime.tryParse(text)?.toLocal();
}

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 8:05 PM
String formatClockTime(DateTime local) {
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
}

/// 28 Nov 2026
String formatDate(DateTime local) => '${local.day} ${_months[local.month - 1]} ${local.year}';

/// 28 Nov 2026, 8:05 PM
String formatDateTime(DateTime local) => '${formatDate(local)}, ${formatClockTime(local)}';

/// "Today", "Yesterday" or "28 Nov 2026", for chat day separators.
String formatDayLabel(DateTime local, {DateTime? now}) {
  final today = now ?? DateTime.now();
  if (isSameDay(local, today)) {
    return 'Today';
  }
  if (isSameDay(local, DateTime(today.year, today.month, today.day - 1))) {
    return 'Yesterday';
  }
  return formatDate(local);
}

/// "23h 59m", "4m 10s", "12s".
String formatCountdown(Duration remaining) {
  final total = remaining.inSeconds < 0 ? 0 : remaining.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  if (hours > 0) {
    return '${hours}h ${minutes}m';
  }
  if (minutes > 0) {
    return '${minutes}m ${seconds}s';
  }
  return '${seconds}s';
}
