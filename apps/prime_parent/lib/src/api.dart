import 'dart:convert';

import 'package:http/http.dart' as http;

/// The dashboard's /api/parent/* endpoints. Parents have no Supabase login: the app holds
/// a session token from redeeming an invite, and the server answers only for that
/// parent's own children.
abstract class ParentApi {
  Future<({String token, String studentName})> redeem({required String code, required String idLast4, required String label, String? currentToken});
  Future<Map<String, dynamic>> home(String token);
  Future<int> locate(String token, String deviceId);
  Future<void> signOut(String token);
}

/// The server said no (as opposed to "could not reach the server"). [code] is the
/// server's error word: invalid_code, code_used, code_expired, code_locked,
/// id_mismatch, signed_out, limit, not_linked, unavailable.
class ParentApiError implements Exception {
  ParentApiError(this.code, {this.status = 400, this.attemptsLeft});
  final String code;
  final int status;
  final int? attemptsLeft;

  bool get signedOut => code == 'signed_out';

  @override
  String toString() => 'ParentApiError($code)';
}

class HttpParentApi implements ParentApi {
  HttpParentApi({required this.baseUrl, http.Client? client}) : _client = client ?? http.Client();

  /// Built in with --dart-define=PRIMEPARENT_API=... (defaults to the live dashboard).
  static const defaultBaseUrl = String.fromEnvironment('PRIMEPARENT_API', defaultValue: 'https://primesecure-beta.vercel.app');

  final String baseUrl;
  final http.Client _client;
  static const _timeout = Duration(seconds: 30);

  Future<Map<String, dynamic>> _post(String action, {String? token, Map<String, dynamic>? body}) async {
    final res = await _client
        .post(
          Uri.parse('$baseUrl/api/parent/$action'),
          headers: {'content-type': 'application/json', if (token != null) 'authorization': 'Bearer $token'},
          body: jsonEncode(body ?? const {}),
        )
        .timeout(_timeout);
    Map<String, dynamic> json;
    try {
      json = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (_) {
      // Not our JSON (a captive Wi-Fi page, a proxy error...): treat like no connection.
      throw http.ClientException('Unexpected answer (${res.statusCode})');
    }
    if (res.statusCode >= 500) throw http.ClientException('Server busy (${res.statusCode})');
    final error = json['error'] as String?;
    if (error != null || res.statusCode >= 400) {
      throw ParentApiError(error ?? 'unavailable', status: res.statusCode, attemptsLeft: (json['attempts_left'] as num?)?.toInt());
    }
    return json;
  }

  @override
  Future<({String token, String studentName})> redeem({required String code, required String idLast4, required String label, String? currentToken}) async {
    final r = await _post('redeem', token: currentToken, body: {'code': code, 'id_last4': idLast4, 'label': label});
    return (token: r['token'] as String, studentName: (r['student_name'] as String?) ?? '');
  }

  @override
  Future<Map<String, dynamic>> home(String token) => _post('home', token: token);

  @override
  Future<int> locate(String token, String deviceId) async {
    final r = await _post('locate', token: token, body: {'device_id': deviceId});
    return ((r['locates_left'] as num?) ?? 0).toInt();
  }

  @override
  Future<void> signOut(String token) => _post('sign-out', token: token);
}

/// Words a parent can act on, in the PrimeSecure voice: warm, and always a next step.
String friendlyError(Object e, {String child = 'your child'}) {
  if (e is ParentApiError) {
    switch (e.code) {
      case 'invalid_code':
        return "We couldn't find that code. Check it against your WhatsApp invite: 12 letters and numbers (there is no 0, O, 1 or I).";
      case 'code_used':
        return "This code has already been used. If that wasn't you, ask the school for a new invite.";
      case 'code_expired':
        return 'This code has expired. Ask the school to send you a new invite; it only takes them a minute.';
      case 'code_locked':
        return 'This code is locked after too many tries. Ask the school for a new invite. We do this to keep your child safe.';
      case 'id_mismatch':
        final left = e.attemptsLeft;
        return "Those 4 characters don't match the national ID the PrimeBook was registered with."
            '${left == null ? '' : left == 0 ? ' The code is now locked: ask the school for a new invite.' : ' $left ${left == 1 ? 'try' : 'tries'} left.'}';
      case 'limit':
        return "You've used today's 3 Locate now requests for $child. The last known location is still shown, and you can ask again tomorrow.";
      case 'not_linked':
        return "This PrimeBook is no longer connected to your account. If that's unexpected, please talk to the school.";
      case 'signed_out':
        return 'You were signed out. Ask the school for a new invite to connect again.';
    }
    return 'Something went wrong on our side. Please try again in a few minutes.';
  }
  return "No connection right now. We'll keep trying, and everything you saw last stays here.";
}
