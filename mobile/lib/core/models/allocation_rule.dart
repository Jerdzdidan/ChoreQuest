/// A child's screen-time rules: the exchange rate, both limits, and the
/// late-point rule.
///
/// The server keeps the old per-child confidence thresholds too, but the
/// phone no longer shows or sends them: the movement model's own thresholds
/// live in the server's model config (rule 4).
class AllocationRule {
  const AllocationRule({
    required this.childId,
    required this.minutesPerPoint,
    required this.dailyCapMinutes,
    required this.weeklyCapMinutes,
    this.lateDeductionEnabled = false,
    this.lateDeductionEveryHours = 1,
    this.lateDeductionPoints = 1,
  });

  factory AllocationRule.fromJson(Map<String, dynamic> json) => AllocationRule(
        childId: json['child_id'] as int,
        minutesPerPoint: json['minutes_per_point'] as int,
        dailyCapMinutes: json['daily_cap_minutes'] as int,
        weeklyCapMinutes: json['weekly_cap_minutes'] as int,
        lateDeductionEnabled: json['late_deduction_enabled'] as bool? ?? false,
        lateDeductionEveryHours: json['late_deduction_every_hours'] as int? ?? 1,
        lateDeductionPoints: json['late_deduction_points'] as int? ?? 1,
      );

  /// The longest wait and the most points the form offers, as the server
  /// accepts.
  static const maxEveryHours = 12;
  static const maxPointsOff = 10;

  final int childId;
  final int minutesPerPoint;
  final int dailyCapMinutes;
  final int weeklyCapMinutes;

  /// Points off for doing it later: every [lateDeductionEveryHours] a quest
  /// was put off (Snooze or Stop for now on its alarm) takes
  /// [lateDeductionPoints] off it, never below nothing. The server works it
  /// out when the quest is approved.
  final bool lateDeductionEnabled;
  final int lateDeductionEveryHours;
  final int lateDeductionPoints;

  Map<String, dynamic> toJson() => {
        'minutes_per_point': minutesPerPoint,
        'daily_cap_minutes': dailyCapMinutes,
        'weekly_cap_minutes': weeklyCapMinutes,
        'late_deduction_enabled': lateDeductionEnabled,
        'late_deduction_every_hours': lateDeductionEveryHours,
        'late_deduction_points': lateDeductionPoints,
      };

  AllocationRule copyWith({
    int? minutesPerPoint,
    int? dailyCapMinutes,
    int? weeklyCapMinutes,
    bool? lateDeductionEnabled,
    int? lateDeductionEveryHours,
    int? lateDeductionPoints,
  }) =>
      AllocationRule(
        childId: childId,
        minutesPerPoint: minutesPerPoint ?? this.minutesPerPoint,
        dailyCapMinutes: dailyCapMinutes ?? this.dailyCapMinutes,
        weeklyCapMinutes: weeklyCapMinutes ?? this.weeklyCapMinutes,
        lateDeductionEnabled: lateDeductionEnabled ?? this.lateDeductionEnabled,
        lateDeductionEveryHours: lateDeductionEveryHours ?? this.lateDeductionEveryHours,
        lateDeductionPoints: lateDeductionPoints ?? this.lateDeductionPoints,
      );

  /// The check the server enforces, mirrored so the form can explain a
  /// problem before anything is sent. The server still decides.
  String? get problem {
    if (weeklyCapMinutes < dailyCapMinutes) {
      return 'The weekly limit cannot be lower than the daily limit.';
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is AllocationRule &&
      other.childId == childId &&
      other.minutesPerPoint == minutesPerPoint &&
      other.dailyCapMinutes == dailyCapMinutes &&
      other.weeklyCapMinutes == weeklyCapMinutes &&
      other.lateDeductionEnabled == lateDeductionEnabled &&
      other.lateDeductionEveryHours == lateDeductionEveryHours &&
      other.lateDeductionPoints == lateDeductionPoints;

  @override
  int get hashCode => Object.hash(
        childId,
        minutesPerPoint,
        dailyCapMinutes,
        weeklyCapMinutes,
        lateDeductionEnabled,
        lateDeductionEveryHours,
        lateDeductionPoints,
      );
}
