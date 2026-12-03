import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'receipt_cipher.dart';

/// Personal budgeting for events and activities. Planning only: nothing here
/// pays, charges or moves money.

enum ExpenseCategory {
  transport('Transport'),
  accommodation('Accommodation'),
  food('Food'),
  tickets('Tickets'),
  attractions('Attractions'),
  activities('Activities'),
  shopping('Shopping'),
  other('Other');

  const ExpenseCategory(this.label);
  final String label;

  static ExpenseCategory parse(Object? v) => values.where((c) => c.name == v).firstOrNull ?? other;
}

/// An estimate (what you expect to spend) or an actual expense (what you spent).
enum ExpenseKind {
  estimated('Estimated'),
  actual('Actual');

  const ExpenseKind(this.label);
  final String label;

  static ExpenseKind parse(Object? v) => values.where((k) => k.name == v).firstOrNull ?? actual;
}

/// Currencies offered in the form; any other ISO 4217 code can be typed.
const commonCurrencies = ['EUR', 'USD', 'GBP', 'TND', 'MAD', 'CHF', 'CAD', 'JPY', 'AED', 'TRY'];

final _currencyPattern = RegExp(r'^[A-Z]{3}$');

@immutable
class ActivityBudget {
  const ActivityBudget({
    required this.id,
    required this.userId,
    required this.name,
    required this.currency,
    required this.total,
    required this.createdAt,
    required this.updatedAt,
    this.startsOn,
    this.endsOn,
    this.notes = '',
  });

  final String id;
  final String userId;
  final String name;

  /// The budget's own currency. Expenses in other currencies are never added to it.
  final String currency;
  final double total;
  final DateTime? startsOn;
  final DateTime? endsOn;
  final String notes;
  final DateTime createdAt;
  final DateTime updatedAt;
}

@immutable
class Expense {
  const Expense({
    required this.id,
    required this.userId,
    required this.budgetId,
    required this.category,
    required this.kind,
    required this.amount,
    required this.currency,
    required this.date,
    required this.createdAt,
    required this.updatedAt,
    this.description = '',
    this.eventId,
    this.receiptPath,
  });

  final String id;
  final String userId;
  final String budgetId;

  /// The planned activity this expense belongs to, if any (Events' own records).
  final String? eventId;
  final ExpenseCategory category;
  final ExpenseKind kind;

  /// In [currency], exactly as entered: the original amount is always kept.
  final double amount;
  final String currency;
  final DateTime date;
  final String description;

  /// A receipt photo kept in the app's private storage; null for none.
  final String? receiptPath;
  final DateTime createdAt;
  final DateTime updatedAt;
}

/// Totals for one budget. Only expenses in the budget's currency count toward
/// it; others are reported per currency and never summed with it, because no
/// exchange rate is available to Events.
@immutable
class BudgetSummary {
  const BudgetSummary._({
    required this.budget,
    required this.estimated,
    required this.actual,
    required this.estimatedByCategory,
    required this.actualByCategory,
    required this.otherCurrencies,
    required this.actualByWeek,
  });

  factory BudgetSummary.of(ActivityBudget budget, Iterable<Expense> expenses) {
    var estimated = 0.0, actual = 0.0;
    final estimatedByCategory = <ExpenseCategory, double>{};
    final actualByCategory = <ExpenseCategory, double>{};
    final other = <String, ({double estimated, double actual})>{};
    final byWeek = <DateTime, double>{};
    for (final e in expenses) {
      if (e.budgetId != budget.id) continue;
      if (e.currency != budget.currency) {
        final now = other[e.currency] ?? (estimated: 0.0, actual: 0.0);
        other[e.currency] = e.kind == ExpenseKind.estimated
            ? (estimated: now.estimated + e.amount, actual: now.actual)
            : (estimated: now.estimated, actual: now.actual + e.amount);
        continue;
      }
      if (e.kind == ExpenseKind.estimated) {
        estimated += e.amount;
        estimatedByCategory[e.category] = (estimatedByCategory[e.category] ?? 0) + e.amount;
      } else {
        actual += e.amount;
        actualByCategory[e.category] = (actualByCategory[e.category] ?? 0) + e.amount;
        final week = weekStart(e.date);
        byWeek[week] = (byWeek[week] ?? 0) + e.amount;
      }
    }
    return BudgetSummary._(
      budget: budget,
      estimated: _round(estimated),
      actual: _round(actual),
      estimatedByCategory: estimatedByCategory.map((k, v) => MapEntry(k, _round(v))),
      actualByCategory: actualByCategory.map((k, v) => MapEntry(k, _round(v))),
      otherCurrencies: other,
      actualByWeek: Map.fromEntries(byWeek.entries.toList()..sort((a, b) => a.key.compareTo(b.key))),
    );
  }

  final ActivityBudget budget;

  /// In the budget's currency.
  final double estimated;
  final double actual;
  final Map<ExpenseCategory, double> estimatedByCategory;
  final Map<ExpenseCategory, double> actualByCategory;

  /// Expenses kept in other currencies, never converted or added to the totals.
  final Map<String, ({double estimated, double actual})> otherCurrencies;

  /// Actual spending per week (Monday), in the budget's currency.
  final Map<DateTime, double> actualByWeek;

  double get remaining => _round(budget.total - actual);

  /// Share of the budget spent (0 when the budget is 0).
  double get utilization => budget.total <= 0 ? 0 : actual / budget.total;
  bool get exceeded => actual > budget.total;
  bool get estimateExceedsBudget => estimated > budget.total;

  /// Actual minus estimate (positive: spent more than planned).
  double get varianceFromEstimate => _round(actual - estimated);

  static DateTime weekStart(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  static double _round(double v) => (v * 100).roundToDouble() / 100;
}

class BudgetException implements Exception {
  const BudgetException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Events' budgets and expenses (`events_budgets`, `events_expenses`), every
/// row scoped by the account's user id.
class BudgetRepository {
  BudgetRepository(this.db, {String? receiptDirectory, ReceiptCipher? cipher})
    : _receiptDirectory = receiptDirectory,
      _cipher = cipher;

  final Database db;
  String? _receiptDirectory;

  /// Encrypts receipt photos. Null (no device key): receipts can't be attached,
  /// rather than being stored unencrypted.
  ReceiptCipher? _cipher;

  /// Uses the phone's key when none was given. Call once before attaching.
  Future<void> useDeviceKey() async => _cipher ??= await ReceiptCipher.fromDevice();

  bool get canStoreReceipts => _cipher != null;
  int _counter = 0;

  Future<void> init() async {
    await db.execute('''CREATE TABLE IF NOT EXISTS events_budgets (
      id TEXT PRIMARY KEY, user_id TEXT NOT NULL, name TEXT NOT NULL, currency TEXT NOT NULL,
      total REAL NOT NULL CHECK (total >= 0), starts_on INTEGER, ends_on INTEGER,
      notes TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS events_expenses (
      id TEXT PRIMARY KEY, user_id TEXT NOT NULL, budget_id TEXT NOT NULL, event_id TEXT,
      category TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('estimated', 'actual')),
      amount REAL NOT NULL CHECK (amount > 0), currency TEXT NOT NULL, date INTEGER NOT NULL,
      description TEXT NOT NULL DEFAULT '', receipt_path TEXT,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''');
    await db.execute('CREATE INDEX IF NOT EXISTS events_budgets_user ON events_budgets(user_id, created_at)');
    await db.execute('CREATE INDEX IF NOT EXISTS events_expenses_budget ON events_expenses(user_id, budget_id, date)');
    await db.execute('CREATE INDEX IF NOT EXISTS events_expenses_event ON events_expenses(user_id, event_id)');
  }

  String newId(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_counter++}';

  // Budgets -------------------------------------------------------------------

  Future<List<ActivityBudget>> budgets(String userId) async {
    final rows = await db.query(
      'events_budgets',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC',
    );
    return rows.map(_budget).toList(growable: false);
  }

  Future<ActivityBudget?> budget(String userId, String id) async {
    final rows = await db.query('events_budgets', where: 'id = ? AND user_id = ?', whereArgs: [id, userId], limit: 1);
    return rows.isEmpty ? null : _budget(rows.single);
  }

  Future<void> saveBudget(ActivityBudget b) async {
    final name = b.name.trim();
    if (name.isEmpty) throw const BudgetException('Give the budget a name.');
    if (name.length > 80) throw const BudgetException('Keep the name under 80 characters.');
    if (!b.total.isFinite || b.total < 0) throw const BudgetException('The total must be zero or more.');
    if (!_currencyPattern.hasMatch(b.currency)) {
      throw const BudgetException('Use a three-letter currency code, like EUR.');
    }
    if (b.startsOn != null && b.endsOn != null && b.endsOn!.isBefore(b.startsOn!)) {
      throw const BudgetException('The end date must be after the start date.');
    }
    final existing = await db.query(
      'events_budgets',
      columns: ['user_id'],
      where: 'id = ?',
      whereArgs: [b.id],
      limit: 1,
    );
    if (existing.isNotEmpty && existing.single['user_id'] != b.userId) {
      throw const BudgetException('This budget belongs to another account.');
    }
    final values = {
      'id': b.id,
      'user_id': b.userId,
      'name': name,
      'currency': b.currency,
      'total': b.total,
      'starts_on': b.startsOn?.millisecondsSinceEpoch,
      'ends_on': b.endsOn?.millisecondsSinceEpoch,
      'notes': b.notes.trim(),
      'created_at': b.createdAt.millisecondsSinceEpoch,
      'updated_at': b.updatedAt.millisecondsSinceEpoch,
    };
    if (existing.isEmpty) {
      await db.insert('events_budgets', values);
    } else {
      // The currency is fixed once expenses exist: changing it would silently
      // re-label amounts that were entered in the old one.
      final old = await budget(b.userId, b.id);
      if (old != null && old.currency != b.currency && (await expenses(b.userId, budgetId: b.id)).isNotEmpty) {
        throw const BudgetException('The currency can’t change once expenses are recorded.');
      }
      values.remove('created_at');
      await db.update('events_budgets', values, where: 'id = ? AND user_id = ?', whereArgs: [b.id, b.userId]);
    }
  }

  /// Deletes a budget, its expenses and their receipt files.
  Future<void> deleteBudget(String userId, String id) async {
    final receipts = await db.query(
      'events_expenses',
      columns: ['receipt_path'],
      where: 'user_id = ? AND budget_id = ? AND receipt_path IS NOT NULL',
      whereArgs: [userId, id],
    );
    await db.transaction((tx) async {
      await tx.delete('events_expenses', where: 'user_id = ? AND budget_id = ?', whereArgs: [userId, id]);
      await tx.delete('events_budgets', where: 'user_id = ? AND id = ?', whereArgs: [userId, id]);
    });
    for (final r in receipts) {
      await _deleteFile(r['receipt_path'] as String?);
    }
  }

  // Expenses ------------------------------------------------------------------

  Future<List<Expense>> expenses(String userId, {String? budgetId, String? eventId}) async {
    final where = ['user_id = ?', if (budgetId != null) 'budget_id = ?', if (eventId != null) 'event_id = ?'];
    final rows = await db.query(
      'events_expenses',
      where: where.join(' AND '),
      whereArgs: [userId, ?budgetId, ?eventId],
      orderBy: 'date DESC, created_at DESC',
    );
    return rows.map(_expense).toList(growable: false);
  }

  Future<void> saveExpense(Expense e) async {
    if (!e.amount.isFinite || e.amount <= 0) throw const BudgetException('Enter an amount greater than zero.');
    if (e.amount > 100000000) throw const BudgetException('That amount is too large.');
    if (!_currencyPattern.hasMatch(e.currency)) {
      throw const BudgetException('Use a three-letter currency code, like EUR.');
    }
    if (e.description.length > 500) throw const BudgetException('Keep the description under 500 characters.');
    if (await budget(e.userId, e.budgetId) == null) {
      throw const BudgetException('This budget does not belong to this account.');
    }
    if (e.eventId != null) {
      final owned = await db.query(
        'events_records',
        columns: ['id'],
        where: 'id = ? AND user_id = ?',
        whereArgs: [e.eventId, e.userId],
        limit: 1,
      );
      if (owned.isEmpty) throw const BudgetException('That activity does not belong to this account.');
    }
    final existing = await db.query(
      'events_expenses',
      columns: ['user_id', 'receipt_path'],
      where: 'id = ?',
      whereArgs: [e.id],
      limit: 1,
    );
    if (existing.isNotEmpty && existing.single['user_id'] != e.userId) {
      throw const BudgetException('This expense belongs to another account.');
    }
    final values = {
      'id': e.id,
      'user_id': e.userId,
      'budget_id': e.budgetId,
      'event_id': e.eventId,
      'category': e.category.name,
      'kind': e.kind.name,
      'amount': e.amount,
      'currency': e.currency,
      'date': e.date.millisecondsSinceEpoch,
      'description': e.description.trim(),
      'receipt_path': e.receiptPath,
      'created_at': e.createdAt.millisecondsSinceEpoch,
      'updated_at': e.updatedAt.millisecondsSinceEpoch,
    };
    if (existing.isEmpty) {
      await db.insert('events_expenses', values);
    } else {
      values.remove('created_at');
      await db.update('events_expenses', values, where: 'id = ? AND user_id = ?', whereArgs: [e.id, e.userId]);
      final oldReceipt = existing.single['receipt_path'] as String?;
      if (oldReceipt != null && oldReceipt != e.receiptPath) await _deleteFile(oldReceipt);
    }
  }

  Future<void> deleteExpense(String userId, String id) async {
    final rows = await db.query(
      'events_expenses',
      columns: ['receipt_path'],
      where: 'id = ? AND user_id = ?',
      whereArgs: [id, userId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await db.delete('events_expenses', where: 'id = ? AND user_id = ?', whereArgs: [id, userId]);
    await _deleteFile(rows.single['receipt_path'] as String?);
  }

  // Receipts ------------------------------------------------------------------

  Future<String> _receipts(String userId) async {
    final base = _receiptDirectory ??= p.join(await getDatabasesPath(), 'events_receipts');
    // The folder name is derived from the id, never a raw path segment.
    final safe = userId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final dir = Directory(p.join(base, safe));
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir.path;
  }

  /// Keeps a receipt photo, encrypted, in the app's private storage and
  /// returns its path. Refuses without a key rather than storing it in clear.
  Future<String> keepReceipt(String userId, String expenseId, Uint8List jpeg) async {
    final cipher = _cipher;
    if (cipher == null) {
      throw const BudgetException('Secure storage isn’t available on this device, so receipts can’t be attached.');
    }
    if (jpeg.isEmpty || jpeg.length > 8 * 1024 * 1024) {
      throw const BudgetException('That image is empty or too large (8 MB at most).');
    }
    final safeId = expenseId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final file = File(p.join(await _receipts(userId), '$safeId-${DateTime.now().millisecondsSinceEpoch}.receipt'));
    await file.writeAsBytes(cipher.seal(jpeg), flush: true);
    return file.path;
  }

  /// Decrypts a receipt into memory for its owner. Only paths recorded on
  /// this account's own expenses can be read.
  Future<Uint8List> readReceipt(String userId, String path) async {
    final owned = await db.query(
      'events_expenses',
      columns: ['id'],
      where: 'user_id = ? AND receipt_path = ?',
      whereArgs: [userId, path],
      limit: 1,
    );
    if (owned.isEmpty) throw const BudgetException('This receipt doesn’t belong to this account.');
    final file = File(path);
    if (!file.existsSync()) throw const BudgetException('The receipt photo is no longer on this phone.');
    final bytes = await file.readAsBytes();
    if (ReceiptCipher.isSealed(bytes)) {
      final cipher = _cipher;
      if (cipher == null) throw const BudgetException('Secure storage isn’t available on this device.');
      return cipher.open(bytes);
    }
    return bytes;
  }

  /// Removes a receipt kept by [keepReceipt] that was never saved on an expense.
  Future<void> discardReceipt(String path) async {
    final used = await db.query(
      'events_expenses',
      columns: ['id'],
      where: 'receipt_path = ?',
      whereArgs: [path],
      limit: 1,
    );
    if (used.isEmpty) await _deleteFile(path);
  }

  Future<void> _deleteFile(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (f.existsSync()) await f.delete();
    } catch (_) {
      // A missing file is fine; the record is already gone.
    }
  }

  Future<void> eraseUserData(String userId) async {
    final receipts = await db.query(
      'events_expenses',
      columns: ['receipt_path'],
      where: 'user_id = ? AND receipt_path IS NOT NULL',
      whereArgs: [userId],
    );
    await db.transaction((tx) async {
      await tx.delete('events_expenses', where: 'user_id = ?', whereArgs: [userId]);
      await tx.delete('events_budgets', where: 'user_id = ?', whereArgs: [userId]);
    });
    for (final r in receipts) {
      await _deleteFile(r['receipt_path'] as String?);
    }
    try {
      final dir = Directory(await _receipts(userId));
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  ActivityBudget _budget(Map<String, Object?> r) => ActivityBudget(
    id: r['id']! as String,
    userId: r['user_id']! as String,
    name: r['name']! as String,
    currency: r['currency']! as String,
    total: (r['total']! as num).toDouble(),
    startsOn: r['starts_on'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['starts_on']! as int),
    endsOn: r['ends_on'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['ends_on']! as int),
    notes: r['notes'] as String? ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
  );

  Expense _expense(Map<String, Object?> r) => Expense(
    id: r['id']! as String,
    userId: r['user_id']! as String,
    budgetId: r['budget_id']! as String,
    eventId: r['event_id'] as String?,
    category: ExpenseCategory.parse(r['category']),
    kind: ExpenseKind.parse(r['kind']),
    amount: (r['amount']! as num).toDouble(),
    currency: r['currency']! as String,
    date: DateTime.fromMillisecondsSinceEpoch(r['date']! as int),
    description: r['description'] as String? ?? '',
    receiptPath: r['receipt_path'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
  );
}
