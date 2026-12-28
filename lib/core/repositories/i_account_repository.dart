import '../../features/accounts/models/account_model.dart';

/// Contract for all account data operations.
abstract interface class IAccountRepository {
  /// Stream of active accounts (non-archived).
  Stream<List<Account>> watchAccounts();

  /// Get all accounts once.
  Future<List<Account>> getAccounts();

  /// Get account by ID.
  Future<Account?> getAccount(String id);

  /// Add a new account.
  Future<void> addAccount(Account account);

  /// Update account details. The balance in [account] is ignored; pass
  /// [balance] to set it in the same change.
  Future<void> updateAccount(Account account, {double? balance});

  /// Set explicit manual current balance override on an account.
  Future<void> updateAccountBalance(String id, double newBalance);

  /// Adjust account balance atomically by adding/subtracting delta.
  Future<void> adjustAccountBalance(String id, double delta);

  /// Corrects an account after a transaction captured from an SMS or an app
  /// notification was saved on it. [amount] is what left the account at [at]
  /// (negative = came in, 0 = nothing new); [reportedBalance] is the balance
  /// the bank stated in the same message.
  ///
  /// Old messages must not move a balance that already includes them, and the
  /// bank's own figure beats anything added up here.
  Future<void> settleImported(
    String accountId, {
    required DateTime at,
    required double amount,
    double? reportedBalance,
  });

  /// Soft delete or archive account.
  Future<void> deleteAccount(String id);

  /// True if an account with [id] existed and the user deleted it.
  Future<bool> isRemoved(String id);

  /// Seed default accounts if none exist.
  Future<void> seedDefaultAccountsIfNeeded();
}
