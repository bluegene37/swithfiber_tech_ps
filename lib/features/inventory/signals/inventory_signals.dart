import 'dart:async';

import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/database/app_database.dart';
import '../../auth/signals/auth_signals.dart';
import '../../teams/signals/teams_signals.dart';
import '../models/inventory_models.dart';
import '../repositories/inventory_repository.dart';

class InventorySignals {
  InventorySignals._internal([
    this._authSignalsOverride,
    this._teamsSignalsOverride,
  ]);

  factory InventorySignals.create({
    AppDatabase? database,
    AuthSignals? authSignals,
    TeamsSignals? teamsSignals,
  }) {
    final s = InventorySignals._internal(authSignals, teamsSignals);
    if (database != null) {
      s.attachDatabase(database);
    }
    return s;
  }

  static final InventorySignals instance = InventorySignals._internal();

  final AuthSignals? _authSignalsOverride;
  final TeamsSignals? _teamsSignalsOverride;

  AppDatabase? _database;
  InventoryRepository? _repository;
  final List<StreamSubscription<dynamic>> _subs = [];
  // Gene - Dec, 19, 2026: react to sign-in/team changes so inventory stays scoped to the current account
  void Function()? _disposeAuthEffect;
  String? _lastScopeKey;
  bool _disposed = false;

  final categories = signal<List<InvCategoryDto>>(const []);
  final allItems = signal<List<InvItemDto>>(const []);
  final teamStock = signal<List<TeamStockBalanceDto>>(const []);
  final serializedUnits = signal<List<TeamSerializedUnitDto>>(const []);
  final borrowedLogs = signal<List<TeamBorrowedLogDto>>(const []);
  final transferForms = signal<List<TeamTransferFormDto>>(const []);

  AuthSignals get _auth => _authSignalsOverride ?? AuthSignals.instance;

  InventoryRepository? get repository => _repository;
  bool get isAttached => _repository != null;

  late final ReadonlySignal<Map<int, double>> stockByItemId = computed(() {
    final map = <int, double>{};
    for (final b in teamStock.value) {
      map[b.itemId] = (map[b.itemId] ?? 0.0) + b.qtyOnHandBase;
    }
    return map;
  });

  late final ReadonlySignal<int> lowOrNegativeCount = computed(() {
    var count = 0;
    for (final b in teamStock.value) {
      if (b.isNegative || b.isLowStock) count++;
    }
    return count;
  });

  late final ReadonlySignal<int> issuedModemCount = computed(() {
    var count = 0;
    for (final u in serializedUnits.value) {
      if (u.isIssuedToTeam) count++;
    }
    return count;
  });

  late final ReadonlySignal<int> activeBorrowedCount =
      computed(() => borrowedLogs.value.length);

  late final ReadonlySignal<int> pendingTransferCount = computed(
      () => transferForms.value.where((t) => t.isPendingReceipt).length);

  void attachDatabase(AppDatabase? database) {
    if (_disposed || identical(_database, database)) return;
    _disposeAuthEffect?.call();
    _disposeAuthEffect = null;
    _lastScopeKey = null;
    _cancelSubscriptions();
    _database = database;
    if (database == null) {
      _repository = null;
      _clearScopedData();
      return;
    }

    final repo = database.inventoryRepository;
    _repository = repo;

    /*
    final teamIds = _resolveCurrentTeamIds();
    final userId = _auth.currentUser.value?.effectiveNumericUserId;
    _subscribeAll(repo, database, teamIds: teamIds, userId: userId);
    */
    // Gene - Dec, 19, 2026: avoid querying team stock unfiltered before login and re-subscribe when user or teams change
    _disposeAuthEffect = effect(() {
      if (_disposed || !identical(_database, database)) return;
      final user = _auth.currentUser.value;
      if (user == null) {
        if (_lastScopeKey != 'signed_out') {
          _lastScopeKey = 'signed_out';
          _cancelSubscriptions();
          _clearScopedData();
        }
        return;
      }
      final teamIds = _resolveCurrentTeamIds();
      final sortedIds = (teamIds.toList()..sort()).join(',');
      final userId = user.effectiveNumericUserId;
      final nextKey = 'u:$userId|t:$sortedIds';
      if (nextKey == _lastScopeKey) return;
      _lastScopeKey = nextKey;
      _subscribeAll(repo, database, teamIds: teamIds, userId: userId);
    });
  }

  // Gene - Dec, 19, 2026: clear cached van stock and drop active streams on logout or account switch
  void resetForAccountChange() {
    _cancelSubscriptions();
    _lastScopeKey = null;
    _clearScopedData();
  }

  void _clearScopedData() {
    if (_disposed) return;
    teamStock.value = const [];
    serializedUnits.value = const [];
    borrowedLogs.value = const [];
    transferForms.value = const [];
  }

  Future<void> refresh() async {
    final repo = _repository;
    final db = _database;
    if (repo == null || db == null) return;
    if (_auth.currentUser.value == null) {
      resetForAccountChange();
      return;
    }
    final teamIds = await resolveTeamIds();
    final userId = _auth.currentUser.value?.effectiveNumericUserId;
    try {
      final results = await Future.wait([
        repo.getCategories(),
        repo.getAllActiveItems(),
        repo.getTeamStockBalances(teamIds: teamIds),
        repo.getTeamSerializedUnits(teamIds: teamIds),
        repo.getTeamBorrowedLogs(teamIds: teamIds, userId: userId),
        repo.getTeamTransferForms(teamIds: teamIds),
      ]);
      if (_disposed) return;
      categories.value = results[0] as List<InvCategoryDto>;
      allItems.value = results[1] as List<InvItemDto>;
      teamStock.value = results[2] as List<TeamStockBalanceDto>;
      serializedUnits.value = results[3] as List<TeamSerializedUnitDto>;
      borrowedLogs.value = results[4] as List<TeamBorrowedLogDto>;
      transferForms.value = results[5] as List<TeamTransferFormDto>;
      _subscribeAll(repo, db, teamIds: teamIds, userId: userId);
    } catch (_) {}
  }

  void _subscribeAll(
    InventoryRepository repo,
    AppDatabase db, {
    required Set<int> teamIds,
    required int? userId,
  }) {
    if (_disposed) return;
    _cancelSubscriptions();
    _subs.add(
      repo.watchTeamStock(teamIds: teamIds).listen(
        (rows) {
          if (!_disposed) teamStock.value = rows;
        },
        onError: (_) {},
      ),
    );
    _subs.add(
      repo.watchTeamSerializedUnits(teamIds: teamIds).listen(
        (rows) {
          if (!_disposed) serializedUnits.value = rows;
        },
        onError: (_) {},
      ),
    );
    _subs.add(
      repo.watchTeamBorrowedLogs(teamIds: teamIds, userId: userId).listen(
        (rows) {
          if (!_disposed) borrowedLogs.value = rows;
        },
        onError: (_) {},
      ),
    );
    _subs.add(
      repo.watchTeamTransferForms(teamIds: teamIds).listen(
        (rows) {
          if (!_disposed) transferForms.value = rows;
        },
        onError: (_) {},
      ),
    );
    _subs.add(
      db
          .watch(
        'SELECT i.*, c.name AS category_name '
        'FROM inv_items i '
        'LEFT JOIN inv_categories c ON c.id = CAST(i.category_id AS TEXT) '
        'WHERE COALESCE(i.is_active, 1) = 1 '
        'ORDER BY LOWER(COALESCE(NULLIF(TRIM(i.display_name), \'\'), i.item_name)) ASC',
      )
          .listen(
        (rows) {
          if (!_disposed) {
            allItems.value = [for (final r in rows) InvItemDto.fromRow(r)];
          }
        },
        onError: (_) {},
      ),
    );
    _subs.add(
      db
          .watch(
        'SELECT * FROM inv_categories '
        'WHERE COALESCE(is_active, 1) = 1 '
        'ORDER BY sort_order ASC, LOWER(name) ASC',
      )
          .listen(
        (rows) {
          if (!_disposed) {
            categories.value = [
              for (final r in rows) InvCategoryDto.fromRow(r),
            ];
          }
        },
        onError: (_) {},
      ),
    );
  }

  Set<int> _resolveCurrentTeamIds() {
    if (_teamsSignalsOverride != null) {
      return _teamsSignalsOverride.myTeamIds.value;
    }
    final user = _auth.currentUser.value;
    if (user == null) return const {};
    return {
      for (final t in user.teams)
        if (t.id > 0) t.id
    };
  }

  Future<Set<int>> resolveTeamIds() async {
    final quick = _resolveCurrentTeamIds();
    if (quick.isNotEmpty) return quick;
    final db = _database;
    final user = _auth.currentUser.value;
    if (db == null || user == null) return const {};
    try {
      final profiles = await db.teamsDao.getUserTeamsWithMembers(
        numericUserId: user.effectiveNumericUserId,
        email: user.email,
      );
      return {
        for (final p in profiles)
          if (p.id > 0) p.id
      };
    } catch (_) {
      return const {};
    }
  }

  void _cancelSubscriptions() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
  }

  void dispose() {
    _disposed = true;
    _disposeAuthEffect?.call();
    _disposeAuthEffect = null;
    _cancelSubscriptions();
  }
}
