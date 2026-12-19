import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../utils/safe.dart';

class WithdrawalsScreen extends StatefulWidget {
  const WithdrawalsScreen({super.key});
  @override
  State<WithdrawalsScreen> createState() => _WithdrawalsScreenState();
}

class _WithdrawalsScreenState extends State<WithdrawalsScreen> {
  final _searchCtrl = TextEditingController();
  final _debounce = Debouncer();

  String _selectedStatus = 'all';
  int _page = 1;
  final int _limit = 15;
  int _totalPages = 1;
  int _totalCount = 0;

  bool _loading = false;
  String? _error;
  List<dynamic> _withdrawals = [];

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
      final res = await ApiService.getWithdrawals(
        page: _page,
        limit: _limit,
        status: _selectedStatus == 'all' ? null : _selectedStatus,
        search: _searchCtrl.text.trim().isEmpty ? null : _searchCtrl.text.trim(),
      );
      if (!mounted || r != _req) return;
      final data = (res is Map && res['data'] is Map) ? res['data'] as Map : {};
      final list = (data['withdrawals'] is List) ? data['withdrawals'] as List : [];
      final pg = (data['pagination'] is Map) ? data['pagination'] as Map : {};
      setState(() {
        _withdrawals = list;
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

  // ---------------------------------------------------------------- approve dialog
  void _showApproveDialog(Map w) {
    final id = '${w['id'] ?? w['_id'] ?? ''}';
    if (id.isEmpty) return;

    final utrCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    bool busy = false;
    String? err;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          title: Row(children: [
            CircleAvatar(
              backgroundColor: kGreen.withValues(alpha: 0.12),
              child: const Icon(Icons.check_circle, color: kGreen),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Approve Withdrawal',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text(
                  '${asMap(w['user'])['name'] ?? ''} • ${formatCurrency(w['amount'] ?? 0)}',
                  style: const TextStyle(fontSize: 13, color: Colors.grey, fontWeight: FontWeight.normal),
                ),
              ]),
            ),
          ]),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Withdrawal details summary
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F7FC),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(children: [
                  _detailRow('UPI ID', '${w['upiId'] ?? 'N/A'}'),
                  const SizedBox(height: 6),
                  _detailRow('Amount', formatCurrency(w['amount'] ?? 0)),
                  const SizedBox(height: 6),
                  _detailRow('Request Date', shortDate(w['createdAt'], time: true)),
                ]),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: utrCtrl,
                decoration: const InputDecoration(
                  labelText: 'Transaction / UTR Reference * (Required)',
                  hintText: 'e.g. UTR123456789012',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.receipt_long_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Admin Note (Optional)',
                  hintText: 'e.g. Payment processed via IMPS',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.note_outlined),
                ),
              ),
              if (err != null) ...[
                const SizedBox(height: 10),
                Text(err!, style: const TextStyle(color: kRed, fontSize: 13)),
              ],
            ]),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kGreen),
              onPressed: busy
                  ? null
                  : () async {
                      final utr = utrCtrl.text.trim();
                      if (utr.isEmpty) {
                        setInner(() => err = 'UTR / Transaction Reference is required');
                        return;
                      }
                      setInner(() {
                        busy = true;
                        err = null;
                      });
                      try {
                        await ApiService.approveWithdrawal(
                          id,
                          transactionRef: utr,
                          adminNote: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                        );
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('✅ Withdrawal approved successfully'),
                              backgroundColor: kGreen,
                            ),
                          );
                          _fetch();
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setInner(() {
                            busy = false;
                            err = '$e';
                          });
                        }
                      }
                    },
              icon: busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check, size: 16),
              label: Text(busy ? 'Processing…' : 'Confirm Approve'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- reject dialog
  void _showRejectDialog(Map w) {
    final id = '${w['id'] ?? w['_id'] ?? ''}';
    if (id.isEmpty) return;

    final reasonCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    bool busy = false;
    String? err;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          title: Row(children: [
            CircleAvatar(
              backgroundColor: kRed.withValues(alpha: 0.12),
              child: const Icon(Icons.cancel, color: kRed),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Reject Withdrawal',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text(
                  '${asMap(w['user'])['name'] ?? ''} • ${formatCurrency(w['amount'] ?? 0)}',
                  style: const TextStyle(fontSize: 13, color: Colors.grey, fontWeight: FontWeight.normal),
                ),
              ]),
            ),
          ]),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Info banner
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: kOrange.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: kOrange.withValues(alpha: 0.3)),
                ),
                child: const Row(children: [
                  Icon(Icons.info_outline, color: kOrange, size: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Reject karne par player ke coins automatically refund ho jayenge.',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              // Withdrawal summary
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F7FC),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(children: [
                  _detailRow('UPI ID', '${w['upiId'] ?? 'N/A'}'),
                  const SizedBox(height: 6),
                  _detailRow('Amount', formatCurrency(w['amount'] ?? 0)),
                  const SizedBox(height: 6),
                  _detailRow('Player', '${asMap(w['user'])['name'] ?? 'Unknown'}'),
                ]),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Rejection Reason * (Required)',
                  hintText: 'e.g. Invalid UPI ID, Suspicious Activity',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.report_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Admin Note (Optional)',
                  hintText: 'Internal note for audit',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.note_outlined),
                ),
              ),
              if (err != null) ...[
                const SizedBox(height: 10),
                Text(err!, style: const TextStyle(color: kRed, fontSize: 13)),
              ],
            ]),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kRed),
              onPressed: busy
                  ? null
                  : () async {
                      final reason = reasonCtrl.text.trim();
                      if (reason.isEmpty) {
                        setInner(() => err = 'Rejection reason is required');
                        return;
                      }
                      setInner(() {
                        busy = true;
                        err = null;
                      });
                      try {
                        await ApiService.rejectWithdrawal(
                          id,
                          rejectionReason: reason,
                          adminNote: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                        );
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('❌ Withdrawal rejected. Coins refunded to player.'),
                              backgroundColor: kOrange,
                            ),
                          );
                          _fetch();
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setInner(() {
                            busy = false;
                            err = '$e';
                          });
                        }
                      }
                    },
              icon: busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.cancel, size: 16),
              label: Text(busy ? 'Rejecting…' : 'Confirm Reject'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(String label, String val) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          Text(val, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // KPI summary row
          _buildKpiRow(),
          const SizedBox(height: 20),

          // Filter Card
          card(
            'Withdrawals Management ($_totalCount Total)',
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
                        labelText: 'Search by Player / UPI',
                        prefixIcon: Icon(Icons.search, size: 20),
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _selectedStatus,
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('All Statuses')),
                      DropdownMenuItem(value: 'pending', child: Text('⏳ Pending')),
                      DropdownMenuItem(value: 'approved', child: Text('✅ Approved')),
                      DropdownMenuItem(value: 'rejected', child: Text('❌ Rejected')),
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
                  ),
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

          // Table Card
          card(
            'Withdrawal Records',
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
                                  ? 'Withdrawal endpoint is initializing on the backend server.'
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
                    : _withdrawals.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.account_balance_wallet_outlined, size: 48, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No Withdrawal Records Found',
                                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.black87)),
                                  const SizedBox(height: 6),
                                  Text(
                                    _selectedStatus != 'all' || _searchCtrl.text.isNotEmpty
                                        ? 'Try clearing the search or status filter'
                                        : 'Player withdrawal requests will appear here for review',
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

  Widget _buildKpiRow() {
    int totalAmt = 0, pending = 0, approved = 0, rejected = 0;
    for (final w in _withdrawals) {
      final m = w is Map ? w : {};
      final st = '${m['status'] ?? ''}';
      totalAmt += asNum(m['amount']).toInt();
      if (st == 'pending') pending++;
      if (st == 'approved') approved++;
      if (st == 'rejected') rejected++;
    }
    final kpis = [
      _kpi('Total Amount (Page)', formatCurrency(totalAmt), Icons.payments_outlined, kBlue),
      _kpi('Pending', '$pending', Icons.hourglass_empty, kOrange),
      _kpi('Approved', '$approved', Icons.check_circle_outline, kGreen),
      _kpi('Rejected', '$rejected', Icons.cancel_outlined, kRed),
    ];
    return LayoutBuilder(builder: (ctx, c) {
      if (c.maxWidth < 700) {
        return Column(
            children: kpis.expand((w) => [w, const SizedBox(height: 10)]).toList()..removeLast());
      }
      if (c.maxWidth < 1100) {
        return Column(children: [
          Row(children: [Expanded(child: kpis[0]), const SizedBox(width: 12), Expanded(child: kpis[1])]),
          const SizedBox(height: 12),
          Row(children: [Expanded(child: kpis[2]), const SizedBox(width: 12), Expanded(child: kpis[3])]),
        ]);
      }
      return Row(children: [
        Expanded(child: kpis[0]),
        const SizedBox(width: 12),
        Expanded(child: kpis[1]),
        const SizedBox(width: 12),
        Expanded(child: kpis[2]),
        const SizedBox(width: 12),
        Expanded(child: kpis[3]),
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
          dataRowMaxHeight: 60,
          columns: const [
            DataColumn(label: Text('#')),
            DataColumn(label: Text('PLAYER')),
            DataColumn(label: Text('AMOUNT')),
            DataColumn(label: Text('UPI ID')),
            DataColumn(label: Text('STATUS')),
            DataColumn(label: Text('UTR / REASON')),
            DataColumn(label: Text('DATE')),
            DataColumn(label: Text('ACTIONS')),
          ],
          rows: [
            for (var i = 0; i < _withdrawals.length; i++)
              _buildRow(i),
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

  DataRow _buildRow(int i) {
    final w = _withdrawals[i] is Map ? _withdrawals[i] as Map : {};
    final status = '${w['status'] ?? ''}';
    final isPending = status == 'pending';
    final utrOrReason = status == 'approved'
        ? '${w['transactionRef'] ?? '-'}'
        : status == 'rejected'
            ? '${w['rejectionReason'] ?? '-'}'
            : '-';

    return DataRow(cells: [
      DataCell(Text('${(_page - 1) * _limit + i + 1}',
          style: const TextStyle(color: Colors.grey, fontSize: 12))),
      DataCell(Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('${asMap(w['user'])['name'] ?? 'Unknown'}',
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            Text('${asMap(w['user'])['email'] ?? ''}',
                style: const TextStyle(fontSize: 11, color: Colors.grey)),
            if (asMap(w['user'])['phone'] != null)
              Text('📱 ${w['user']['phone']}',
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
          ])),
      DataCell(Text(
        formatCurrency(w['amount'] ?? 0),
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
      )),
      DataCell(Text('${w['upiId'] ?? 'N/A'}',
          style: const TextStyle(fontSize: 13, fontFamily: 'monospace'))),
      DataCell(statusChip(status.isEmpty ? 'unknown' : status)),
      DataCell(Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              utrOrReason,
              style: TextStyle(
                fontSize: 12,
                color: status == 'approved' ? kGreen : status == 'rejected' ? kRed : Colors.grey,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            if (w['adminNote'] != null)
              Text('Note: ${w['adminNote']}',
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
          ])),
      DataCell(Text(
        shortDate(w['createdAt'], time: true),
        style: const TextStyle(fontSize: 12, color: Colors.grey),
      )),
      DataCell(
        isPending
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                // Approve button
                Tooltip(
                  message: 'Approve Withdrawal',
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kGreen,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () => _showApproveDialog(w),
                    icon: const Icon(Icons.check, size: 14),
                    label: const Text('Approve'),
                  ),
                ),
                const SizedBox(width: 8),
                // Reject button
                Tooltip(
                  message: 'Reject Withdrawal',
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: kRed,
                      side: const BorderSide(color: kRed),
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () => _showRejectDialog(w),
                    icon: const Icon(Icons.close, size: 14),
                    label: const Text('Reject'),
                  ),
                ),
              ])
            : Text(
                status == 'approved'
                    ? 'Processed ✅'
                    : status == 'rejected'
                        ? 'Rejected ❌'
                        : '-',
                style: TextStyle(
                  fontSize: 12,
                  color: status == 'approved' ? kGreen : kRed,
                  fontWeight: FontWeight.w500,
                ),
              ),
      ),
    ]);
  }
}
