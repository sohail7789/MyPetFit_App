import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/pending_auth_action.dart';
import '../services/auth_service.dart';

class AuthProvider extends ChangeNotifier {
  static const _key = 'auth_state';

  /// Ends the Firebase and Google sessions.
  ///
  /// Injected only by tests, and resolved lazily at call time: reaching for
  /// [AuthService.instance] eagerly would touch `FirebaseAuth.instance` in
  /// every widget test that merely constructs a provider.
  final Future<void> Function()? _endSession;

  AuthProvider({@visibleForTesting Future<void> Function()? endSession})
      : _endSession = endSession;

  bool _isSignedIn = false;
  bool _isGuest = false;
  bool _isLoaded = false;
  String _username = '';
  String _email = '';
  String _firstName = '';
  String _lastName = '';
  PendingAuthAction? _pendingAction;

  bool get isSignedIn => _isSignedIn;

  /// Browsing without an account.
  ///
  /// A guest has **no** Firebase session — not an anonymous one, not a
  /// placeholder uid. That is the whole security model: every private
  /// Firestore and Storage path is keyed on `request.auth.uid`, so a guest
  /// simply has nothing to present, and [FirestoreService] raises
  /// [NotSignedInException] for any account read or write. Guest access is a
  /// routing decision, never an authentication one.
  ///
  /// Mutually exclusive with [isSignedIn]: signing in by any route ends it.
  bool get isGuest => _isGuest && !_isSignedIn;

  /// Neither signed in nor browsing as a guest — still at the front door.
  bool get isUnauthenticated => !_isSignedIn && !_isGuest;

  /// What a guest was doing when they were asked to sign in, if anything.
  ///
  /// See [PendingAuthAction] for why this lives in memory only.
  PendingAuthAction? get pendingAction => _pendingAction;

  /// True once the persisted session has been read from disk. The router
  /// waits for this before applying auth-gate redirects.
  bool get isLoaded => _isLoaded;
  String get username => _username;
  String get email => _email;
  String get firstName => _firstName;
  String get lastName => _lastName;
  String get displayName {
    final full = '$_firstName $_lastName'.trim();
    return full.isNotEmpty ? full : _username;
  }

  /// A stable id used to scope per-user persisted state (cart, pets, consent).
  String get userId => _email.isNotEmpty ? _email : _username;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        _isSignedIn = json['isSignedIn'] as bool? ?? false;
        // Restored so a guest who closes the app comes back to browsing
        // rather than to the sign-in wall. Only a flag: there is no guest
        // credential or identity to restore, because there never was one.
        _isGuest = !_isSignedIn && (json['isGuest'] as bool? ?? false);
        _username = json['username'] as String? ?? '';
        _email = json['email'] as String? ?? '';
        _firstName = json['firstName'] as String? ?? '';
        _lastName = json['lastName'] as String? ?? '';
      } catch (_) {
        // Corrupt payload — ignore and stay signed out.
      }
    }
    _isLoaded = true;
    notifyListeners();
  }

  /// Enters the app without an account.
  ///
  /// Creates nothing: no Firebase user, no anonymous session, no profile.
  /// The router lets a guest into the public surfaces and asks for an
  /// account at the point one is needed — see [requestSignIn].
  Future<void> continueAsGuest() async {
    if (_isSignedIn) return;
    _isGuest = true;
    _pendingAction = null;
    await _persist();
    notifyListeners();
  }

  /// Remembers what a guest was doing before they were sent to sign in.
  ///
  /// Replaces anything already pending: only the most recent intent is ever
  /// honoured, so a cancelled sign-in followed by a different request cannot
  /// replay the first one.
  void requestSignIn(PendingAuthAction action) {
    _pendingAction = action.hasSafeDestination ? action : null;
  }

  /// Removes and returns the pending action, so it runs exactly once.
  PendingAuthAction? takePendingAction() {
    final action = _pendingAction;
    _pendingAction = null;
    return action;
  }

  /// Drops the pending action — "Not now", or backing out of sign-in.
  void clearPendingAction() => _pendingAction = null;

  Future<void> signIn(
    String email,
    String password,
  ) async {
    final credential = await AuthService.instance.signIn(
      email: email,
      password: password,
    );

    final user = credential.user!;

    _isSignedIn = true;
    _isGuest = false;
    _email = user.email ?? '';
    _username = user.displayName ?? '';
    _firstName = '';
    _lastName = '';

    await _persist();
    notifyListeners();
  }

  Future<void> sendPasswordResetEmail(
      String email,
      ) async {
    await AuthService.instance.sendPasswordResetEmail(email);
  }


  Future<void> signInWithGoogle() async {
    final credential = await AuthService.instance.signInWithGoogle();

    final user = credential.user!;

    _isSignedIn = true;
    _isGuest = false;
    _email = user.email ?? '';

    final parts = (user.displayName ?? '').trim().split(' ');

    _firstName = parts.isNotEmpty ? parts.first : '';
    _lastName = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    _username = user.email?.split('@').first ?? '';

    await _persist();
    notifyListeners();
  }

  /// Signs in with Apple.
  ///
  /// Apple hands over a name only on the first authorisation, so the fields
  /// below fall back to whatever Firebase already holds for a returning user
  /// rather than blanking what is there. A relay address is a real address
  /// and is treated as one.
  Future<void> signInWithApple() async {
    final credential = await AuthService.instance.signInWithApple();

    final user = credential.user!;

    _isSignedIn = true;
    _isGuest = false;
    _email = user.email ?? '';

    final parts = (user.displayName ?? '').trim().split(' ')
      ..removeWhere((p) => p.isEmpty);

    _firstName = parts.isNotEmpty ? parts.first : '';
    _lastName = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    _username = user.email?.split('@').first ?? '';

    await _persist();
    notifyListeners();
  }

  Future<void> signUp({
    required String username,
    required String email,
    required String firstName,
    required String lastName,
    required String password,
  }) async {
    final credential = await AuthService.instance.signUp(
      username: username,
      email: email,
      firstName: firstName,
      lastName: lastName,
      password: password,
    );

    final user = credential.user!;

    _isSignedIn = true;
    _isGuest = false;
    _username = username.trim();
    _email = user.email ?? '';
    _firstName = firstName.trim();
    _lastName = lastName.trim();

    await _persist();

    notifyListeners();
  }


  /// Ends the session everywhere, not just on this screen.
  ///
  /// The fields below are what the UI reads; the *Firebase* session is what
  /// grants Firestore access. Clearing only the former left
  /// `FirebaseAuth.currentUser` signed in after a logout, so
  /// [FirestoreService] — which derives every path from that uid — could
  /// still read and write the previous account's records. On a shared device
  /// that is one person's health data reachable from another's session.
  ///
  /// The session is ended **first**, and a failure propagates without
  /// clearing the local fields: an app that says "signed out" while the
  /// session is alive is worse than one that reports it could not sign out.
  Future<void> signOut() async {
    await (_endSession ?? AuthService.instance.signOut)();

    _isSignedIn = false;
    _isGuest = false;
    _pendingAction = null;
    _username = '';
    _email = '';
    _firstName = '';
    _lastName = '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'isSignedIn': _isSignedIn,
        'isGuest': _isGuest && !_isSignedIn,
        'username': _username,
        'email': _email,
        'firstName': _firstName,
        'lastName': _lastName,
      }),
    );
  }
}

/// Shared validators reused by sign-in / sign-up screens.
class AuthValidators {
  static final _emailRegex = RegExp(r'^[\w.+-]+@[\w-]+\.[\w.-]+$');

  static String? required(String? v, {String field = 'This field'}) {
    if (v == null || v.trim().isEmpty) return '$field is required';
    return null;
  }

  static String? username(String? v) {
    final base = required(v, field: 'Username');
    if (base != null) return base;
    if (v!.trim().length < 3) return 'At least 3 characters';
    return null;
  }

  static String? email(String? v) {
    final base = required(v, field: 'Email');
    if (base != null) return base;
    if (!_emailRegex.hasMatch(v!.trim())) return 'Enter a valid email';
    return null;
  }

  static String? password(String? v) {
    final base = required(v, field: 'Password');
    if (base != null) return base;
    if (v!.length < 6) return 'At least 6 characters';
    return null;
  }
}
