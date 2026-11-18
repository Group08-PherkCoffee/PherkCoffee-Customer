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

class _CafeDetailState extends State<_CafeDetail> {
  String get _path => '$_api/cafes/${widget.initialCafe['id']}';
  late Future<(_Json, List<_Json>)> _future = _fetch();
  bool _joining = false;
  String? _error;

  Future<(_Json, List<_Json>)> _fetch() async {
    final result = await Future.wait([
      widget.api.get(_path),
      widget.api.get('$_path/rewards'),
    ]);
    return (result[0]['cafe'] as _Json, _items(result[1], 'rewards'));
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
    appBar: AppBar(title: const Text('Café details')),
    body: FutureBuilder<(_Json, List<_Json>)>(
      future: _future,
      builder: (context, snapshot) {
        final (cafe, rewards) =
            snapshot.data ?? (widget.initialCafe, <_Json>[]);
        final location = cafe['location'] as String?;
        final description = cafe['description'] as String?;
        final member = cafe['isMember'] == true;
        return _PageList(
          refresh: _reload,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: _CafeArt(cafeId: cafe['id'] as int, size: 88),
            ),
            const SizedBox(height: 16),
            if (location != null && location.isNotEmpty)
              Text(
                location,
                style: TextStyle(
                  color: context.colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            const SizedBox(height: 6),
            Text(
              cafe['name'] as String,
              style: Theme.of(context).textTheme.displaySmall,
            ),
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
              LayoutBuilder(
                builder: (context, constraints) {
                  final membership = member
                      ? _MemberPanel(
                          balance: cafe['pointsBalance'] as int,
                          showCode: () => _open(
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
                  return constraints.maxWidth >= 660
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 300, child: membership),
                            const SizedBox(width: 36),
                            Expanded(child: catalog),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            membership,
                            const SizedBox(height: 28),
                            catalog,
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
  const _MemberPanel({required this.balance, required this.showCode});
  final int balance;
  final VoidCallback showCode;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: context.isDark ? context.colors.surfaceContainerHigh : _coffee,
      borderRadius: BorderRadius.circular(16),
    ),
    padding: const EdgeInsets.all(22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Points balance',
          style: TextStyle(
            color: context.isDark ? context.colors.onSurfaceVariant : _sand,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$balance',
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            color: context.isDark ? context.colors.onSurface : _paper,
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.tonalIcon(
          style: FilledButton.styleFrom(
            backgroundColor: context.isDark ? context.colors.primary : _sand,
            foregroundColor: context.isDark
                ? context.colors.onPrimary
                : _coffee,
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
          IconButton.filledTonal(
            onPressed: eligible ? use : null,
            tooltip: eligible ? 'Redeem' : 'Reward locked',
            icon: const Icon(Icons.redeem_outlined),
            style: IconButton.styleFrom(
              minimumSize: const Size.square(48),
              backgroundColor: colors.secondaryContainer,
              foregroundColor: colors.primary,
            ),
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

class _RewardCodeState extends State<_RewardCode> {
  Timer? _timer;
  final _elapsed = Stopwatch();
  Duration _validFor = Duration.zero;
  Duration get _remaining => _validFor - _elapsed.elapsed;
  _Json? _code;
  String? _error;
  bool _confirmed = false;
  bool _checking = false;
  bool _loading = false;
  int _ticks = 0;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  Future<void> _generate() async {
    if (_loading) return;
    _timer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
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
      _ticks = 0;
      setState(() => _code = code);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        setState(() {});
        if (_remaining.inMilliseconds <= 0) {
          _timer?.cancel();
          unawaited(_check());
        } else if (++_ticks % 3 == 0) {
          unawaited(_check());
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _check() async {
    final code = _code;
    if (_checking || code == null || _confirmed) return;
    _checking = true;
    try {
      final status = await widget.api.get(
        '${widget.path}/redemption-requests/${code['requestId']}',
      );
      if (mounted &&
          identical(code, _code) &&
          status['status'] == 'CONFIRMED') {
        _timer?.cancel();
        setState(() => _confirmed = true);
      }
    } catch (_) {
      // The current code remains usable while a status check is offline.
    } finally {
      _checking = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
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
          if (_confirmed)
            _Notice(
              icon: Icons.check_circle_outline,
              title: 'Reward redeemed',
              message: 'Your points balance and activity have been updated.',
              action: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Back to café'),
              ),
            )
          else if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_error != null)
            _loadError(_error, _generate)
          else if (expired)
            _Notice(
              icon: Icons.timer_off_outlined,
              title: 'Code expired',
              message: 'Get a new code to redeem this reward.',
              action: FilledButton(
                onPressed: _generate,
                child: const Text('Get a new code'),
              ),
            )
          else if (_code != null) ...[
            const Text(
              'Show this one-time code at the counter. Points are deducted when the barista confirms.',
            ),
            const SizedBox(height: 16),
            _QrPanel(
              payload: _code!['qrPayload'] as String,
              footer: Text(
                'Expires in ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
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
        ],
      ),
    );
  }
}
