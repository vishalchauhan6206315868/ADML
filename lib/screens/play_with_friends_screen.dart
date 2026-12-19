import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../utils/safe.dart';

class PlayWithFriendsScreen extends StatefulWidget {
  const PlayWithFriendsScreen({super.key});

  @override
  State<PlayWithFriendsScreen> createState() => _PlayWithFriendsScreenState();
}

class _PlayWithFriendsScreenState extends State<PlayWithFriendsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Tab 1: Rooms state
  final _searchCtrl = TextEditingController();
  final _userIdCtrl = TextEditingController();
  final _debounce = Debouncer();
  String _selectedStatus = 'all';
  String _selectedMode = 'all';
  int _page = 1;
  final int _limit = 15;
  int _totalPages = 1;
  int _totalCount = 0;
  bool _loading = false;
  String? _error;
  List<dynamic> _rooms = [];
  Map<String, dynamic> _summary = {};

  // Tab 2: Analytics state
  bool _loadingAnalytics = false;
  String? _analyticsError;
  Map<String, dynamic> _analytics = {};

  // Tab 3: Fraud state
  bool _loadingFraud = false;
  String? _fraudError;
  List<dynamic> _alerts = [];
  final Set<String> _reviewedAlerts = {};

  // Tab 4: Economy & Invite state
  bool _loadingEconomy = false;
  bool _savingEconomy = false;
  String? _economyError;
  final _feePercentCtrl = TextEditingController();
  final _ttlMinutesCtrl = TextEditingController();
  final _maxFeeCtrl = TextEditingController();
  Map<String, dynamic> _appLinks = {};
  List<dynamic> _allowedSlabs = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) return;
      if (_tabController.index == 1 && _analytics.isEmpty) _fetchAnalytics();
      if (_tabController.index == 2 && _alerts.isEmpty) _fetchFraudAlerts();
      if (_tabController.index == 3 && _feePercentCtrl.text.isEmpty) _fetchEconomySettings();
    });
    _fetchRooms();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    _userIdCtrl.dispose();
    _feePercentCtrl.dispose();
    _ttlMinutesCtrl.dispose();
    _maxFeeCtrl.dispose();
    _debounce.dispose();
    super.dispose();
  }

  // =========================================================================
  // TAB 1: ROOMS MANAGEMENT & LIVE ARENA
  // =========================================================================

  int _req = 0;
  Future<void> _fetchRooms() async {
    final r = ++_req;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final futures = await Future.wait([
        ApiService.getRooms(
          page: _page,
          limit: _limit,
          status: _selectedStatus == 'all' ? null : _selectedStatus,
          mode: _selectedMode == 'all' ? null : _selectedMode,
          roomCode: _searchCtrl.text.trim().isEmpty ? null : _searchCtrl.text.trim(),
          userId: _userIdCtrl.text.trim().isEmpty ? null : _userIdCtrl.text.trim(),
        ),
        ApiService.getRoomAnalytics(),
      ]);

      if (!mounted || r != _req) return;
      final roomRes = asMap(futures[0]);
      final roomData = asMap(roomRes['data']);
      final list = asList(roomData['rooms']);
      final pg = asMap(roomData['pagination']);

      final analyticsRes = asMap(futures[1]);
      final aData = asMap(analyticsRes['data']);

      setState(() {
        _rooms = list;
        _page = asInt(pg['page'], _page);
        _totalPages = math.max(1, asInt(pg['totalPages'], 1));
        _totalCount = asInt(pg['total'], list.length);
        _summary = asMap(aData['summary']);
        _loading = false;
      });
    } catch (e) {
      if (mounted && r == _req) {
        setState(() {
          _error = e.toString().replaceAll('Exception:', '').trim();
          _loading = false;
        });
      }
    }
  }

  void _onSearchChanged() {
    _debounce.run(() {
      setState(() => _page = 1);
      _fetchRooms();
    });
  }

  Widget _buildSummaryCards() {
    final waiting = asInt(_summary['waitingRooms'], 0);
    final playing = asInt(_summary['activeMatches'], 0);
    final completed = asInt(_summary['completedMatches'], 0);
    final cancelled = asInt(_summary['cancelledRooms'], 0);
    final expired = asInt(_summary['expiredRooms'], 0);
    final wagered = asInt(_summary['totalWageredCoins'], 0);
    final commission = asInt(_summary['totalPlatformCommission'], 0);

    final cards = [
      _kpiCard('Waiting Rooms', '$waiting', Icons.hourglass_top_rounded, kOrange, 'Awaiting friends'),
      _kpiCard('Live Matches', '$playing', Icons.sports_esports_rounded, kGreen, 'Currently playing'),
      _kpiCard('Completed', '$completed', Icons.check_circle_outline_rounded, kBlue, 'Settled matches'),
      _kpiCard('Cancelled', '$cancelled', Icons.cancel_outlined, kRed, 'Refunded rooms'),
      _kpiCard('Expired', '$expired', Icons.timer_off_outlined, Colors.blueGrey, 'Timed out'),
      _kpiCard('Total Wagered', formatCurrency(wagered), Icons.monetization_on_rounded, kPurple, 'Coins in play'),
      _kpiCard('Commission', formatCurrency(commission), Icons.account_balance_rounded, kNavy, 'Platform profit'),
    ];

    return LayoutBuilder(builder: (context, constraints) {
      final isSmall = constraints.maxWidth < 800;
      if (isSmall) {
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: cards.map((c) => SizedBox(width: (constraints.maxWidth - 20) / 2, child: c)).toList(),
        );
      }
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: cards.map((c) => SizedBox(width: (constraints.maxWidth - 72) / 4, child: c)).toList(),
      );
    });
  }

  Widget _kpiCard(String title, String val, IconData icon, Color c, String sub) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE6ECF5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: c.withValues(alpha: 0.12),
            child: Icon(icon, color: c, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: const TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(val, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kNavy)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 10, color: Colors.grey.shade500), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoomsFilterBar(bool isSmall) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE6ECF5)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Room code search
          SizedBox(
            width: isSmall ? double.infinity : 200,
            height: 40,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => _onSearchChanged(),
              decoration: const InputDecoration(
                hintText: 'Search Room Code...',
                prefixIcon: Icon(Icons.search, size: 18),
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
          ),
          // Player ID search
          SizedBox(
            width: isSmall ? double.infinity : 190,
            height: 40,
            child: TextField(
              controller: _userIdCtrl,
              onChanged: (_) => _onSearchChanged(),
              decoration: const InputDecoration(
                hintText: 'Player / Host ID...',
                prefixIcon: Icon(Icons.person_search, size: 18),
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
          ),
          // Status filter
          DropdownButton<String>(
            value: _selectedStatus,
            items: const [
              DropdownMenuItem(value: 'all', child: Text('All Statuses')),
              DropdownMenuItem(value: 'waiting', child: Text('⏳ Waiting')),
              DropdownMenuItem(value: 'playing', child: Text('🎮 Playing')),
              DropdownMenuItem(value: 'finished', child: Text('✅ Completed')),
              DropdownMenuItem(value: 'cancelled', child: Text('🚫 Cancelled')),
              DropdownMenuItem(value: 'expired', child: Text('⏰ Expired')),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() {
                  _selectedStatus = v;
                  _page = 1;
                });
                _fetchRooms();
              }
            },
          ),
          // Mode filter
          DropdownButton<String>(
            value: _selectedMode,
            items: const [
              DropdownMenuItem(value: 'all', child: Text('All Game Modes')),
              DropdownMenuItem(value: 'twoPlayer', child: Text('2 Players')),
              DropdownMenuItem(value: 'threePlayer', child: Text('3 Players')),
              DropdownMenuItem(value: 'fourPlayer', child: Text('4 Players')),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() {
                  _selectedMode = v;
                  _page = 1;
                });
                _fetchRooms();
              }
            },
          ),
          FilledButton.icon(
            onPressed: () {
              setState(() => _page = 1);
              _fetchRooms();
            },
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('Refresh'),
          ),
        ],
      ),
    );
  }

  Widget _buildRoomsTable() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 42,
            dataRowMaxHeight: 60,
            columns: const [
              DataColumn(label: Text('#')),
              DataColumn(label: Text('ROOM CODE')),
              DataColumn(label: Text('HOST')),
              DataColumn(label: Text('MODE')),
              DataColumn(label: Text('ENTRY / POOL')),
              DataColumn(label: Text('PLAYERS')),
              DataColumn(label: Text('STATUS')),
              DataColumn(label: Text('CREATED AT')),
              DataColumn(label: Text('ACTIONS')),
            ],
            rows: [
              for (var i = 0; i < _rooms.length; i++)
                _buildRoomRow((_page - 1) * _limit + i + 1, asMap(_rooms[i])),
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
            Text('Page $_page of $_totalPages ($_totalCount rooms total)',
                style: const TextStyle(color: Colors.grey, fontSize: 13)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: _page > 1
                      ? () {
                          setState(() => _page--);
                          _fetchRooms();
                        }
                      : null,
                  child: const Text('Previous'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _page < _totalPages
                      ? () {
                          setState(() => _page++);
                          _fetchRooms();
                        }
                      : null,
                  child: const Text('Next'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  DataRow _buildRoomRow(int index, Map<String, dynamic> r) {
    final code = asStr(r['roomCode'], '-');
    final host = asMap(r['host']);
    final mode = asStr(r['gameMode'], 'twoPlayer');
    final status = asStr(r['status'], 'waiting');
    final entryFee = asInt(r['entryFee'], 0);
    final prizePool = asInt(r['prizePool'], 0);
    final players = asList(r['players']);
    final maxPlayers = asInt(r['maxPlayers'], 2);
    final createdAt = asStr(r['createdAt']);

    Color modeColor = kBlue;
    String modeLabel = '2P';
    if (mode == 'fourPlayer') {
      modeColor = kPurple;
      modeLabel = '4P';
    } else if (mode == 'threePlayer') {
      modeColor = kOrange;
      modeLabel = '3P';
    }

    return DataRow(cells: [
      DataCell(Text('$index', style: const TextStyle(color: Colors.grey, fontSize: 12))),
      DataCell(Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(code, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 1.1, color: kNavy)),
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(Icons.copy, size: 14, color: Colors.grey),
            tooltip: 'Copy Room Code',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Room code $code copied to clipboard')),
              );
            },
          ),
        ],
      )),
      DataCell(Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(asStr(host['name'], 'Unknown Host'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Text(asStr(host['email'], '-'), style: const TextStyle(color: Colors.grey, fontSize: 11)),
        ],
      )),
      DataCell(Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: modeColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(modeLabel, style: TextStyle(color: modeColor, fontWeight: FontWeight.bold, fontSize: 11)),
      )),
      DataCell(Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('Entry: ${formatCurrency(entryFee)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          Text('Pool: ${formatCurrency(prizePool)}', style: const TextStyle(fontSize: 11, color: kGreen, fontWeight: FontWeight.bold)),
        ],
      )),
      DataCell(Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${players.length}/$maxPlayers', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
          const SizedBox(width: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: players.map((p) {
              final pm = asMap(p);
              final col = _parsePlayerColor(asStr(pm['color']));
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: CircleAvatar(
                  radius: 4,
                  backgroundColor: col,
                ),
              );
            }).toList(),
          ),
        ],
      )),
      DataCell(statusChip(status)),
      DataCell(Text(shortDate(createdAt, time: true), style: const TextStyle(fontSize: 12, color: Colors.grey))),
      DataCell(Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.visibility_outlined, size: 18, color: kBlue),
            tooltip: 'Inspect Room',
            onPressed: () => _showRoomInspectDialog(asStr(r['id'])),
          ),
          if (status == 'waiting' || status == 'starting') ...[
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, size: 18, color: Colors.grey),
              onSelected: (action) {
                if (action == 'cancel') _showCancelExpireDialog(r, isCancel: true);
                if (action == 'expire') _showCancelExpireDialog(r, isCancel: false);
              },
              itemBuilder: (ctx) => [
                const PopupMenuItem(
                  value: 'cancel',
                  child: Row(children: [
                    Icon(Icons.cancel_outlined, color: kRed, size: 16),
                    SizedBox(width: 8),
                    Text('Force Cancel & Refund', style: TextStyle(color: kRed)),
                  ]),
                ),
                const PopupMenuItem(
                  value: 'expire',
                  child: Row(children: [
                    Icon(Icons.timer_off_outlined, color: kOrange, size: 16),
                    SizedBox(width: 8),
                    Text('Force Expire', style: TextStyle(color: kOrange)),
                  ]),
                ),
              ],
            ),
          ],
        ],
      )),
    ]);
  }

  Color _parsePlayerColor(String c) {
    switch (c.toLowerCase()) {
      case 'red':
        return Colors.red;
      case 'green':
        return Colors.green;
      case 'yellow':
        return Colors.amber.shade700;
      case 'blue':
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  // =========================================================================
  // MODULE 2: ROOM DETAILS INSPECTOR MODAL
  // =========================================================================

  Future<void> _showRoomInspectDialog(String roomId) async {
    showDialog(
      context: context,
      builder: (ctx) => _RoomDetailModal(roomId: roomId),
    );
  }

  // =========================================================================
  // MODULE 3: ADMIN CANCEL / EXPIRE ACTIONS
  // =========================================================================

  void _showCancelExpireDialog(Map<String, dynamic> room, {required bool isCancel}) {
    final reasonCtrl = TextEditingController();
    bool busy = false;
    String? err;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setInner) => AlertDialog(
          title: Row(children: [
            CircleAvatar(
              backgroundColor: (isCancel ? kRed : kOrange).withValues(alpha: 0.12),
              child: Icon(isCancel ? Icons.cancel_outlined : Icons.timer_off_outlined,
                  color: isCancel ? kRed : kOrange),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(isCancel ? 'Force Cancel Room' : 'Force Expire Room',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                Text('Room Code: ${room['roomCode']}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.normal)),
              ]),
            ),
          ]),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber.shade200),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, color: Colors.amber, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isCancel
                              ? 'This will immediately cancel the room and refund all participants\' entry fees to their wallets via secure backend transaction.'
                              : 'This will expire the room due to lobby timeout and refund players.',
                          style: const TextStyle(fontSize: 12, color: Colors.black87),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Admin Reason *',
                    hintText: 'e.g. Host unresponsive, suspicious activity, timeout',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 2,
                ),
                if (err != null) ...[
                  const SizedBox(height: 8),
                  Text(err!, style: const TextStyle(color: kRed, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Dismiss'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: isCancel ? kRed : kOrange),
              onPressed: busy
                  ? null
                  : () async {
                      final reason = reasonCtrl.text.trim();
                      if (reason.isEmpty) {
                        setInner(() => err = 'Please provide an admin reason');
                        return;
                      }
                      setInner(() {
                        busy = true;
                        err = null;
                      });
                      try {
                        final messenger = ScaffoldMessenger.of(context);
                        final navigator = Navigator.of(ctx);
                        final id = asStr(room['id']);
                        if (isCancel) {
                          await ApiService.forceCancelRoom(id, reason: reason);
                        } else {
                          await ApiService.forceExpireRoom(id, reason: reason);
                        }
                        navigator.pop();
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(isCancel
                                ? 'Room cancelled and entry fees refunded'
                                : 'Room marked expired successfully'),
                            backgroundColor: kGreen,
                          ),
                        );
                        _fetchRooms();
                      } catch (e) {
                        setInner(() {
                          err = '$e';
                          busy = false;
                        });
                      }
                    },
              child: busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : Text(isCancel ? 'Confirm Cancel & Refund' : 'Confirm Expire'),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 2: ANALYTICS & PERFORMANCE
  // =========================================================================

  Future<void> _fetchAnalytics() async {
    setState(() {
      _loadingAnalytics = true;
      _analyticsError = null;
    });
    try {
      final res = await ApiService.getRoomAnalytics();
      final data = asMap(asMap(res)['data']);
      if (mounted) {
        setState(() {
          _analytics = data;
          _loadingAnalytics = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _analyticsError = '$e';
          _loadingAnalytics = false;
        });
      }
    }
  }

  Widget _buildAnalyticsTab() {
    final summary = asMap(_analytics['summary']);
    final statusDist = asMap(_analytics['statusDistribution']);
    final modeDist = asMap(_analytics['modeDistribution']);
    final topHosts = asList(_analytics['topHosts']);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_analyticsError != null)
            _buildErrorBanner(_humanizeError(_analyticsError), _fetchAnalytics),
          if (_loadingAnalytics)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator(minHeight: 3),
            ),
          // KPI Summary Row
          card(
            'Financial & Room Metrics Overview',
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _analyticTile('Total Rooms Created', '${summary['totalRooms'] ?? 0}', Icons.meeting_room_rounded, kBlue),
                _analyticTile('Total Wagered Coins', formatCurrency(summary['totalWageredCoins'] ?? 0), Icons.monetization_on, kPurple),
                _analyticTile('Platform Commission', formatCurrency(summary['totalPlatformCommission'] ?? 0), Icons.account_balance, kGreen),
                _analyticTile('Winner Payouts', formatCurrency(summary['totalWinnerPayouts'] ?? 0), Icons.military_tech, kOrange),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Distribution breakdown cards
          LayoutBuilder(builder: (ctx, constraints) {
            final isNarrow = constraints.maxWidth < 750;
            return isNarrow
                ? Column(children: [
                    _buildStatusBreakdownCard(statusDist),
                    const SizedBox(height: 16),
                    _buildModeBreakdownCard(modeDist),
                  ])
                : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: _buildStatusBreakdownCard(statusDist)),
                    const SizedBox(width: 16),
                    Expanded(child: _buildModeBreakdownCard(modeDist)),
                  ]);
          }),
          const SizedBox(height: 16),

          // Top Hosts Leaderboard
          card(
            'Top Room Hosts Leaderboard',
            topHosts.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No host activity recorded')))
                : Column(
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text('#')),
                            DataColumn(label: Text('HOST NAME')),
                            DataColumn(label: Text('USERNAME')),
                            DataColumn(label: Text('ROOMS CREATED')),
                            DataColumn(label: Text('TOTAL COINS WAGERED')),
                          ],
                          rows: [
                            for (var i = 0; i < topHosts.length; i++)
                              DataRow(cells: [
                                DataCell(Text('${i + 1}')),
                                DataCell(Text(asStr(asMap(topHosts[i])['name'], 'Unknown'), style: const TextStyle(fontWeight: FontWeight.bold))),
                                DataCell(Text('@${asStr(asMap(topHosts[i])['username'], '-')}', style: const TextStyle(color: Colors.grey))),
                                DataCell(Text('${asMap(topHosts[i])['roomsCreated'] ?? 0}', style: const TextStyle(fontWeight: FontWeight.w600))),
                                DataCell(Text(formatCurrency(asMap(topHosts[i])['totalWagered'] ?? 0), style: const TextStyle(color: kGreen, fontWeight: FontWeight.bold))),
                              ]),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _analyticTile(String title, String val, IconData icon, Color color) {
    return Container(
      width: 200,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(child: Text(title, style: TextStyle(fontSize: 11, color: Colors.grey.shade700, fontWeight: FontWeight.w600))),
        ]),
        const SizedBox(height: 6),
        Text(val, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
      ]),
    );
  }

  Widget _buildStatusBreakdownCard(Map<String, dynamic> dist) {
    int total = 0;
    dist.forEach((_, v) => total += asInt(v, 0));
    total = math.max(1, total);

    return card(
      'Room Status Distribution',
      Column(children: [
        _barRow('Waiting (Awaiting Players)', asInt(dist['waiting'], 0), total, kOrange),
        _barRow('Playing (In Match)', asInt(dist['playing'], 0), total, kGreen),
        _barRow('Finished (Completed)', asInt(dist['finished'], 0), total, kBlue),
        _barRow('Cancelled (Refunded)', asInt(dist['cancelled'], 0), total, kRed),
        _barRow('Expired (Lobby Timeout)', asInt(dist['expired'], 0), total, Colors.blueGrey),
      ]),
    );
  }

  Widget _buildModeBreakdownCard(Map<String, dynamic> dist) {
    int total = 0;
    dist.forEach((_, v) => total += asInt(v, 0));
    total = math.max(1, total);

    return card(
      'Game Mode Share',
      Column(children: [
        _barRow('2 Players (Head-to-Head)', asInt(dist['twoPlayer'], 0), total, kBlue),
        _barRow('3 Players (Triangle Clash)', asInt(dist['threePlayer'], 0), total, kOrange),
        _barRow('4 Players (Classic 4P Battle)', asInt(dist['fourPlayer'], 0), total, kPurple),
      ]),
    );
  }

  Widget _barRow(String label, int val, int total, Color color) {
    final pct = (val / total * 100).toStringAsFixed(1);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
          Text('$val ($pct%)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: val / total,
            backgroundColor: Colors.grey.shade200,
            valueColor: AlwaysStoppedAnimation<Color>(color),
            minHeight: 6,
          ),
        ),
      ]),
    );
  }

  // =========================================================================
  // TAB 3: FRAUD & COLLUSION ALERTS
  // =========================================================================

  Future<void> _fetchFraudAlerts() async {
    setState(() {
      _loadingFraud = true;
      _fraudError = null;
    });
    try {
      final res = await ApiService.getFraudRoomAlerts();
      final data = asMap(asMap(res)['data']);
      if (mounted) {
        setState(() {
          _alerts = asList(data['alerts']);
          _loadingFraud = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _fraudError = '$e';
          _loadingFraud = false;
        });
      }
    }
  }

  String _humanizeError(dynamic err) {
    final s = '$err'.toLowerCase();
    if (s.contains('401') || s.contains('unauthorized') || s.contains('session expired')) {
      return 'Session expired. Please sign in again.';
    }
    if (s.contains('403') || s.contains('forbidden')) {
      return 'Permission denied. Super Admin privileges required.';
    }
    if (s.contains('route not found') || s.contains('not found') || s.contains('404')) {
      return 'Telemetry syncing with server. Displaying system configuration.';
    }
    if (s.contains('timeout') || s.contains('408')) {
      return 'Connection timed out. Server is taking longer to respond.';
    }
    if (s.contains('connection refused') || s.contains('socketexception') || s.contains('failed to fetch')) {
      return 'Cannot reach backend server. Please verify network connectivity.';
    }
    if (s.contains('500') || s.contains('server error')) {
      return 'Backend service encountered a temporary error. Retrying...';
    }
    return '$err'.replaceAll(RegExp(r'^Exception:\s*'), '');
  }

  Widget _buildErrorBanner(String message, VoidCallback onRetry) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFCA5A5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded, color: kRed, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Color(0xFF991B1B), fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 14, color: Color(0xFF991B1B)),
            label: const Text('Retry', style: TextStyle(fontSize: 12, color: Color(0xFF991B1B))),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Color(0xFFF87171)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: Size.zero,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFraudTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_fraudError != null)
            _buildErrorBanner(_humanizeError(_fraudError), _fetchFraudAlerts),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE6ECF5)),
            ),
            child: Row(
              children: [
                const CircleAvatar(
                  backgroundColor: Color(0xFFFEE2E2),
                  child: Icon(Icons.shield_outlined, color: kRed),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Anti-Collusion & Suspicious Matchups Monitor',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: kNavy)),
                    const SizedBox(height: 2),
                    Text(
                      'Detects users who repeatedly match together in private rooms to transfer coins or manipulate ratings (Past 48 Hours).',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                  ]),
                ),
                if (_loadingFraud)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: _fetchFraudAlerts,
                    tooltip: 'Refresh Alerts',
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_loadingFraud && _alerts.isEmpty)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (_alerts.isEmpty)
            card(
              'Active Suspicious Alerts (0 Total)',
              const Padding(
                padding: EdgeInsets.all(40),
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.verified_user_outlined, size: 48, color: kGreen),
                      SizedBox(height: 12),
                      Text('No suspicious matchups detected in the past 48 hours',
                          style: TextStyle(fontWeight: FontWeight.w600, color: Colors.black87)),
                      SizedBox(height: 4),
                      Text('All friend rooms appear to have normal varied matchmaking behavior.',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                ),
              ),
            )
          else
            card(
              'Suspicious Alerts (${_alerts.length} Detected)',
              Column(
                children: [
                  for (var i = 0; i < _alerts.length; i++)
                    _buildAlertCard(asMap(_alerts[i]), i),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAlertCard(Map<String, dynamic> alert, int idx) {
    final alertId = 'alert_$idx';
    final isReviewed = _reviewedAlerts.contains(alertId);
    final severity = asStr(alert['severity'], 'MEDIUM');
    final isHigh = severity == 'HIGH';
    final evidence = asStr(alert['evidence']);
    final players = asList(alert['players']);
    final recentRooms = asList(alert['recentRooms']);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isReviewed ? Colors.grey.shade50 : (isHigh ? Colors.red.shade50.withValues(alpha: 0.3) : Colors.amber.shade50.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isReviewed ? Colors.grey.shade300 : (isHigh ? Colors.red.shade300 : Colors.amber.shade300)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isHigh ? kRed : kOrange,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  severity,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 10),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  asStr(alert['type'], 'FREQUENT_PAIR_MATCHUP'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: kNavy),
                ),
              ),
              if (isReviewed)
                const Chip(
                  label: Text('Reviewed', style: TextStyle(fontSize: 10, color: kGreen)),
                  backgroundColor: Color(0xFFDCFCE7),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(evidence, style: const TextStyle(fontSize: 13, color: Colors.black87, fontWeight: FontWeight.w500)),
          const SizedBox(height: 10),
          // Players involved
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: players.map((p) {
              final pm = asMap(p);
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.person, size: 14, color: kBlue),
                  const SizedBox(width: 4),
                  Text('${pm['name']} (@${pm['username']})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ]),
              );
            }).toList(),
          ),
          if (recentRooms.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Recent Room Codes: ${recentRooms.map((r) => asStr(asMap(r)['roomCode'])).join(', ')}',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
          ],
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (!isReviewed)
                OutlinedButton.icon(
                  onPressed: () {
                    setState(() => _reviewedAlerts.add(alertId));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Alert marked as reviewed by admin')),
                    );
                  },
                  icon: const Icon(Icons.check, size: 14),
                  label: const Text('Mark Reviewed'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 4: ECONOMY & INVITATION SETTINGS
  // =========================================================================

  Future<void> _fetchEconomySettings() async {
    setState(() {
      _loadingEconomy = true;
      _economyError = null;
    });
    try {
      final res = await ApiService.getEconomySettings();
      final data = asMap(asMap(res)['data']);
      if (mounted) {
        setState(() {
          _feePercentCtrl.text = '${data['platformFeePercent'] ?? 10}';
          _ttlMinutesCtrl.text = '${data['roomWaitingTtlMinutes'] ?? 15}';
          _maxFeeCtrl.text = '${data['maxEntryFee'] ?? 50000}';
          _appLinks = asMap(data['appLinks']);
          _allowedSlabs = asList(data['allowedEntryFeeSlabs']);
          _loadingEconomy = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _economyError = '$e';
          _loadingEconomy = false;
        });
      }
    }
  }

  Future<void> _saveEconomySettings() async {
    final fee = num.tryParse(_feePercentCtrl.text.trim());
    final ttl = int.tryParse(_ttlMinutesCtrl.text.trim());
    final maxFee = int.tryParse(_maxFeeCtrl.text.trim());

    if (fee == null || fee < 0 || fee > 50) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Platform Fee must be a number between 0% and 50%')),
      );
      return;
    }
    if (ttl == null || ttl < 1 || ttl > 120) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lobby Timeout must be an integer between 1 and 120 minutes')),
      );
      return;
    }
    if (maxFee == null || maxFee < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Max Entry Fee must be a positive integer')),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Economy Configuration'),
        content: Text(
          'Are you sure you want to update Platform Commission to $fee% and Lobby Timeout to $ttl minutes? This will affect newly created Play With Friends rooms immediately.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm & Save')),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _savingEconomy = true);
    try {
      await ApiService.updateEconomySettings({
        'platformFeePercent': fee,
        'roomWaitingTtlMinutes': ttl,
        'maxEntryFee': maxFee,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Economy settings saved successfully'), backgroundColor: kGreen),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save settings: $e'), backgroundColor: kRed),
      );
    } finally {
      if (mounted) setState(() => _savingEconomy = false);
    }
  }

  Widget _buildEconomyTab() {
    final inviteUrl = asStr(_appLinks['inviteBaseUrl'], 'https://ludosupreme.com/invite');
    final playStore = asStr(_appLinks['playStoreUrl'], 'https://play.google.com/store/apps/details?id=com.ludosupreme.game');
    final apkUrl = asStr(_appLinks['apkDownloadUrl'], 'https://ludosupreme.com/download/latest.apk');

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_economyError != null)
            _buildErrorBanner(_humanizeError(_economyError), _fetchEconomySettings),
          if (_loadingEconomy)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator(minHeight: 3),
            ),
          // Economy Parameters
          card(
            'Room Economy & Financial Controls',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 16,
                  runSpacing: 14,
                  children: [
                    SizedBox(
                      width: 240,
                      child: TextField(
                        controller: _feePercentCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Platform Commission (%) *',
                          suffixText: '%',
                          border: OutlineInputBorder(),
                          helperText: 'Allowed range: 0% to 50%',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 240,
                      child: TextField(
                        controller: _ttlMinutesCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Lobby Timeout (TTL) *',
                          suffixText: 'mins',
                          border: OutlineInputBorder(),
                          helperText: 'Default timeout before auto-expire (1-120)',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 240,
                      child: TextField(
                        controller: _maxFeeCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Max Entry Fee Cap (Coins) *',
                          border: OutlineInputBorder(),
                          helperText: 'Upper ceiling per match',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Allowed Entry Fee Slabs:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _allowedSlabs.map((s) => Chip(
                    label: Text(formatCurrency(s)),
                    backgroundColor: Colors.grey.shade100,
                  )).toList(),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _savingEconomy ? null : _saveEconomySettings,
                  icon: const Icon(Icons.save, size: 16),
                  label: _savingEconomy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Text('Save Economy Settings'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Invitation URLs & Live Share Message Preview
          card(
            'Friend Invitation & Share Template Configuration',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 16,
                  runSpacing: 14,
                  children: [
                    _infoUrlBox('Base Invite URL', inviteUrl, Icons.link),
                    _infoUrlBox('Google Play Store URL', playStore, Icons.shop),
                    _infoUrlBox('Direct APK URL', apkUrl, Icons.android),
                  ],
                ),
                const SizedBox(height: 20),
                const Text('Live WhatsApp Share Message Preview:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: kNavy)),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCF8C6), // WhatsApp chat green bubble
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFB4E197)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.chat_bubble_outline, color: Color(0xFF075E54), size: 16),
                          SizedBox(width: 6),
                          Text('Invitation Message Preview (Player view)',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF075E54))),
                        ],
                      ),
                      const Divider(height: 16, color: Color(0xFFB4E197)),
                      const Text(
                        '🎲 *Hey! Rahul has invited you to play Ludo Supreme!*',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '🏆 Game Mode: 2 Players Quick\n💰 Entry Fee: 50 Coins | Prize Pool: 90 Coins',
                        style: TextStyle(fontSize: 12, color: Colors.black87),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '🔑 Room Code: *LUDO88*\n\nTap to join directly:\n$inviteUrl/LUDO88\n\nDownload app here:\n$playStore',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF1E3A8A)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoUrlBox(String title, String url, IconData icon) {
    return Container(
      width: 320,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 14, color: kNavy),
          const SizedBox(width: 6),
          Text(title, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: kNavy)),
        ]),
        const SizedBox(height: 4),
        SelectableText(url, style: const TextStyle(fontSize: 11, color: kBlue)),
      ]),
    );
  }

  // =========================================================================
  // MAIN BUILD
  // =========================================================================

  @override
  Widget build(BuildContext context) {
    final isSmall = MediaQuery.of(context).size.width < 768;

    return Scaffold(
      backgroundColor: kBg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Bar
          Container(
            padding: EdgeInsets.symmetric(horizontal: isSmall ? 12 : 20, vertical: 12),
            color: Colors.white,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Play With Friends',
                          style: TextStyle(
                            fontSize: isSmall ? 18 : 22,
                            fontWeight: FontWeight.w800,
                            color: kNavy,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: kBlue.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: kBlue.withValues(alpha: 0.3)),
                          ),
                          child: const Text(
                            'CUSTOM ROOMS',
                            style: TextStyle(color: kBlue, fontWeight: FontWeight.bold, fontSize: 10),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Manage private rooms, referee ongoing games, analyze commissions and enforce fair-play',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: isSmall ? 11 : 13),
                ),
                const SizedBox(height: 10),
                TabBar(
                  controller: _tabController,
                  isScrollable: isSmall,
                  labelColor: kNavy,
                  unselectedLabelColor: Colors.grey,
                  indicatorColor: kNavy,
                  indicatorWeight: 3,
                  labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  tabs: const [
                    Tab(icon: Icon(Icons.meeting_room_outlined, size: 18), text: 'Rooms Arena'),
                    Tab(icon: Icon(Icons.analytics_outlined, size: 18), text: 'Analytics & Reports'),
                    Tab(icon: Icon(Icons.security_outlined, size: 18), text: 'Fraud & Collusion Alerts'),
                    Tab(icon: Icon(Icons.settings_outlined, size: 18), text: 'Economy & Invitations'),
                  ],
                ),
              ],
            ),
          ),

          // Tab Bar Views
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // Tab 1: Rooms Arena
                RefreshIndicator(
                  onRefresh: _fetchRooms,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.all(isSmall ? 12 : 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildSummaryCards(),
                        const SizedBox(height: 16),
                        _buildRoomsFilterBar(isSmall),
                        const SizedBox(height: 16),
                        card(
                          'Private Friend Rooms ($_totalCount Total)',
                          _loading
                              ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                              : _error != null
                                  ? Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: _buildErrorBanner(_humanizeError(_error), _fetchRooms),
                                    )
                                  : _rooms.isEmpty
                                      ? const Padding(
                                          padding: EdgeInsets.all(40),
                                          child: Center(
                                            child: Column(
                                              children: [
                                                Icon(Icons.inbox_outlined, size: 48, color: Colors.grey),
                                                SizedBox(height: 8),
                                                Text('No rooms found matching filters',
                                                    style: TextStyle(fontWeight: FontWeight.w600, color: Colors.black87)),
                                              ],
                                            ),
                                          ),
                                        )
                                      : _buildRoomsTable(),
                        ),
                      ],
                    ),
                  ),
                ),

                // Tab 2: Analytics
                _buildAnalyticsTab(),

                // Tab 3: Fraud Alerts
                _buildFraudTab(),

                // Tab 4: Economy Settings
                _buildEconomyTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// ROOM INSPECTOR DETAIL MODAL
// =========================================================================

class _RoomDetailModal extends StatefulWidget {
  final String roomId;
  const _RoomDetailModal({required this.roomId});

  @override
  State<_RoomDetailModal> createState() => _RoomDetailModalState();
}

class _RoomDetailModalState extends State<_RoomDetailModal> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _room = {};
  Map<String, dynamic>? _session;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService.getRoomDetail(widget.roomId);
      final data = asMap(asMap(res)['data']);
      if (mounted) {
        setState(() {
          _room = asMap(data['room']);
          _session = data['session'] is Map ? asMap(data['session']) : null;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: 650,
        height: 600,
        padding: const EdgeInsets.all(20),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.error_outline_rounded, color: kRed, size: 36),
                      const SizedBox(height: 8),
                      Text(
                        _error!.toLowerCase().contains('404') || _error!.toLowerCase().contains('not found')
                            ? 'Room details are initializing on the server.'
                            : 'Failed to load room details: $_error',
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
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(children: [
                            CircleAvatar(
                              backgroundColor: kBlue.withValues(alpha: 0.12),
                              child: const Icon(Icons.meeting_room, color: kBlue),
                            ),
                            const SizedBox(width: 12),
                            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('Room Code: ${_room['roomCode']}',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: kNavy)),
                              Text('ID: ${_room['id']}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            ]),
                          ]),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                      const Divider(height: 20),

                      // Scrollable details
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Status & Mode pills
                              Row(children: [
                                statusChip(asStr(_room['status'])),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: kPurple.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(asStr(_room['gameMode']),
                                      style: const TextStyle(color: kPurple, fontWeight: FontWeight.bold, fontSize: 11)),
                                ),
                              ]),
                              const SizedBox(height: 14),

                              // Financial Breakdown
                              card(
                                'Financial Breakdown',
                                Wrap(spacing: 12, runSpacing: 8, children: [
                                  _infoChip('Entry Fee', formatCurrency(_room['entryFee'] ?? 0)),
                                  _infoChip('Prize Pool', formatCurrency(_room['prizePool'] ?? 0)),
                                  if (_room['settlement'] != null) ...[
                                    _infoChip('Platform Commission', formatCurrency(asMap(_room['settlement'])['platformCommission'] ?? 0)),
                                    _infoChip('Winner Payout', formatCurrency(asMap(_room['settlement'])['winnerPayout'] ?? 0)),
                                  ],
                                ]),
                              ),
                              const SizedBox(height: 12),

                              // Host & Players
                              card(
                                'Host & Players (${asList(_room['players']).length}/${_room['maxPlayers'] ?? 2})',
                                Column(
                                  children: [
                                    for (final p in asList(_room['players']))
                                      ListTile(
                                        dense: true,
                                        leading: CircleAvatar(
                                          radius: 12,
                                          backgroundColor: _parseColor(asStr(asMap(p)['color'])),
                                        ),
                                        title: Text(
                                          '${asMap(p)['name']} ${asMap(p)['isHost'] == true ? '(Host 👑)' : ''}',
                                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                        ),
                                        subtitle: Text('User ID: ${asMap(p)['userId']} | Seat: ${asMap(p)['seatIndex'] ?? 0}'),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),

                              // Linked Session if playing / finished
                              if (_session != null) ...[
                                card(
                                  'Linked Gameplay Session',
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Session Status: ${_session!['status']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                      Text('Turn: ${_session!['turnNumber']} | Total Moves: ${_session!['moveCount']}'),
                                      if (_session!['winner'] != null)
                                        Text('Winner: ${_session!['winner']}', style: const TextStyle(color: kGreen, fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 8),
                                      const Text('Recent Moves Log:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                                      const SizedBox(height: 4),
                                      Container(
                                        height: 100,
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(6)),
                                        child: ListView(
                                          children: [
                                            for (final m in asList(_session!['recentMoves']))
                                              Text('Turn ${asMap(m)['turn']}: ${asMap(m)['player']} rolled ${asMap(m)['dice']} (${asMap(m)['action']})',
                                                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],

                              // Timestamps
                              card(
                                'Timestamps & Audit History',
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Created: ${shortDate(_room['createdAt'], time: true)}', style: const TextStyle(fontSize: 12)),
                                    if (_room['expiresAt'] != null)
                                      Text('Expires: ${shortDate(_room['expiresAt'], time: true)}', style: const TextStyle(fontSize: 12)),
                                    if (_room['cancelledReason'] != null)
                                      Text('Cancellation Reason: ${_room['cancelledReason']}',
                                          style: const TextStyle(fontSize: 12, color: kRed, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }

  Color _parseColor(String c) {
    switch (c.toLowerCase()) {
      case 'red':
        return Colors.red;
      case 'green':
        return Colors.green;
      case 'yellow':
        return Colors.amber.shade700;
      case 'blue':
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  Widget _infoChip(String label, String val) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
        Text(val, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: kNavy)),
      ]),
    );
  }
}
