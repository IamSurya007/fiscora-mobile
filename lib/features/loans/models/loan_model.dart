import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/dates.dart';
import '../domain/emi.dart';

export '../domain/emi.dart' show LoanRepayment, EmiScheduleRow;

class Loan {
  final String id;
  final String type; // taken | given
  final String name;
  final double principal;
  final double total;
  final double interestRate;
  final DateTime? repaymentDate;
  final String status; // active | paid | overdue
  final String notes;
  final DateTime createdAt;

  /// EMI loan: repaid in monthly instalments on a reducing balance.
  final bool isEmi;

  /// Override EMI; null means the computed one is used.
  final double? emiAmount;
  final int? tenureMonths;

  /// Due date of the first instalment.
  final DateTime? emiStartDate;

  /// Day of month instalments fall on (clamped to month end); null = day of
  /// [emiStartDate].
  final int? emiDayOfMonth;

  /// Repayment log.
  final List<LoanRepayment> repayments;

  const Loan({
    required this.id,
    required this.type,
    required this.name,
    required this.principal,
    required this.total,
    this.interestRate = 0.0,
    this.repaymentDate,
    this.status = 'active',
    this.notes = '',
    required this.createdAt,
    this.isEmi = false,
    this.emiAmount,
    this.tenureMonths,
    this.emiStartDate,
    this.emiDayOfMonth,
    this.repayments = const [],
  });

  factory Loan.fromJson(Map<String, dynamic> json, String docId) {
    DateTime? parseOptDate(dynamic val) {
      if (val == null) return null;
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val);
      if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
      return null;
    }

    DateTime parseDate(dynamic val) {
      return parseOptDate(val) ?? DateTime.now();
    }

    return Loan(
      id: docId,
      type: (json['type'] as String? ?? 'given').toLowerCase(),
      name: json['name'] as String? ?? '',
      principal: (json['principal'] as num? ?? 0).toDouble(),
      total: (json['total'] as num? ?? 0).toDouble(),
      interestRate: (json['interestRate'] as num?)?.toDouble() ??
          (json['interest_rate'] as num?)?.toDouble() ??
          0.0,
      repaymentDate: parseOptDate(json['repaymentDate'] ?? json['repayment_date']),
      status: (json['status'] as String? ?? 'active').toLowerCase(),
      notes: json['notes'] as String? ?? '',
      createdAt: parseDate(json['createdAt']),
      isEmi: json['isEmi'] == true,
      emiAmount: (json['emiAmount'] as num?)?.toDouble(),
      tenureMonths: (json['tenureMonths'] as num?)?.toInt(),
      emiStartDate: parseOptDate(json['emiStartDate']),
      emiDayOfMonth: (json['emiDayOfMonth'] as num?)?.toInt(),
      repayments: parseRepayments(json['repayments']),
    );
  }

  /// Repayment log from a decoded JSON list (anything else -> empty).
  static List<LoanRepayment> parseRepayments(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => LoanRepayment.fromJson(Map<String, dynamic>.from(m)))
        .where((r) => r.amount > 0)
        .toList();
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'name': name,
        'principal': principal,
        'total': total,
        'interestRate': interestRate,
        'repaymentDate':
            repaymentDate != null ? Timestamp.fromDate(repaymentDate!) : null,
        'status': status,
        'notes': notes,
        'createdAt': Timestamp.fromDate(createdAt),
        'isEmi': isEmi,
        'emiAmount': emiAmount,
        'tenureMonths': tenureMonths,
        'emiStartDate': emiStartDate != null ? formatDateOnly(emiStartDate!) : null,
        'emiDayOfMonth': emiDayOfMonth,
        'repayments': repayments.map((r) => r.toJson()).toList(),
      };

  Loan copyWith({
    String? id,
    String? type,
    String? name,
    double? principal,
    double? total,
    double? interestRate,
    DateTime? Function()? repaymentDate,
    String? status,
    String? notes,
    DateTime? createdAt,
    bool? isEmi,
    double? Function()? emiAmount,
    int? tenureMonths,
    DateTime? emiStartDate,
    int? emiDayOfMonth,
    List<LoanRepayment>? repayments,
  }) {
    return Loan(
      id: id ?? this.id,
      type: type ?? this.type,
      name: name ?? this.name,
      principal: principal ?? this.principal,
      total: total ?? this.total,
      interestRate: interestRate ?? this.interestRate,
      repaymentDate: repaymentDate != null ? repaymentDate() : this.repaymentDate,
      status: status ?? this.status,
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      isEmi: isEmi ?? this.isEmi,
      emiAmount: emiAmount != null ? emiAmount() : this.emiAmount,
      tenureMonths: tenureMonths ?? this.tenureMonths,
      emiStartDate: emiStartDate ?? this.emiStartDate,
      emiDayOfMonth: emiDayOfMonth ?? this.emiDayOfMonth,
      repayments: repayments ?? this.repayments,
    );
  }

  /// Amortisation schedule; empty unless this is an EMI loan with a tenure
  /// and start date.
  List<EmiScheduleRow> get schedule {
    if (!isEmi || tenureMonths == null || emiStartDate == null) return const [];
    return buildSchedule(
      principal: principal,
      annualRatePercent: interestRate,
      tenureMonths: tenureMonths!,
      startDate: emiStartDate!,
      dayOfMonth: emiDayOfMonth,
      emiOverride: emiAmount,
    );
  }

  /// The monthly instalment in effect (override or computed), 0 if not EMI.
  double get effectiveEmi {
    if (!isEmi || tenureMonths == null) return 0;
    if (emiAmount != null && emiAmount! > 0) return emiAmount!;
    return computeEmi(principal, interestRate, tenureMonths!);
  }

  double get totalPaid => totalRepaid(repayments);

  /// What is payable over the loan's life: the schedule's sum for EMI loans,
  /// otherwise [currentTotal].
  double get totalPayable {
    final rows = schedule;
    if (rows.isNotEmpty) return scheduleTotal(rows);
    return currentTotal;
  }

  /// Still to be repaid (never negative).
  double get outstanding {
    final left = _round2(totalPayable - totalPaid);
    return left > 0 ? left : 0;
  }

  /// 0..1 share of [totalPayable] already repaid.
  double get repaidFraction {
    final payable = totalPayable;
    if (payable <= 0) return 0;
    return (totalPaid / payable).clamp(0.0, 1.0);
  }

  /// The next instalment not covered by the repayments, or null.
  EmiScheduleRow? get nextEmi => nextDueRow(schedule, totalPaid);

  /// Whether [total] is an agreed amount with interest, typed on the web.
  bool get hasAgreedTotal => !isEmi && total > principal;

  /// What a loan without EMIs comes to today. The same rule as the web and the
  /// server: [total] when it is more than [principal], otherwise [principal]
  /// plus simple interest for each full day since the loan started.
  double get currentTotal {
    if (total > principal) return total;
    if (isPaid || interestRate <= 0) return principal;
    final days = -daysUntil(createdAt);
    if (days <= 0) return principal;
    return _round2(principal * (1 + interestRate / 100 * days / 365));
  }

  /// Next date money is due: the next EMI for EMI loans, else [repaymentDate].
  DateTime? get nextDueDate {
    if (!isEmi) return repaymentDate;
    final next = nextEmi;
    return next == null ? null : dueInstant(next);
  }

  static DateTime dueInstant(EmiScheduleRow row) => fromIst(row.dueDate.year, row.dueDate.month, row.dueDate.day);

  bool get isPaid => status == 'paid';

  /// Overdue only once the due day itself has passed, in Indian time.
  bool get isOverdue {
    final due = nextDueDate;
    return !isPaid && due != null && daysUntil(due) < 0;
  }

  /// Instalments whose day has passed and that the repayments do not cover.
  List<EmiScheduleRow> get lateEmis {
    if (isPaid) return const [];
    final next = nextEmi;
    if (next == null) return const [];
    return [
      for (final r in schedule)
        if (r.month >= next.month && daysUntil(dueInstant(r)) < 0) r,
    ];
  }

  /// What must be paid so that every instalment up to and including [row] is
  /// covered. Part payments already made are taken off.
  double dueUpTo(EmiScheduleRow row) {
    final due = schedule.where((r) => r.month <= row.month).fold(0.0, (s, r) => s + r.emi);
    return _round2((due - totalPaid).clamp(0, outstanding));
  }

  /// Unpaid money due on or before [day], overdue money included.
  double dueBy(DateTime day) {
    if (isPaid) return 0;
    bool isDue(DateTime d) => !istDay(d).isAfter(istDay(day));
    final rows = schedule;
    if (rows.isEmpty) return repaymentDate != null && isDue(repaymentDate!) ? outstanding : 0;
    final last = rows.where((r) => isDue(dueInstant(r))).lastOrNull;
    return last == null ? 0 : dueUpTo(last);
  }

  /// What a new repayment most likely is: the rest of the next instalment, or
  /// everything that is left on a loan without EMIs.
  double get suggestedRepayment {
    final next = nextEmi;
    return next == null ? outstanding : dueUpTo(next);
  }
}

double _round2(double v) => (v * 100).roundToDouble() / 100;
