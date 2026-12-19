import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../services/socket_service.dart';
import '../theme.dart';
import '../utils/safe.dart';

class OnlineLiveArenaScreen extends StatefulWidget {
  const OnlineLiveArenaScreen({super.key});

  @override
  State<OnlineLiveArenaScreen> createState() => _OnlineLiveArenaScreenState();
}

class _OnlineLiveArenaScreenState extends State<OnlineLiveArenaScreen> {
  final _roomCodeController = TextEditingController();
  final _debounce = Debouncer();

  bool _loading = true;
  String? _error;

  // Filters & Pagination
  String _selectedMode = 'all';
  String _selectedStatus = 'in_progress';
  int _page = 1;
  int _totalPages = 1;
  int _totalMatches = 0;

  // Data
  List<Map<String, dynamic>> _matches = [];
  Map<String, dynamic> _queueStats = {};
  int _onlinePlayersCount = 0;
  int _activeEntryPool = 0;

  StreamSubscription<TelemetryEvent>? _telemetrySub;
  Timer? _pollingTimer;
  Timer? _clockTicker;

  @override
  void initState() {
    super.initState();
    _initSocket();
    _loadData();

    // Polling fallback every 8 seconds if socket disconnected or to refresh elapsed times
    _pollingTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!SocketService.instance.isConnected.value || ApiService.demo) {
        _loadData(silent: true);
      }
    });

    // Clock ticker every 1 second to update elapsed seconds smoothly
    _clockTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _matches.isNotEmpty) {
        setState(() {
          for (final m in _matches) {
            final cur = asInt(m['elapsedSeconds'], 0);
            m['elapsedSeconds'] = cur + 1;
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _clockTicker?.cancel();
    _telemetrySub?.cancel();
    _roomCodeController.dispose();
    super.dispose();
  }

  void _initSocket() {
    SocketService.instance.connect();
    _telemetrySub = SocketService.instance.events.listen((event) {
      if (!mounted) return;
      _handleTelemetryEvent(event);
    });
  }

  void _handleTelemetryEvent(TelemetryEvent event) {
    switch (event.event) {
      case 'admin_live_match_created':
      case 'admin_live_match_ended':
      case 'admin_player_connected':
      case 'admin_player_disconnected':
      case 'admin_player_reconnected':
        _loadData(silent: true);
        break;
      case 'admin_queue_updated':
        _loadQueueStats(silent: true);
        break;
      case 'admin_live_match_updated':
        final data = asMap(event.data);
        final sid = asStr(data['sessionId']);
        if (sid.isNotEmpty) {
          final idx = _matches.indexWhere((m) => asStr(m['sessionId']) == sid);
          if (idx != -1) {
            setState(() {
              if (data['currentTurnPlayer'] != null) {
                final turn = asMap(_matches[idx]['currentTurn']);
                turn['playerId'] = data['currentTurnPlayer'];
                turn['seat'] = data['currentSeat'];
                turn['turnStatus'] = data['turnStatus'];
                turn['gamePhase'] = data['gamePhase'];
                _matches[idx]['currentTurn'] = turn;
              }
              if (data['diceValue'] != null) {
                _matches[idx]['diceValue'] = data['diceValue'];
              }
            });
          }
        }
        break;
      default:
        break;
    }
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final matchesFuture = ApiService.getLiveMatches(
        page: _page,
        limit: 15,
        mode: _selectedMode,
        status: _selectedStatus,
        roomCode: _roomCodeController.text.trim(),
      );
      final queuesFuture = ApiService.getLiveQueues();

      final results = await Future.wait([matchesFuture, queuesFuture]);
      final matchesRes = asMap(results[0]);
      final queuesRes = asMap(results[1]);

      final matchesData = asMap(matchesRes['data']);
      final rawList = asList(matchesData['matches']);
      final pagination = asMap(matchesData['pagination']);

      final qData = asMap(queuesRes['data']);

      int onlineCount = 0;
      int activePool = 0;

      final parsedMatches = rawList.map((item) {
        final m = Map<String, dynamic>.from(asMap(item));
        final players = asList(m['players']);
        for (final p in players) {
          final pm = asMap(p);
          if (pm['socketConnected'] == true || asStr(pm['connectionStatus']).toLowerCase() == 'online') {
            onlineCount++;
          }
        }
        activePool += asInt(m['prizePool'], asInt(m['entryFee'], 0));
        return m;
      }).toList();

      if (mounted) {
        setState(() {
          _matches = parsedMatches;
          _totalMatches = asInt(pagination['total'], parsedMatches.length);
          _totalPages = math.max(1, asInt(pagination['totalPages'], 1));
          _queueStats = qData;
          _onlinePlayersCount = onlineCount;
          _activeEntryPool = activePool;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _loadQueueStats({bool silent = true}) async {
    try {
      final res = await ApiService.getLiveQueues();
      final data = asMap(asMap(res)['data']);
      if (mounted) {
        setState(() {
          _queueStats = data;
        });
      }
    } catch (_) {}
  }

  static String _formatDuration(int seconds) {
    if (seconds <= 0) return '0s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    if (m > 0) return '${m}m ${s}s';
    return '${s}s';
  }

  static String _formatMode(dynamic mode) {
    final m = '$mode'.trim();
    if (m == 'twoPlayer') return '2 Player';
    if (m == 'threePlayer') return '3 Player';
    if (m == 'fourPlayer') return '4 Player';
    return m.isEmpty ? 'Classic' : m;
  }

  static Color _getModeColor(dynamic mode) {
    final m = '$mode'.trim();
    if (m == 'twoPlayer') return kBlue;
    if (m == 'threePlayer') return kOrange;
    if (m == 'fourPlayer') return kPurple;
    return Colors.blueGrey;
  }

  static Color _getPlayerColor(dynamic colorVal) {
    final c = '$colorVal'.trim().toLowerCase();
    if (c.contains('red')) return const Color(0xFFE53935);
    if (c.contains('green')) return const Color(0xFF22B358);
    if (c.contains('yellow')) return const Color(0xFFFBC02D);
    if (c.contains('blue')) return const Color(0xFF1976D2);
    return Colors.grey;
  }

  Color _getConnectionColor(String? status, bool? socketConnected) {
    if (socketConnected == true || (status != null && status.toLowerCase() == 'online')) {
      return kGreen;
    }
    if (status != null && (status.toLowerCase().contains('reconnect') || status.toLowerCase() == 'waiting')) {
      return kOrange;
    }
    return kRed;
  }

  void _inspectMatch(String sessionId) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (context) => LiveMatchInspectorDialog(sessionId: sessionId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSmall = MediaQuery.of(context).size.width < 768;

    return Scaffold(
      backgroundColor: kBg,
      body: RefreshIndicator(
        onRefresh: () => _loadData(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all(isSmall ? 12 : 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(isSmall),
              const SizedBox(height: 16),
              _buildKpiCards(isSmall),
              const SizedBox(height: 20),
              _buildFiltersBar(isSmall),
              const SizedBox(height: 16),
              _buildMatchesSection(isSmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isSmall) {
    final liveBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: kGreen.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kGreen.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: kGreen,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          const Text(
            'LIVE',
            style: TextStyle(
              color: kGreen,
              fontWeight: FontWeight.w700,
              fontSize: 9,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );

    final telemetryBadge = ValueListenableBuilder<String>(
      valueListenable: SocketService.instance.connectionStatus,
      builder: (context, status, _) {
        final isConnected = SocketService.instance.isConnected.value;
        final isConnecting = status.contains('Connect');
        final color = isConnected ? kGreen : (isConnecting ? kOrange : kBlue);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isConnected ? Icons.sensors : Icons.sensors_off,
                size: 14,
                color: color,
              ),
              const SizedBox(width: 6),
              Text(
                isConnected ? 'Telemetry Online' : status,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        );
      },
    );

    final refreshButton = IconButton(
      tooltip: 'Refresh Live Matches',
      style: IconButton.styleFrom(
        backgroundColor: Colors.white,
        side: const BorderSide(color: Color(0xFFE6ECF5)),
      ),
      onPressed: () => _loadData(),
      icon: const Icon(Icons.refresh_rounded, size: 20, color: kNavy),
    );

    if (isSmall) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    const Text(
                      'Online Live Arena',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kNavy),
                    ),
                    liveBadge,
                  ],
                ),
              ),
              refreshButton,
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Live Match Monitoring & Real-time Telemetry Control',
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
          ),
          const SizedBox(height: 8),
          telemetryBadge,
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  const Text(
                    'Online Live Arena',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kNavy),
                  ),
                  liveBadge,
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Live Match Monitoring & Real-time Telemetry Control',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
            ],
          ),
        ),
        telemetryBadge,
        const SizedBox(width: 8),
        refreshButton,
      ],
    );
  }

  Widget _buildKpiCards(bool isSmall) {
    final totalQueued = asInt(_queueStats['totalQueued'], 0);

    final cards = [
      _kpiCard(
        title: 'Live Matches',
        value: '$_totalMatches',
        subtitle: 'Currently in-progress',
        icon: Icons.sports_esports_rounded,
        color: kBlue,
      ),
      _kpiCard(
        title: 'Online Players',
        value: '$_onlinePlayersCount',
        subtitle: 'Connected in arena',
        icon: Icons.people_alt_rounded,
        color: kGreen,
      ),
      _kpiCard(
        title: 'Players in Queue',
        value: '$totalQueued',
        subtitle: 'Awaiting opponents',
        icon: Icons.hourglass_top_rounded,
        color: kOrange,
      ),
      _kpiCard(
        title: 'Active Entry Pool',
        value: '$_activeEntryPool',
        subtitle: 'Coins wagered',
        icon: Icons.monetization_on_rounded,
        color: kPurple,
        isCoin: true,
      ),
    ];

    if (isSmall) {
      return Column(children: cards.map((c) => Padding(padding: const EdgeInsets.only(bottom: 10), child: c)).toList());
    }

    return Row(
      children: cards
          .map((c) => Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 5), child: c)))
          .toList(),
    );
  }

  Widget _kpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
    bool isCoin = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE6ECF5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isCoin) ...[
                      const Icon(Icons.circle, size: 10, color: Color(0xFFFFB300)),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kNavy),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFiltersBar(bool isSmall) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE6ECF5)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Room code search
          SizedBox(
            width: isSmall ? double.infinity : 220,
            height: 40,
            child: TextField(
              controller: _roomCodeController,
              decoration: InputDecoration(
                hintText: 'Search Room Code...',
                hintStyle: TextStyle(fontSize: 13, color: Colors.grey.shade400),
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _roomCodeController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _roomCodeController.clear();
                          _loadData();
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                filled: true,
                fillColor: kBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (_) => _debounce.run(() => _loadData()),
            ),
          ),

          // Mode filter
          DropdownButtonHideUnderline(
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: kBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: DropdownButton<String>(
                value: _selectedMode,
                icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                style: const TextStyle(color: kNavy, fontWeight: FontWeight.w600, fontSize: 13),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('All Game Modes')),
                  DropdownMenuItem(value: 'twoPlayer', child: Text('2 Player')),
                  DropdownMenuItem(value: 'threePlayer', child: Text('3 Player')),
                  DropdownMenuItem(value: 'fourPlayer', child: Text('4 Player')),
                ],
                onChanged: (val) {
                  if (val != null && val != _selectedMode) {
                    setState(() {
                      _selectedMode = val;
                      _page = 1;
                    });
                    _loadData();
                  }
                },
              ),
            ),
          ),

          // Status filter
          DropdownButtonHideUnderline(
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: kBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: DropdownButton<String>(
                value: _selectedStatus,
                icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                style: const TextStyle(color: kNavy, fontWeight: FontWeight.w600, fontSize: 13),
                items: const [
                  DropdownMenuItem(value: 'in_progress', child: Text('Status: In Progress')),
                  DropdownMenuItem(value: 'completed', child: Text('Status: Completed')),
                  DropdownMenuItem(value: 'abandoned', child: Text('Status: Abandoned')),
                  DropdownMenuItem(value: 'all', child: Text('All Statuses')),
                ],
                onChanged: (val) {
                  if (val != null && val != _selectedStatus) {
                    setState(() {
                      _selectedStatus = val;
                      _page = 1;
                    });
                    _loadData();
                  }
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMatchesSection(bool isSmall) {
    if (_loading) {
      return Container(
        height: 250,
        alignment: Alignment.center,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 3),
            SizedBox(height: 12),
            Text('Loading live matches telemetry...', style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
    }

    if (_error != null) {
      return Container(
        padding: const EdgeInsets.all(24),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.red.shade100),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 36, color: kRed),
            const SizedBox(height: 8),
            Text(
              _error!.toLowerCase().contains('route not found')
                  ? 'Live Arena telemetry endpoint is initializing on the backend server.'
                  : 'Failed to load live matches: $_error',
              textAlign: TextAlign.center,
              style: const TextStyle(color: kRed, fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () => _loadData(),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Try Again'),
            ),
          ],
        ),
      );
    }

    if (_matches.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE6ECF5)),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: kBg,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.sensors_off_rounded, size: 40, color: Colors.blueGrey),
            ),
            const SizedBox(height: 14),
            const Text(
              'No Active Live Matches Found',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: kNavy),
            ),
            const SizedBox(height: 4),
            Text(
              'There are no matches currently in progress matching your filters.',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
            ),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE6ECF5)),
      ),
      child: Column(
        children: [
          // Matches Table
          LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: DataTable(
                    headingRowColor: WidgetStateProperty.all(const Color(0xFFF9FAFD)),
                    headingTextStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: kNavy),
                    dataRowMinHeight: 52,
                    dataRowMaxHeight: 58,
                    columns: const [
                      DataColumn(label: Text('Room Code')),
                      DataColumn(label: Text('Mode')),
                      DataColumn(label: Text('Players & Presence')),
                      DataColumn(label: Text('Entry / Prize')),
                      DataColumn(label: Text('Duration')),
                      DataColumn(label: Text('Turn')),
                      DataColumn(label: Text('Status')),
                      DataColumn(label: Text('Action')),
                    ],
                    rows: _matches.map((m) => _buildDataRow(m)).toList(),
                  ),
                ),
              );
            },
          ),

          // Pagination Footer
          _buildPaginationFooter(),
        ],
      ),
    );
  }

  DataRow _buildDataRow(Map<String, dynamic> m) {
    final roomCode = asStr(m['roomCode']);
    final mode = asStr(m['mode']);
    final status = asStr(m['status']);
    final entryFee = asInt(m['entryFee'], 0);
    final prizePool = asInt(m['prizePool'], 0);
    final elapsedSec = asInt(m['elapsedSeconds'], 0);
    final players = asList(m['players']);
    final turn = asMap(m['currentTurn']);
    final diceVal = m['diceValue'];
    final sid = asStr(m['sessionId']);

    return DataRow(
      cells: [
        // Room Code with Copy
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                roomCode,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontFamily: 'monospace',
                  letterSpacing: 0.5,
                  color: kNavy,
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: roomCode));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Room code copied: $roomCode'), duration: const Duration(seconds: 1)),
                  );
                },
                child: const Padding(
                  padding: EdgeInsets.all(4.0),
                  child: Icon(Icons.copy, size: 14, color: Colors.grey),
                ),
              ),
            ],
          ),
        ),

        // Mode Chip
        DataCell(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _getModeColor(mode).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              _formatMode(mode),
              style: TextStyle(
                color: _getModeColor(mode),
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ),
        ),

        // Players & Presence
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: players.map((p) {
              final pm = asMap(p);
              final pName = asStr(pm['displayName'], 'Player');
              final pColor = _getPlayerColor(pm['color']);
              final connColor = _getConnectionColor(asStr(pm['connectionStatus']), pm['socketConnected'] == true);
              final pScore = asInt(pm['score'], 0);

              return Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Tooltip(
                  message: '$pName (${pm['color']})\nScore: $pScore\nStatus: ${pm['connectionStatus'] ?? 'offline'}',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: pColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: pColor.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: pColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          pName.length > 7 ? '${pName.substring(0, 6)}..' : pName,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: connColor, shape: BoxShape.circle),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),

        // Entry / Prize
        DataCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Fee: $entryFee',
                style: const TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.w600),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.circle, size: 8, color: Color(0xFFFFB300)),
                  const SizedBox(width: 3),
                  Text(
                    '$prizePool Pool',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kNavy),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Elapsed Duration
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.timer_outlined, size: 14, color: Colors.grey),
              const SizedBox(width: 4),
              Text(
                _formatDuration(elapsedSec),
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
              ),
            ],
          ),
        ),

        // Turn / Dice
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (diceVal != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade100,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Text(
                    '🎲 $diceVal',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Text(
                asStr(turn['turnStatus'], 'Active').replaceAll('WAITING_FOR_', '').toLowerCase(),
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),

        // Status Badge
        DataCell(statusChip(status)),

        // Inspect Button
        DataCell(
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: kNavy,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(80, 32),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.visibility_rounded, size: 14),
            label: const Text('Inspect', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            onPressed: () => _inspectMatch(sid),
          ),
        ),
      ],
    );
  }

  Widget _buildPaginationFooter() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFE6ECF5))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Showing ${_matches.length} of $_totalMatches matches',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: _page > 1
                    ? () {
                        setState(() => _page--);
                        _loadData();
                      }
                    : null,
              ),
              Text(
                'Page $_page of $_totalPages',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: _page < _totalPages
                    ? () {
                        setState(() => _page++);
                        _loadData();
                      }
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// LIVE MATCH INSPECTOR DIALOG (With Mini Ludo Board Visualizer)
// ============================================================================

class LiveMatchInspectorDialog extends StatefulWidget {
  final String sessionId;

  const LiveMatchInspectorDialog({super.key, required this.sessionId});

  @override
  State<LiveMatchInspectorDialog> createState() => _LiveMatchInspectorDialogState();
}

class _LiveMatchInspectorDialogState extends State<LiveMatchInspectorDialog> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _match;
  Timer? _refreshTimer;
  StreamSubscription<TelemetryEvent>? _telemetrySub;

  @override
  void initState() {
    super.initState();
    _fetchDetail();

    // Listen for real-time telemetry updates for this specific match
    _telemetrySub = SocketService.instance.events.listen((event) {
      if (!mounted) return;
      if (event.event == 'admin_live_match_updated' ||
          event.event == 'admin_player_connected' ||
          event.event == 'admin_player_disconnected' ||
          event.event == 'admin_player_reconnected') {
        _fetchDetail(silent: true);
      }
    });

    // Auto-refresh snapshot every 5 seconds as fallback
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) => _fetchDetail(silent: true));
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _telemetrySub?.cancel();
    super.dispose();
  }

  Future<void> _fetchDetail({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final res = await ApiService.getLiveMatchDetail(widget.sessionId);
      final data = asMap(asMap(res)['data']);
      if (mounted) {
        setState(() {
          _match = asMap(data['match']);
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final dialogWidth = math.min(size.width * 0.92, 980.0);
    final dialogHeight = math.min(size.height * 0.90, 780.0);

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.all(16),
      child: Container(
        width: dialogWidth,
        height: dialogHeight,
        padding: const EdgeInsets.all(20),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, size: 36, color: kRed),
                        const SizedBox(height: 10),
                        Text('Error: $_error', style: const TextStyle(color: kRed)),
                        const SizedBox(height: 12),
                        ElevatedButton(onPressed: () => _fetchDetail(), child: const Text('Retry')),
                      ],
                    ),
                  )
                : _buildContent(),
      ),
    );
  }

  Widget _buildContent() {
    final m = _match ?? {};
    final roomCode = asStr(m['roomCode']);
    final mode = asStr(m['mode']);
    final status = asStr(m['status']);
    final entryFee = asInt(m['entryFee'], 0);
    final prizePool = asInt(m['prizePool'], 0);
    final elapsedSec = asInt(m['elapsedSeconds'], 0);
    final diceState = asMap(m['diceState']);
    final remainingTime = asMap(m['currentTurnRemainingTime']);
    final players = asList(m['players']);
    final moves = asList(m['moveHistory']);
    final turnPlayerId = asStr(m['currentTurnPlayer']);
    final isSmall = MediaQuery.of(context).size.width < 768;

    return Column(
      children: [
        // Modal Header
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: kNavy.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.monitor_heart_rounded, color: kNavy, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text('Room: $roomCode', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: kNavy)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: _OnlineLiveArenaScreenState._getModeColor(mode).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          _OnlineLiveArenaScreenState._formatMode(mode),
                          style: TextStyle(
                            color: _OnlineLiveArenaScreenState._getModeColor(mode),
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      statusChip(status),
                    ],
                  ),
                  Text('Session ID: ${widget.sessionId}', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        const Divider(height: 24),

        // Scrollable Body
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Telemetry Cards
                _buildTelemetryCards(m, diceState, remainingTime, elapsedSec, entryFee, prizePool),
                const SizedBox(height: 16),

                // Main Stage: Mini Ludo Board + Players Grid
                if (isSmall) ...[
                  _buildBoardCard(players, turnPlayerId),
                  const SizedBox(height: 16),
                  _buildPlayersCard(players, turnPlayerId),
                ] else ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: _buildBoardCard(players, turnPlayerId)),
                      const SizedBox(width: 16),
                      Expanded(flex: 5, child: _buildPlayersCard(players, turnPlayerId)),
                    ],
                  ),
                ],

                const SizedBox(height: 16),

                // Move History Card
                _buildMoveHistoryCard(moves),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTelemetryCards(
    Map<String, dynamic> m,
    Map<String, dynamic> diceState,
    Map<String, dynamic> remainingTime,
    int elapsedSec,
    int entryFee,
    int prizePool,
  ) {
    final diceVal = diceState['lastDiceValue'];
    final remSec = asInt(remainingTime['remainingSeconds'], 0);
    final turnStatus = asStr(m['turnStatus'], 'WAITING_FOR_ROLL').replaceAll('WAITING_FOR_', '');

    return Row(
      children: [
        Expanded(
          child: _telemetryCard(
            label: 'Current Turn',
            value: turnStatus,
            icon: Icons.play_circle_outline,
            color: kBlue,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _telemetryCard(
            label: 'Dice State',
            value: diceVal != null ? 'Rolled: $diceVal' : 'Awaiting Roll',
            icon: Icons.casino_rounded,
            color: Colors.amber.shade800,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _telemetryCard(
            label: 'Turn Timer',
            value: remSec > 0 ? '${remSec}s' : '0s',
            icon: Icons.timer,
            color: remSec < 5 ? kRed : kGreen,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _telemetryCard(
            label: 'Prize Pool',
            value: '$prizePool Coins',
            icon: Icons.monetization_on,
            color: kPurple,
          ),
        ),
      ],
    );
  }

  Widget _telemetryCard({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: kBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE6ECF5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildBoardCard(List<dynamic> players, String turnPlayerId) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE6ECF5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.dashboard_rounded, size: 18, color: kNavy),
              SizedBox(width: 6),
              Text(
                'Live Board State',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: kNavy),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: AspectRatio(
              aspectRatio: 1.0,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 320, maxHeight: 320),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade400, width: 2),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 10, offset: const Offset(0, 4)),
                  ],
                ),
                child: CustomPaint(
                  painter: _MiniLudoBoardPainter(players: players),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlayersCard(List<dynamic> players, String turnPlayerId) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE6ECF5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.group_rounded, size: 18, color: kNavy),
              SizedBox(width: 6),
              Text(
                'Players & Tokens Telemetry',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: kNavy),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Column(
            children: players.map((p) {
              final pm = asMap(p);
              final pid = asStr(pm['playerId']);
              final isCurrentTurn = pid == turnPlayerId;
              final pColor = _OnlineLiveArenaScreenState._getPlayerColor(pm['color']);
              final tokens = asList(pm['tokens']);
              final isOnline = pm['socketConnected'] == true || asStr(pm['connectionStatus']) == 'online';

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isCurrentTurn ? pColor.withValues(alpha: 0.06) : kBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isCurrentTurn ? pColor.withValues(alpha: 0.5) : const Color(0xFFE6ECF5),
                    width: isCurrentTurn ? 1.5 : 1.0,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(color: pColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            asStr(pm['displayName'], 'Player'),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: (isOnline ? kGreen : kRed).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            isOnline ? 'Online' : 'Offline',
                            style: TextStyle(
                              color: isOnline ? kGreen : kRed,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (isCurrentTurn) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: kNavy,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text('Turn', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text('Score: ${pm['score'] ?? 0}  |  Tokens: ', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        Wrap(
                          spacing: 4,
                          children: tokens.map((t) {
                            final tm = asMap(t);
                            final step = asInt(tm['step'], -1);
                            final isHome = tm['isHome'] == true || step == 56;
                            final label = isHome ? 'Home' : (step == -1 ? 'Base' : 'Step $step');
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: isHome ? Colors.amber.shade200 : pColor.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'T${asInt(tm['tokenId']) + 1}: $label',
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: pColor),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildMoveHistoryCard(List<dynamic> moves) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE6ECF5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.history_rounded, size: 18, color: kNavy),
                  SizedBox(width: 6),
                  Text(
                    'Recent Moves History (Last 50)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: kNavy),
                  ),
                ],
              ),
              Text('${moves.length} moves', style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
            ],
          ),
          const SizedBox(height: 10),
          if (moves.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: Text('No move history recorded yet', style: TextStyle(color: Colors.grey))),
            )
          else
            Container(
              constraints: const BoxConstraints(maxHeight: 200),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: moves.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final move = asMap(moves[moves.length - 1 - index]); // Newest first
                  final player = asStr(move['player'], 'Player');
                  final action = asStr(move['action']);
                  final dice = move['diceValue'];
                  final prev = move['prevStep'];
                  final newS = move['newStep'];
                  final pts = asInt(move['pointsEarned'], 0);

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Text('#${moves.length - index}', style: const TextStyle(fontSize: 11, color: Colors.grey, fontFamily: 'monospace')),
                        const SizedBox(width: 8),
                        Text(player, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(color: kNavy.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(4)),
                          child: Text(action, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: kNavy)),
                        ),
                        const SizedBox(width: 8),
                        if (dice != null) Text('🎲 $dice', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                        if (prev != null && newS != null) Text('  (step $prev → $newS)', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        const Spacer(),
                        if (pts > 0) Text('+$pts pts', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kGreen)),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================================
// CUSTOM PAINTER: MINI LUDO BOARD VISUALIZER
// ============================================================================

class _MiniLudoBoardPainter extends CustomPainter {
  final List<dynamic> players;

  _MiniLudoBoardPainter({required this.players});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cellW = w / 15.0;
    final cellH = h / 15.0;

    final redPaint = Paint()..color = const Color(0xFFE53935);
    final greenPaint = Paint()..color = const Color(0xFF22B358);
    final yellowPaint = Paint()..color = const Color(0xFFFBC02D);
    final bluePaint = Paint()..color = const Color(0xFF1976D2);
    final whitePaint = Paint()..color = Colors.white;
    final borderPaint = Paint()
      ..color = const Color(0xFF424242)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // 1. Draw 4 Home Base Quadrants (6x6 cells each)
    // Red (Top-Left)
    canvas.drawRect(Rect.fromLTWH(0, 0, cellW * 6, cellH * 6), redPaint);
    canvas.drawRect(Rect.fromLTWH(cellW * 1, cellH * 1, cellW * 4, cellH * 4), whitePaint);

    // Green (Top-Right)
    canvas.drawRect(Rect.fromLTWH(cellW * 9, 0, cellW * 6, cellH * 6), greenPaint);
    canvas.drawRect(Rect.fromLTWH(cellW * 10, cellH * 1, cellW * 4, cellH * 4), whitePaint);

    // Blue (Bottom-Left)
    canvas.drawRect(Rect.fromLTWH(0, cellH * 9, cellW * 6, cellH * 6), bluePaint);
    canvas.drawRect(Rect.fromLTWH(cellW * 1, cellH * 10, cellW * 4, cellH * 4), whitePaint);

    // Yellow (Bottom-Right)
    canvas.drawRect(Rect.fromLTWH(cellW * 9, cellH * 9, cellW * 6, cellH * 6), yellowPaint);
    canvas.drawRect(Rect.fromLTWH(cellW * 10, cellH * 10, cellW * 4, cellH * 4), whitePaint);

    // 2. Draw Center Victory Triangles (3x3 cells in center: 6..8)
    final centerRect = Rect.fromLTWH(cellW * 6, cellH * 6, cellW * 3, cellH * 3);
    final centerP = Offset(w / 2, h / 2);

    // Red Left Triangle
    final redPath = Path()
      ..moveTo(centerRect.left, centerRect.top)
      ..lineTo(centerP.dx, centerP.dy)
      ..lineTo(centerRect.left, centerRect.bottom)
      ..close();
    canvas.drawPath(redPath, redPaint);

    // Green Top Triangle
    final greenPath = Path()
      ..moveTo(centerRect.left, centerRect.top)
      ..lineTo(centerP.dx, centerP.dy)
      ..lineTo(centerRect.right, centerRect.top)
      ..close();
    canvas.drawPath(greenPath, greenPaint);

    // Yellow Right Triangle
    final yellowPath = Path()
      ..moveTo(centerRect.right, centerRect.top)
      ..lineTo(centerP.dx, centerP.dy)
      ..lineTo(centerRect.right, centerRect.bottom)
      ..close();
    canvas.drawPath(yellowPath, yellowPaint);

    // Blue Bottom Triangle
    final bluePath = Path()
      ..moveTo(centerRect.left, centerRect.bottom)
      ..lineTo(centerP.dx, centerP.dy)
      ..lineTo(centerRect.right, centerRect.bottom)
      ..close();
    canvas.drawPath(bluePath, bluePaint);

    // 3. Draw Track Grid Outline
    for (int r = 0; r < 15; r++) {
      for (int c = 0; c < 15; c++) {
        // Only draw track cells (cross section)
        final isCorner = (r < 6 && c < 6) || (r < 6 && c > 8) || (r > 8 && c < 6) || (r > 8 && c > 8);
        final isCenter = (r >= 6 && r <= 8 && c >= 6 && c <= 8);
        if (!isCorner && !isCenter) {
          canvas.drawRect(Rect.fromLTWH(c * cellW, r * cellH, cellW, cellH), borderPaint);
        }
      }
    }

    // 4. Render Actual Tokens
    for (final p in players) {
      final pm = asMap(p);
      final pColorName = asStr(pm['color']).toLowerCase();
      final pColor = _OnlineLiveArenaScreenState._getPlayerColor(pColorName);
      final tokens = asList(pm['tokens']);

      for (final t in tokens) {
        final tm = asMap(t);
        final step = asInt(tm['step'], -1);
        final isHome = tm['isHome'] == true || step == 56;
        final tid = asInt(tm['tokenId'], 0);

        Offset tokenPos;
        if (isHome) {
          // Center home
          tokenPos = centerP;
        } else if (step == -1) {
          // In Base quadrant
          tokenPos = _getBaseTokenPosition(pColorName, tid, cellW, cellH);
        } else {
          // Along track: approximate step position around track
          tokenPos = _getTrackTokenPosition(pColorName, step, cellW, cellH, w, h);
        }

        // Draw Token Pin
        final tokenPaint = Paint()..color = pColor;
        canvas.drawCircle(tokenPos, cellW * 0.45, tokenPaint);
        canvas.drawCircle(tokenPos, cellW * 0.45, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);

        // Draw Token ID digit
        final textSpan = TextSpan(
          text: '${tid + 1}',
          style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800),
        );
        final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr)..layout();
        tp.paint(canvas, Offset(tokenPos.dx - tp.width / 2, tokenPos.dy - tp.height / 2));
      }
    }
  }

  Offset _getBaseTokenPosition(String color, int tokenId, double cellW, double cellH) {
    double baseCol = 2;
    double baseRow = 2;
    if (color.contains('green')) {
      baseCol = 11;
      baseRow = 2;
    } else if (color.contains('yellow')) {
      baseCol = 11;
      baseRow = 11;
    } else if (color.contains('blue')) {
      baseCol = 2;
      baseRow = 11;
    }

    final offsetX = (tokenId % 2 == 0 ? -0.8 : 0.8) * cellW;
    final offsetY = (tokenId < 2 ? -0.8 : 0.8) * cellH;
    return Offset(baseCol * cellW + offsetX, baseRow * cellH + offsetY);
  }

  Offset _getTrackTokenPosition(String color, int step, double cellW, double cellH, double w, double h) {
    // Standard Ludo Path has 56 steps per player.
    // Map step onto 15x15 board coordinate estimation.
    if (step >= 51) {
      // Home stretch towards center
      final homeStep = step - 50; // 1 to 5
      if (color.contains('red')) return Offset((1 + homeStep) * cellW + cellW / 2, 7 * cellH + cellH / 2);
      if (color.contains('green')) return Offset(7 * cellW + cellW / 2, (1 + homeStep) * cellH + cellH / 2);
      if (color.contains('yellow')) return Offset((13 - homeStep) * cellW + cellW / 2, 7 * cellH + cellH / 2);
      if (color.contains('blue')) return Offset(7 * cellW + cellW / 2, (13 - homeStep) * cellH + cellH / 2);
    }

    // Outer perimeter track estimation
    final angle = (step / 52.0) * 2 * math.pi;
    final radius = w * 0.35;
    return Offset(w / 2 + radius * math.cos(angle), h / 2 + radius * math.sin(angle));
  }

  @override
  bool shouldRepaint(covariant _MiniLudoBoardPainter oldDelegate) => true;
}
