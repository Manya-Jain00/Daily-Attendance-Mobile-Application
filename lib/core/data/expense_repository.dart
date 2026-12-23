import 'dart:typed_data';

import '../models/access.dart';
import '../models/app_user.dart';
import '../models/company.dart';
import '../models/day.dart';
import '../models/expense.dart';
import '../models/rental.dart';

/// Team expenses, rentals and supervisors' money (Phase 24), opened with
/// `EmployeeRepository.expenses` for the signed-in person.
///
/// A supervisor sees and adds only for their own teams ([myTeamIds]), plus
/// everything they paid themselves, which their balance needs. Everyone else
/// needs the rights in [Perm]. Nothing is changed once saved: notes are only
/// added, and only director access deletes.
///
/// Streams update live. Methods throw `DataFailure` with a message that can
/// be shown as is.
abstract class ExpenseRepository {
  String get myPhone;
  String get myName;
  bool get isDirector;

  /// Not a supervisor: every team is shown.
  bool get seesAllTeams;
  List<String> get myTeamIds;
  bool can(Perm perm);

  Stream<List<Team>> watchTeams();

  /// The firm's supervisors, active or not. Not for supervisors.
  Stream<List<AppUser>> watchSupervisors();

  // ---- Expenses --------------------------------------------------------------

  /// Expenses paid from [from] to [to], both included, newest first: of
  /// [teamId], or of every team this person sees.
  Stream<List<Expense>> watchExpenses(Day from, Day to, {String? teamId});

  /// One expense, or null once deleted.
  Stream<Expense?> watchExpense(String id);

  /// Saves [draft] with the [bill]'s photo if there is one, stamped with who
  /// and the server time.
  Future<void> addExpense(ExpenseDraft draft, {Uint8List? bill});

  /// Adds the bill's photo to an expense saved without one. Never replaced.
  Future<void> addExpenseBill(String expenseId, Uint8List bill);
  Future<Uint8List?> readExpenseBill(String expenseId);
  Future<void> addExpenseNote(String expenseId, String text);

  /// Deletes an expense and its bill. Director access only.
  Future<void> deleteExpense(Expense expense);

  // ---- Pending payments ----------------------------------------------------------

  /// Goods got and not paid for yet, of [teamId] or of every team this
  /// person sees, the longest waiting first.
  Stream<List<PendingExpense>> watchPending({String? teamId});

  /// One, or null once paid or deleted.
  Stream<PendingExpense?> watchPendingOne(String id);

  /// Saves [draft] (with no payer or method) as goods got, to pay later.
  Future<void> addPending(ExpenseDraft draft);

  /// Marks [pending] as paid: saves [paid] as an expense under the same ID,
  /// with the day the goods came and its notes, and removes [pending], in one
  /// write. Refused if it was already paid.
  Future<void> payPending(
    PendingExpense pending,
    ExpenseDraft paid, {
    Uint8List? bill,
  });
  Future<void> addPendingNote(String id, String text);

  /// Deletes one entered by mistake. Director access only.
  Future<void> deletePending(String id);

  // ---- Categories ------------------------------------------------------------

  /// Every category, by name, with hidden and deleted ones (past expenses
  /// still need their names).
  Stream<List<ExpenseCategory>> watchCategories();

  /// Adds [name] to the list, or returns the one already on it with that
  /// name, whatever its capitals or spaces.
  Future<ExpenseCategory> addCategory(String name);

  /// Renames a category, past expenses too. The accountant and director.
  Future<void> renameCategory(String id, String name);

  /// Hides a category from new expenses, or brings it back.
  Future<void> setCategoryHidden(String id, bool hidden);

  /// How many expenses use a category. Director access only.
  Future<int> countExpensesIn(String categoryId);

  /// Takes a category off the list for good. Director access only.
  Future<void> deleteCategory(String id);

  // ---- Rentals -----------------------------------------------------------------

  /// The rentals of [teamId], or of every team this person sees, running
  /// ones first.
  Stream<List<Rental>> watchRentals({String? teamId});

  /// Every payment for those rentals.
  Stream<List<Expense>> watchRentalPayments({String? teamId});

  /// Saves [rental] (its ID, stamps, end, changes and notes are left out).
  Future<void> addRental(Rental rental);

  /// A new rent from [from] on ([Perm.expensesRentals]).
  Future<void> changeRent(
    String rentalId, {
    required Day from,
    required double rent,
  });

  /// [end] is the day it went back ([Perm.expensesRentals]). Only once.
  Future<void> endRental(String rentalId, Day end);
  Future<void> addRentalNote(String rentalId, String text);

  /// Deletes a wrong rental. Director access only, and refused while it has
  /// payments.
  Future<void> deleteRental(String rentalId);

  // ---- Supervisors' money --------------------------------------------------------

  /// Money entries: every supervisor's, or a supervisor's own.
  Stream<List<MoneyEntry>> watchMoney();

  /// Every expense a supervisor paid, whichever team it was for: everyone's,
  /// or a supervisor's own.
  Stream<List<Expense>> watchPaidBySupervisors();

  /// Records money given, returned or an opening balance (negative when it
  /// is to be paid to them; once each) ([Perm.expensesMoney]).
  Future<void> addMoney({
    required String supervisorPhone,
    required String supervisorName,
    required MoneyKind kind,
    required Day date,
    required double amount,
    String note = '',
  });
  Future<void> addMoneyNote(String entryId, String text);

  /// Director access only.
  Future<void> deleteMoney(String entryId);
}
