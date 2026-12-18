import 'api_dates.dart';
import 'chore.dart';
import 'submission.dart';

/// One child's chores as the parent's Chores tab shows them
/// (GET /children/{id}/chores), every day counted in the household's own
/// timezone.
class ChildChores {
  const ChildChores({
    required this.today,
    required this.finished,
    required this.missed,
    required this.daily,
    required this.oneTime,
  });

  factory ChildChores.fromJson(Map<String, dynamic> json) => ChildChores(
        today: parseApiDate(json['today'] as String),
        finished: _list(json['finished'], Submission.fromJson),
        missed: _list(json['missed'], Assignment.fromJson),
        daily: _list(json['daily'], Assignment.fromJson),
        oneTime: _list(json['one_time'], Assignment.fromJson),
      );

  /// The household's date.
  final DateTime today;

  /// What the child sent in the last 7 days, today included, newest first,
  /// whatever became of it.
  final List<Submission> finished;

  /// Due today, nothing sent, and their time already past.
  final List<Assignment> missed;

  /// Every repeating chore, on or paused.
  final List<Assignment> daily;

  /// Every one-off chore not yet done, its day still to come or gone by.
  final List<Assignment> oneTime;

  static List<T> _list<T>(Object? raw, T Function(Map<String, dynamic> json) parse) =>
      (raw as List? ?? const []).cast<Map<String, dynamic>>().map(parse).toList();
}
