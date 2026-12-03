import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_events/module_events.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late BudgetRepository budgets;
  late EventsRepository events;
  late Directory receipts;
  final day = DateTime(2026, 11, 9);

  ActivityBudget budget(String id, String user, {double total = 500, String currency = 'EUR'}) => ActivityBudget(
    id: id,
    userId: user,
    name: 'Lisbon',
    currency: currency,
    total: total,
    createdAt: day,
    updatedAt: day,
  );

  Expense expense(
    String id,
    String user,
    String budgetId,
    double amount, {
    String currency = 'EUR',
    ExpenseKind kind = ExpenseKind.actual,
    ExpenseCategory category = ExpenseCategory.food,
    String? eventId,
    DateTime? date,
  }) => Expense(
    id: id,
    userId: user,
    budgetId: budgetId,
    category: category,
    kind: kind,
    amount: amount,
    currency: currency,
    date: date ?? day,
    createdAt: day,
    updatedAt: day,
    eventId: eventId,
  );

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    receipts = await Directory.systemTemp.createTemp('nomad_receipts_test');
    budgets = BudgetRepository(
      db,
      receiptDirectory: receipts.path,
      cipher: ReceiptCipher.fromRootKey(List<int>.filled(32, 3)),
    );
    events = EventsRepository(db);
    await events.init();
    await budgets.init();
  });
  tearDown(() async {
    await db.close();
    if (receipts.existsSync()) await receipts.delete(recursive: true);
  });

  test('budgets and expenses persist, are validated and scoped to the account', () async {
    await budgets.saveBudget(budget('b1', 'alice'));
    await expectLater(budgets.saveBudget(budget('bad', 'alice', currency: 'euro')), throwsA(isA<BudgetException>()));
    await expectLater(
      budgets.saveBudget(budget('b1', 'bob')),
      throwsA(isA<BudgetException>()),
      reason: 'cannot take over another account’s budget',
    );
    await budgets.saveExpense(expense('e1', 'alice', 'b1', 20));
    await expectLater(budgets.saveExpense(expense('e2', 'bob', 'b1', 20)), throwsA(isA<BudgetException>()));
    await expectLater(budgets.saveExpense(expense('e3', 'alice', 'b1', 0)), throwsA(isA<BudgetException>()));
    expect(await budgets.budgets('bob'), isEmpty);
    expect((await budgets.expenses('alice', budgetId: 'b1')).single.amount, 20);
    await budgets.saveExpense(expense('e1', 'alice', 'b1', 35));
    expect((await budgets.expenses('alice')).single.amount, 35, reason: 'edit, not duplicate');
    await budgets.deleteExpense('bob', 'e1');
    expect(await budgets.expenses('alice'), hasLength(1), reason: 'another account cannot delete it');
    await budgets.deleteExpense('alice', 'e1');
    expect(await budgets.expenses('alice'), isEmpty);
  });

  test('summary keeps currencies apart and computes totals, categories and warnings', () async {
    final b = budget('b1', 'alice', total: 100);
    final s = BudgetSummary.of(b, [
      expense('1', 'alice', 'b1', 40, kind: ExpenseKind.estimated, category: ExpenseCategory.tickets),
      expense('2', 'alice', 'b1', 30, category: ExpenseCategory.food),
      expense('3', 'alice', 'b1', 80, category: ExpenseCategory.transport, date: day.add(const Duration(days: 7))),
      expense('4', 'alice', 'b1', 999, currency: 'USD'),
      expense('5', 'alice', 'other', 50),
    ]);
    expect(s.estimated, 40);
    expect(s.actual, 110, reason: 'USD and other budgets are not added');
    expect(s.remaining, -10);
    expect(s.exceeded, isTrue);
    expect(s.actualByCategory[ExpenseCategory.transport], 80);
    expect(s.estimatedByCategory[ExpenseCategory.tickets], 40);
    expect(s.otherCurrencies['USD']!.actual, 999);
    expect(s.varianceFromEstimate, 70);
    expect(s.actualByWeek.length, 2);
    expect(BudgetSummary.of(budget('z', 'alice', total: 0), const []).utilization, 0);
  });

  test('expenses can only link to the account’s own activities, and the currency locks once used', () async {
    final start = DateTime(2026, 11, 9, 10);
    await events.save(
      NomadEvent(
        id: 'ev',
        userId: 'bob',
        title: 'Museum',
        type: NomadEventType.touristActivity,
        startsAt: start,
        endsAt: start.add(const Duration(hours: 1)),
      ),
    );
    await budgets.saveBudget(budget('b1', 'alice'));
    await expectLater(
      budgets.saveExpense(expense('e1', 'alice', 'b1', 10, eventId: 'ev')),
      throwsA(isA<BudgetException>()),
    );
    await budgets.saveExpense(expense('e1', 'alice', 'b1', 10));
    await expectLater(budgets.saveBudget(budget('b1', 'alice', currency: 'USD')), throwsA(isA<BudgetException>()));
  });

  test('receipts are encrypted at rest, readable only by their owner, refused without a key', () async {
    await budgets.saveBudget(budget('b1', 'alice'));
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 1, 2, 3, 4, 5]);
    final path = await budgets.keepReceipt('alice', 'e1', jpeg);
    final onDisk = File(path).readAsBytesSync();
    expect(ReceiptCipher.isSealed(onDisk), isTrue);
    expect(onDisk.sublist(0, 3), isNot([0xFF, 0xD8, 0xFF]));
    await budgets.saveExpense(
      Expense(
        id: 'e1',
        userId: 'alice',
        budgetId: 'b1',
        category: ExpenseCategory.food,
        kind: ExpenseKind.actual,
        amount: 5,
        currency: 'EUR',
        date: day,
        createdAt: day,
        updatedAt: day,
        receiptPath: path,
      ),
    );
    expect(await budgets.readReceipt('alice', path), jpeg);
    await expectLater(budgets.readReceipt('bob', path), throwsA(isA<BudgetException>()));
    final unused = await budgets.keepReceipt('alice', 'e2', jpeg);
    await budgets.discardReceipt(unused);
    expect(File(unused).existsSync(), isFalse, reason: 'a receipt never saved on an expense is removed');
    final keyless = BudgetRepository(db, receiptDirectory: receipts.path);
    expect(keyless.canStoreReceipts, isFalse);
    await expectLater(keyless.keepReceipt('alice', 'e3', jpeg), throwsA(isA<BudgetException>()));
  });

  test('erasing an account removes its budgets, expenses and receipt files', () async {
    await budgets.saveBudget(budget('b1', 'alice'));
    await budgets.saveBudget(budget('b2', 'bob'));
    final path = await budgets.keepReceipt('alice', 'e1', Uint8List.fromList([1, 2, 3]));
    await budgets.saveExpense(
      Expense(
        id: 'e1',
        userId: 'alice',
        budgetId: 'b1',
        category: ExpenseCategory.food,
        kind: ExpenseKind.actual,
        amount: 5,
        currency: 'EUR',
        date: day,
        createdAt: day,
        updatedAt: day,
        receiptPath: path,
      ),
    );
    expect(File(path).existsSync(), isTrue);
    await budgets.eraseUserData('alice');
    expect(await budgets.budgets('alice'), isEmpty);
    expect(await budgets.expenses('alice'), isEmpty);
    expect(File(path).existsSync(), isFalse);
    expect(await budgets.budgets('bob'), hasLength(1));
  });
}
