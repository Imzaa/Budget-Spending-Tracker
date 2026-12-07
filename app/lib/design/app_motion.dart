import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Finite entrances keep forms stable and respect the system motion preference.
class Reveal extends StatelessWidget {
  const Reveal({super.key, required this.child, this.delay = 0});
  final Widget child;
  final int delay;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 550 + delay),
      curve: Interval(delay / (550 + delay), 1, curve: Curves.easeOutCubic),
      child: child,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 18 * (1 - value)),
          child: child,
        ),
      ),
    );
  }
}

class AnimatedMoney extends StatelessWidget {
  const AnimatedMoney({
    super.key,
    required this.value,
    this.style,
    this.prefix = 'RM ',
  });
  final double value;
  final TextStyle? style;
  final String prefix;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: value),
    duration: Duration(
      milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 850,
    ),
    curve: Curves.easeOutCubic,
    builder: (_, amount, _) => Text(
      '$prefix${NumberFormat('#,##0.00').format(amount)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style?.copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}
