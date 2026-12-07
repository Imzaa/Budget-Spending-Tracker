import 'package:budget_tracking/auth/auth_screens.dart';
import 'package:budget_tracking/design/app_theme.dart';
import 'package:budget_tracking/widgets/app_navigation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('desktop sidebar is accessible beside the nested navigator', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    const paths = ['/', '/transactions', '/goals', '/settings'];
    final router = GoRouter(
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => ModernAppShell(shell: shell),
          branches: [
            for (var i = 0; i < paths.length; i++)
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: paths[i],
                    builder: (_, _) => Scaffold(body: Text('page-$i')),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(theme: buildAppTheme(), routerConfig: router),
    );
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel('Transactions').evaluate(), hasLength(1));
    tester.semantics.tap(find.semantics.byLabel('Transactions'));
    await tester.pumpAndSettle();
    expect(find.text('page-1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  for (final size in [const Size(320, 720), const Size(1440, 900)]) {
    testWidgets(
      'sign-in fits ${size.width.toInt()}px and retains typed input',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(theme: buildAppTheme(), home: const LoginScreen()),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), 'hello@example.com');
        await tester.enterText(fields.at(1), 'my-test-password');
        await tester.tap(find.byIcon(Icons.visibility_outlined));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(fields.at(0)).controller!.text,
          'hello@example.com',
        );
        expect(
          tester.widget<TextField>(fields.at(1)).controller!.text,
          'my-test-password',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'registration remains usable with large text and reduced motion',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.6),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const RegisterScreen(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Create account'));
      expect(find.byType(TextField), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
  );
}
