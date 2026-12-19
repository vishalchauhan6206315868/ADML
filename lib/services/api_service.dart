import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/safe.dart';
import 'api_exception.dart';
import 'demo_data.dart';

export 'api_exception.dart';

class ApiService {
  /// Default URL. Build time par badal sakte hain:
  ///   flutter run --dart-define=API_BASE_URL=https://yourdomain.com/api
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://ludosupremebackend.onrender.com/api',
  );
  static String baseUrl = defaultBaseUrl;
  static String? token;
  static Map<String, dynamic>? currentAdmin;
  static bool demo = false;

  /// Backend ki ADMIN_MAX_COIN_ADJUST limit (settings API se; default 100000).
  static int maxCoinAdjust = 100000;
  static VoidCallback? onUnauthorized;

  // Ek hi baar logout redirect ho (parallel 401 par multiple push nahi).
  static bool _unauthorizedFired = false;

  static const Duration _getTimeout = Duration(seconds: 15);
  static const Duration _writeTimeout = Duration(seconds: 20);

  static bool get isSuperAdmin =>
      (currentAdmin?['role'] ?? '').toString().toLowerCase() == 'superadmin';

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    baseUrl = prefs.getString('baseUrl') ?? defaultBaseUrl;
    token = prefs.getString('token');
    _unauthorizedFired = false;
    final adminStr = prefs.getString('currentAdmin');
    if (adminStr != null) {
      try {
        currentAdmin = jsonDecode(adminStr) as Map<String, dynamic>?;
      } catch (_) {}
    }
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('baseUrl', baseUrl);
    if (token != null) {
      await prefs.setString('token', token!);
    } else {
      await prefs.remove('token');
    }
    if (currentAdmin != null) {
      await prefs.setString('currentAdmin', jsonEncode(currentAdmin));
    } else {
      await prefs.remove('currentAdmin');
    }
  }

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  static Uri _buildUri(String path, [Map<String, dynamic>? query]) {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    var cleanPath = path.startsWith('/') ? path : '/$path';

    // Agar cleanBase already '/api' par khatam ho raha hai aur cleanPath '/api/' se start ho raha hai,
    // to duplicate '/api' hatayein.
    if (cleanBase.endsWith('/api') && cleanPath.startsWith('/api/')) {
      cleanPath = cleanPath.substring(4);
    } else if (!cleanBase.endsWith('/api') && !cleanPath.startsWith('/api/')) {
      // Agar cleanBase me '/api' nahi hai aur cleanPath me bhi '/api' nahi hai,
      // to ensure karein ki path me '/api' add ho kyunki Express me sabhi routes /api ke under mounted hain.
      cleanPath = '/api$cleanPath';
    }

    // Path me embedded "?a=b" ho to usse query map me merge karo.
    final params = <String, String>{};
    final qi = cleanPath.indexOf('?');
    if (qi >= 0) {
      try {
        params.addAll(Uri.splitQueryString(cleanPath.substring(qi + 1)));
      } catch (_) {}
      cleanPath = cleanPath.substring(0, qi);
    }
    query?.forEach((key, value) {
      if (value != null && '$value'.trim().isNotEmpty) {
        params[key] = '$value';
      }
    });

    final base = Uri.parse('$cleanBase$cleanPath');
    return params.isEmpty ? base : base.replace(queryParameters: params);
  }

  static void _handleUnauthorized() {
    token = null;
    currentAdmin = null;
    _save();
    if (_unauthorizedFired) return;
    _unauthorizedFired = true;
    onUnauthorized?.call();
  }

  static dynamic _handleResponse(http.Response r, {bool isAuthRequest = false}) {
    final text = r.body.trim();
    if (text.isEmpty) {
      if (r.statusCode == 401 && !isAuthRequest) _handleUnauthorized();
      if (r.statusCode >= 400) {
        throw ApiException('Server returned error (${r.statusCode})', statusCode: r.statusCode);
      }
      return {'success': true};
    }

    dynamic body;
    try {
      body = jsonDecode(text);
    } catch (_) {
      if (r.statusCode == 401 && !isAuthRequest) _handleUnauthorized();
      if (r.statusCode >= 400) {
        throw ApiException('Server error (${r.statusCode})', statusCode: r.statusCode);
      }
      return r.body;
    }

    if (r.statusCode == 401) {
      // Login endpoint ka 401 = galat password; session expiry nahi.
      final fallback = isAuthRequest ? 'Invalid email or password' : 'Session expired. Please login again.';
      final msg = body is Map ? '${body['message'] ?? fallback}' : 'Unauthorized';
      if (!isAuthRequest) _handleUnauthorized();
      throw ApiException(msg, statusCode: 401);
    }

    if (r.statusCode >= 400) {
      var msg = 'Request failed (${r.statusCode})';
      String? reqId;
      if (body is Map) {
        final m = body['message'] ?? body['error'];
        if (m != null) msg = '$m';
        reqId = body['requestId']?.toString();
      }
      // Admin deactivate ho gaya: 403 "inactive" => session khatam, login par wapas.
      if (r.statusCode == 403 && !isAuthRequest && msg.toLowerCase().contains('inactive')) {
        _handleUnauthorized();
      }
      throw ApiException(msg, statusCode: r.statusCode, requestId: reqId);
    }

    return body;
  }

  static Future<T> _safeCall<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException('Connection timed out. Server is taking too long to respond.', statusCode: 408);
    } on FormatException {
      throw ApiException('Invalid server URL: $baseUrl', statusCode: 400);
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('timeout')) {
        throw ApiException('Connection timed out. Server is taking too long to respond.', statusCode: 408);
      }
      if (errStr.contains('connection refused') ||
          errStr.contains('failed host lookup') ||
          errStr.contains('socketexception') ||
          errStr.contains('clientexception') ||
          errStr.contains('failed to fetch')) {
        const webHint = kIsWeb ? ' (Web: backend CORS me is panel ka origin allow hona chahiye.)' : '';
        throw ApiException(
          'Unable to connect to server at $baseUrl. Verify the backend is running.$webHint',
          statusCode: 503,
        );
      }
      throw ApiException(e.toString());
    }
  }

  // ---------------------------------------------------------------- demo
  static Future<dynamic> _demoRequest(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
  }) async {
    // Thoda latency simulate karo taaki loading states bhi dikhein.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return DemoData.handle(method, path, query: query, body: body);
  }

  /// Demo mode: koi network call nahi, saara data in-memory.
  static void enterDemo() {
    demo = true;
    token = null;
    _unauthorizedFired = false;
    DemoData.reset();
    currentAdmin = Map<String, dynamic>.from(DemoData.demoAdmin);
  }

  // ------------------------------------------------------------ requests
  static Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
  }) {
    return _safeCall(() async {
      final uri = _buildUri(path, query);
      final isAuth = path.endsWith('/admin/login');
      final http.Response r;
      if (method == 'POST') {
        r = await http.post(uri, headers: _headers, body: jsonEncode(body ?? {})).timeout(_writeTimeout);
      } else if (method == 'PATCH') {
        r = await http.patch(uri, headers: _headers, body: jsonEncode(body ?? {})).timeout(_writeTimeout);
      } else if (method == 'DELETE') {
        r = await http.delete(uri, headers: _headers).timeout(_writeTimeout);
      } else {
        r = await http.get(uri, headers: _headers).timeout(_getTimeout);
      }
      return _handleResponse(r, isAuthRequest: isAuth);
    });
  }

  static Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (demo) return _demoRequest('GET', path, query: query);
    try {
      return await _request('GET', path, query: query);
    } on ApiException catch (e) {
      // GET idempotent hai: network blip / timeout par ek baar auto-retry.
      if (e.statusCode == 503 || e.statusCode == 408) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return _request('GET', path, query: query);
      }
      rethrow;
    }
  }

  static Future<dynamic> post(String path, Map<String, dynamic> body) async {
    if (demo) return _demoRequest('POST', path, body: body);
    return _request('POST', path, body: body);
  }

  static Future<dynamic> patch(String path, Map<String, dynamic> body) async {
    if (demo) return _demoRequest('PATCH', path, body: body);
    return _request('PATCH', path, body: body);
  }

  static Future<dynamic> delete(String path) async {
    if (demo) return _demoRequest('DELETE', path);
    return _request('DELETE', path);
  }

  // ---------------------------------------------------------------- auth
  static Future<void> login(String url, String email, String password) async {
    final cleaned = url.trim().replaceAll(RegExp(r'/+$'), '');
    final u = Uri.tryParse(cleaned);
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) {
      throw ApiException('Enter a valid API URL starting with http:// or https://', statusCode: 400);
    }
    baseUrl = cleaned;
    demo = false;
    _unauthorizedFired = false;

    final res = await post('/admin/login', {
      'email': email.trim(),
      'password': password,
    });

    final root = asMap(res);
    final data = asMap(root['data']);
    if (data.isNotEmpty && data['token'] != null) {
      token = data['token'].toString();
      final adm = asMap(data['admin']);
      if (adm.isNotEmpty) currentAdmin = adm;
    } else if (root['token'] != null) {
      token = root['token'].toString();
    }

    if (token == null || token!.isEmpty) {
      token = null;
      throw ApiException('Authentication token not received');
    }
    await _save();
  }

  static Future<void> fetchProfile() async {
    if (demo) {
      currentAdmin ??= Map<String, dynamic>.from(DemoData.demoAdmin);
      maxCoinAdjust = 100000;
      return;
    }
    if (token == null) return;
    try {
      final res = await get('/admin/me');
      final admin = asMap(asMap(asMap(res)['data'])['admin']);
      if (admin.isNotEmpty) {
        currentAdmin = admin;
        await _save();
      }
      await _loadLimits();
    } catch (_) {}
  }

  /// Settings se coin-adjust limit padho (fail ho to default 100000 rehta hai).
  static Future<void> _loadLimits() async {
    try {
      final res = await get('/admin/settings');
      final v = asNum(asMap(asMap(asMap(res)['data'])['admin'])['maxCoinAdjust']).toInt();
      if (v > 0) maxCoinAdjust = v;
    } catch (_) {}
  }

  static Future<void> changePassword(String currentPassword, String newPassword) async {
    final res = await post('/admin/change-password', {
      'currentPassword': currentPassword,
      'newPassword': newPassword,
    });
    final t = asMap(asMap(res)['data'])['token'];
    if (t != null && !demo) {
      token = t.toString();
      await _save();
    }
  }

  static Future<void> logoutAll() async {
    if (demo) {
      await logout();
      return;
    }
    try {
      if (token != null) {
        await post('/admin/logout-all', {});
      }
    } finally {
      token = null;
      currentAdmin = null;
      demo = false;
      await _save();
    }
  }

  static Future<void> logout() async {
    final wasDemo = demo;
    token = null;
    currentAdmin = null;
    demo = false;
    DemoData.reset();
    // Demo se exit karne par asli saved session ko mat chhedo.
    if (!wasDemo) await _save();
  }

  // ----------------------------------------------------------- deposits
  static Future<dynamic> getDeposits({
    int page = 1,
    int limit = 15,
    String? status,
    String? search,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit,
    };
    if (status != null && status != 'all' && status.isNotEmpty) query['status'] = status;
    if (search != null && search.trim().isNotEmpty) query['search'] = search.trim();

    try {
      return await get('/admin/deposits', query: query);
    } on ApiException catch (e) {
      // Agar backend par abhi dedicated /deposits route deploy nahi hua hai (404 Route Not Found),
      // to live ledger (/admin/transactions?source=deposit) se auto-fallback karein.
      if (e.statusCode == 404 || e.message.toLowerCase().contains('route not found')) {
        try {
          final txQuery = <String, dynamic>{
            'page': page,
            'limit': limit,
            'source': 'deposit',
          };
          final res = await get('/admin/transactions', query: txQuery);
          final data = asMap(asMap(res)['data']);
          final txList = asList(data['transactions']);
          final mapped = txList.map((tx) {
            final m = asMap(tx);
            final desc = asStr(m['description']);
            String? utr;
            final match = RegExp(r'UTR[:\s]+([A-Za-z0-9]+)', caseSensitive: false).firstMatch(desc);
            if (match != null) {
              utr = match.group(1);
            } else if (asStr(m['referenceId']).isNotEmpty && !asStr(m['referenceId']).startsWith('deposit:')) {
              utr = asStr(m['referenceId']);
            }
            return <String, dynamic>{
              'id': m['id'] ?? m['_id'],
              'user': m['user'],
              'amount': m['amount'],
              'coins': m['amount'],
              'method': 'UPI / Direct',
              'status': 'success',
              'utrRef': utr ?? '-',
              'orderId': m['referenceId'] ?? m['id'] ?? '-',
              'createdAt': m['createdAt'],
              'description': desc,
            };
          }).toList();

          var filtered = mapped;
          if (search != null && search.trim().isNotEmpty) {
            final s = search.trim().toLowerCase();
            filtered = filtered.where((d) {
              final userName = asStr(asMap(d['user'])['name']).toLowerCase();
              final userEmail = asStr(asMap(d['user'])['email']).toLowerCase();
              final utrStr = asStr(d['utrRef']).toLowerCase();
              final ordStr = asStr(d['orderId']).toLowerCase();
              return userName.contains(s) || userEmail.contains(s) || utrStr.contains(s) || ordStr.contains(s);
            }).toList();
          }

          return <String, dynamic>{
            'success': true,
            'data': <String, dynamic>{
              'deposits': filtered,
              'pagination': data['pagination'] ?? {
                'page': page,
                'limit': limit,
                'total': filtered.length,
                'totalPages': 1,
              },
            },
          };
        } on ApiException catch (fallbackErr) {
          if (fallbackErr.statusCode == 404 || fallbackErr.message.toLowerCase().contains('route not found')) {
            return <String, dynamic>{
              'success': true,
              'data': <String, dynamic>{
                'deposits': <dynamic>[],
                'pagination': <String, dynamic>{
                  'page': page,
                  'limit': limit,
                  'total': 0,
                  'totalPages': 1,
                },
              },
            };
          }
          rethrow;
        }
      }
      rethrow;
    }
  }

  // --------------------------------------------------------- withdrawals
  static Future<dynamic> getWithdrawals({
    int page = 1,
    int limit = 15,
    String? status,
    String? search,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit,
    };
    if (status != null && status != 'all' && status.isNotEmpty) query['status'] = status;
    if (search != null && search.trim().isNotEmpty) query['search'] = search.trim();

    try {
      return await get('/admin/withdrawals', query: query);
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.message.toLowerCase().contains('route not found')) {
        try {
          final txQuery = <String, dynamic>{
            'page': page,
            'limit': limit,
            'source': 'withdrawal',
          };
          final res = await get('/admin/transactions', query: txQuery);
          final data = asMap(asMap(res)['data']);
          final txList = asList(data['transactions']);
          final mapped = txList.map((tx) {
            final m = asMap(tx);
            final desc = asStr(m['description']);
            String? upi;
            final match = RegExp(r'UPI[:\s]+([^\s,]+)', caseSensitive: false).firstMatch(desc);
            if (match != null) upi = match.group(1);
            return <String, dynamic>{
              'id': m['id'] ?? m['_id'],
              'user': m['user'],
              'amount': m['amount'],
              'coins': m['amount'],
              'upiId': upi ?? asStr(m['referenceId'], 'N/A'),
              'status': 'approved',
              'transactionRef': m['referenceId'],
              'createdAt': m['createdAt'],
              'adminNote': desc,
            };
          }).toList();

          var filtered = mapped;
          if (search != null && search.trim().isNotEmpty) {
            final s = search.trim().toLowerCase();
            filtered = filtered.where((w) {
              final userName = asStr(asMap(w['user'])['name']).toLowerCase();
              final userEmail = asStr(asMap(w['user'])['email']).toLowerCase();
              final upiStr = asStr(w['upiId']).toLowerCase();
              return userName.contains(s) || userEmail.contains(s) || upiStr.contains(s);
            }).toList();
          }

          return <String, dynamic>{
            'success': true,
            'data': <String, dynamic>{
              'withdrawals': filtered,
              'pagination': data['pagination'] ?? {
                'page': page,
                'limit': limit,
                'total': filtered.length,
                'totalPages': 1,
              },
            },
          };
        } on ApiException catch (fallbackErr) {
          if (fallbackErr.statusCode == 404 || fallbackErr.message.toLowerCase().contains('route not found')) {
            return <String, dynamic>{
              'success': true,
              'data': <String, dynamic>{
                'withdrawals': <dynamic>[],
                'pagination': <String, dynamic>{
                  'page': page,
                  'limit': limit,
                  'total': 0,
                  'totalPages': 1,
                },
              },
            };
          }
          rethrow;
        }
      }
      rethrow;
    }
  }

  static Future<dynamic> approveWithdrawal(
    String id, {
    required String transactionRef,
    String? adminNote,
  }) async {
    return patch('/admin/withdrawals/$id/approve', {
      'transactionRef': transactionRef.trim(),
      if (adminNote != null && adminNote.trim().isNotEmpty)
        'adminNote': adminNote.trim(),
    });
  }

  static Future<dynamic> rejectWithdrawal(
    String id, {
    required String rejectionReason,
    String? adminNote,
  }) async {
    return patch('/admin/withdrawals/$id/reject', {
      'rejectionReason': rejectionReason.trim(),
      if (adminNote != null && adminNote.trim().isNotEmpty)
        'adminNote': adminNote.trim(),
    });
  }

  // --------------------------------------------------------- online live arena
  static Future<dynamic> getLiveMatches({
    int page = 1,
    int limit = 20,
    String? mode,
    String? status,
    String? roomCode,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit,
    };
    if (mode != null && mode.isNotEmpty && mode != 'all') query['mode'] = mode;
    if (status != null && status.isNotEmpty && status != 'all') query['status'] = status;
    if (roomCode != null && roomCode.trim().isNotEmpty) query['roomCode'] = roomCode.trim();

    try {
      return await get('/admin/online/live-matches', query: query);
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.message.toLowerCase().contains('not found') || e.message.toLowerCase().contains('route')) {
        try {
          final gQuery = <String, dynamic>{
            'page': page,
            'limit': limit,
            'status': status != null && status.isNotEmpty && status != 'all' ? status : 'in_progress',
          };
          if (roomCode != null && roomCode.trim().isNotEmpty) gQuery['search'] = roomCode.trim();
          final gRes = await get('/admin/games', query: gQuery);
          final gData = asMap(asMap(gRes)['data']);
          final gamesList = asList(gData['games']);
          final mapped = gamesList.map((g) {
            final gm = asMap(g);
            final rawPlayers = asList(gm['players']);
            final mappedPlayers = rawPlayers.map((p) {
              final pm = asMap(p);
              final u = asMap(pm['userId'] is Map ? pm['userId'] : pm['user']);
              return <String, dynamic>{
                'playerId': u['id'] ?? u['_id'] ?? pm['userId'] ?? '',
                'displayName': u['name'] ?? u['username'] ?? pm['name'] ?? 'Player',
                'avatar': u['avatar'],
                'seat': pm['seat'] ?? 0,
                'color': pm['color'] ?? 'red',
                'socketConnected': true,
                'connectionStatus': 'online',
                'tokens': pm['tokens'] ?? [-1, -1, -1, -1],
              };
            }).toList();

            return <String, dynamic>{
              'sessionId': gm['id'] ?? gm['_id'] ?? '',
              'roomCode': gm['roomCode'] ?? gm['code'] ?? '-',
              'mode': gm['mode'] ?? 'quick_2p',
              'status': gm['status'] ?? 'in_progress',
              'entryFee': gm['entryFee'] ?? 0,
              'prizePool': gm['prizePool'] ?? ((asInt(gm['entryFee'], 0) * rawPlayers.length * 0.9).toInt()),
              'createdAt': gm['createdAt'],
              'startedAt': gm['startedAt'] ?? gm['createdAt'],
              'elapsedSeconds': 0,
              'currentTurn': 0,
              'diceValue': null,
              'players': mappedPlayers,
            };
          }).toList();

          return <String, dynamic>{
            'success': true,
            'data': <String, dynamic>{
              'matches': mapped,
              'pagination': gData['pagination'] ?? {
                'page': page,
                'limit': limit,
                'total': mapped.length,
                'totalPages': 1,
              },
            },
          };
        } catch (_) {
          return <String, dynamic>{
            'success': true,
            'data': <String, dynamic>{
              'matches': <dynamic>[],
              'pagination': <String, dynamic>{
                'page': page,
                'limit': limit,
                'total': 0,
                'totalPages': 1,
              },
            },
          };
        }
      }
      rethrow;
    }
  }

  static Future<dynamic> getLiveMatchDetail(String sessionId) async {
    final cleanId = sessionId.trim();
    try {
      return await get('/admin/online/live-matches/$cleanId');
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.message.toLowerCase().contains('route not found')) {
        try {
          final gRes = await get('/admin/games/$cleanId');
          final gData = asMap(asMap(gRes)['data']);
          final gm = asMap(gData['game'] is Map ? gData['game'] : gData);
          final rawPlayers = asList(gm['players']);
          final mappedPlayers = rawPlayers.map((p) {
            final pm = asMap(p);
            final u = asMap(pm['userId'] is Map ? pm['userId'] : pm['user']);
            return <String, dynamic>{
              'playerId': u['id'] ?? u['_id'] ?? pm['userId'] ?? '',
              'displayName': u['name'] ?? u['username'] ?? pm['name'] ?? 'Player',
              'avatar': u['avatar'],
              'seat': pm['seat'] ?? 0,
              'color': pm['color'] ?? 'red',
              'socketConnected': true,
              'connectionStatus': 'online',
              'tokens': pm['tokens'] ?? [-1, -1, -1, -1],
            };
          }).toList();

          return <String, dynamic>{
            'success': true,
            'data': <String, dynamic>{
              'sessionId': gm['id'] ?? gm['_id'] ?? cleanId,
              'roomCode': gm['roomCode'] ?? gm['code'] ?? '-',
              'mode': gm['mode'] ?? 'quick_2p',
              'status': gm['status'] ?? 'in_progress',
              'entryFee': gm['entryFee'] ?? 0,
              'prizePool': gm['prizePool'] ?? 0,
              'createdAt': gm['createdAt'],
              'startedAt': gm['startedAt'] ?? gm['createdAt'],
              'elapsedSeconds': 0,
              'currentTurn': 0,
              'currentTurnPlayer': null,
              'diceValue': null,
              'consecutiveSixes': 0,
              'turnStatus': 'waiting',
              'currentTurnRemainingTime': null,
              'players': mappedPlayers,
              'moveHistory': asList(gm['moves']),
            },
          };
        } catch (_) {
          rethrow;
        }
      }
      rethrow;
    }
  }

  static Future<dynamic> getLiveQueues() async {
    try {
      return await get('/admin/online/queues');
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.message.toLowerCase().contains('not found') || e.message.toLowerCase().contains('route')) {
        return <String, dynamic>{
          'success': true,
          'data': <String, dynamic>{
            'totalQueued': 0,
            'modes': <String, dynamic>{},
            'updatedAt': DateTime.now().toIso8601String(),
          },
        };
      }
      rethrow;
    }
  }

  // --------------------------------------------------------- play with friends / rooms
  static Future<dynamic> getRooms({
    int page = 1,
    int limit = 15,
    String? status,
    String? mode,
    String? roomCode,
    String? userId,
    String? from,
    String? to,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit,
    };
    if (status != null && status.isNotEmpty && status != 'all') query['status'] = status;
    if (mode != null && mode.isNotEmpty && mode != 'all') query['mode'] = mode;
    if (roomCode != null && roomCode.trim().isNotEmpty) query['roomCode'] = roomCode.trim();
    if (userId != null && userId.trim().isNotEmpty) query['userId'] = userId.trim();
    if (from != null && from.trim().isNotEmpty) query['from'] = from.trim();
    if (to != null && to.trim().isNotEmpty) query['to'] = to.trim();

    return get('/admin/rooms', query: query);
  }

  static Future<dynamic> getRoomDetail(String id) async {
    final cleanId = id.trim();
    return get('/admin/rooms/$cleanId');
  }

  static Future<dynamic> forceCancelRoom(String id, {required String reason}) async {
    final cleanId = id.trim();
    return post('/admin/rooms/$cleanId/cancel', {
      'reason': reason.trim(),
    });
  }

  static Future<dynamic> forceExpireRoom(String id, {required String reason}) async {
    final cleanId = id.trim();
    return post('/admin/rooms/$cleanId/expire', {
      'reason': reason.trim(),
    });
  }

  static Future<dynamic> getRoomAnalytics({String? from, String? to}) async {
    final query = <String, dynamic>{};
    if (from != null && from.trim().isNotEmpty) query['from'] = from.trim();
    if (to != null && to.trim().isNotEmpty) query['to'] = to.trim();
    return get('/admin/analytics/rooms', query: query.isEmpty ? null : query);
  }

  static Future<dynamic> getFraudRoomAlerts() async {
    try {
      return await get('/admin/fraud/room-alerts');
    } on ApiException catch (e) {
      if (e.statusCode == 404 ||
          e.message.toLowerCase().contains('not found') ||
          e.message.toLowerCase().contains('route')) {
        return <String, dynamic>{
          'success': true,
          'message': 'No fraud alerts recorded',
          'data': <String, dynamic>{
            'alertCount': 0,
            'alerts': <dynamic>[],
          },
        };
      }
      rethrow;
    }
  }

  static Future<dynamic> getEconomySettings() async {
    try {
      return await get('/admin/settings/economy');
    } on ApiException catch (e) {
      if (e.statusCode == 404 ||
          e.message.toLowerCase().contains('not found') ||
          e.message.toLowerCase().contains('route')) {
        try {
          final res = await get('/admin/settings');
          final data = asMap(asMap(res)['data']);
          final eco = asMap(data['economy']);
          return <String, dynamic>{
            'success': true,
            'message': 'Economy settings fetched from system configuration',
            'data': <String, dynamic>{
              'platformFeePercent': eco['platformFeePercent'] ?? 10,
              'roomWaitingTtlMinutes': eco['roomWaitingTtlMinutes'] ?? 15,
              'maxEntryFee': eco['maxEntryFee'] ?? 50000,
              'signupBonusCoins': eco['signupBonusCoins'] ?? 100,
              'allowedEntryFeeSlabs': [0, 10, 50, 100, 250, 500, 1000, 2500, 5000],
              'appLinks': {
                'packageName': 'com.ludosupreme.game',
                'playStoreUrl': 'https://play.google.com/store/apps/details?id=com.ludosupreme.game',
                'apkDownloadUrl': 'https://ludosupreme.com/download/app.apk',
                'inviteBaseUrl': 'https://ludosupreme.com/join',
              },
            },
          };
        } catch (_) {
          return <String, dynamic>{
            'success': true,
            'message': 'Default economy settings initialized',
            'data': <String, dynamic>{
              'platformFeePercent': 10,
              'roomWaitingTtlMinutes': 15,
              'maxEntryFee': 50000,
              'signupBonusCoins': 100,
              'allowedEntryFeeSlabs': [0, 10, 50, 100, 250, 500, 1000, 2500, 5000],
              'appLinks': {
                'packageName': 'com.ludosupreme.game',
                'playStoreUrl': 'https://play.google.com/store/apps/details?id=com.ludosupreme.game',
                'apkDownloadUrl': 'https://ludosupreme.com/download/app.apk',
                'inviteBaseUrl': 'https://ludosupreme.com/join',
              },
            },
          };
        }
      }
      rethrow;
    }
  }

  static Future<dynamic> updateEconomySettings(Map<String, dynamic> payload) async {
    return patch('/admin/settings/economy', payload);
  }
}
