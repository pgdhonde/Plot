import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/platform.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/vault_doors_layer.dart';
import 'categories_screen.dart';
import 'confirm_person_screen.dart';
import 'dashboard_screen.dart';
import 'emergency_kit_screen.dart';
import 'inbox_screen.dart';
import 'link_device_screen.dart';
import 'lock_screen.dart';
import 'more_screen.dart';
import 'partners_screen.dart';
import 'plans_screen.dart';
import 'recover_device_screen.dart';
import 'readiness_screen.dart';
import 'search_screen.dart';
import 'todo_screen.dart';

/// The app's frame, in the family prototype's style: Today, Kya Hai,
/// Family To-Do, Readiness and More. Phones get a bottom bar; wide windows
/// get the light left-hand menu and a header with search (Ctrl K), "+" and
/// the family switcher.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _subs = <StreamSubscription<Object>>[];

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    // Right after signup: choose a plan (ADR-018, in the app), then the
    // Emergency Kit once (ADR-006).
    if (state.pendingEmergencyKit) {
      Future<void> offer() async {
        if (!mounted || !state.pendingEmergencyKit) return;
        // Wait for the vault doors to finish opening first.
        if (state.doors.busy) {
          void whenOpen() {
            if (state.doors.busy) return;
            state.doors.removeListener(whenOpen);
            unawaited(offer());
          }

          state.doors.addListener(whenOpen);
          return;
        }
        // The home screen opens under the sign-up code screen, which closes
        // once the account is ready; open nothing on top of it before then.
        if (ModalRoute.of(context)?.isCurrent == false) {
          Future<void>.delayed(
              const Duration(milliseconds: 200), () => unawaited(offer()));
          return;
        }
        if (state.pendingSignupPlan) {
          await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const PlansScreen(atSignup: true),
          ));
          state.finishSignupPlan();
          if (!mounted || !state.pendingEmergencyKit) return;
        }
        final pw = state.signupPassword;
        // Shown once, saved or not; afterwards the banner reminds them.
        state.finishSignupKit();
        openEmergencyKit(context, password: pw, atSignup: true);
      }

      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(offer()));
    }
    // Push arrived while the app is open: show it like a normal notification.
    _subs.add(state.push.foreground.listen(
      (n) => state.reminders.showEvent(n.$1, n.$2),
    ));
    // Push tapped: shares and deliveries both land in the Inbox.
    _subs.add(state.push.opened.listen((kind) {
      if (!mounted) return;
      if (partnerPortalEnabled &&
          (kind == 'delivery' ||
              kind == 'delivery_expiring' ||
              kind == 'partner_connection' ||
              kind == 'partner_request')) {
        // ADR-017: partner documents and requests live in Partners.
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PartnersScreen(
              initialTab: switch (kind) {
            'partner_connection' => 4,
            'partner_request' => 2,
            _ => 1,
          }),
        ));
      } else if (kind == 'shared' ||
          kind == 'delivery' ||
          kind == 'delivery_expiring') {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const InboxScreen()),
        );
      } else if (kind == 'task' || kind == 'review') {
        // Assigned to me, or ready for my approval.
        state.loadActivities();
        setState(() => _index = _todo);
      } else if (kind == 'summary') {
        setState(() => _index = _todo);
      }
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _go(int i) => setState(() => _index = i);

  void _search() => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SearchScreen()),
      );

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final pages = [
      DashboardScreen(
        onOpenActivity: () => _go(_todo),
        onOpenRecords: () => _go(_records),
        // Readiness is no longer a tab: it opens as its own page.
        onOpenReadiness: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Family Readiness')),
                  body: const ReadinessScreen(),
                ))),
      ),
      CategoriesScreen(onOpenTodo: () => _go(_todo)),
      TodoScreen(onOpenRecords: () => _go(_records)),
      const MoreScreen(),
    ];
    // No keys on this device yet: only the unlock screen, nothing of the
    // family behind it (it isn't even loaded).
    if (state.cryptoRecoveryRequired) return const UnlockThisDeviceScreen();
    // A remembered tab that no longer exists (tabs changed): back to the last.
    if (_index >= pages.length) _index = pages.length - 1;
    final wide = MediaQuery.sizeOf(context).width >= 1060;
    final body = Column(
      children: [
        if (state.changedKeys.isNotEmpty) const _KeyChangedBanner(),
        if (state.needsEmergencyKit) const EmergencyKitBanner(),
        if (state.needsPasswordChecksOffer) const PasswordChecksOffer(),
        Expanded(child: pages[_index]),
      ],
    );

    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): _search,
      const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _search,
    };

    if (wide) {
      return LavenderPage(
          child: CallbackShortcuts(
        bindings: shortcuts,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Row(
              children: [
                _Rail(index: _index, onSelect: _go),
                Expanded(
                  child: Column(
                    children: [
                      _WideHeader(
                        dest: _destinations[_index],
                        onSearch: _search,
                      ),
                      Expanded(child: body),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ));
    }

    return LavenderPage(
        child: CallbackShortcuts(
      bindings: shortcuts,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          titleSpacing: 14,
          title: Row(
            children: [
              const _Logo(compact: true),
              const SizedBox(width: 10),
              if (state.activeFamily != null)
                Flexible(
                  child: _FamilyChip(
                    name: state.activeFamily!.name,
                    guest: state.activeFamily!.isGuest,
                  ),
                ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.search_rounded, size: 26),
              tooltip: 'Search',
              onPressed: _search,
            ),
            const Padding(
              padding: EdgeInsets.only(right: 12, left: 2),
              child: _PlusButton(size: 40),
            ),
          ],
        ),
        body: body,
        // White, rounded at the top, floating a little over the page.
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            boxShadow: [
              BoxShadow(
                  color: Color(0x1A6A4FE6),
                  blurRadius: 24,
                  offset: Offset(0, -6)),
            ],
          ),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            child: NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _go,
              destinations: [
                for (final d in _destinations)
                  NavigationDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: d.short,
                  ),
              ],
            ),
          ),
        ),
      ),
    ));
  }
}

/// The lavender page behind the home screens, with a faint wave.
class LavenderPage extends StatelessWidget {
  const LavenderPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: TijoriTheme.page),
      child: CustomPaint(painter: const _WavePainter(), child: child),
    );
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final soft = Paint()..color = const Color(0x59FFFFFF);
    final violet = Paint()..color = const Color(0x0F7B5CF0);
    // A wide white swell across the upper part of the page...
    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.16)
        ..cubicTo(w * 0.3, h * 0.08, w * 0.6, h * 0.30, w, h * 0.18)
        ..lineTo(w, h * 0.34)
        ..cubicTo(w * 0.65, h * 0.44, w * 0.35, h * 0.24, 0, h * 0.32)
        ..close(),
      soft,
    );
    // ...and a faint violet one lower down.
    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.70)
        ..cubicTo(w * 0.35, h * 0.62, w * 0.65, h * 0.82, w, h * 0.72)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      violet,
    );
  }

  @override
  bool shouldRepaint(covariant _WavePainter oldDelegate) => false;
}

const _todo = 2;
const _records = 1;

class _Dest {
  const _Dest(this.icon, this.selectedIcon, this.short, this.title,
      this.subtitle, this.eyebrow);
  final IconData icon;
  final IconData selectedIcon;
  final String short;
  final String title;
  final String subtitle;
  final String eyebrow;
}

const _destinations = [
  _Dest(Icons.home_outlined, Icons.home_rounded, 'Today', 'Today',
      'Your family compass', 'A little more certainty, every day'),
  _Dest(Icons.grid_view_outlined, Icons.grid_view_rounded, 'Kya Hai', 'Kya Hai',
      'Records · instructions · people', 'Everything we have'),
  _Dest(Icons.check_circle_outline, Icons.check_circle, 'To-Do',
      'Family To-Do',
      'All tasks · live progress', 'One step at a time'),
  _Dest(Icons.person_outline_rounded, Icons.person_rounded, 'Account',
      'Account',
      'Profile, security & privacy', 'You and your devices'),
];

class _Logo extends StatelessWidget {
  const _Logo({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/images/art_logo.png',
          width: compact ? 34 : 42,
          height: compact ? 34 : 42,
          // Decorative: the name beside it is what screen readers hear.
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 8),
        // Shrinks rather than overflowing a narrow space.
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                const TextSpan(children: [
                  TextSpan(text: 'tijori'),
                  TextSpan(
                      text: '.ai', style: TextStyle(color: TijoriTheme.accent)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: TextStyle(
                  fontSize: compact ? 20 : 25,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.2,
                  color: const Color(0xFF20293D),
                ),
              ),
              if (!compact) ...[
                const SizedBox(height: 5),
                const Text('THE FAMILY EXPERIENCE',
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: TextStyle(
                        fontSize: 8,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFA49CC0))),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _FamilyChip extends StatelessWidget {
  const _FamilyChip({required this.name, this.guest = false});

  final String name;

  /// Someone else's family: shown with an eye, as it is view-only.
  final bool guest;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => showFamilySwitcher(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(
                color: Color(0x146A4FE6), blurRadius: 12, offset: Offset(0, 3)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (guest) ...[
              const Icon(Icons.visibility_outlined,
                  size: 14, color: Color(0xFF61488A)),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                '$name family',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF3A4561),
                ),
              ),
            ),
            const Icon(Icons.expand_more, size: 17, color: Color(0xFF3A4561)),
          ],
        ),
      ),
    );
  }
}

/// The rounded violet "+" — add something important.
class _PlusButton extends StatelessWidget {
  const _PlusButton({this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.34);
    return Tooltip(
      message: 'Add something important',
      child: InkWell(
        borderRadius: radius,
        onTap: () => showQuickAdd(context),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            gradient: TijoriTheme.glyph,
            borderRadius: radius,
            boxShadow: const [
              BoxShadow(
                  color: Color(0x4D6A4FE6),
                  blurRadius: 16,
                  offset: Offset(0, 6)),
            ],
          ),
          child: Icon(Icons.add_rounded,
              color: Colors.white, size: size * 0.62),
        ),
      ),
    );
  }
}

/// The light left-hand menu on wide screens.
class _Rail extends StatelessWidget {
  const _Rail({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    Widget divider(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 24, 12, 9),
          child: Text(text,
              style: const TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFA1A8B5))),
        );
    Widget item(int i) {
      final d = _destinations[i];
      final on = i == index;
      return Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Material(
          color: on ? TijoriTheme.softAccent : Colors.transparent,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => onSelect(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Icon(on ? d.selectedIcon : d.icon,
                      size: 21,
                      color: on ? TijoriTheme.accent : const Color(0xFF8A84A0)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(d.title,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: on
                                    ? TijoriTheme.accentInk
                                    : const Color(0xFF5F5A75))),
                        Text(d.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10,
                                color: on
                                    ? const Color(0xFF8B7BD0)
                                    : const Color(0xFFA6A1B8))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: 242,
      decoration: const BoxDecoration(
        color: TijoriTheme.glass,
        border: Border(right: BorderSide(color: TijoriTheme.glassEdge)),
        boxShadow: TijoriTheme.cardShadow,
      ),
      padding: const EdgeInsets.fromLTRB(14, 28, 14, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: _Logo(),
          ),
          const SizedBox(height: 18),
          Expanded(
            child: ListView(
              children: [
                divider('YOUR SPACE'),
                item(0),
                item(1),
                item(2),
                divider('YOU'),
                // Every tab after the first three (today: Account).
                for (var i = 3; i < _destinations.length; i++) item(i),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: [Color(0xFFF0EBFF), Color(0xFFFFF7F2)]),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE6DFFB)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Image.asset('assets/images/art_plan.png',
                      width: 64, height: 64, excludeFromSemantics: true),
                ),
                const SizedBox(height: 6),
                const Text('Every detail matters.',
                    style: TextStyle(
                        fontWeight: FontWeight.w800, color: Color(0xFF2D3657))),
                const SizedBox(height: 5),
                const Text(
                  'From what you own to what your loved ones need to know.',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF747E98)),
                ),
                const SizedBox(height: 11),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 38),
                  ),
                  onPressed: () => showQuickAdd(context),
                  // Size set on the text, so it keeps the theme's font: a
                  // button text style without a font drew nothing on the web.
                  child: const Text('+ Add something important',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text('●  Encrypted on your device',
              style: TextStyle(fontSize: 9.5, color: Color(0xFF9CA5B5))),
        ],
      ),
    );
  }
}

/// The frosted header above wide screens: where you are, search, add and
/// the family switcher.
class _WideHeader extends StatelessWidget {
  const _WideHeader({required this.dest, required this.onSearch});

  final _Dest dest;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Container(
      height: 78,
      padding: const EdgeInsets.symmetric(horizontal: 35),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(dest.eyebrow.toUpperCase(),
                    style: const TextStyle(
                        fontSize: 9,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF9A9EB3))),
                const SizedBox(height: 3),
                Text(
                  dest.title == 'Today'
                      ? 'Your family, in good hands.'
                      : dest.title,
                  style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: Color(0xFF27324A)),
                ),
              ],
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onSearch,
            child: Container(
              width: 220,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x126A4FE6),
                      blurRadius: 14,
                      offset: Offset(0, 4)),
                ],
              ),
              child: Row(
                children: [
                  const Icon(Icons.search_rounded,
                      size: 18, color: TijoriTheme.accent),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text('Search anything',
                        style: TextStyle(
                            fontSize: 12.5, color: Color(0xFF82899A))),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: const Color(0xFFECE5EE)),
                    ),
                    child: const Text('Ctrl K',
                        style:
                            TextStyle(fontSize: 10, color: Color(0xFFB8A9BB))),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          const _PlusButton(),
          const SizedBox(width: 12),
          if (state.activeFamily != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Family circle',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFA79BAD))),
                  const SizedBox(height: 2),
                  _FamilyChip(
                    name: state.activeFamily!.name,
                    guest: state.activeFamily!.isGuest,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A family member's security key is not the one this phone first saw
/// (ADR-005 F2). Their items are hidden and nothing is shared with them
/// until this is checked; ADR-007 adds "Confirm it's really …".
class _KeyChangedBanner extends StatelessWidget {
  const _KeyChangedBanner();

  @override
  Widget build(BuildContext context) {
    final names = context.select<AppState, List<String>>((s) => [
          for (final e in s.changedKeys.entries)
            e.value.isNotEmpty ? e.value : 'Someone in your family',
        ]);
    final who = names.length == 1 ? names.first : '${names.length} people';
    // The one person this is about, if they're in this family's People.
    final state = context.watch<AppState>();
    final person = state.changedKeys.length == 1
        ? state.contacts
            .where((c) => 'user:${c.userId}' == state.changedKeys.keys.first)
            .firstOrNull
        : null;
    return Container(
      width: double.infinity,
      color: const Color(0xFFFDECEA),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.gpp_maybe_outlined, color: Color(0xFFC5221F)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "$who's security key has changed. Tijori has stopped showing "
              "their shared items and won't share with them until you "
              "confirm it's really them, in person or on a call.",
            ),
          ),
          if (person != null)
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ConfirmPersonScreen(contact: person))),
              child: const Text('Confirm again'),
            ),
        ],
      ),
    );
  }
}

/// Shown when this device doesn't hold the signed-in account's encryption
/// keys (e.g. the account was created on another device). A backup code
/// sets this device up (ADR-006).
/// Signed in on a device or browser that has no keys yet: nothing of the
/// family is shown until it is unlocked with the phone or a backup code.
class UnlockThisDeviceScreen extends StatelessWidget {
  const UnlockThisDeviceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Known to have no codes: they must be made on the device with the keys.
    final noCodes =
        context.select<AppState, bool>((s) => s.backupCodes?.none ?? false);
    final web = AppPlatform.isWeb;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.key_outlined,
                      size: 44, color: Color(0xFFB26A00)),
                  const SizedBox(height: 14),
                  Text(
                    web ? 'Unlock this browser' : 'Unlock this device',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    web
                        ? "This browser can't open your details yet. Your "
                            'family information stays hidden until you '
                            'unlock it with your phone or a backup code.'
                        : "This device can't open your encrypted details "
                            'yet. Your family information stays hidden until '
                            'you unlock it with another device or a backup '
                            'code.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(height: 1.4),
                  ),
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const LinkThisDeviceScreen())),
                    icon: const Icon(Icons.qr_code_2),
                    label: const Text('Link with my phone'),
                  ),
                  if (!noCodes) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const RecoverDeviceScreen())),
                      icon: const Icon(Icons.password),
                      label: const Text('Use a backup code'),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: () => signOutWithDoors(context),
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lists the families this user belongs to; picking one shows its records.
/// Also links to records shared from families they aren't part of.
Future<void> showFamilySwitcher(BuildContext context) async {
  final state = context.read<AppState>();
  final choice = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    // Scrolls when there are more families than fit.
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(
                  'Your families',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  "Each family has its own records. Others in a family only see "
                  'what you share with them.',
                  style: TextStyle(color: Colors.black54, fontSize: 12.5),
                ),
              ),
              for (final f in state.families)
                if (!f.isGuest) _familyTile(ctx, state, f),
              if (state.families.any((f) => f.isGuest)) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Text(
                    'FAMILIES THAT SHARE WITH YOU',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: Colors.black54,
                    ),
                  ),
                ),
                for (final f in state.families)
                  if (f.isGuest) _familyTile(ctx, state, f),
              ],
              const Divider(),
              if (sharedInboxEntryEnabled)
                ListTile(
                  leading: const Icon(Icons.folder_shared_outlined),
                  title: const Text('Shared with you'),
                  subtitle:
                      const Text('Everything shared with you, in one list'),
                  onTap: () => Navigator.pop(ctx, 'shared'),
                ),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Start a new family'),
                onTap: () => Navigator.pop(ctx, 'new'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    ),
  );
  if (!context.mounted) return;
  if (choice is Family) {
    if (choice.id != state.activeFamily?.id) await state.switchFamily(choice);
  } else if (choice == 'shared') {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const InboxScreen()),
    );
  } else if (choice == 'new') {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start a new family'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Family name',
            hintText: 'e.g. Kulkarni',
            helperText: "People you share records with will see this name.",
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null && name.isNotEmpty) await state.createFamily(name);
  }
}

Widget _familyTile(BuildContext ctx, AppState state, Family f) => ListTile(
      leading: CircleAvatar(
        backgroundColor:
            f.isGuest ? const Color(0xFFF3EEF8) : const Color(0xFFEEF4FD),
        child: Text(
          f.name.isEmpty ? '?' : f.name[0].toUpperCase(),
          style: TextStyle(
              color: f.isGuest
                  ? const Color(0xFF61488A)
                  : const Color(0xFF204F9E)),
        ),
      ),
      title: Text('${f.name} family'),
      subtitle: Text(_roleLabel(f.role)),
      trailing: f.id == state.activeFamily?.id
          ? const Icon(Icons.check_circle, color: Color(0xFF1E8E3E))
          : null,
      onTap: () => Navigator.pop(ctx, f),
    );

String _roleLabel(String role) => switch (role) {
      'owner' => 'You manage this family',
      'viewer' => 'Viewer',
      'guest' => 'You see only what they share with you',
      'member' => 'Member · your records here are private until you share',
      _ => 'Member',
    };
