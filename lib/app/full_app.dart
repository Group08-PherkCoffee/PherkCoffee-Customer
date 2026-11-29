import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/api_client.dart';
import 'mobile_viewport.dart';
import 'design.dart';

part 'customer_home.dart';
part 'cafe_detail.dart';
part 'customer_widgets.dart';
part 'account_page.dart';

const _coffee = PherkColors.espresso;
const _paper = PherkColors.white;
const _gold = PherkColors.gold;
const _api = '/api/v1';

typedef _Json = Map<String, dynamic>;

class PherkCoffeeApplication extends StatelessWidget {
  const PherkCoffeeApplication({super.key, required this.api});
  final ApiClient api;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'PherkCoffee',
    theme: pherkTheme(tintChrome: true, compactNavigation: true),
    themeMode: ThemeMode.light,
    builder: (_, navigator) => MobileViewportGuard(child: navigator!),
    home: _CustomerHome(api: api),
  );
}

extension on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  Color get positive => const Color(0xFF206646);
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
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            const inset = EdgeInsets.all(16);
            return SingleChildScrollView(
              padding: inset,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.deflate(inset).maxHeight,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 456),
                    child: _SurfaceCard(
                      color: PherkColors.mocha,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _register ? 'Create an account' : 'Welcome back',
                            style: Theme.of(context).textTheme.displaySmall
                                ?.copyWith(color: PherkColors.coffeeInk),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _register ? 'Join cafés and start earning points.' : 'Sign in to use your memberships and rewards.',
                          ),
                          const SizedBox(height: 16),
                          AutofillGroup(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_register) ...[
                                  AuthField(
                                    'Name',
                                    dense: true,
                                    child: TextField(
                                      key: const Key('customer-auth-name'),
                                      controller: _name,
                                      enabled: !_busy,
                                      autofillHints: const [AutofillHints.name],
                                      textCapitalization:
                                          TextCapitalization.words,
                                      textInputAction: TextInputAction.next,
                                      decoration: InputDecoration(
                                        constraints: AuthField.inputConstraints,
                                        errorText: _fields['name'],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                AuthField(
                                  'Email',
                                  dense: true,
                                  child: TextField(
                                    key: const Key('customer-auth-email'),
                                    controller: _email,
                                    enabled: !_busy,
                                    autofillHints: const [AutofillHints.email],
                                    keyboardType: TextInputType.emailAddress,
                                    textInputAction: TextInputAction.next,
                                    decoration: InputDecoration(
                                      constraints: AuthField.inputConstraints,
                                      errorText: _fields['email'],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                AuthField(
                                  'Password',
                                  dense: true,
                                  child: TextField(
                                    key: const Key('customer-auth-password'),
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
                                      constraints: AuthField.inputConstraints,
                                      errorText: _fields['password'],
                                      helperText: _register
                                          ? 'At least 8 characters, including a capital and a number.'
                                          : null,
                                      helperMaxLines: 2,
                                      suffixIcon: IconButton(
                                        tooltip: _hidePassword
                                            ? 'Show password'
                                            : 'Hide password',
                                        onPressed: () => setState(
                                          () => _hidePassword = !_hidePassword,
                                        ),
                                        icon: Icon(
                                          _hidePassword
                                              ? Icons.visibility_outlined
                                              : Icons.visibility_off_outlined,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (_error != null && _fields.isEmpty)
                                  _InlineError(_error!),
                                const SizedBox(height: 16),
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
                                const SizedBox(height: 12),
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
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}
