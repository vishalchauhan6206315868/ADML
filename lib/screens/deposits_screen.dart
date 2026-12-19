import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../utils/safe.dart';

class DepositsScreen extends StatefulWidget {
  const DepositsScreen({super.key});
  @override
  State<DepositsScreen> createState() => _DepositsScreenState();
}

class _DepositsScreenState extends State<DepositsScreen> {
  final _searchCtrl = TextEditingController();
  final _debounce = Debouncer();

  String _selectedStatus = 'all';
  int _page = 1;
  final int _limit = 15;
  int _totalPages = 1;
  int _totalCount = 0;

  bool _loading = false;
  String? _error;
  List<dynamic> _deposits = [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _debounce.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  int _req = 0;
  Future<void> _fetch() async {
    final r = ++_req;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService.getDeposits(
        page: _page,
        limit: _limit,
        status: _selectedStatus == 'all' ? null : _selectedStatus,
        search: _searchCtrl.text.trim().isEmpty ? null : _searchCtrl.text.trim(),
      );
      if (!mounted || r != _req) return;
      final data = (res is Map && res['data'] is Map) ? res['data'] as Map : {};
      final list = (data['deposits'] is List) ? data['deposits'] as List : [];
      final pg = (data['pagination'] is Map) ? data['pagination'] as Map : {};
      setState(() {
        _deposits = list;
        _page = pg['page'] is num ? (pg['page'] as num).toInt() : _page;
        _totalPages = pg['totalPages'] is num ? math.max(1, (pg['totalPages'] as num).toInt()) : 1;
        _totalCount = pg['total'] is num ? (pg['total'] as num).toInt() : list.length;
      });
    } catch (e) {
      if (mounted && r == _req) {
        final err = '$e'.replaceAll('Exception:', '').trim();
        setState(() => _error = err);
      }
    } finally {
      if (mounted && r == _req) setState(() => _loading = false);
    }
  }

  void _search(String _) {
    _debounce.run(() {
      setState(() => _page = 1);
      _fetch();
    });
  }

  Widget _statusFilter() {
    return DropdownButton<String>(
      value: _selectedStatus,
      items: const [
        DropdownMenuItem(value: 'all', child: Text('All Statuses')),
        DropdownMenuItem(value: 'success', child: Text('✅ Success')),
        DropdownMenuItem(value: 'pending', child: Text('⏳ Pending')),
        DropdownMenuItem(value: 'failed', child: Text('❌ Failed')),
      ],
      onChanged: (v) {
        if (v != null) {
          setState(() {
            _selectedStatus = v;
            _page = 1;
          });
          _fetch();
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Header KPI row
          _buildKpiRow(),
          const SizedBox(height: 20),

          // Filter Card
          card(
            'Deposits Management ($_totalCount Total)',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                spacing: 14,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: _search,
                      decoration: const InputDecoration(
                        labelText: 'Search by Player / UTR',
                        prefixIcon: Icon(Icons.search, size: 20),
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                  ),
                  _statusFilter(),
                  FilledButton.icon(
                    onPressed: () {
                      setState(() => _page = 1);
                      _fetch();
                    },
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ]),
          ),
          const SizedBox(height: 16),

          // Table card
          card(
            'Deposit Records',
            _loading
                ? const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()))
                : _error != null
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
                        child: Center(
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.error_outline, color: kRed, size: 40),
                            const SizedBox(height: 10),
                            Text(
                              _error!.toLowerCase().contains('route not found')
                                  ? 'Deposit endpoint is initializing on the backend server.'
                                  : 'Error: $_error',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: kRed, fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: _fetch,
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('Retry'),
                            ),
                          ]),
                        ),
                      )
                    : _deposits.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.receipt_long_outlined, size: 48, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No Deposit Records Found',
                                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.black87)),
                                  const SizedBox(height: 6),
                                  Text(
                                    _selectedStatus != 'all' || _searchCtrl.text.isNotEmpty
                                        ? 'Try clearing the search or status filter'
                                        : 'Player deposit requests and UPI transactions will appear here',
                                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: _fetch,
                                    icon: const Icon(Icons.refresh, size: 16),
                                    label: const Text('Refresh'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : _buildTable(),
          ),
        ]),
      ),
    );
  }

  String _getUtr(dynamic d) {
    if (d is! Map) return '-';
    final utr = asStr(d['utrRef']);
    if (utr.isNotEmpty && utr != '-') return utr;
    final desc = asStr(d['description']);
    final m = RegExp(r'UTR[:\s]+([A-Za-z0-9]+)', caseSensitive: false).firstMatch(desc);
    if (m != null) return m.group(1)!;
    final ref = asStr(d['referenceId']);
    if (ref.isNotEmpty && !ref.startsWith('deposit:')) return ref;
    return '-';
  }

  String _getOrderId(dynamic d) {
    if (d is! Map) return '-';
    final ord = asStr(d['orderId']);
    if (ord.isNotEmpty && ord != '-') return ord;
    final ref = asStr(d['referenceId']);
    if (ref.isNotEmpty) return ref;
    return asStr(d['id'], '-');
  }

  String _getStatus(dynamic d) {
    if (d is! Map) return 'success';
    final s = asStr(d['status']).toLowerCase();
    if (s.isEmpty || s == 'unknown' || s == 'null') return 'success';
    return s;
  }

  Widget _buildKpiRow() {
    int total = 0, success = 0, pending = 0, failed = 0;
    for (final d in _deposits) {
      final m = d is Map ? d : {};
      final st = _getStatus(m);
      final amt = asNum(m['amount']).toInt();
      total += amt;
      if (st == 'success' || st == 'completed' || st == 'approved') {
        success++;
      } else if (st == 'pending' || st == 'processing') {
        pending++;
      } else if (st == 'failed' || st == 'rejected') {
        failed++;
      }
    }
    final cards = [
      _kpi('Total Amount (Page)', formatCurrency(total), Icons.account_balance_wallet, kBlue),
      _kpi('Success', '$success', Icons.check_circle_outline, kGreen),
      _kpi('Pending', '$pending', Icons.hourglass_empty, kOrange),
      _kpi('Failed', '$failed', Icons.cancel_outlined, kRed),
    ];
    return LayoutBuilder(builder: (ctx, c) {
      if (c.maxWidth < 700) {
        return Column(
            children: cards.expand((w) => [w, const SizedBox(height: 10)]).toList()..removeLast());
      }
      if (c.maxWidth < 1100) {
        return Column(children: [
          Row(children: [Expanded(child: cards[0]), const SizedBox(width: 12), Expanded(child: cards[1])]),
          const SizedBox(height: 12),
          Row(children: [Expanded(child: cards[2]), const SizedBox(width: 12), Expanded(child: cards[3])]),
        ]);
      }
      return Row(children: [
        Expanded(child: cards[0]),
        const SizedBox(width: 12),
        Expanded(child: cards[1]),
        const SizedBox(width: 12),
        Expanded(child: cards[2]),
        const SizedBox(width: 12),
        Expanded(child: cards[3]),
      ]);
    });
  }

  Widget _kpi(String title, String val, IconData icon, Color c) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE6ECF5)),
        ),
        child: Row(children: [
          CircleAvatar(
              backgroundColor: c.withValues(alpha: 0.12),
              child: Icon(icon, color: c, size: 20)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 11, color: Colors.grey)),
              const SizedBox(height: 4),
              Text(val, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ]),
          ),
        ]),
      );

  Widget _buildTable() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 40,
          dataRowMaxHeight: 52,
          columns: const [
            DataColumn(label: Text('#')),
            DataColumn(label: Text('PLAYER')),
            DataColumn(label: Text('AMOUNT')),
            DataColumn(label: Text('METHOD')),
            DataColumn(label: Text('UTR / ORDER ID')),
            DataColumn(label: Text('STATUS')),
            DataColumn(label: Text('DATE')),
          ],
          rows: [
            for (var i = 0; i < _deposits.length; i++)
              DataRow(cells: [
                DataCell(Text('${(_page - 1) * _limit + i + 1}',
                    style: const TextStyle(color: Colors.grey, fontSize: 12))),
                DataCell(Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${asMap(_deposits[i]['user'])['name'] ?? asMap(_deposits[i]['user'])['email'] ?? 'Unknown'}',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      Text(
                        '${asMap(_deposits[i]['user'])['email'] ?? ''}',
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ])),
                DataCell(Text(
                  formatCurrency(_deposits[i]['amount'] ?? 0),
                  style: const TextStyle(fontWeight: FontWeight.bold, color: kGreen),
                )),
                DataCell(Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: kBlue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('${_deposits[i]['method'] ?? 'N/A'}',
                      style: const TextStyle(fontSize: 12, color: kBlue, fontWeight: FontWeight.w600)),
                )),
                DataCell(Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_getUtr(_deposits[i]),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                      Text('Ref: ${_getOrderId(_deposits[i])}',
                          style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    ])),
                DataCell(statusChip(_getStatus(_deposits[i]))),
                DataCell(Text(
                  shortDate(_deposits[i]['createdAt'], time: true),
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                )),
              ]),
          ],
        ),
      ),
      const SizedBox(height: 16),
      // Pagination
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Text('Page $_page of $_totalPages ($_totalCount total)',
              style: const TextStyle(color: Colors.grey, fontSize: 13)),
          Row(mainAxisSize: MainAxisSize.min, children: [
            OutlinedButton(
              onPressed: _page > 1
                  ? () {
                      setState(() => _page--);
                      _fetch();
                    }
                  : null,
              child: const Text('Previous'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _page < _totalPages
                  ? () {
                      setState(() => _page++);
                      _fetch();
                    }
                  : null,
              child: const Text('Next'),
            ),
          ]),
        ],
      ),
    ]);
  }
}

