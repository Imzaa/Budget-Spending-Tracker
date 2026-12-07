import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../design/app_motion.dart';
import '../design/app_theme.dart';

class BudgetMark extends StatelessWidget {
  const BudgetMark({super.key, this.size = 40, this.dark = false});
  final double size;
  final bool dark;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: dark ? AppColors.ink : AppColors.lime,
      borderRadius: BorderRadius.circular(size * .32),
    ),
    child: Transform.rotate(
      angle: -.15,
      child: Icon(
        Icons.auto_graph_rounded,
        color: dark ? AppColors.lime : AppColors.ink,
        size: size * .58,
      ),
    ),
  );
}

class SectionHeading extends StatelessWidget {
  const SectionHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
  });
  final String title;
  final String? subtitle;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
              ],
            ],
          ),
        ),
        ?action,
      ],
    ),
  );
}

class FriendlyEmptyState extends StatelessWidget {
  const FriendlyEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.color = AppColors.lavender,
  });
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  final Color color;
  @override
  Widget build(BuildContext context) => Reveal(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(26),
            ),
            child: Icon(icon, size: 32, color: AppColors.ink),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: AppColors.muted),
            ),
          ),
          if (action != null) ...[const SizedBox(height: 22), action!],
        ],
      ),
    ),
  );
}

class AuthLayout extends StatelessWidget {
  const AuthLayout({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      final form = Reveal(child: SafeArea(child: child));
      return Row(
        children: [
          if (wide)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Container(
                  padding: const EdgeInsets.all(40),
                  decoration: BoxDecoration(
                    color: AppColors.ink,
                    borderRadius: BorderRadius.circular(36),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          BudgetMark(),
                          SizedBox(width: 12),
                          Text(
                            'budget tracking',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      const Reveal(
                        child: Text(
                          'Your money.\nYour next\nbig thing.',
                          style: TextStyle(
                            fontSize: 54,
                            height: 1.12,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -2,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Less guesswork. More living.\nBuild better money habits, one day at a time.',
                        style: TextStyle(
                          color: Color(0xFFAEBDB0),
                          fontSize: 15,
                          height: 1.7,
                        ),
                      ),
                      const SizedBox(height: 30),
                      const Expanded(
                        flex: 2,
                        child: Center(child: _MoneyOrbit()),
                      ),
                      const Spacer(),
                      const Text(
                        'SPEND WITH CLARITY. SAVE WITH PURPOSE.',
                        style: TextStyle(
                          fontSize: 9,
                          letterSpacing: 1.6,
                          color: Color(0xFFAEBDB0),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(child: form),
        ],
      );
    },
  );
}

class _MoneyOrbit extends StatelessWidget {
  const _MoneyOrbit();
  @override
  Widget build(BuildContext context) => Reveal(
    delay: 180,
    child: SizedBox(
      width: 250,
      height: 210,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.rotate(
            angle: -.3,
            child: Container(
              width: 230,
              height: 130,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(80),
                border: Border.all(
                  color: AppColors.lime.withValues(alpha: .35),
                  width: 1,
                ),
              ),
            ),
          ),
          Transform.rotate(
            angle: .6,
            child: Container(
              width: 230,
              height: 130,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(80),
                border: Border.all(
                  color: AppColors.lime.withValues(alpha: .35),
                  width: 1,
                ),
              ),
            ),
          ),
          Container(
            width: 108,
            height: 108,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.lime,
            ),
            child: const Icon(
              Icons.north_east_rounded,
              color: AppColors.ink,
              size: 60,
            ),
          ),
          Positioned(
            right: 0,
            top: 10,
            child: Transform.rotate(
              angle: math.pi / 12,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.lavender,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Icon(
                  Icons.savings_outlined,
                  color: AppColors.ink,
                  size: 26,
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: AppColors.peach,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.auto_awesome_outlined,
                color: AppColors.ink,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
