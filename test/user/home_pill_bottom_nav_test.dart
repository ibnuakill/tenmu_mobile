import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tenmu/core/theme_provider.dart';
import 'package:tenmu/screen/user/home/widgets/home_widgets.dart';

/// Kontrak nav owner: user biasa 4 tab, owner 5 tab dengan "Tempat Saya"
/// di index 2. Index 2 itulah yang di HomeScreen diarahkan ke ManagePlaceScreen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget wrap(Widget nav) {
    return ChangeNotifierProvider<ThemeProvider>(
      create: (_) => ThemeProvider(),
      child: MaterialApp(home: Scaffold(bottomNavigationBar: nav)),
    );
  }

  testWidgets('user biasa: tanpa tab "Tempat Saya"', (tester) async {
    await tester.pumpWidget(
      wrap(
        HomePillBottomNav(
          theme: ThemeProvider(),
          accent: const Color(0xFF1A7A6E),
          currentIndex: 0,
          onTap: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Beranda'), findsOneWidget);
    expect(find.text('Peta'), findsOneWidget);
    expect(find.text('AI'), findsOneWidget);
    expect(find.text('Profil'), findsOneWidget);
    expect(find.text('Tempat Saya'), findsNothing);
  });

  testWidgets('owner: ada tab "Tempat Saya" dan tap mengirim index 2', (
    tester,
  ) async {
    final tapped = <int>[];
    await tester.pumpWidget(
      wrap(
        HomePillBottomNav(
          theme: ThemeProvider(),
          accent: const Color(0xFF1A7A6E),
          currentIndex: 0,
          onTap: tapped.add,
          isOwner: true,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Tempat Saya'), findsOneWidget);

    await tester.tap(find.text('Tempat Saya'));
    await tester.pump();

    expect(tapped, <int>[2]);
  });
}
