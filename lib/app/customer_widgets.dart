part of 'full_app.dart';

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        Icons.local_cafe_outlined,
        color: PherkColors.coffeeAccent,
        size: 23,
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          'PherkCoffee',
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontSize: 22, color: PherkColors.coffeeInk),
        ),
      ),
    ],
  );
}

class _PageList extends StatelessWidget {
  const _PageList({
    required this.children,
    this.refresh,
    this.width = 960,
    super.key,
  });

  final List<Widget> children;
  final Future<void> Function()? refresh;
  final double width;

  @override
  Widget build(BuildContext context) {
    final list = LayoutBuilder(
      builder: (context, constraints) {
        final inset = constraints.maxWidth > width + 40
            ? (constraints.maxWidth - width) / 2
            : 20.0;
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(inset, 22, inset, 40),
          children: children,
        );
      },
    );
    return refresh == null
        ? list
        : RefreshIndicator(onRefresh: refresh!, child: list);
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(label, style: Theme.of(context).textTheme.headlineSmall),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title, message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => _SurfaceCard(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: PherkColors.coffeeAccent),
        const SizedBox(height: 12),
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: PherkColors.coffeeInk),
        ),
        const SizedBox(height: 5),
        Text(message),
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    ),
  );
}

class _InlineError extends StatelessWidget {
  const _InlineError(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Semantics(
      liveRegion: true,
      child: Text(message, style: TextStyle(color: context.colors.error)),
    ),
  );
}

Widget _loadError(Object? error, VoidCallback retry) => _Notice(
  icon: Icons.cloud_off_outlined,
  title: 'Couldn’t load this page',
  message: _message(error),
  action: OutlinedButton(onPressed: retry, child: const Text('Try again')),
);

String _message(Object? error) =>
    error is ApiError ? error.message : 'Check your connection and try again.';

List<_Json> _items(_Json data, String key) =>
    (data[key] as List<dynamic>).cast<_Json>();

class _CafeRow extends StatelessWidget {
  const _CafeRow(
    this.cafe, {
    required this.open,
    this.showBalance = false,
    this.landscape = false,
  });
  final _Json cafe;
  final VoidCallback open;
  final bool showBalance;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final location = cafe['location'] as String?;
    final details = Row(
      children: [
        if (!landscape) ...[
          _CafeArt(cafeId: cafe['id'] as int),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cafe['name'] as String,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (cafe['isAvailable'] == false)
                const Text('Temporarily unavailable'),
              if (location != null && location.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(location),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (showBalance)
          Text(
            '${cafe['pointsBalance']} pts',
            style: TextStyle(
              color: PherkColors.espresso,
              fontWeight: FontWeight.w700,
            ),
          ),
        Icon(Icons.chevron_right, color: PherkColors.stone, size: 20),
      ],
    );
    return _SurfaceCard.light(
      padding: EdgeInsets.zero,
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (landscape)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Image.asset(
                'assets/coffee-counter.jpg',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              ),
            ),
          Padding(padding: const EdgeInsets.all(16), child: details),
        ],
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({
    required this.child,
    this.color = PherkColors.smokedBrown,
    this.padding = const EdgeInsets.all(16),
  }) : onTap = null,
       dark = true;

  const _SurfaceCard.light({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
  }) : color = PherkColors.white,
       dark = false;

  final Widget child;
  final VoidCallback? onTap;
  final Color color;
  final bool dark;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    final surface = onTap == null
        ? content
        : InkWell(onTap: onTap, child: content);
    return Material(
      color: color,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: dark ? PherkColors.walnut : PherkColors.line),
      ),
      child: dark ? CoffeeInk(child: surface) : surface,
    );
  }
}

class _CafeArt extends StatelessWidget {
  const _CafeArt({required this.cafeId, this.size = 72});

  final int cafeId;
  final double? size;

  // The SVG has separate background, shading, and ink colours.
  static const palettes = <(Color, Color, Color)>[
    (Color(0xFFF1D6BC), Color(0xFFE4AB8C), Color(0xFF9F5039)),
    (Color(0xFFD9E5D7), Color(0xFFAAC7AF), Color(0xFF4D7760)),
    (Color(0xFFEBDDB8), Color(0xFFD4BB82), Color(0xFF80602F)),
    (Color(0xFFE4DBEA), Color(0xFFCAB6D1), Color(0xFF745780)),
    (Color(0xFFD5E2E8), Color(0xFFA9C5D0), Color(0xFF496E82)),
    (Color(0xFFEED8DA), Color(0xFFDAAFB6), Color(0xFF96525F)),
    (Color(0xFFE8DACA), Color(0xFFCDB297), Color(0xFF7D5D49)),
    (Color(0xFFE1E5C9), Color(0xFFBCC78E), Color(0xFF65703D)),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = palettes[(cafeId - 1) % palettes.length];
    final art = SvgPicture.asset(
      'assets/cafe-cup.svg',
      colorMapper: _CupColors(palette.$1, palette.$2, palette.$3),
      fit: size == null ? BoxFit.cover : BoxFit.contain,
      alignment: Alignment.center,
      excludeFromSemantics: true,
    );
    return SizedBox(width: size, height: size, child: art);
  }
}

class _CupColors extends ColorMapper {
  const _CupColors(this.background, this.shade, this.ink);

  final Color background, shade, ink;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => switch (color) {
    const Color(0xFFEFD6BD) => background,
    const Color(0xFFE4B391) => shade,
    const Color(0xFFAD5E43) => ink,
    _ => color,
  };

  @override
  bool operator ==(Object other) =>
      other is _CupColors &&
      background == other.background &&
      shade == other.shade &&
      ink == other.ink;

  @override
  int get hashCode => Object.hash(background, shade, ink);
}
