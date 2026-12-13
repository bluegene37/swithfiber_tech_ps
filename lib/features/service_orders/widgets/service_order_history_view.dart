/*
// Gene - Nov, 28, 2026: On-demand Completed / History view for Service Orders subscribing to PowerSync v13 assigned_service_orders_history (15m TTL) with paginated LIMIT 50 OFFSET ? queries.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:powersync/powersync.dart' show SyncStreamSubscription;
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/sync/powersync_service.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../jobs/signals/jobs_signals.dart';
import '../../lcp_nap/signals/lcp_nap_signals.dart';
import '../models/service_order_model.dart';
import '../signals/service_orders_signals.dart';
import '../widgets/service_order_card.dart';

class ServiceOrderHistoryView extends StatefulWidget {
  final ServiceOrdersSignals signals;
  final LcpNapSignals? lcpNapSignals;
  final JobsSignals? jobsSignals;

  const ServiceOrderHistoryView({
    super.key,
    required this.signals,
    this.lcpNapSignals,
    this.jobsSignals,
  });

  @override
  State<ServiceOrderHistoryView> createState() =>
      _ServiceOrderHistoryViewState();
}

class _ServiceOrderHistoryViewState extends State<ServiceOrderHistoryView> {
  static const int _pageSize = 50;

  final ScrollController _scrollController = ScrollController();
  SyncStreamSubscription? _historySub;
  VoidCallback? _disposeOrdersWatcher;
  bool _isSyncingHistory = false;
  bool _loadingMore = false;
  bool _hasMoreSqlPages = false;
  int _loadedPages = 1;
  List<ServiceOrderDto> _pagedSqlOrders = const [];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _disposeOrdersWatcher = effect(() {
      widget.signals.allOrders.value;
      widget.signals.technicianEmail.value;
      unawaited(_reloadFirstPage());
    });
    _subscribeHistory();
    unawaited(_reloadFirstPage());
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _loadingMore) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 200) {
      unawaited(_loadNextPage());
    }
  }

  Future<void> _reloadFirstPage() async {
    if (widget.signals.dao == null) return;
    try {
      final rows = await widget.signals.getHistoryOrdersPage(
        limit: _pageSize,
        offset: 0,
      );
      if (!mounted) return;
      setState(() {
        _loadedPages = 1;
        _pagedSqlOrders = rows;
        _hasMoreSqlPages = rows.length == _pageSize;
      });
    } catch (_) {}
  }

  Future<void> _loadNextPage() async {
    if (_loadingMore) return;
    if (widget.signals.dao != null && _pagedSqlOrders.isNotEmpty) {
      if (!_hasMoreSqlPages) return;
      setState(() => _loadingMore = true);
      try {
        final next = await widget.signals.getHistoryOrdersPage(
          limit: _pageSize,
          offset: _pagedSqlOrders.length,
        );
        if (!mounted) return;
        setState(() {
          _pagedSqlOrders = [..._pagedSqlOrders, ...next];
          _hasMoreSqlPages = next.length == _pageSize;
        });
      } finally {
        if (mounted) setState(() => _loadingMore = false);
      }
      return;
    }

    final totalInMemory = widget.signals.completedOrders.value.length;
    if (_loadedPages * _pageSize < totalInMemory) {
      setState(() => _loadedPages += 1);
    }
  }

  Future<void> _subscribeHistory() async {
    if (!PowerSyncService.instance.isInitialized ||
        !PowerSyncService.instance.isReplicatedMode) {
      return;
    }
    if (mounted) setState(() => _isSyncingHistory = true);
    try {
      final sub = await PowerSyncService.instance.subscribeHistoryStream(
        'assigned_service_orders_history',
        ttl: const Duration(minutes: 15),
      );
      if (!mounted) {
        sub?.unsubscribe();
        return;
      }
      _historySub = sub;
      await sub?.waitForFirstSync();
      await _reloadFirstPage();
    } catch (_) {
      // Offline or transient sync failure: show locally cached completed tickets.
    } finally {
      if (mounted) setState(() => _isSyncingHistory = false);
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _disposeOrdersWatcher?.call();
    _historySub?.unsubscribe();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (_isSyncingHistory) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: SignalBuilder(
            builder: (context) {
              final inMemoryOrders = widget.signals.completedOrders.value;
              final useSqlRows =
                  widget.signals.dao != null && _pagedSqlOrders.isNotEmpty;
              final orders = useSqlRows
                  ? _pagedSqlOrders
                  : inMemoryOrders.take(_loadedPages * _pageSize).toList();
              final hasMore = useSqlRows
                  ? _hasMoreSqlPages
                  : inMemoryOrders.length > orders.length;

              if (orders.isEmpty) {
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          CupertinoIcons.checkmark_seal,
                          size: 36,
                          color: AppTheme.secondaryInkOf(context),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No Completed Service Orders Yet',
                          style: context.text.titleSmall,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Completed, resolved, and closed repair tickets appear here.',
                          style: context.text.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              }
              return RefreshIndicator(
                onRefresh: () async {
                  await widget.signals.fetchRemote(
                    technicianEmail: widget.signals.technicianEmail.value,
                  );
                  await _reloadFirstPage();
                },
                color: AppTheme.serviceOrderAccent,
                child: ListView.separated(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: orders.length + (hasMore ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    if (index >= orders.length) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: OutlinedButton(
                            key: const ValueKey(
                                'service_order_history_load_more'),
                            onPressed: _loadingMore ? null : _loadNextPage,
                            child: Text(
                              _loadingMore ? 'Loading...' : 'Load more',
                            ),
                          ),
                        ),
                      );
                    }
                    return ServiceOrderCard(
                      order: orders[index],
                      signals: widget.signals,
                      lcpNapSignals: widget.lcpNapSignals,
                      jobsSignals: widget.jobsSignals,
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
*/
// Gene - Nov, 29, 2026: Upgraded ServiceOrderHistoryView to mirror JobHistoryView (search, summary counts, status/date/area filter pills, read-only ServiceOrderHistoryTile rows, and paginated SQLite history).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:powersync/powersync.dart' show SyncStreamSubscription;
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/sync/powersync_service.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_search_field.dart';
import '../../jobs/signals/jobs_signals.dart';
import '../../jobs/widgets/job_history_view.dart'
    show FilterButton, FilterOption, showFilterSheet;
import '../../lcp_nap/signals/lcp_nap_signals.dart';
import '../models/service_order_model.dart';
import '../screens/service_order_detail_screen.dart';
import '../signals/service_orders_signals.dart';
import 'service_order_history_tile.dart';

class ServiceOrderHistoryView extends StatefulWidget {
  final ServiceOrdersSignals signals;
  final LcpNapSignals? lcpNapSignals;
  final JobsSignals? jobsSignals;
  final void Function(ServiceOrderDto order)? onSelectOrder;

  const ServiceOrderHistoryView({
    super.key,
    required this.signals,
    this.lcpNapSignals,
    this.jobsSignals,
    this.onSelectOrder,
  });

  static String summaryText({
    required int total,
    required int done,
    required int failed,
    required int thisWeek,
  }) =>
      '$total finished · $done done · $failed failed · $thisWeek this week';

  @override
  State<ServiceOrderHistoryView> createState() =>
      _ServiceOrderHistoryViewState();
}

class _ServiceOrderHistoryViewState extends State<ServiceOrderHistoryView> {
  static const int _pageSize = 50;
  static final _short = DateFormat('MMM d');

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  SyncStreamSubscription? _historySub;
  VoidCallback? _disposeOrdersWatcher;
  bool _isSyncingHistory = false;
  bool _loadingMore = false;
  bool _hasMoreSqlPages = false;
  bool _hasLoadedSqlPage = false;
  int _loadedPages = 1;
  List<ServiceOrderDto> _pagedSqlOrders = const [];

  @override
  void initState() {
    super.initState();
    _searchController.text = widget.signals.historySearch.value;
    _scrollController.addListener(_onScroll);
    _disposeOrdersWatcher = effect(() {
      widget.signals.allOrders.value;
      widget.signals.technicianEmail.value;
      widget.signals.onlyAssignedToMe.value;
      widget.signals.historyStatus.value;
      widget.signals.historyRange.value;
      widget.signals.historyCity.value;
      widget.signals.historySearch.value;
      unawaited(_reloadFirstPage());
    });
    _subscribeHistory();
    unawaited(_reloadFirstPage());
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _loadingMore) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 200) {
      unawaited(_loadNextPage());
    }
  }

  String? _statusParam() => switch (widget.signals.historyStatus.value) {
        ServiceOrderHistoryStatusFilter.all => null,
        ServiceOrderHistoryStatusFilter.done => 'done',
        ServiceOrderHistoryStatusFilter.failed => 'failed',
      };

  Future<void> _reloadFirstPage() async {
    if (widget.signals.dao == null) return;
    if (widget.signals.historyRange.value != HistoryRange.all) {
      if (mounted && (_pagedSqlOrders.isNotEmpty || _hasLoadedSqlPage)) {
        setState(() {
          _loadedPages = 1;
          _pagedSqlOrders = const [];
          _hasMoreSqlPages = false;
          _hasLoadedSqlPage = false;
        });
      }
      return;
    }
    try {
      final rows = await widget.signals.getHistoryOrdersPage(
        limit: _pageSize,
        offset: 0,
        statusFilter: _statusParam(),
        city: widget.signals.historyCity.value,
        search: widget.signals.historySearch.value,
      );
      if (!mounted) return;
      setState(() {
        _loadedPages = 1;
        _pagedSqlOrders = rows;
        _hasMoreSqlPages = rows.length == _pageSize;
        _hasLoadedSqlPage = true;
      });
    } catch (_) {}
  }

  Future<void> _loadNextPage() async {
    if (_loadingMore) return;
    final useSqlRows = widget.signals.dao != null &&
        widget.signals.historyRange.value == HistoryRange.all &&
        _hasLoadedSqlPage;
    if (useSqlRows) {
      if (!_hasMoreSqlPages) return;
      setState(() => _loadingMore = true);
      try {
        final next = await widget.signals.getHistoryOrdersPage(
          limit: _pageSize,
          offset: _pagedSqlOrders.length,
          statusFilter: _statusParam(),
          city: widget.signals.historyCity.value,
          search: widget.signals.historySearch.value,
        );
        if (!mounted) return;
        setState(() {
          _pagedSqlOrders = [..._pagedSqlOrders, ...next];
          _hasMoreSqlPages = next.length == _pageSize;
        });
      } finally {
        if (mounted) setState(() => _loadingMore = false);
      }
      return;
    }

    final totalInMemory = widget.signals.historyOrders.value.length;
    if (_loadedPages * _pageSize < totalInMemory) {
      setState(() => _loadedPages += 1);
    }
  }

  Future<void> _subscribeHistory() async {
    if (!PowerSyncService.instance.isInitialized ||
        !PowerSyncService.instance.isReplicatedMode) {
      return;
    }
    if (mounted) setState(() => _isSyncingHistory = true);
    try {
      final sub = await PowerSyncService.instance.subscribeHistoryStream(
        'assigned_service_orders_history',
        ttl: const Duration(minutes: 15),
      );
      if (!mounted) {
        sub?.unsubscribe();
        return;
      }
      _historySub = sub;
      await sub?.waitForFirstSync();
      await _reloadFirstPage();
    } catch (_) {
      // Offline or transient sync failure: show locally cached finished tickets.
    } finally {
      if (mounted) setState(() => _isSyncingHistory = false);
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _disposeOrdersWatcher?.call();
    _historySub?.unsubscribe();
    _searchController.dispose();
    super.dispose();
  }

  void _openDetails(ServiceOrderDto order) {
    if (widget.onSelectOrder != null) {
      widget.onSelectOrder!(order);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ServiceOrderDetailScreen(
          orderId: order.id,
          signals: widget.signals,
          lcpNapSignals: widget.lcpNapSignals,
          jobsSignals: widget.jobsSignals,
          teamsSignals: widget.signals.teamsSignals,
          readOnly: true,
          initialOrder: order,
        ),
      ),
    );
  }

  Future<void> _pickStatus() async {
    final signals = widget.signals;
    final picked = await showFilterSheet<ServiceOrderHistoryStatusFilter>(
      context,
      title: 'Status',
      options: [
        for (final f in ServiceOrderHistoryStatusFilter.values)
          FilterOption(
            f,
            f == ServiceOrderHistoryStatusFilter.all ? 'All statuses' : f.label,
          ),
      ],
      selected: signals.historyStatus.value,
    );
    if (picked != null) signals.setHistoryStatus(picked);
  }

  Future<void> _pickRange() async {
    final signals = widget.signals;
    final start = signals.historyRangeStart.value;
    final end = signals.historyRangeEnd.value;
    final picked = await showFilterSheet<HistoryRange>(
      context,
      title: 'Date',
      options: [
        for (final r in HistoryRange.values)
          FilterOption(
            r,
            r == HistoryRange.custom && start != null && end != null
                ? '${_short.format(start)} – ${_short.format(end)}'
                : r.label,
            hint:
                r == HistoryRange.custom ? 'Choose a start and end day' : null,
          ),
      ],
      selected: signals.historyRange.value,
    );
    if (picked == null) return;
    if (picked == HistoryRange.custom) {
      await _pickCustomRange();
    } else {
      signals.setHistoryRange(picked);
    }
  }

  Future<void> _pickCustomRange() async {
    final signals = widget.signals;
    final now = signals.clock();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: signals.historyRangeStart.value != null &&
              signals.historyRangeEnd.value != null
          ? DateTimeRange(
              start: signals.historyRangeStart.value!,
              end: signals.historyRangeEnd.value!,
            )
          : null,
      helpText: 'Show service orders finished between',
    );
    if (picked == null) return;
    signals.setHistoryRange(
      HistoryRange.custom,
      start: picked.start,
      end: picked.end,
    );
  }

  Future<void> _pickCity(List<String> cities) async {
    final signals = widget.signals;
    final picked = await showFilterSheet<String>(
      context,
      title: 'Area',
      options: [
        const FilterOption('', 'All areas'),
        for (final c in cities) FilterOption(c, c),
      ],
      selected: signals.historyCity.value ?? '',
    );
    if (picked != null) signals.setHistoryCity(picked.isEmpty ? null : picked);
  }

  void _clearFilters() {
    _searchController.clear();
    widget.signals.clearHistoryFilters();
    setState(() {});
  }

  /*
  @override
  Widget build(BuildContext context) {
    final signals = widget.signals;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSearchField(
                key: const ValueKey('service_order_history_search_field'),
                controller: _searchController,
                hintText: 'Search account #, subscriber, concern, address',
                onChanged: (v) {
                  signals.setHistorySearch(v);
                  setState(() {});
                },
              ),
              const SizedBox(height: 10),
              _ServiceHistorySummaryLine(signals: signals),
              const SizedBox(height: 8),
              _ServiceHistoryFilterRow(
                signals: signals,
                onStatus: _pickStatus,
                onRange: _pickRange,
                onCity: _pickCity,
                onReset: _clearFilters,
              ),
              if (_isSyncingHistory) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(minHeight: 2),
              ],
            ],
          ),
        ),
        Expanded(
          child: SignalBuilder(
            builder: (context) {
              final inMemoryOrders = signals.historyOrders.value;
              final useSqlRows = signals.dao != null &&
                  signals.historyRange.value == HistoryRange.all &&
                  _hasLoadedSqlPage;
              final orders = useSqlRows
                  ? _pagedSqlOrders
                  : inMemoryOrders.take(_loadedPages * _pageSize).toList();
              final hasMore = useSqlRows
                  ? _hasMoreSqlPages
                  : inMemoryOrders.length > orders.length;

              if (orders.isEmpty) {
                final hasAnyHistory = signals.historyTotalCount.value > 0 ||
                    signals.historyStatus.value !=
                        ServiceOrderHistoryStatusFilter.all ||
                    signals.historyRange.value != HistoryRange.all ||
                    signals.historyCity.value != null ||
                    signals.historySearch.value.trim().isNotEmpty;
                return _ServiceHistoryEmptyState(
                  filtered: hasAnyHistory,
                  onRefresh: () async {
                    await signals.fetchRemote(
                      technicianEmail: signals.technicianEmail.value,
                    );
                    await _reloadFirstPage();
                  },
                  onClearFilters: _clearFilters,
                );
              }

              return RefreshIndicator(
                onRefresh: () async {
                  await signals.fetchRemote(
                    technicianEmail: signals.technicianEmail.value,
                  );
                  await _reloadFirstPage();
                },
                color: AppTheme.serviceOrderAccent,
                child: ListView.separated(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: orders.length + (hasMore ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    if (index >= orders.length) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: OutlinedButton(
                            key: const ValueKey(
                                'service_order_history_load_more'),
                            onPressed: _loadingMore ? null : _loadNextPage,
                            child: Text(
                              _loadingMore ? 'Loading...' : 'Load more',
                            ),
                          ),
                        ),
                      );
                    }
                    final order = orders[index];
                    return ServiceOrderHistoryTile(
                      order: order,
                      onTap: () => _openDetails(order),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
  */
  // Gene - Nov, 29, 2026: Use a scrollable CustomScrollView so search, summary, and filter pills never overflow vertically inside 200% text-scale viewports.
  @override
  Widget build(BuildContext context) {
    final signals = widget.signals;

    return SignalBuilder(
      builder: (context) {
        final inMemoryOrders = signals.historyOrders.value;
        final useSqlRows = signals.dao != null &&
            signals.historyRange.value == HistoryRange.all &&
            _hasLoadedSqlPage;
        final orders = useSqlRows
            ? _pagedSqlOrders
            : inMemoryOrders.take(_loadedPages * _pageSize).toList();
        final hasMore = useSqlRows
            ? _hasMoreSqlPages
            : inMemoryOrders.length > orders.length;
        final hasAnyHistory = signals.historyTotalCount.value > 0 ||
            signals.historyStatus.value !=
                ServiceOrderHistoryStatusFilter.all ||
            signals.historyRange.value != HistoryRange.all ||
            signals.historyCity.value != null ||
            signals.historySearch.value.trim().isNotEmpty;

        Future<void> handleRefresh() async {
          await signals.fetchRemote(
            technicianEmail: signals.technicianEmail.value,
          );
          await _reloadFirstPage();
        }

        return RefreshIndicator(
          onRefresh: handleRefresh,
          color: AppTheme.serviceOrderAccent,
          child: CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppSearchField(
                        key: const ValueKey(
                            'service_order_history_search_field'),
                        controller: _searchController,
                        hintText:
                            'Search account #, subscriber, concern, address',
                        onChanged: (v) {
                          signals.setHistorySearch(v);
                          setState(() {});
                        },
                      ),
                      const SizedBox(height: 10),
                      _ServiceHistorySummaryLine(signals: signals),
                      const SizedBox(height: 8),
                      _ServiceHistoryFilterRow(
                        signals: signals,
                        onStatus: _pickStatus,
                        onRange: _pickRange,
                        onCity: _pickCity,
                        onReset: _clearFilters,
                      ),
                      if (_isSyncingHistory) ...[
                        const SizedBox(height: 8),
                        const LinearProgressIndicator(minHeight: 2),
                      ],
                    ],
                  ),
                ),
              ),
              if (orders.isEmpty)
                SliverToBoxAdapter(
                  child: _ServiceHistoryEmptyState(
                    filtered: hasAnyHistory,
                    onRefresh: handleRefresh,
                    onClearFilters: _clearFilters,
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  sliver: SliverList.separated(
                    itemCount: orders.length + (hasMore ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      if (index >= orders.length) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: OutlinedButton(
                              key: const ValueKey(
                                  'service_order_history_load_more'),
                              onPressed: _loadingMore ? null : _loadNextPage,
                              child: Text(
                                _loadingMore ? 'Loading...' : 'Load more',
                              ),
                            ),
                          ),
                        );
                      }
                      final order = orders[index];
                      return ServiceOrderHistoryTile(
                        order: order,
                        assignmentSummary: signals.resolveAssignment(order),
                        onTap: () => _openDetails(order),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ServiceHistorySummaryLine extends StatelessWidget {
  final ServiceOrdersSignals signals;

  const _ServiceHistorySummaryLine({required this.signals});

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final total = signals.historyTotalCount.value;
        final done = signals.historyDoneCount.value;
        final failed = signals.historyFailedCount.value;
        final week = signals.historyThisWeekCount.value;

        final mono =
            context.text.bodyLarge!.copyWith(fontWeight: FontWeight.w500);
        final unit = context.text.bodyMedium!
            .copyWith(color: AppTheme.secondaryInkOf(context));
        TextSpan pair(int n, String u) => TextSpan(children: [
              TextSpan(text: '$n', style: mono),
              TextSpan(text: ' $u', style: unit),
            ]);
        final dot = TextSpan(text: '  ·  ', style: unit);

        return Semantics(
          label: ServiceOrderHistoryView.summaryText(
            total: total,
            done: done,
            failed: failed,
            thisWeek: week,
          ),
          excludeSemantics: true,
          child: Text.rich(
            TextSpan(children: [
              pair(total, 'finished'),
              dot,
              pair(done, 'done'),
              dot,
              pair(failed, 'failed'),
              dot,
              pair(week, 'this week'),
            ]),
          ),
        );
      },
    );
  }
}

class _ServiceHistoryFilterRow extends StatelessWidget {
  final ServiceOrdersSignals signals;
  final VoidCallback onStatus;
  final VoidCallback onRange;
  final void Function(List<String> cities) onCity;
  final VoidCallback onReset;

  const _ServiceHistoryFilterRow({
    required this.signals,
    required this.onStatus,
    required this.onRange,
    required this.onCity,
    required this.onReset,
  });

  static final _short = DateFormat('MMM d');

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final status = signals.historyStatus.value;
        final range = signals.historyRange.value;
        final start = signals.historyRangeStart.value;
        final end = signals.historyRangeEnd.value;
        final city = signals.historyCity.value;
        final cities = signals.historyCities.value;

        final rangeLabel =
            range == HistoryRange.custom && start != null && end != null
                ? '${_short.format(start)} – ${_short.format(end)}'
                : range.label;
        final anyActive = status != ServiceOrderHistoryStatusFilter.all ||
            range != HistoryRange.all ||
            city != null;

        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterButton(
              label: status == ServiceOrderHistoryStatusFilter.all
                  ? 'All statuses'
                  : status.label,
              active: status != ServiceOrderHistoryStatusFilter.all,
              onTap: onStatus,
            ),
            FilterButton(
              label: rangeLabel,
              active: range != HistoryRange.all,
              onTap: onRange,
            ),
            if (cities.isNotEmpty)
              FilterButton(
                label: city ?? 'All areas',
                active: city != null,
                onTap: () => onCity(cities),
              ),
            if (anyActive)
              TextButton(
                onPressed: onReset,
                child: const Text('Reset'),
              ),
          ],
        );
      },
    );
  }
}

class _ServiceHistoryEmptyState extends StatelessWidget {
  final bool filtered;
  final VoidCallback onRefresh;
  final VoidCallback onClearFilters;

  const _ServiceHistoryEmptyState({
    required this.filtered,
    required this.onRefresh,
    required this.onClearFilters,
  });

  /*
  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                filtered ? Icons.filter_alt_off_rounded : Icons.history_rounded,
                size: 40,
                color: AppTheme.secondaryInkOf(context),
              ),
              const SizedBox(height: 16),
              Text(
                filtered ? 'Nothing matches' : 'No finished service orders yet',
                style: context.text.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                filtered
                    ? 'No finished service order matches the current status, '
                        'date, area or search.'
                    : 'Completed, resolved, and closed repair tickets appear '
                        'here as your record.',
                textAlign: TextAlign.center,
                style: context.text.bodySmall,
              ),
              const SizedBox(height: 20),
              if (filtered)
                OutlinedButton.icon(
                  onPressed: onClearFilters,
                  icon: const Icon(Icons.clear_all_rounded, size: 24),
                  label: const Text('Clear filters'),
                )
              else
                ElevatedButton.icon(
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh_rounded, size: 24),
                  label: const Text('Refresh from server'),
                ),
            ],
          ),
        ),
      ),
    );
  }
  */
  // Gene - Nov, 29, 2026: Empty state sits inside SliverToBoxAdapter of CustomScrollView, so avoid nested SingleChildScrollView.
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              filtered ? Icons.filter_alt_off_rounded : Icons.history_rounded,
              size: 40,
              color: AppTheme.secondaryInkOf(context),
            ),
            const SizedBox(height: 16),
            Text(
              filtered ? 'Nothing matches' : 'No finished service orders yet',
              style: context.text.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              filtered
                  ? 'No finished service order matches the current status, '
                      'date, area or search.'
                  : 'Completed, resolved, and closed repair tickets appear '
                      'here as your record.',
              textAlign: TextAlign.center,
              style: context.text.bodySmall,
            ),
            const SizedBox(height: 20),
            if (filtered)
              OutlinedButton.icon(
                onPressed: onClearFilters,
                icon: const Icon(Icons.clear_all_rounded, size: 24),
                label: const Text('Clear filters'),
              )
            else
              ElevatedButton.icon(
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh_rounded, size: 24),
                label: const Text('Refresh from server'),
              ),
          ],
        ),
      ),
    );
  }
}
