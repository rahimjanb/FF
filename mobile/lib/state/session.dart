import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../data/models.dart';
import '../data/repositories.dart';

/// [offline]: a saved session could not be checked because the server is unreachable; the app offers a retry
/// instead of the sign-in screen, and the session stays on the device.
enum SessionStatus { unknown, offline, signedOut, signedIn }

/// Owns the signed-in user. Screens choose the client or trainer experience from [user.role].
class SessionController extends ChangeNotifier {
  SessionController(this._auth, ApiClient api) {
    api.onSessionExpired = _endedByServer;
  }

  final AuthRepository _auth;
  SessionStatus status = SessionStatus.unknown;
  AuthUser? user;
  bool _signingOut = false;
  bool _endedNotice = false;

  /// True once after the server ended a signed-in session (expired, password changed elsewhere, blocked):
  /// the sign-in screen says so instead of appearing without a reason.
  bool takeSessionEndedNotice() {
    final notice = _endedNotice;
    _endedNotice = false;
    return notice;
  }

  void _endedByServer() {
    if (status == SessionStatus.signedIn && !_signingOut) _endedNotice = true;
    _expire();
  }

  /// Why the saved session could not be restored while [status] is [SessionStatus.offline].
  ApiException? offlineError;

  /// Restores a previous session from the stored refresh token.
  Future<void> restore() async {
    if (status == SessionStatus.offline) {
      status = SessionStatus.unknown; // the spinner while retrying
      notifyListeners();
    }
    offlineError = null;
    try {
      if (!await _auth.hasSavedSession()) {
        status = SessionStatus.signedOut;
      } else {
        user = await _auth.me();
        status = SessionStatus.signedIn;
      }
    } on ApiException catch (e) {
      user = null;
      // No connection (or a server failure) says nothing about the session: keep it and let the user retry.
      if (e.isTransient && await _auth.hasSavedSession()) {
        offlineError = e;
        status = SessionStatus.offline;
      } else {
        status = SessionStatus.signedOut;
      }
    } catch (_) {
      user = null;
      status = SessionStatus.signedOut;
    }
    notifyListeners();
  }

  Future<void> login(String phone, String password) async => _signIn(await _auth.login(phone, password));

  Future<void> register({
    required String phone,
    required String password,
    required String firstName,
    required String lastName,
  }) async => _signIn(await _auth.register(phone: phone, password: password, firstName: firstName, lastName: lastName));

  Future<void> changePassword(String current, String next) async {
    user = await _auth.changePassword(current, next);
    notifyListeners();
  }

  Future<void> logout() async {
    _signingOut = true;
    try {
      await _auth.logout();
    } finally {
      _signingOut = false;
    }
    _expire();
  }

  /// Deletes the client's account on the server, then signs out on this device.
  Future<void> deleteAccount(String password) async {
    await _auth.deleteAccount(password);
    _expire();
  }

  Future<void> _signIn(AuthUser u) async {
    if (u.role == 'Admin') {
      await _auth.logout();
      throw ApiException(403, 'admin_use_web', 'Admins use the web panel');
    }
    user = u;
    status = SessionStatus.signedIn;
    notifyListeners();
  }

  void _expire() {
    user = null;
    status = SessionStatus.signedOut;
    notifyListeners();
  }
}
