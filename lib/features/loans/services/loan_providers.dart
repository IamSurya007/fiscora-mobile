import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/repositories/i_loan_repository.dart';
import '../models/loan_model.dart';

/// Real-time stream of all loans, newest first.
final loansStreamProvider = StreamProvider<List<Loan>>((ref) {
  return ref.watch(loanRepositoryProvider).watchLoans();
});

/// Loans split into taken (you owe) and given (they owe you).
final loansGivenTakenProvider =
    Provider<({List<Loan> taken, List<Loan> given})>((ref) {
  final loans = ref.watch(loansStreamProvider).valueOrNull ?? [];
  return (
    taken: loans.where((l) => l.type == 'taken').toList(),
    given: loans.where((l) => l.type == 'given').toList(),
  );
});

/// Mutates loans via [ILoanRepository]. Each method returns whether it
/// was saved, so a form can stay open and say so when it wasn't.
class LoanNotifier extends StateNotifier<AsyncValue<void>> {
  LoanNotifier(this._repo) : super(const AsyncValue.data(null));

  final ILoanRepository _repo;

  Future<bool> addLoan(Loan loan) async {
    try {
      await _repo.addLoan(loan);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> updateLoan(Loan loan) async {
    try {
      await _repo.updateLoan(loan);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> updateStatus(String id, String status) async {
    try {
      await _repo.updateLoanStatus(id, status);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> deleteLoan(String id) async {
    try {
      await _repo.deleteLoan(id);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }
}

final loanNotifierProvider =
    StateNotifierProvider<LoanNotifier, AsyncValue<void>>((ref) {
  return LoanNotifier(ref.watch(loanRepositoryProvider));
});
