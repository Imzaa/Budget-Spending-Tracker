import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../design/app_theme.dart';
import 'design_components.dart';

class ModernAppShell extends StatelessWidget {
  const ModernAppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;
  static const _labels = ['Home', 'Transactions', 'Goals', 'Settings'];
  static const _icons = [
    Icons.space_dashboard_outlined,
    Icons.swap_vert_rounded,
    Icons.flag_outlined,
    Icons.tune_rounded,
  ];

  void _select(int index) =>
      shell.goBranch(index, initialLocation: index == shell.currentIndex);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 1000;
      return Scaffold(
        body: Row(
          // Paint navigation after the nested Navigator so BlockSemantics
          // in its route cannot hide the persistent sidebar controls.
          textDirection: TextDirection.rtl,
          children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1240),
                  child: shell,
                ),
              ),
            ),
            if (wide)
              Container(
                width: 238,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(right: BorderSide(color: AppColors.line)),
                ),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 30, 22, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            BudgetMark(),
                            SizedBox(width: 10),
                            Text(
                              'budget\ntracking',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 16,
                                height: 1.05,
                                letterSpacing: -.6,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 48),
                        const Padding(
                          padding: EdgeInsets.only(left: 14, bottom: 14),
                          child: Text(
                            'YOUR WORKSPACE',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                        for (var i = 0; i < 4; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _NavItem(
                              label: _labels[i],
                              icon: _icons[i],
                              selected: shell.currentIndex == i,
                              onTap: () => _select(i),
                              expanded: true,
                            ),
                          ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: AppColors.canvas,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.auto_awesome_outlined,
                                color: AppColors.green,
                              ),
                              SizedBox(height: 12),
                              Text(
                                'Small steps.\nBig possibilities.',
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 1.4,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.4,
                                ),
                              ),
                              SizedBox(height: 8),
                              Text(
                                'A little progress, every day.',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),
                        const Row(
                          children: [
                            Icon(
                              Icons.currency_exchange_rounded,
                              size: 14,
                              color: AppColors.muted,
                            ),
                            SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'MALAYSIAN RINGGIT',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 9,
                                  color: AppColors.muted,
                                  letterSpacing: 1.1,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 7, 16, 12),
                  child: Container(
                    height: 72,
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppColors.ink,
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.ink.withValues(alpha: .12),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        for (var i = 0; i < 4; i++)
                          Expanded(
                            child: _NavItem(
                              label: _labels[i],
                              icon: _icons[i],
                              selected: shell.currentIndex == i,
                              onTap: () => _select(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
        floatingActionButton: FloatingActionButton(
          tooltip: 'Scan a receipt',
          onPressed: () => context.pushNamed('scan'),
          child: const Icon(Icons.document_scanner_outlined),
        ),
      );
    },
  );
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.expanded = false,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final bool expanded;
  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final foreground = widget.selected || widget.expanded
        ? AppColors.ink
        : const Color(0xFFB6C4B8);
    return Semantics(
      selected: widget.selected,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: Duration(
            milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 260,
          ),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: widget.selected
                ? AppColors.lime
                : _hovered
                ? (widget.expanded ? AppColors.canvas : const Color(0xFF2E3B32))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(19),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(19),
              onTap: widget.onTap,
              child: Padding(
                padding: widget.expanded
                    ? const EdgeInsets.symmetric(horizontal: 16, vertical: 17)
                    : const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
                child: widget.expanded
                    ? Row(
                        children: [
                          Icon(widget.icon, color: foreground, size: 21),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Text(
                              widget.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: foreground,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AnimatedScale(
                            scale: widget.selected ? 1.08 : 1,
                            duration: Duration(
                              milliseconds:
                                  MediaQuery.disableAnimationsOf(context)
                                  ? 0
                                  : 240,
                            ),
                            child: Icon(
                              widget.icon,
                              color: foreground,
                              size: 21,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.label,
                            maxLines: 1,
                            style: TextStyle(
                              color: foreground,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
