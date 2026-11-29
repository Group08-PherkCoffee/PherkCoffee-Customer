part of 'full_app.dart';

class _AccountPage extends StatefulWidget {
  const _AccountPage({
    super.key,
    required this.api,
    required this.account,
    required this.signIn,
    required this.signOut,
    required this.onAccountChanged,
  });

  final ApiClient api;
  final _Json? account;
  final Future<bool> Function() signIn;
  final VoidCallback? signOut;
  final ValueChanged<_Json> onAccountChanged;

  @override
  State<_AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<_AccountPage> {
  late Future<_Json> _statistics = _fetch();

  Future<_Json> _fetch() => widget.api.get('$_api/me/statistics');

  Future<void> _refresh() async {
    final future = _fetch();
    setState(() {
      _statistics = future;
    });
    try {
      await future;
    } catch (_) {
      // The statistics section displays request errors.
    }
  }

  Future<void> _edit(_AccountEdit field) async {
    final result = await showDialog<_Json>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AccountDialog(
        api: widget.api,
        field: field,
        currentName: widget.account?['name'] as String?,
      ),
    );
    if (!mounted || result == null) return;
    if (field == _AccountEdit.name) widget.onAccountChanged(result);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            field == _AccountEdit.name ? 'Name updated' : 'Password changed',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return _PageList(
      width: 720,
      refresh: account == null ? null : _refresh,
      children: [
        const _SectionTitle('Account'),
        if (account == null)
          _Notice(
            icon: Icons.person_outline,
            title: 'Sign in to continue',
            message: 'Manage your account and see your loyalty statistics.',
            action: FilledButton(
              onPressed: widget.signIn,
              child: const Text('Sign in'),
            ),
          )
        else ...[
          _SurfaceCard.light(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AccountField(
                  label: 'Name',
                  value: account['name'] as String,
                  action: IconButton(
                    onPressed: () => _edit(_AccountEdit.name),
                    tooltip: 'Edit name',
                    icon: const Icon(Icons.edit_outlined, size: 20),
                  ),
                ),
                const Divider(height: 24, color: PherkColors.line),
                _AccountField(
                  label: 'Email',
                  value: account['email'] as String? ?? '',
                ),
                const Divider(height: 24, color: PherkColors.line),
                const _AccountField(label: 'Password', value: '••••••••'),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => _edit(_AccountEdit.password),
                    child: const Text('Change password'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                backgroundColor: PherkColors.walnut,
                foregroundColor: PherkColors.coffeeInk,
              ),
              onPressed: widget.signOut,
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('Sign out'),
            ),
          ),
          const SizedBox(height: 20),
          const _SectionTitle('Statistics'),
          FutureBuilder<_Json>(
            future: _statistics,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _loadError(snapshot.error, _refresh);
              }
              return _Statistics(snapshot.data!);
            },
          ),
        ],
      ],
    );
  }
}

class _AccountField extends StatelessWidget {
  const _AccountField({required this.label, required this.value, this.action});

  final String label, value;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            const SizedBox(height: 4),
            Text(value, style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
      ),
      ?action,
    ],
  );
}

class _Statistics extends StatelessWidget {
  const _Statistics(this.statistics);

  final _Json statistics;

  @override
  Widget build(BuildContext context) {
    final favorite = statistics['mostLoyalCafe'] as _Json?;
    final reward = statistics['mostExpensiveReward'] as _Json?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _StatTile(
                  icon: Icons.local_cafe_outlined,
                  value: statistics['cafesJoined'] as int,
                  title: 'Cafés joined',
                  color: PherkColors.mocha,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: _StatTile(
                  icon: Icons.stars_outlined,
                  value: statistics['pointsAcquired'] as int,
                  title: 'Points acquired',
                  color: PherkColors.umber,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: _StatTile(
                  icon: Icons.redeem_outlined,
                  value: statistics['rewardsRedeemed'] as int,
                  title: 'Rewards redeemed',
                  color: PherkColors.walnut,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text('Most loyal café', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (favorite == null)
          const _SurfaceCard.light(
            child: Text('Earn points at a café and it can appear here.'),
          )
        else
          _SurfaceCard.light(
            child: Row(
              children: [
                _CafeArt(cafeId: favorite['id'] as int, size: 52),
                const SizedBox(width: 12),
                Expanded(
                  child: _AccountField(
                    label: favorite['name'] as String,
                    value: '${favorite['pointsEarned']} points earned',
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 20),
        Text(
          'Most expensive reward',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (reward == null)
          const _SurfaceCard.light(
            child: Text('Your highest-cost redemption will appear here.'),
          )
        else
          _SurfaceCard.light(
            child: Row(
              children: [
                const Icon(Icons.redeem_outlined, color: PherkColors.caramel),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        reward['name'] as String,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${reward['cafeName']} · ${reward['pointsSpent']} points spent',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.value,
    required this.title,
    required this.color,
  });

  final IconData icon;
  final int value;
  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) => _SurfaceCard(
    color: color,
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 13),
    child: Column(
      children: [
        Icon(icon, color: PherkColors.coffeeAccent, size: 21),
        const SizedBox(height: 7),
        Text(
          MaterialLocalizations.of(context).formatDecimal(value),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: PherkColors.coffeeInk),
        ),
        const SizedBox(height: 4),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: PherkColors.coffeeMuted),
        ),
      ],
    ),
  );
}

enum _AccountEdit { name, password }

class _AccountDialog extends StatefulWidget {
  const _AccountDialog({
    required this.api,
    required this.field,
    this.currentName,
  });

  final ApiClient api;
  final _AccountEdit field;
  final String? currentName;

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  late final _value = TextEditingController(
    text: _editingName ? widget.currentName : null,
  );
  final _old = TextEditingController();
  final _confirmation = TextEditingController();
  bool get _editingName => widget.field == _AccountEdit.name;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _value.dispose();
    _old.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (!_editingName &&
        (_value.text.isEmpty || _value.text != _confirmation.text)) {
      setState(() => _error = 'Enter matching new passwords.');
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final _Json result;
      if (_editingName) {
        final response = await widget.api.patch('$_api/me', {
          'name': _value.text.trim(),
        });
        result = response['user'] as _Json;
      } else {
        await widget.api.post('$_api/me/password', {
          'oldPassword': _old.text,
          'newPassword': _value.text,
        });
        result = const {};
      }
      if (mounted) Navigator.pop(context, result);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _passwordField(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    List<String>? autofillHints,
    bool last = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(label, style: Theme.of(context).textTheme.titleSmall),
      ),
      const SizedBox(height: 8),
      Semantics(
        label: label,
        child: TextField(
          controller: controller,
          enabled: !_busy,
          obscureText: true,
          autofillHints: autofillHints,
          textInputAction: last ? TextInputAction.done : TextInputAction.next,
          onSubmitted: last ? (_) => _save() : null,
          decoration: const InputDecoration(contentPadding: EdgeInsets.all(16)),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      insetPadding: _editingName
          ? const EdgeInsets.symmetric(horizontal: 40, vertical: 24)
          : const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(_editingName ? 'Edit name' : 'Change password'),
      content: AutofillGroup(
        child: _editingName
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _value,
                    enabled: !_busy,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    decoration: const InputDecoration(labelText: 'Name'),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _save(),
                  ),
                  if (_error != null) _InlineError(_error!),
                ],
              )
            : SizedBox(
                width: 464,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _passwordField(
                      context,
                      label: 'Old password',
                      controller: _old,
                      autofillHints: const [AutofillHints.password],
                    ),
                    const SizedBox(height: 28),
                    _passwordField(
                      context,
                      label: 'New password',
                      controller: _value,
                      autofillHints: const [AutofillHints.newPassword],
                    ),
                    const SizedBox(height: 16),
                    _passwordField(
                      context,
                      label: 'Confirm new password',
                      controller: _confirmation,
                      last: true,
                    ),
                    if (_error != null) _InlineError(_error!),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Saving…' : 'Save'),
        ),
      ],
    ),
  );
}
