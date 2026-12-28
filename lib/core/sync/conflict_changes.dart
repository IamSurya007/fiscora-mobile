import '../utils/dates.dart';
import '../utils/money.dart';

/// One field that differs between this phone and the account, as shown to the
/// user. [amount] values are hidden while amounts are.
typedef ConflictChange = ({String label, String phone, String account, bool amount});

enum _Kind { text, amount, rate, day, yes, choice, list, account }

/// The fields worth showing, per record type, in the order of its form.
/// Everything else (ids, sort order, sync bookkeeping) means nothing to people.
const _fields = <String, Map<String, (String, _Kind)>>{
  'expense': {
    'amount': ('Amount', _Kind.amount),
    'merchant': ('Merchant', _Kind.text),
    'categoryId': ('Category', _Kind.text),
    'accountId': ('Account', _Kind.account),
    'transferAccountId': ('Transferred to', _Kind.account),
    'date': ('Date', _Kind.day),
    'method': ('Method', _Kind.choice),
    'note': ('Note', _Kind.text),
    'scope': ('Used for', _Kind.choice),
    'spreadMonths': ('Budget months', _Kind.text),
    'splits': ('Split', _Kind.list),
    'isCountedAsSpend': ('Counts as spending', _Kind.yes),
    'needsReview': ('Needs review', _Kind.yes),
  },
  'loan': {
    'name': ('Name', _Kind.text),
    'type': ('Type', _Kind.choice),
    'principal': ('Amount', _Kind.amount),
    'total': ('Total to repay', _Kind.amount),
    'interestRate': ('Interest', _Kind.rate),
    'isEmi': ('Paid in EMIs', _Kind.yes),
    'emiAmount': ('EMI', _Kind.amount),
    'tenureMonths': ('Months', _Kind.text),
    'emiStartDate': ('First EMI', _Kind.day),
    'emiDayOfMonth': ('EMI day', _Kind.text),
    'repaymentDate': ('Repay by', _Kind.day),
    'status': ('Status', _Kind.choice),
    'repayments': ('Repayments', _Kind.list),
    'notes': ('Note', _Kind.text),
  },
  'investment': {
    'name': ('Name', _Kind.text),
    'type': ('Type', _Kind.choice),
    'monthlyAmount': ('Monthly amount', _Kind.amount),
    'principal': ('Total amount', _Kind.amount),
    'currentValue': ('Value now', _Kind.amount),
    'maturityAmount': ('At maturity', _Kind.amount),
    'durationMonths': ('Months', _Kind.text),
    'startDate': ('Started', _Kind.day),
    'maturityDate': ('Matures', _Kind.day),
    'institution': ('Institution', _Kind.text),
  },
  'budget': {
    'category': ('Category', _Kind.text),
    'month': ('Month', _Kind.text),
    'limit': ('Limit', _Kind.amount),
  },
  'category_rule': {
    'merchant': ('Merchant', _Kind.text),
    'categoryId': ('Category', _Kind.text),
  },
  'category': {
    'name': ('Name', _Kind.text),
    'color': ('Colour', _Kind.text),
    'icon': ('Icon', _Kind.text),
    'kind': ('Type', _Kind.choice),
    'isHidden': ('Hidden', _Kind.yes),
  },
  'account': {
    'name': ('Name', _Kind.text),
    'type': ('Type', _Kind.choice),
    'institution': ('Bank', _Kind.text),
    'openingBalance': ('Opening balance', _Kind.amount),
    'creditLimit': ('Credit limit', _Kind.amount),
    'statementDay': ('Statement day', _Kind.text),
    'dueDay': ('Due day', _Kind.text),
    'ownership': ('Used for', _Kind.choice),
    'isArchived': ('Archived', _Kind.yes),
  },
};

const _none = 'None';

/// What differs between the two versions of a record. A field the account's
/// copy does not carry is left out: an older server not sending it is not a
/// change. With [server] null (deleted there) every filled field is listed.
List<ConflictChange> conflictChanges(
  String entityType,
  Map<String, dynamic> local,
  Map<String, dynamic>? server, {
  String Function(Map<String, dynamic> payload)? category,
  String Function(String id)? account,
}) {
  final changes = <ConflictChange>[];
  for (final MapEntry(:key, value: (label, kind)) in (_fields[entityType] ?? const {}).entries) {
    if (server != null && !server.containsKey(key)) continue;

    Object? same(Map<String, dynamic> p) => _comparable(p[key], kind);
    var differs = server == null ? same(local) != null : same(local) != same(server);

    String show(Map<String, dynamic> p) {
      if (key == 'categoryId' && category != null) return category(p);
      if (kind == _Kind.account && account != null && p[key] is String && p[key] != '') return account(p[key] as String);
      return _shown(p[key], kind);
    }

    if (key == 'categoryId' && server != null) {
      differs = differs || _comparable(local['subcategoryId'], kind) != _comparable(server['subcategoryId'], kind);
    }
    if (!differs) continue;
    changes.add((
      label: label,
      phone: show(local),
      account: server == null ? 'Deleted' : show(server),
      amount: kind == _Kind.amount,
    ));
  }
  return changes;
}

num? _number(Object? v) => v is num ? v : num.tryParse('$v');

DateTime? _date(Object? v) {
  try {
    return istDay(parseDay('$v'));
  } catch (_) {
    return null;
  }
}

/// The same thing written differently ("450.00" and 450, null and "") is equal.
Object? _comparable(Object? v, _Kind kind) {
  if (v == null || v == '' || v is List && v.isEmpty) return kind == _Kind.yes ? false : null;
  return switch (kind) {
    _Kind.amount || _Kind.rate => _number(v)?.toDouble() ?? '$v',
    _Kind.day => _date(v) ?? '$v',
    _Kind.yes => v == true,
    _Kind.choice => '$v'.toLowerCase(),
    _Kind.list => _canonical(v),
    _Kind.text || _Kind.account => '$v'.trim(),
  };
}

/// Text that is equal for lists holding equal entries in any key order.
String _canonical(Object? v) => switch (v) {
      final Map m => '{${(m.entries.where((e) => e.value != null).map((e) => '${e.key}:${_canonical(e.value)}').toList()..sort()).join(',')}}',
      final List l => '[${l.map(_canonical).join(',')}]',
      _ => _number(v)?.toDouble().toString() ?? '$v',
    };

String _shown(Object? v, _Kind kind) {
  if (kind == _Kind.yes) return v == true ? 'Yes' : 'No';
  if (v == null || v == '' || v is List && v.isEmpty) return _none;
  switch (kind) {
    case _Kind.amount:
      final n = _number(v);
      return n == null ? _none : formatInr(n);
    case _Kind.rate:
      final n = _number(v);
      return n == null ? _none : '${amountRate(n.toDouble())}%';
    case _Kind.day:
      final d = _date(v);
      return d == null ? '$v' : shortDate(d);
    case _Kind.choice:
      final t = '$v'.replaceAll('_', ' ').toLowerCase();
      const names = {'taken': 'I owe', 'given': 'Owed to me', 'upi': 'UPI', 'sip': 'SIP', 'rd': 'RD', 'fd': 'FD', 'mf': 'Mutual fund', 'ppf': 'PPF'};
      return names[t] ?? '${t[0].toUpperCase()}${t.substring(1)}';
    case _Kind.list:
      final n = (v as List).length;
      return '$n ${n == 1 ? 'entry' : 'entries'}';
    case _Kind.text || _Kind.account || _Kind.yes:
      return '$v';
  }
}
