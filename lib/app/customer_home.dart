part of 'full_app.dart';

class _CustomerHome extends StatefulWidget {
  const _CustomerHome({required this.api, required this.toggleTheme});
  final ApiClient api;
  final ValueChanged<Brightness> toggleTheme;

  @override
  State<_CustomerHome> createState() => _CustomerHomeState();
}

class _CustomerHomeState extends State<_CustomerHome> {
  late Future<List<_Json>> _cafes = _fetchCafes();
  _Json? _account;
  int _tab = 1;
  bool _signingOut = false;

  Future<List<_Json>> _fetchCafes() async =>
      _items(await widget.api.get('$_api/cafes'), 'cafes');

  Future<void> _reload() async {
    final future = _fetchCafes();
    setState(() {
      _cafes = future;
    });
    try {
      await future;
    } catch (_) {
      // The list displays the request error.
    }
  }

  Future<bool> _signIn() async {
    final session = await Navigator.of(context)
        .push<_Json>(MaterialPageRoute(builder: (_) => _AuthPage(widget.api)));
    if (!mounted || session == null) return false;
    widget.api.token = session['token'] as String;
    setState(() => _account = session['user'] as _Json);
    unawaited(_reload());
    return true;
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      try {
        await widget.api.delete('$_api/sessions/current');
      } on ApiError catch (error) {
        if (error.status != 401) rethrow;
      }
      widget.api.token = null;
      if (!mounted) return;
      setState(() {
        _account = null;
        _tab = 1;
      });
      await _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_message(error))));
      }
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _openCafe(_Json cafe) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            _CafeDetail(api: widget.api, initialCafe: cafe, signIn: _signIn),
      ),
    );
    if (mounted) unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final inset = width > 1000 ? (width - 960) / 2 : 20.0;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: inset,
        title: const _Wordmark(),
        actions: [
          if (_account == null && _tab != 3)
            TextButton(onPressed: _signIn, child: const Text('Sign in')),
          IconButton(
            tooltip: context.isDark
                ? 'Switch to light mode'
                : 'Switch to dark mode',
            onPressed: () => widget.toggleTheme(context.colors.brightness),
            icon: Icon(
              context.isDark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
            ),
          ),
          SizedBox(width: inset - 10),
        ],
      ),
      body: FutureBuilder<List<_Json>>(
        future: _cafes,
        builder: (context, snapshot) {
          if (_tab == 3) {
            return _AccountPage(
              key: ValueKey(_account?['id']),
              api: widget.api,
              account: _account,
              signIn: _signIn,
              signOut: _signingOut ? null : _signOut,
              onAccountChanged: (account) => setState(() => _account = account),
            );
          }
          if (_tab != 1 && _account == null) {
            return _PageList(
              children: [
                _heading(context),
                const SizedBox(height: 24),
                _Notice(
                  icon: _tab == 0
                      ? Icons.loyalty_outlined
                      : Icons.receipt_long_outlined,
                  title: 'Sign in to continue',
                  message: _tab == 0
                      ? 'Access your café memberships and member codes.'
                      : 'See points earned and rewards redeemed at your cafés.',
                  action: FilledButton(
                    onPressed: _signIn,
                    child: const Text('Sign in'),
                  ),
                ),
              ],
            );
          }

          final cafes = snapshot.data;
          final loading = snapshot.connectionState != ConnectionState.done;
          if (_tab == 2 && cafes != null && !snapshot.hasError) {
            return _CustomerActivity(
              key: ValueKey(_account!['id']),
              api: widget.api,
              cafes: cafes.where((cafe) => cafe['isMember'] == true).toList(),
              discover: () => _selectTab(1),
            );
          }
          final memberships = cafes
              ?.where((cafe) => cafe['isMember'] == true)
              .toList();
          final visible = _tab == 0 ? memberships : cafes;
          return _PageList(
            key: ValueKey(_tab),
            refresh: _reload,
            children: [
              if (_tab == 1) const _DiscoverHeader() else _heading(context),
              const SizedBox(height: 24),
              if (_tab == 1) const _SectionTitle('Participating cafés'),
              if (loading && visible == null)
                const Center(child: CircularProgressIndicator())
              else if (snapshot.hasError)
                _loadError(snapshot.error, _reload)
              else if (visible == null || visible.isEmpty)
                _Notice(
                  icon: Icons.local_cafe_outlined,
                  title: _tab == 0 ? 'No memberships yet' : 'No cafés to show',
                  message: _tab == 0
                      ? 'Explore participating cafés and join a loyalty program.'
                      : 'Check back for participating cafés.',
                  action: _tab == 0
                      ? OutlinedButton(
                          onPressed: () => _selectTab(1),
                          child: const Text('Discover cafés'),
                        )
                      : null,
                )
              else
                for (final cafe in visible) ...[
                  _CafeRow(
                    cafe,
                    showBalance: cafe['isMember'] == true,
                    open: () => _openCafe(cafe),
                  ),
                  const SizedBox(height: 9),
                ],
            ],
          );
        },
      ),
      bottomNavigationBar: ColoredBox(
        color: context.colors.surface,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: NavigationBar(
              backgroundColor: context.colors.surface,
              indicatorColor: context.colors.secondaryContainer,
              selectedIndex: _tab,
              onDestinationSelected: _selectTab,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.loyalty_outlined),
                  selectedIcon: Icon(Icons.loyalty),
                  label: 'My cafés',
                ),
                NavigationDestination(
                  icon: Icon(Icons.explore_outlined),
                  selectedIcon: Icon(Icons.explore),
                  label: 'Discover',
                ),
                NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  label: 'Activity',
                ),
                NavigationDestination(
                  icon: Icon(Icons.person_outline),
                  selectedIcon: Icon(Icons.person),
                  tooltip: 'Account & Statistics',
                  label: 'Account',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _selectTab(int index) {
    if (index == _tab) return;
    setState(() => _tab = index);
    unawaited(_reload());
  }

  Widget _heading(BuildContext context) => Text(
    _tab == 0 ? 'My cafés' : 'Activity',
    style: Theme.of(context).textTheme.displaySmall,
  );
}

class _DiscoverHeader extends StatelessWidget {
  const _DiscoverHeader();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 620;
      final image = ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: AspectRatio(
          aspectRatio: wide ? 1.7 : 2.05,
          child: Image.asset(
            'assets/coffee-counter.jpg',
            fit: BoxFit.cover,
            excludeFromSemantics: true,
          ),
        ),
      );
      final intro = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Discover cafés',
            style: Theme.of(context).textTheme.displaySmall,
          ),
          const SizedBox(height: 10),
          const Text(
            'Find a café, join its loyalty program, and earn rewards on your visits.',
          ),
        ],
      );
      return wide
          ? Row(
              children: [
                Expanded(child: intro),
                const SizedBox(width: 32),
                Expanded(flex: 2, child: image),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [intro, const SizedBox(height: 18), image],
            );
    },
  );
}

class _CustomerActivity extends StatefulWidget {
  const _CustomerActivity({
    super.key,
    required this.api,
    required this.cafes,
    required this.discover,
  });

  final ApiClient api;
  final List<_Json> cafes;
  final VoidCallback discover;

  @override
  State<_CustomerActivity> createState() => _CustomerActivityState();
}

class _CustomerActivityState extends State<_CustomerActivity> {
  int? _selected;

  List<_Json> _entries = [];
  int _balance = 0;
  String? _cursor;
  Object? _error;
  Object? _appendError;
  bool _loading = true;
  bool _loadingMore = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _CustomerActivity oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = _selected;
    if (current != null && !widget.cafes.any((cafe) => cafe['id'] == current)) {
      _selected = null;
      _load();
    } else if (oldWidget.cafes.isEmpty && widget.cafes.isNotEmpty) {
      _load();
    }
  }

  Future<void> _load({bool append = false}) async {
    final cafeId = _selected;
    if (append && (_loadingMore || _cursor == null)) return;
    final generation = append ? _generation : ++_generation;
    final cursor = append ? _cursor : null;
    setState(() {
      _loading = !append;
      _loadingMore = append;
      _error = null;
      _appendError = null;
    });
    try {
      final response = await widget.api.get(
        cafeId == null
            ? '$_api/me/activity'
            : '$_api/cafes/$cafeId/membership/activity',
        query: {'cursor': ?cursor},
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        final page = _items(response, 'activity');
        _entries = append ? [..._entries, ...page] : page;
        _balance = response['pointsBalance'] as int;
        _cursor = response['nextCursor'] as String?;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        if (append) {
          _appendError = error;
        } else {
          _error = error;
        }
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = _loadingMore = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => _PageList(
    width: 720,
    refresh: _load,
    children: [
      Text('Activity', style: Theme.of(context).textTheme.displaySmall),
      const SizedBox(height: 24),
      if (widget.cafes.isEmpty)
        _Notice(
          icon: Icons.receipt_long_outlined,
          title: 'No café memberships',
          message: 'Join a café to see your points activity here.',
          action: OutlinedButton(
            onPressed: widget.discover,
            child: const Text('Discover cafés'),
          ),
        )
      else ...[
        _ActivityFilter(
          cafes: widget.cafes,
          selected: _selected,
          onSelected: (id) {
            if (id == _selected) return;
            _selected = id;
            _load();
          },
        ),
        const SizedBox(height: 24),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_error != null)
          _loadError(_error, _load)
        else ...[
          _SectionTitle(
            _selected == null
                ? '$_balance points across all cafés'
                : '$_balance points',
          ),
          if (_entries.isEmpty)
            const _Notice(
              icon: Icons.receipt_long_outlined,
              title: 'No activity yet',
              message: 'Points from purchases and confirmed rewards will appear here.',
            ),
          for (final entry in _entries) ...[
            _ActivityRow(entry),
            Divider(height: 1, color: context.colors.outlineVariant),
          ],
          if (_appendError != null) _InlineError(_message(_appendError)),
          if (_cursor != null)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: OutlinedButton(
                onPressed: _loadingMore ? null : () => _load(append: true),
                child: Text(
                  _loadingMore
                      ? 'Loading…'
                      : _appendError == null
                      ? 'Load older activity'
                      : 'Try again',
                ),
              ),
            ),
        ],
      ],
    ],
  );
}

class _ActivityFilter extends StatelessWidget {
  const _ActivityFilter({
    required this.cafes,
    required this.selected,
    required this.onSelected,
  });

  final List<_Json> cafes;
  final int? selected;
  final ValueChanged<int?> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final border = BorderSide(color: colors.secondary, width: 1.15);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final label = selected == null
        ? 'None'
        : cafes.firstWhere((cafe) => cafe['id'] == selected)['name'] as String;

    Widget option(int? id, String name) => MenuItemButton(
      leadingIcon: Icon(
        id == selected ? Icons.check : Icons.circle_outlined,
        size: 17,
      ),
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(shape),
        backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused)) {
            return colors.secondaryContainer;
          }
          return null;
        }),
      ),
      onPressed: () => onSelected(id),
      child: Text(name),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Filter by café', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        MenuAnchor(
          crossAxisUnconstrained: false,
          style: MenuStyle(
            backgroundColor: WidgetStatePropertyAll(colors.surface),
            shape: WidgetStatePropertyAll(shape),
            side: WidgetStatePropertyAll(border),
            maximumSize: const WidgetStatePropertyAll(
              Size(double.infinity, 350),
            ),
            padding: const WidgetStatePropertyAll(EdgeInsets.all(5)),
          ),
          menuChildren: [
            option(null, 'None'),
            for (final cafe in cafes)
              option(cafe['id'] as int, cafe['name'] as String),
          ],
          builder: (context, controller, _) => OutlinedButton(
            style: OutlinedButton.styleFrom(
              shape: shape,
              side: border,
              backgroundColor: colors.surface,
            ),
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
            child: Row(
              children: [
                Icon(Icons.filter_list, color: colors.secondary, size: 19),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.onSurface),
                  ),
                ),
                Icon(Icons.expand_more, color: colors.secondary),
              ],
            ),
          ),
        ),
        if (selected == null)
          const Padding(
            padding: EdgeInsets.only(top: 7),
            child: Text('Showing activity from all cafés'),
          ),
      ],
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow(this.entry);
  final _Json entry;

  @override
  Widget build(BuildContext context) {
    final time = DateTime.parse(entry['createdAt'] as String).toLocal();
    final localizations = MaterialLocalizations.of(context);
    final delta = entry['delta'] as int;
    final earned = delta > 0;
    final cafe = entry['cafeName'] as String?;
    final date = localizations.formatMediumDate(time);
    final clock = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(time));
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      leading: Icon(
        earned ? Icons.add_circle_outline : Icons.redeem_outlined,
        color: earned ? context.positive : context.colors.primary,
      ),
      title: Text(entry['description'] as String),
      subtitle: Text([?cafe, date, clock].join(' · ')),
      trailing: Text(
        '${earned ? '+' : ''}$delta pts',
        style: TextStyle(
          color: earned ? context.positive : context.colors.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
