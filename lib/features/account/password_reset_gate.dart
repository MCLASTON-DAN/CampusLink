import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers that someone signed in with a reset code or reset link and has
/// not chosen a new password yet.
///
/// While that is true, the router shows only "Choose a new password", so a
/// reset can never end half-done with the person dropped on Home. It is saved
/// on the device, so closing or reloading the page mid-reset brings them back
/// to the same form. It clears when the new password is saved, when they
/// cancel, or when they sign out.
class PasswordResetGate extends ChangeNotifier {
  PasswordResetGate._();
  static final instance = PasswordResetGate._();

  static const _key = 'campuslink.reset.pending';
  SharedPreferences? _prefs;
  String? _userId;

  /// Reads the saved state. Call once at start-up, before the first screen.
  void load(SharedPreferences prefs) {
    _prefs = prefs;
    _userId = prefs.getString(_key);
  }

  /// True when [userId] still has to choose a new password.
  bool pendingFor(String? userId) => userId != null && userId.isNotEmpty && userId == _userId;

  Future<void> start(String userId) async {
    if (_userId == userId) return;
    _userId = userId;
    notifyListeners();
    await _prefs?.setString(_key, userId);
  }

  Future<void> clear() async {
    if (_userId == null) return;
    _userId = null;
    notifyListeners();
    await _prefs?.remove(_key);
  }
}
