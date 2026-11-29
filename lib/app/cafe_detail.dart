part of 'full_app.dart';

class _CafeDetail extends StatefulWidget {
  const _CafeDetail({
    required this.api,
    required this.initialCafe,
    required this.signIn,
  });

  final ApiClient api;
  final _Json initialCafe;
  final Future<bool> Function() signIn;

  @override
  State<_CafeDetail> createState() => _CafeDetailState();
}

class _CafeDetailState extends State<_CafeDetail> with WidgetsBindingObserver {
  String get _path => '$_api/cafes/${widget.initialCafe['id']}';
  late Future<(_Json, List<_Json>)> _future = _fetch();
  bool _joining = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true &&
        MobileViewportGuard.isSupported(context)) {
      unawaited(_reload());
    }
  }

  Future<(_Json, List<_Json>)> _fetch() async {
    final cafe = (await widget.api.get(_path))['cafe'] as _Json;
    if (cafe['isAvailable'] == false) return (cafe, const <_Json>[]);
    try {
      return (cafe, _items(await widget.api.get('$_path/rewards'), 'rewards'));
    } on ApiError catch (error) {
      if (error.code != 'CAFE_UNAVAILABLE' || cafe['isMember'] != true) rethrow;
      // The café may expire between the detail and reward reads.
      final updated = (await widget.api.get(_path))['cafe'] as _Json;
      return (updated, const <_Json>[]);
    }
  }

  Future<void> _reload() async {
    final future = _fetch();
    setState(() {
      _future = future;
    });
    try {
      await future;
    } catch (_) {
      // The café page displays the request error.
    }
  }

  Future<void> _join() async {
    if (_joining) return;
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      if (widget.api.token == null && !await widget.signIn()) return;
      if (!mounted) return;
      await widget.api.post('$_path/membership');
      if (mounted) await _reload();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Café details'),
      actions: [
        IconButton(
          tooltip: 'Refresh café',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<(_Json, List<_Json>)>(
      future: _future,
      builder: (context, snapshot) {
        final (cafe, rewards) =
            snapshot.data ?? (widget.initialCafe, <_Json>[]);
        final location = cafe['location'] as String?;
        final description = cafe['description'] as String?;
        final member = cafe['isMember'] == true;
        final available = cafe['isAvailable'] != false;
        return _PageList(
          refresh: _reload,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                alignment: Alignment.bottomLeft,
                children: [
                  Positioned.fill(
                    child: _CafeArt(cafeId: cafe['id'] as int, size: null),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            PherkColors.espresso.withValues(alpha: .92),
                          ],
                          stops: const [.4, 1],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 174),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          heightFactor: 1,
                          child: Text(
                            cafe['name'] as String,
                            style: Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(color: PherkColors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (location != null && location.isNotEmpty)
              Text(location, style: Theme.of(context).textTheme.labelLarge),
            if (description != null && description.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(description),
            ],
            const SizedBox(height: 28),
            if (snapshot.hasError)
              _loadError(snapshot.error, _reload)
            else if (snapshot.connectionState != ConnectionState.done)
              const Center(child: CircularProgressIndicator())
            else
              Builder(
                builder: (context) {
                  final membership = member
                      ? _MemberPanel(
                          cafeName: cafe['name'] as String,
                          balance: cafe['pointsBalance'] as int,
                          showCode: !available
                              ? null
                              : () => _open(
                                  _MembershipCode(
                                    api: widget.api,
                                    path: _path,
                                    cafe: cafe,
                                  ),
                                ),
                        )
                      : _Notice(
                          icon: Icons.loyalty_outlined,
                          title: 'Join this café',
                          message: 'Show your member code at the counter to earn points on purchases.',
                          action: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FilledButton(
                                onPressed: _joining ? null : _join,
                                child: Text(
                                  _joining
                                      ? 'Joining…'
                                      : widget.api.token == null
                                      ? 'Sign in to join'
                                      : 'Join café',
                                ),
                              ),
                              if (_error != null) _InlineError(_error!),
                            ],
                          ),
                        );
                  final catalog = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _SectionTitle('Rewards'),
                      if (rewards.isEmpty)
                        const _Notice(
                          icon: Icons.redeem_outlined,
                          title: 'No rewards available',
                          message: 'Check back for new rewards from this café.',
                        ),
                      for (final reward in rewards) ...[
                        _RewardRow(
                          reward,
                          use: () => _open(
                            _RewardCode(
                              api: widget.api,
                              path: _path,
                              cafe: cafe,
                              reward: reward,
                            ),
                          ),
                        ),
                        Divider(
                          height: 1,
                          color: context.colors.outlineVariant,
                        ),
                      ],
                    ],
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      membership,
                      const SizedBox(height: 28),
                      if (available)
                        catalog
                      else
                        const _Notice(
                          icon: Icons.storefront_outlined,
                          title: 'Café temporarily unavailable',
                          message: 'Your points and activity are still available. Earning and redemption are paused.',
                        ),
                    ],
                  );
                },
              ),
          ],
        );
      },
    ),
  );
}

class _MemberPanel extends StatelessWidget {
  const _MemberPanel({
    required this.balance,
    required this.showCode,
    required this.cafeName,
  });
  final String cafeName;
  final int balance;
  final VoidCallback? showCode;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: PherkColors.roast,
      borderRadius: BorderRadius.circular(20),
    ),
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          cafeName,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: _paper),
        ),
        const SizedBox(height: 12),
        const Text('Points balance', style: TextStyle(color: _gold)),
        const SizedBox(height: 4),
        Text(
          '$balance',
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            color: _paper,
            fontSize: 38,
            fontFeatures: pherkNumerals,
          ),
        ),
        if (showCode != null) const SizedBox(height: 20),
        if (showCode != null)
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              backgroundColor: _gold,
              foregroundColor: _coffee,
            ),
            onPressed: showCode,
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Show member QR'),
          ),
      ],
    ),
  );
}

class _RewardRow extends StatelessWidget {
  const _RewardRow(this.reward, {required this.use});
  final _Json reward;
  final VoidCallback use;

  @override
  Widget build(BuildContext context) {
    final cost = reward['pointsCost'] as int;
    final description = reward['description'] as String?;
    final eligible = reward['eligibility'] == 'ELIGIBLE';
    final note = switch (reward['eligibility']) {
      'JOIN_REQUIRED' => 'Join to earn points',
      'INSUFFICIENT_POINTS' =>
        '${cost - (reward['pointsBalance'] as int)} more points needed',
      _ => null,
    };
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  reward['name'] as String,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (description != null) Text(description),
                const SizedBox(height: 4),
                Text(
                  '$cost points',
                  style: TextStyle(
                    color: eligible ? context.positive : colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (note != null) Text(note),
              ],
            ),
          ),
          const SizedBox(width: 16),
          if (eligible)
            Tooltip(
              message: 'Redeem',
              child: FilledButton(onPressed: use, child: const Text('Redeem')),
            )
          else
            const Tooltip(
              message: 'Reward locked',
              child: ExcludeSemantics(child: Icon(Icons.lock_outline_rounded)),
            ),
        ],
      ),
    );
  }
}

class _MembershipCode extends StatefulWidget {
  const _MembershipCode({
    required this.api,
    required this.path,
    required this.cafe,
  });
  final ApiClient api;
  final String path;
  final _Json cafe;

  @override
  State<_MembershipCode> createState() => _MembershipCodeState();
}

class _MembershipCodeState extends State<_MembershipCode> {
  late Future<_Json> _member = widget.api.get('${widget.path}/membership');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Member QR')),
    body: FutureBuilder<_Json>(
      future: _member,
      builder: (context, snapshot) => _PageList(
        width: 460,
        children: [
          _SectionTitle(widget.cafe['name'] as String),
          const Text('Show this code at the counter when you make a purchase.'),
          const SizedBox(height: 24),
          if (snapshot.connectionState != ConnectionState.done)
            const Center(child: CircularProgressIndicator())
          else if (snapshot.hasError)
            _loadError(
              snapshot.error,
              () => setState(() {
                _member = widget.api.get('${widget.path}/membership');
              }),
            )
          else
            _QrPanel(
              payload:
                  (snapshot.data!['membership'] as _Json)['qrPayload']
                      as String,
              footer: SelectableText(
                'Member ID · ${(snapshot.data!['membership'] as _Json)['memberId']}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    ),
  );
}

class _QrPanel extends StatelessWidget {
  const _QrPanel({required this.payload, required this.footer});
  final String payload;
  final Widget footer;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: context.colors.outlineVariant),
    ),
    child: Column(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 250),
          child: AspectRatio(
            aspectRatio: 1,
            child: QrImageView(
              data: payload,
              padding: const EdgeInsets.all(20),
              backgroundColor: Colors.white,
              semanticsLabel: 'Code for the café counter',
            ),
          ),
        ),
        const SizedBox(height: 16),
        footer,
      ],
    ),
  );
}

class _RewardCode extends StatefulWidget {
  const _RewardCode({
    required this.api,
    required this.path,
    required this.cafe,
    required this.reward,
  });
  final ApiClient api;
  final String path;
  final _Json cafe, reward;

  @override
  State<_RewardCode> createState() => _RewardCodeState();
}

class _RewardCodeState extends State<_RewardCode> with WidgetsBindingObserver {
  Timer? _timer;
  final _elapsed = Stopwatch();
  Duration _validFor = Duration.zero;
  Duration get _remaining => _validFor - _elapsed.elapsed;
  _Json? _code;
  String? _error;
  String? _statusError;
  String? _status;
  Future<_Json>? _balance;
  bool _checking = false;
  bool _loading = false;
  bool _supported = true;
  bool _foreground = true;
  int _ticks = 0;

  bool get _pending => _code != null && _status == null;
  bool get _visible => _supported && _foreground;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    unawaited(_generate());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final supported = MobileViewportGuard.isSupported(context);
    if (_supported == supported) return;
    _supported = supported;
    _updatePolling();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    _updatePolling();
  }

  void _updatePolling() {
    if (!_visible) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_pending) {
      _startPolling();
      unawaited(_check());
    }
  }

  void _startPolling() {
    if (!_visible || !_pending || _timer != null) return;
    _ticks = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {});
      if (++_ticks % 3 == 0 || _remaining <= Duration.zero) {
        unawaited(_check());
      }
    });
  }

  Future<void> _generate() async {
    if (_loading || _checking) return;
    _stopPolling();
    setState(() {
      _loading = true;
      _error = null;
      _statusError = null;
      _status = null;
      _code = null;
    });
    try {
      final transit = Stopwatch()..start();
      final code = await widget.api.post('${widget.path}/redemption-requests', {
        'rewardId': widget.reward['id'],
      });
      if (!mounted) return;
      final expires = DateTime.parse(code['expiresAt'] as String);
      final serverTime = DateTime.parse(code['serverTime'] as String);
      _validFor = expires.difference(serverTime) - transit.elapsed;
      _elapsed
        ..reset()
        ..start();
      setState(() => _code = code);
      _startPolling();
    } on ApiError catch (error) {
      if (mounted) {
        setState(() {
          if (_unusableStatuses.contains(error.code)) {
            _status = error.code;
          } else {
            _error = _message(error);
          }
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static const _unusableStatuses = {
    'CAFE_UNAVAILABLE',
    'REWARD_UNAVAILABLE',
    'REWARD_CHANGED',
    'INSUFFICIENT_POINTS',
    'REWARD_NOT_FOUND',
  };

  Future<void> _check() async {
    final code = _code;
    if (_checking || !_pending || !_visible || code == null) return;
    _checking = true;
    try {
      final response = await widget.api.get(
        '${widget.path}/redemption-requests/${code['requestId']}',
      );
      if (!mounted || !identical(code, _code)) return;
      final status = response['status'] as String;
      if (status != 'PENDING') _stopPolling();
      setState(() {
        _statusError = null;
        _status = status == 'PENDING' ? null : status;
        if (status == 'CONFIRMED') _balance = _loadBalance();
      });
    } on ApiError catch (error) {
      if (!mounted || !identical(code, _code)) return;
      if (error.status == 404) {
        _stopPolling();
        setState(() => _status = 'INVALID');
      } else {
        if (_remaining <= Duration.zero) _stopPolling();
        setState(
          () => _statusError = 'Could not check the reward status. Try again.',
        );
      }
    } finally {
      _checking = false;
    }
  }

  Future<_Json> _loadBalance() => widget.api.get('${widget.path}/membership');

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopPolling();
    _elapsed.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expired = _remaining.inMilliseconds <= 0;
    final rewardName =
        (_code?['rewardName'] ?? widget.reward['name']) as String;
    final pointsCost = _code?['pointsCost'] ?? widget.reward['pointsCost'];
    final seconds = (_remaining.inMilliseconds / 1000).ceil().clamp(0, 3600);
    return Scaffold(
      appBar: AppBar(title: const Text('Redeem reward')),
      body: _PageList(
        width: 460,
        children: [
          _SectionTitle(rewardName),
          Text('${widget.cafe['name']} · $pointsCost points'),
          const SizedBox(height: 24),
          if (_status == 'CONFIRMED')
            _Notice(
              icon: Icons.check_circle_outline,
              title: 'Reward redeemed',
              message: 'The café confirmed your reward.',
              action: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Back to café'),
              ),
            )
          else if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_error != null)
            _loadError(_error, _generate)
          else if (_status != null)
            _Notice(
              icon: Icons.timer_off_outlined,
              title: _status == 'EXPIRED'
                  ? 'Code expired'
                  : 'Reward unavailable',
              message: switch (_status) {
                'EXPIRED' => 'Get a new code to redeem this reward.',
                'CAFE_UNAVAILABLE' =>
                  'This café is temporarily unavailable for loyalty activity.',
                'REWARD_CHANGED' => 'This reward changed. Return to the café to see current requirements.',
                'INSUFFICIENT_POINTS' =>
                  'Your current balance is too low for this reward.',
                'REWARD_UNAVAILABLE' => 'This reward is currently paused.',
                _ => 'Return to the café to check current reward availability.',
              },
              action: FilledButton(
                onPressed: _status == 'EXPIRED'
                    ? _generate
                    : () => Navigator.pop(context),
                child: Text(
                  _status == 'EXPIRED' ? 'Get a new code' : 'Back to café',
                ),
              ),
            )
          else if (_code != null && !expired) ...[
            const Text(
              'Show this one-time code at the counter. Points are deducted when the barista confirms.',
            ),
            const SizedBox(height: 16),
            _QrPanel(
              payload: _code!['qrPayload'] as String,
              footer: Text(
                'Expires in ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontFeatures: pherkNumerals,
                  color: seconds <= 30
                      ? PherkColors.caramel
                      : PherkColors.espresso,
                ),
              ),
            ),
            TextButton(
              onPressed: () async {
                final currentCode = _code;
                if (currentCode == null) return;
                await Clipboard.setData(
                  ClipboardData(text: currentCode['qrPayload'] as String),
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Reward code copied')),
                  );
                }
              },
              child: const Text('Copy reward code'),
            ),
          ],
          if (_pending) ...[
            if (expired)
              const Text(
                'The QR display time elapsed. Check whether the café confirmed your reward.',
              ),
            if (_statusError case final message?) _InlineError(message),
            OutlinedButton(
              onPressed: _check,
              child: const Text('Check reward status'),
            ),
          ],
          if (_balance case final balance?)
            FutureBuilder<_Json>(
              future: balance,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _loadError(
                    snapshot.error,
                    () => setState(() {
                      _balance = _loadBalance();
                    }),
                  );
                }
                if (snapshot.data?['membership'] case {
                  'pointsBalance': final int points,
                }) {
                  return Text('Updated balance · $points points');
                }
                return const SizedBox.shrink();
              },
            ),
        ],
      ),
    );
  }
}
