import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';

part 'customer_home.dart';
part 'cafe_detail.dart';
part 'customer_widgets.dart';
part 'account_page.dart';

const _coffee = Color(0xFF432A20);
const _rust = Color(0xFFAE4024);
const _cream = Color(0xFFF9F4EC);
const _paper = Color(0xFFFFFCF7);
const _green = Color(0xFF37745C);
const _muted = Color(0xFF6D574B);
const _line = Color(0xFFE6D9CB);
const _sand = Color(0xFFF0E3D4);
const _api = '/api/v1';

typedef _Json = Map<String, dynamic>;

class PherkCoffeeApplication extends StatefulWidget {
  const PherkCoffeeApplication({super.key, required this.api});

  final ApiClient api;

  @override
  State<PherkCoffeeApplication> createState() => _PherkCoffeeApplicationState();
}

class _PherkCoffeeApplicationState extends State<PherkCoffeeApplication> {
  late final _preferences = SharedPreferences.getInstance();
  ThemeMode _mode = ThemeMode.system;
  static const _themeKey = 'customer.darkMode';

  @override
  void initState() {
    super.initState();
    unawaited(_restoreTheme());
  }

  Future<void> _restoreTheme() async {
    try {
      final dark = (await _preferences).getBool(_themeKey);
      if (mounted && dark != null && _mode == ThemeMode.system) {
        setState(() => _mode = dark ? ThemeMode.dark : ThemeMode.light);
      }
    } on PlatformException {
      // The system appearance still works if local storage is unavailable.
    } on MissingPluginException {
      // Widget tests can run without a native preferences service.
    }
  }

  void _toggleTheme(Brightness brightness) {
    final dark = brightness == Brightness.light;
    setState(() => _mode = dark ? ThemeMode.dark : ThemeMode.light);
    unawaited(_saveTheme(dark));
  }

  Future<void> _saveTheme(bool dark) async {
    try {
      await (await _preferences).setBool(_themeKey, dark);
    } on PlatformException {
      // Keep the chosen appearance for this session.
    } on MissingPluginException {
      // Keep the chosen appearance for this session.
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'PherkCoffee',
    themeMode: _mode,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: _CustomerHome(api: widget.api, toggleTheme: _toggleTheme),
  );

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final background = dark ? const Color(0xFF101115) : _cream;
    final surface = dark ? const Color(0xFF191B21) : _paper;
    final foreground = dark ? const Color(0xFFF2F3F7) : _coffee;
    final muted = dark ? const Color(0xFFB9BFCC) : _muted;
    final accent = dark ? const Color(0xFFC0CAFF) : _rust;
    final outline = dark ? const Color(0xFF424754) : _line;
    final selection = dark ? const Color(0xFF333D61) : _sand;
    final scheme = ColorScheme.fromSeed(
      seedColor: dark ? accent : _rust,
      brightness: brightness,
      primary: accent,
      onPrimary: dark ? const Color(0xFF181F37) : Colors.white,
      secondary: dark ? const Color(0xFFBBC4D7) : _coffee,
      surface: surface,
      surfaceContainerLowest: dark ? const Color(0xFF0C0D10) : null,
      surfaceContainerLow: dark ? const Color(0xFF15171C) : null,
      surfaceContainer: dark ? const Color(0xFF1E2027) : null,
      surfaceContainerHigh: dark ? const Color(0xFF242731) : null,
      surfaceContainerHighest: dark ? const Color(0xFF2C303A) : null,
      onSurface: foreground,
      onSurfaceVariant: muted,
      outlineVariant: outline,
      secondaryContainer: selection,
      onSecondaryContainer: foreground,
      error: dark ? const Color(0xFFFFB4A5) : const Color(0xFF9F3325),
    );
    final base = ThemeData(colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: background,
      textTheme: base.textTheme.copyWith(
        displaySmall: TextStyle(
          fontFamily: 'Georgia',
          fontSize: 42,
          height: 1.06,
          fontWeight: FontWeight.w700,
          color: foreground,
        ),
        headlineSmall: TextStyle(
          fontFamily: 'Georgia',
          fontSize: 25,
          fontWeight: FontWeight.w700,
          color: foreground,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(
          color: muted,
          height: 1.35,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: foreground,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          side: BorderSide(color: outline),
        ),
      ),
    );
  }
}

extension on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get isDark => colors.brightness == Brightness.dark;
  Color get positive => isDark ? const Color(0xFF96CEB4) : _green;
}

class _AuthPage extends StatefulWidget {
  const _AuthPage(this.api);
  final ApiClient api;

  @override
  State<_AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<_AuthPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _register = false;
  bool _busy = false;
  bool _hidePassword = true;
  String? _error;
  Map<String, String> _fields = const {};

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _fields = const {};
    });
    final credentials = {
      'email': _email.text.trim(),
      'password': _password.text,
    };
    try {
      if (_register) {
        await widget.api.post('$_api/accounts', {
          'name': _name.text,
          ...credentials,
        });
        if (!mounted) return;
        setState(() => _register = false);
      }
      final session = await widget.api.post('$_api/sessions', credentials);
      if (mounted) Navigator.pop(context, session);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _fields = error is ApiError ? error.fields : const {};
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: const _Wordmark(),
        automaticallyImplyLeading: !_busy,
      ),
      body: _PageList(
        width: 480,
        children: [
          const SizedBox(height: 20),
          Text(
            _register ? 'Create an account' : 'Welcome back',
            style: Theme.of(context).textTheme.displaySmall,
          ),
          const SizedBox(height: 12),
          Text(
            _register
                ? 'Join cafés and start earning points.'
                : 'Sign in to use your memberships and rewards.',
          ),
          const SizedBox(height: 32),
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_register) ...[
                  TextField(
                    controller: _name,
                    enabled: !_busy,
                    autofillHints: const [AutofillHints.name],
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Name',
                      errorText: _fields['name'],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _email,
                  enabled: !_busy,
                  autofillHints: const [AutofillHints.email],
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'Email',
                    errorText: _fields['email'],
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: _hidePassword,
                  autofillHints: [
                    _register
                        ? AutofillHints.newPassword
                        : AutofillHints.password,
                  ],
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    errorText: _fields['password'],
                    helperText: _register
                        ? 'At least 8 characters, including a capital and a number.'
                        : null,
                    helperMaxLines: 2,
                    suffixIcon: IconButton(
                      tooltip: _hidePassword
                          ? 'Show password'
                          : 'Hide password',
                      onPressed: () =>
                          setState(() => _hidePassword = !_hidePassword),
                      icon: Icon(
                        _hidePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                if (_error != null && _fields.isEmpty) _InlineError(_error!),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(
                    _busy
                        ? 'Please wait…'
                        : _register
                        ? 'Create account'
                        : 'Sign in',
                  ),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _register = !_register;
                          _error = null;
                          _fields = const {};
                        }),
                  child: Text(
                    _register
                        ? 'Already have an account? Sign in'
                        : 'New to PherkCoffee? Create an account',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
