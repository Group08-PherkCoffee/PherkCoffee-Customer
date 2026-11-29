const phnomPenhOffset = Duration(hours: 7);

DateTime demoSubscriptionEnd(DateTime start) {
  final local = start.toUtc().add(phnomPenhOffset);
  final lastDay = DateTime.utc(local.year, local.month + 2, 0).day;
  return DateTime.utc(
    local.year,
    local.month + 1,
    local.day > lastDay ? lastDay : local.day,
    local.hour,
    local.minute,
    local.second,
    local.millisecond,
    local.microsecond,
  ).subtract(phnomPenhOffset);
}
