import 'dart:math';

import 'package:flutter/widgets.dart';

import 'adapter.dart';
import 'engine.dart';
import 'places.dart';

/// The widget of a native ad or a banner. Made by `place.widget()`.
class AdView extends StatefulWidget {
  const AdView(
    this.place, {
    super.key,
    this.height,
    this.margin,
    this.radius = 0,
    this.background,
    this.loading,
  });

  final AdPlace place;
  final double? height;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? background;
  final Widget? loading;

  @override
  State<AdView> createState() => AdViewState();
}

class AdViewState extends State<AdView> with AutomaticKeepAliveClientMixin {
  late AdSlot _slot;

  /// Page views and lists throw away what is out of sight. The newest five ads
  /// stay, so a swipe back shows them again without a new request.
  static final List<AdViewState> _kept = [];

  @override
  bool get wantKeepAlive => _kept.contains(this);

  bool get isInSight =>
      mounted &&
      _slot.ad != null &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    _kept.add(this);
    if (_kept.length > 5) _kept.removeAt(0).updateKeepAlive();
    _slot = engine.slot(widget.place)..attach(this);
  }

  /// `first ? a.widget() : b.widget()` keeps this state and changes the place.
  @override
  void didUpdateWidget(AdView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final slot = engine.slot(widget.place);
    if (slot == _slot) return;
    _slot.detach(this);
    _slot = slot..attach(this);
  }

  @override
  void dispose() {
    _kept.remove(this);
    _slot.detach(this);
    super.dispose();
  }

  void refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final place = widget.place;
    final ad = _slot.ad as ViewAd?;
    if (!place.isOn || (ad == null && _slot.failedAt != null)) {
      return const SizedBox.shrink();
    }
    final size = place is NativePlace ? place.size : null;
    // 140 and 250 on a phone that is 690 high, more on a larger one.
    final screen = MediaQuery.sizeOf(context);
    final unit = min(screen.width / 1242, screen.height / 2688) * 2688 / 690;
    final height = widget.height ??
        switch (size) {
          NativeSize.small => max(140 * unit, ad?.height ?? 120),
          NativeSize.big => max(250 * unit, ad?.height ?? 230),
          NativeSize.full => double.infinity,
          null => ad?.height ?? 60,
        };
    Widget? child;
    if (ad == null) {
      child = widget.loading;
      if (size != null) {
        child ??= engine.nativeLoading?.call(size) ?? AdPlaceholder(size);
      }
    } else if (_slot.owner == this) {
      _slot.seen = true;
      // The SDK allows an ad in one widget only. With a global key it moves to
      // the widget that takes over, and is never in the tree twice.
      child = KeyedSubtree(key: GlobalObjectKey(ad), child: ad.build());
    }
    return Padding(
      padding: widget.margin ?? EdgeInsets.zero,
      child: ClipRRect(
        clipBehavior: widget.radius > 0 ? Clip.antiAlias : Clip.none,
        borderRadius: BorderRadius.circular(widget.radius),
        child: Container(
          width: double.infinity,
          height: height,
          color: widget.background ??
              (size == null ? null : engine.color('nativeBGColor')),
          child: child,
        ),
      ),
    );
  }
}

/// The shape of a native ad, softly pulsing, in the colours of the ad.
class AdPlaceholder extends StatefulWidget {
  const AdPlaceholder(this.size, {super.key});

  final NativeSize size;

  @override
  State<AdPlaceholder> createState() => _AdPlaceholderState();
}

class _AdPlaceholderState extends State<AdPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    lowerBound: 0.4,
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _pulse,
        child: CustomPaint(
          size: Size.infinite,
          painter: _Shape(
            engine.color('bodyTextColor').withValues(alpha: 0.18),
            widget.size != NativeSize.small,
          ),
        ),
      );
}

class _Shape extends CustomPainter {
  const _Shape(this.color, this.picture);

  final Color color;
  final bool picture;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 12.0;
    final paint = Paint()..color = color;
    void box(double left, double top, double width, double height) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, top, width, height),
            const Radius.circular(8),
          ),
          paint,
        );

    final wide = size.width - 2 * gap;
    final button = min(48.0, size.height * 0.3);
    final icon = min(56.0, size.height - button - 3 * gap);
    final top = picture ? size.height - button - icon - 2 * gap : gap;
    if (picture) box(gap, gap, wide, top - 2 * gap);
    box(gap, top, icon, icon);
    for (var line = 0; line < 3; line++) {
      final width = (wide - icon - gap) * (line == 0 ? 0.6 : 0.9);
      box(2 * gap + icon, top + line * icon / 3 + 2, width, icon / 3 - 6);
    }
    box(gap, size.height - button - gap, wide, button);
  }

  @override
  bool shouldRepaint(_Shape old) => old.color != color;
}
