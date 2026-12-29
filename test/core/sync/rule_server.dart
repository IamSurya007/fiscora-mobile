import 'dart:convert';

import 'package:fiscora/features/categories/services/category_resolver.dart';

/// The server as deployed (fiscora-api master 285e6c83, src/sync/sync.service.ts),
/// kept in memory: same field mapping, version checks, replays, conflicts,
/// deletes and paging. An "accept everything" fake hid lost edits, so tests
/// that push something should use this one.
class RuleServer {
  /// By entity type, then by record id.
  final tables = <String, List<ServerRow>>{};

  /// Every operation received, in order.
  final log = <ServerOp>[];

  var _clock = DateTime.utc(2026, 12, 1, 10);
  var _ids = 0;

  ServerRow? row(String type, String clientId) =>
      (tables[type] ?? const <ServerRow>[]).where((r) => r.clientId == clientId).firstOrNull;

  /// What the server would send for a record.
  Map<String, dynamic> payload(String type, String clientId) => _payload(type, row(type, clientId)!);

  /// Act as the server did before 28 December 2026 (816f836): it empties or
  /// resets a field the phone leaves out.
  bool before28Dec = false;

  // SENT_AS: sent under another name too, or worked out from it.
  static const _sentAs = {
    'category': ['category', 'categoryId'],
    'categoryId': ['categoryId', 'category'],
    'subcategoryId': ['subcategoryId', 'categoryId', 'category'],
    'subcategory': ['subcategory', 'categoryId', 'category'],
  };
  static const _timeDefaults = ['date', 'startDate', 'maturityDate', 'valueUpdatedAt'];

  /// onlySent: what of the mapped [fields] a change may touch.
  void _onlySent(String type, Map<String, Object?> fields, Map<String, dynamic> p, ServerRow r) {
    if (before28Dec) return;
    fields.removeWhere((k, _) => !(_sentAs[k] ?? [k]).any(p.containsKey));
    if (type == 'account' && _empty(fields['accountNumberLast4'])) fields.remove('accountNumberLast4');
    if (type == 'expense') {
      fields['needsReview'] = p['needsReview'] == true;
      final to = r.fields['transferAccountId'];
      if (!_empty(to) && !p.containsKey('transferAccountId')) {
        final now = {...r.fields, ...fields};
        if ('${now['categoryId']}'.split('.').first != 'transfers' || now['accountId'] == to) {
          fields['transferAccountId'] = null;
        }
      }
    }
    if (type == 'investment' && fields.containsKey('currentValue') && _empty(p['valueUpdatedAt'])) {
      if (fields['currentValue'] != r.fields['currentValue']) {
        fields['valueUpdatedAt'] = fields['currentValue'] == null ? null : _tick();
      }
    }
  }

  /// An edit made on the web or another phone.
  void editElsewhere(String type, String clientId, Map<String, Object?> fields) {
    final r = row(type, clientId)!;
    r.fields.addAll(fields);
    _touch(r);
  }

  void deleteElsewhere(String type, String clientId) => _touch(row(type, clientId)!..deleted = true);

  void _touch(ServerRow r) {
    r
      ..version += 1
      ..updatedAt = _tick();
  }

  // AccountsService.findRemoved and restore: the transactions deleted up to 30
  // minutes before the account, or after it, come back with it.
  Iterable<ServerRow> _deletedWith(ServerRow a) => [
        for (final t in tables['expense'] ?? const <ServerRow>[])
          if (t.deleted &&
              {a.id, a.clientId}.contains(t.fields['accountId']) &&
              !t.updatedAt.isBefore(a.updatedAt.subtract(const Duration(minutes: 30))))
            t,
      ];

  List<Map<String, dynamic>> removedAccounts() => [
        for (final a in tables['account'] ?? const <ServerRow>[])
          if (a.deleted)
            {
              'id': a.id,
              'clientId': a.clientId,
              'name': a.fields['name'],
              'type': a.fields['type'],
              'removedAt': a.updatedAt.toIso8601String(),
              'transactionCount': _deletedWith(a).length,
            },
      ];

  void restoreAccount(String id) {
    final a = (tables['account'] ?? const <ServerRow>[]).where((r) => r.id == id && r.deleted).firstOrNull;
    if (a == null) return;
    for (final r in [..._deletedWith(a), a]) {
      _touch(r..deleted = false);
    }
    _recompute();
  }

  DateTime _tick() => _clock = _clock.add(const Duration(seconds: 2));

  // processBatch: one operation at a time, a bad one is rejected on its own.
  Future<List<Map<String, dynamic>>> push(String type, List<Map<String, dynamic>> ops) async {
    // The request travels as JSON.
    final sent = (jsonDecode(jsonEncode(ops)) as List).cast<Map<String, dynamic>>();
    final out = <Map<String, dynamic>>[];
    for (final op in sent) {
      log.add((type: type, op: op['operationType'], id: op['clientId'], version: op['clientVersion'], payload: op['payload']));
      try {
        out.add(_process(type, op));
      } catch (_) {
        out.add({'clientId': op['clientId'], 'status': 'rejected'});
      }
    }
    if (type == 'expense' || type == 'account') _recompute();
    return out;
  }

  Map<String, dynamic> _process(String type, Map<String, dynamic> op) {
    final clientId = op['clientId'] as String;
    final kind = op['operationType'] as String;
    final version = _or(op['clientVersion'], 1) as int;
    final p = Map<String, dynamic>.from(op['payload'] as Map? ?? {});

    if (type == 'expense' && kind != 'DELETE' && !_accountExists(_or(p['accountId'], 'default_bank') as String)) {
      return {'clientId': clientId, 'status': 'rejected'};
    }
    final old = _find(type, clientId, p);

    switch (kind) {
      case 'CREATE':
        if (old == null) return _applied(clientId, _insert(type, clientId, p));
        // A replay, unless the untouched first version differs from it.
        final editedBeforeAck = !old.deleted && old.version == 1 && _diverged(type, old, p);
        if (version <= old.version && !editedBeforeAck) {
          return {
            ..._applied(clientId, old),
            'isDeleted': old.deleted,
            if (!old.deleted) 'serverPayload': _payload(type, old),
          };
        }
        return _applied(clientId, _update(type, old, clientId, p));
      case 'UPDATE':
        if (old == null) return _applied(clientId, _insert(type, clientId, p));
        if (old.deleted) return {..._applied(clientId, old), 'isDeleted': true};
        if (old.version > version && _diverged(type, old, p)) {
          return {
            'clientId': clientId,
            'status': 'conflict',
            'serverId': old.id,
            'serverVersion': old.version,
            'serverUpdatedAt': old.updatedAt.toIso8601String(),
            'remotePayload': _payload(type, old),
          };
        }
        return _applied(clientId, _update(type, old, clientId, p));
      case 'DELETE':
        if (old == null) return _applied(clientId, _insert(type, clientId, p, version: version)..deleted = true);
        old
          ..deleted = true
          ..clientId = clientId;
        _touch(old);
        return _applied(clientId, old);
    }
    return {'clientId': clientId, 'status': 'rejected'};
  }

  Map<String, dynamic> _applied(String clientId, ServerRow r) => {
        'clientId': clientId,
        'status': 'applied',
        'serverId': r.id,
        'serverVersion': r.version,
        'serverUpdatedAt': r.updatedAt.toIso8601String(),
      };

  ServerRow _insert(String type, String clientId, Map<String, dynamic> p, {int version = 1}) {
    final fields = _fields(type, p);
    final id = fields.remove('id') as String? ?? 'srv-${++_ids}';
    fields.updateAll((_, v) => v is _NotSent ? null : v);
    if (type == 'account') fields.putIfAbsent('openingBalance', () => _toNum(p['currentBalance']));
    final r = ServerRow(id, clientId, version, fields, _tick());
    tables.putIfAbsent(type, () => []).add(r);
    return r;
  }

  ServerRow _update(String type, ServerRow r, String clientId, Map<String, dynamic> p) {
    final fields = _fields(type, p)
      ..remove('id')
      ..removeWhere((_, v) => v is _NotSent);
    _onlySent(type, fields, p, r);
    r.fields.addAll(fields);
    r.clientId = clientId;
    _touch(r);
    return r;
  }

  ServerRow? _find(String type, String clientId, Map<String, dynamic> p) {
    final byClient = row(type, clientId);
    if (byClient != null) return byClient;
    final all = tables[type] ?? const <ServerRow>[];
    if (type == 'budget' && p['month'] != null && p['category'] != null) {
      return all.where((r) => r.fields['month'] == p['month'] && r.fields['category'] == p['category']).firstOrNull;
    }
    if (type == 'account' && p['id'] != null) return all.where((r) => r.id == p['id']).firstOrNull;
    return null;
  }

  bool _accountExists(String id) {
    if ((tables['account'] ?? const <ServerRow>[]).any((r) => r.id == id || r.clientId == id)) return true;
    if (id != 'default_bank') return false;
    _insert('account', 'default_bank', {'id': 'default_bank', 'name': 'Default Bank Account', 'accountNumberLast4': '0000'});
    return true;
  }

  // hasDiverged: compares the mapped fields, never currentBalance.
  bool _diverged(String type, ServerRow r, Map<String, dynamic> p) {
    final incoming = _fields(type, p);
    _onlySent(type, incoming, p, r);
    for (final MapEntry(:key, value: b) in incoming.entries) {
      if (!r.fields.containsKey(key) && key != 'id' || b is _NotSent) continue;
      if (!before28Dec && _timeDefaults.contains(key) && _empty(p[key])) continue;
      final a = key == 'id' ? r.id : r.fields[key];
      if (a is DateTime) {
        if (a.difference(b as DateTime? ?? DateTime.utc(1970)).inMilliseconds.abs() > 1000) return true;
      } else if (a is List || a is Map || b is List || b is Map || b is DateTime) {
        Object? norm(Object? v) => v is List && v.isEmpty ? null : v;
        if (b is DateTime || _stable(norm(a)) != _stable(norm(b))) return true;
      } else if (a != b && !(_empty(a) && _empty(b))) {
        return true;
      }
    }
    return false;
  }

  static bool _empty(Object? v) => v == null || v == '' || v == 0 || v == false;
  static Object _or(Object? v, Object fallback) => _empty(v) ? fallback : v!;
  static num? _toNum(Object? v) => v is String ? num.tryParse(v) : v as num?;
  // As `new Date()` does: a bare date is midnight UTC.
  static DateTime? _date(Object? v) =>
      _empty(v) ? null : DateTime.parse((v as String).length == 10 ? '${v}T00:00:00Z' : v).toUtc();

  static String _stable(Object? v) {
    if (v is List) return '[${v.map(_stable).join(',')}]';
    if (v is Map) return '{${(v.keys.cast<String>().toList()..sort()).map((k) => '$k:${_stable(v[k])}').join(',')}}';
    return v is num ? '${v.toDouble()}' : jsonEncode(v);
  }

  // mapPayloadToFields
  Map<String, Object?> _fields(String type, Map<String, dynamic> p) {
    Object? orNull(String k) => _empty(p[k]) ? null : p[k];
    num number(String k) => _or(_toNum(p[k]), 0) as num;
    Object? sent(String k, [Object? Function(Object?)? as]) =>
        !p.containsKey(k) ? const _NotSent() : (p[k] == null || p[k] == '' ? null : (as == null ? p[k] : as(p[k])));
    // An older app sends the category's name only.
    final named = _empty(p['categoryId'])
        ? CategoryResolver.fromLegacyName('${p['category'] ?? ''}', isCredit: (_toNum(p['amount']) ?? 0) < 0)
        : null;
    final nameOfId = CategoryResolver.systemById[named?.categoryId ?? p['categoryId']]?.name;
    final createdAt = p['createdAt'] == null ? const _NotSent() : _date(p['createdAt']);
    final fields = switch (type) {
      'expense' => {
          'amount': number('amount'),
          'category': _or(p['category'], nameOfId ?? 'Other'),
          'categoryId': named?.categoryId ?? p['categoryId'],
          'subcategoryId': named == null ? orNull('subcategoryId') : named.subcategoryId,
          'subcategory': orNull('subcategory'),
          'note': orNull('note'),
          'date': _date(p['date']) ?? _tick(),
          'method': _or(p['method'], 'UPI'),
          'source': _or(p['source'], 'MANUAL'),
          'merchant': orNull('merchant'),
          'accountId': _or(p['accountId'], 'default_bank'),
          'transferAccountId': orNull('transferAccountId'),
          'needsReview': p['needsReview'] == true,
          if (p['splits'] is List) 'splits': (p['splits'] as List).isEmpty ? null : p['splits'],
          if (p.containsKey('spreadMonths')) 'spreadMonths': p['spreadMonths'],
          if (p['scope'] == 'business' || p['scope'] == 'personal') 'scope': p['scope'],
          if (p.containsKey('tdsAmount')) 'tdsAmount': orNull('tdsAmount'),
          'isCountedAsSpend': p['isCountedAsSpend'] ?? true,
          'createdAt': createdAt,
        },
      'account' => {
          if (!_empty(p['id'])) 'id': p['id'],
          'name': _or(p['name'], 'Primary Bank Account'),
          'type': _or(p['type'], 'bank'),
          if (p['openingBalance'] != null) 'openingBalance': _toNum(p['openingBalance']),
          'creditLimit': number('creditLimit'),
          'accountNumberLast4': orNull('accountNumberLast4'),
          if (const ['personal', 'business', 'mixed'].contains(p['ownership'])) 'ownership': p['ownership'],
          'statementDay': p['statementDay'],
          'dueDay': p['dueDay'],
          'colorValue': p['colorValue'] ?? 4280962800,
          'createdAt': createdAt,
        },
      'loan' => {
          'type': _or(p['type'], 'TAKEN'),
          'name': _or(p['name'], 'Friend'),
          'principal': number('principal'),
          'total': number('total'),
          'interestRate': number('interestRate'),
          'repaymentDate': _date(p['repaymentDate']),
          'status': _or(p['status'], 'ACTIVE'),
          'notes': orNull('notes'),
          'isEmi': sent('isEmi'),
          'emiAmount': sent('emiAmount'),
          'tenureMonths': sent('tenureMonths'),
          'emiStartDate': sent('emiStartDate', (v) => (v as String).substring(0, 10)),
          'emiDayOfMonth': sent('emiDayOfMonth'),
          'repayments': !p.containsKey('repayments')
              ? const _NotSent()
              : [
                  for (final r in p['repayments'] as List)
                    if ((_toNum(r['amount']) ?? 0) > 0)
                      {
                        'id': r['id'],
                        'date': (r['date'] as String).substring(0, 10),
                        'amount': _toNum(r['amount']),
                        'note': _empty(r['note']) ? null : r['note'],
                      },
                ],
          'createdAt': createdAt,
        },
      'investment' => {
          'type': _or(p['type'], 'RD'),
          'name': _or(p['name'], 'Investment'),
          'monthlyAmount': number('monthlyAmount'),
          'principal': number('principal'),
          'maturityAmount': number('maturityAmount'),
          if (p.containsKey('currentValue')) ...{
            'currentValue': _toNum(p['currentValue']),
            // Now, if not sent: a resent investment always counts as changed.
            'valueUpdatedAt': _date(p['valueUpdatedAt']) ?? _tick(),
          },
          'durationMonths': _or(_toNum(p['durationMonths']), 12),
          'interestRate': p.containsKey('interestRate') ? number('interestRate') : const _NotSent(),
          'startDate': _date(p['startDate']) ?? _tick(),
          'maturityDate': _date(p['maturityDate']) ?? _tick(),
          'institution': orNull('institution'),
        },
      'budget' => {
          'month': p['month'] ?? '',
          'category': _or(p['category'], 'misc'),
          'limit': number('limit'),
          if (p.containsKey('rollover')) 'rollover': p['rollover'] == true,
        },
      'category_rule' => {
          'merchant': p['merchant'] ?? '',
          'category': _or(p['category'], nameOfId ?? 'Other'),
          'categoryId': named?.categoryId ?? p['categoryId'],
          'subcategoryId': named == null ? orNull('subcategoryId') : named.subcategoryId,
        },
      'category' => {
          'name': _or(p['name'], 'Category'),
          'icon': _or(p['icon'], 'tag'),
          'color': _or(p['color'], '#9CA3AF'),
          'kind': _or(p['kind'], 'expense'),
          'parentId': orNull('parentId'),
          'isSystem': p['isSystem'] == true,
          'isHidden': p['isHidden'] == true,
          'sortOrder': p['sortOrder'] ?? 0,
        },
      _ => throw ArgumentError('Invalid entity type: $type'),
    };
    return Map<String, Object?>.from(fields);
  }

  // getPayload: a field the server does not store is simply not there.
  Map<String, dynamic> _payload(String type, ServerRow r) {
    String? iso(Object? v) => (v as DateTime?)?.toIso8601String();
    String? day(Object? v) => v is DateTime ? iso(v)!.substring(0, 10) : v as String?;
    final f = r.fields;
    final out = <String, dynamic>{
      ...f,
      if (type != 'budget' && type != 'category' && type != 'category_rule' && type != 'investment')
        'createdAt': iso(f['createdAt']) ?? iso(r.updatedAt),
    };
    switch (type) {
      case 'expense':
        for (final k in const ['subcategoryId', 'subcategory', 'note', 'merchant', 'transferAccountId']) {
          out[k] = f[k] ?? '';
        }
        out
          ..['date'] = iso(f['date'])
          ..['splits'] = f['splits'] ?? []
          ..['spreadMonths'] = f['spreadMonths'] ?? 1
          ..['scope'] = f['scope'] ?? 'personal'
          ..['tdsAmount'] = f['tdsAmount'];
      case 'account':
        out
          ..['id'] = r.id
          ..['accountNumberLast4'] = f['accountNumberLast4'] ?? ''
          ..['ownership'] = f['ownership'] ?? 'personal'
          ..['currentBalance'] = f['currentBalance'] ?? 0;
      case 'loan':
        out
          ..['repaymentDate'] = day(f['repaymentDate'])
          ..['notes'] = f['notes'] ?? ''
          ..['isEmi'] = f['isEmi'] ?? false
          ..['repayments'] = f['repayments'] ?? [];
      case 'investment':
        out
          ..['valueUpdatedAt'] = iso(f['valueUpdatedAt'])
          ..['startDate'] = day(f['startDate'])
          ..['maturityDate'] = day(f['maturityDate'])
          ..['interestRate'] = f['interestRate'] ?? 0
          ..['institution'] = f['institution'] ?? '';
      case 'budget':
        out['rollover'] = f['rollover'] ?? false;
      case 'category_rule':
        out['subcategoryId'] = f['subcategoryId'] ?? '';
    }
    return (jsonDecode(jsonEncode(out)) as Map).cast<String, dynamic>();
  }

  /// recomputeBalances: writes the derived balance without a new version.
  void _recompute() {
    for (final a in tables['account'] ?? const <ServerRow>[]) {
      final ids = {a.id, a.clientId};
      final sign = a.fields['type'] == 'credit_card' ? 1 : -1;
      var balance = (a.fields['openingBalance'] as num? ?? 0).toDouble();
      for (final t in tables['expense'] ?? const <ServerRow>[]) {
        if (t.deleted) continue;
        final amount = t.fields['amount'] as num;
        if (ids.contains(t.fields['accountId'])) balance += sign * amount;
        if (ids.contains(t.fields['transferAccountId'])) balance -= sign * amount;
      }
      a.fields['currentBalance'] = (balance * 100).roundToDouble() / 100;
    }
  }

  Future<Map<String, dynamic>> pull(String type, String? since, {int limit = 200}) async {
    String key(ServerRow r) => '${r.updatedAt.toIso8601String()}|${r.id}';
    final rows = [
      for (final r in tables[type] ?? const <ServerRow>[])
        if (since == null || key(r).compareTo(since) > 0) r,
    ]..sort((a, b) => key(a).compareTo(key(b)));
    final page = rows.take(limit).toList();
    return {
      'records': [
        for (final r in page)
          if (!r.deleted)
            {
              ..._payload(type, r),
              'id': r.id,
              'clientId': r.clientId,
              'version': r.version,
              'updatedAt': r.updatedAt.toIso8601String(),
              'isDeleted': false,
              'payload': _payload(type, r),
            },
      ],
      'tombstones': [for (final r in page) if (r.deleted) r.clientId],
      'nextCursor': page.isEmpty ? since : key(page.last),
      'hasMore': rows.length > limit,
    };
  }
}

typedef ServerOp = ({String type, String op, String id, int version, Map<String, dynamic> payload});

class ServerRow {
  final String id;
  String clientId;
  int version;
  bool deleted = false;
  final Map<String, Object?> fields;
  DateTime updatedAt;
  ServerRow(this.id, this.clientId, this.version, this.fields, this.updatedAt);
}

/// `undefined` in the mapped fields: the phone left it out, the server keeps what it has.
class _NotSent {
  const _NotSent();
}
