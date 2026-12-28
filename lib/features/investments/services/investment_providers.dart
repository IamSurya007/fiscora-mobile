import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/repositories/i_investment_repository.dart';
import '../models/investment_model.dart';

/// Real-time stream of all investments, sorted by maturity date.
final investmentsStreamProvider = StreamProvider<List<Investment>>((ref) {
  return ref.watch(investmentRepositoryProvider).watchInvestments();
});

/// [opened] as it is now: a form may have been open while a change arrived.
Investment liveInvestment(WidgetRef ref, Investment opened) =>
    (ref.read(investmentsStreamProvider).valueOrNull ?? const <Investment>[]).where((i) => i.id == opened.id).firstOrNull ??
    opened;

/// Mutates investments via [IInvestmentRepository]. Each method returns whether it
/// was saved, so a form can stay open and say so when it wasn't.
class InvestmentNotifier extends StateNotifier<AsyncValue<void>> {
  InvestmentNotifier(this._repo) : super(const AsyncValue.data(null));

  final IInvestmentRepository _repo;

  Future<bool> addInvestment(Investment investment) async {
    try {
      await _repo.addInvestment(investment);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> updateInvestment(Investment investment) async {
    try {
      await _repo.updateInvestment(investment);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> deleteInvestment(String id) async {
    try {
      await _repo.deleteInvestment(id);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }
}

final investmentNotifierProvider =
    StateNotifierProvider<InvestmentNotifier, AsyncValue<void>>((ref) {
  return InvestmentNotifier(ref.watch(investmentRepositoryProvider));
});
