import 'package:supabase_flutter/supabase_flutter.dart';

/// True for errors that mean "no connection" rather than "the server said no".
bool isOfflineError(Object error) {
  if (error is PostgrestException) {
    return false;
  }
  final String m = error.toString().toLowerCase();
  return m.contains('socketexception') ||
      m.contains('failed host lookup') ||
      m.contains('clientexception') ||
      m.contains('connection refused') ||
      m.contains('connection closed') ||
      m.contains('connection reset') ||
      m.contains('network is unreachable') ||
      m.contains('xmlhttprequest error') ||
      m.contains('failed to fetch') ||
      m.contains('timeoutexception') ||
      m.contains('handshakeexception') ||
      m.contains('connection abort') ||
      m.contains('connection timed out') ||
      m.contains('load failed') ||
      m.contains('authretryablefetchexception');
}
