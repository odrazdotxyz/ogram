/// A length as a player shows it: `1:05`, `1:02:03` from one hour.
String formatDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// When a picture was taken, in the phone's time: `Wed 3 Dec 2026, 14:05`.
String formatTaken(DateTime? t) {
  if (t == null) return 'Unknown';
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_weekdays[l.weekday - 1]} ${l.day} ${_months[l.month - 1]} '
      '${l.year}, ${two(l.hour)}:${two(l.minute)}';
}

/// A file's size in decimal units: `512 B`, `800 KB`, `3.2 MB`, `2.5 GB`.
String formatSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000 * 1000) return '${(bytes / 1000).round()} KB';
  if (bytes < 1000 * 1000 * 1000) {
    return '${(bytes / 1e6).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1e9).toStringAsFixed(1)} GB';
}
