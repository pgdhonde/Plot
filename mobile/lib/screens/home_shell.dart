import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/platform.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/app_tour.dart';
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
        await openEmergencyKit(context, password: pw, atSignup: true);
        // Then the app tour, once.
        if (!mounted || !state.pendingAppTour) return;
        state.pendingAppTour = false;
        await _runTour();
      }

      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(offer()));
    } else {
      // ADR-018 amendment (2026-12-23): still on the trial without having
      // seen its notice (the app closed on the plan screen): choose again.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_planIfTrialNoticeOutstanding()));
    }
    _app = state..tourRequests.addListener(_onTourRequest);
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

  bool _planOpen = false;
  Future<void> _planIfTrialNoticeOutstanding() async {
    final state = context.read<AppState>();
    if (_planOpen || !await state.trialNoticeOutstanding() || !mounted) return;
    // Wait for the vault doors and anything already on top.
    while (mounted &&
        (state.doors.busy || ModalRoute.of(context)?.isCurrent == false)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    if (!mounted || _planOpen) return;
    _planOpen = true;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const PlansScreen(atSignup: true),
    ));
    _planOpen = false;
  }

  @override
  void dispose() {
    _app.tourRequests.removeListener(_onTourRequest);
    for (final s in _subs) {
      s.cancel();
    }
    _backArmed?.cancel();
    super.dispose();
  }

  void _go(int i) => setState(() => _index = i);

  // The buttons the app tour points at. Only one layout is built at a time,
  // so each key is used once.
  final _navBarKey = GlobalKey();
  final _plusKey = GlobalKey();
  final _familyKey = GlobalKey();
  final _railKeys = List.generate(_destinations.length, (_) => GlobalKey());
  bool _touring = false;
  late final AppState _app;

  void _onTourRequest() => unawaited(_runTour());

  /// Tab [i] on screen: its side-menu item, or its slice of the bottom bar.
  Rect? _tabRect(int i) {
    final rail = rectOfKey(_railKeys[i]);
    if (rail != null) return rail;
    final bar = rectOfKey(_navBarKey);
    if (bar == null) return null;
    final w = bar.width / _destinations.length;
    return Rect.fromLTWH(bar.left + i * w + 4, bar.top + 6, w - 8,
        bar.height - 12);
  }

  /// The spotlight tour of the main buttons, on Today. "Add something" at
  /// the end opens the add menu.
  Future<void> _runTour() async {
    if (_touring || !mounted) return;
    _touring = true;
    try {
      if (_index != 0) setState(() => _index = 0);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final result = await showAppTour(context, [
        TourStep(
          id: 'today',
          title: 'Today',
          text: "Your family compass: what's ready, what's missing, and "
              'what to do next.',
          target: () => _tabRect(0),
        ),
        TourStep(
          id: 'add',
          title: 'Add something important',
          text: "A policy, bank account, ID, will or contact. It's "
              "encrypted on your device before it's saved.",
          target: () => rectOfKey(_plusKey),
        ),
        TourStep(
          id: 'records',
          title: 'Kya Hai',
          text: 'Everything your family has, by category: records, '
              'instructions and people.',
          target: () => _tabRect(_records),
        ),
        TourStep(
          id: 'todo',
          title: 'Family To-Do',
          text: 'Tasks you give each other, and approvals, with live '
              'progress.',
          target: () => _tabRect(_todo),
        ),
        TourStep(
          id: 'family',
          title: 'Your family',
          text: 'Tap to switch between families you belong to.',
          target: () => rectOfKey(_familyKey),
        ),
        TourStep(
          id: 'account',
          title: 'Account',
          text: 'Your devices, Emergency Kit, privacy and plan. You can '
              'replay this tour from here.',
          target: () => _tabRect(_destinations.length - 1),
        ),
      ]);
      if (result == TourResult.addSomething && mounted) {
        await showQuickAdd(context);
      }
    } finally {
      _touring = false;
    }
  }

  void _search() => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SearchScreen()),
      );

  // Android back on the main tabs: another tab goes to Today; on Today the
  // first back warns, a second within [_backWindow] signs out and closes.
  // Screens opened on top handle back themselves first. Not on the website
  // (SignedInWebGuard) or iPhone (no back button).
  static const _backWindow = Duration(seconds: 3);
  Timer? _backArmed;

  bool get _androidBack =>
      !AppPlatform.isWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> _onBack() async {
    if (_index != 0) {
      _go(0);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (_backArmed?.isActive ?? false) {
      _backArmed!.cancel();
      _backArmed = null;
      messenger.hideCurrentSnackBar();
      await signOutWithDoors(context);
      await SystemNavigator.pop();
      return;
    }
    _backArmed = Timer(_backWindow, () => _backArmed = null);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        key: Key('back-to-sign-out'),
        behavior: SnackBarBehavior.floating,
        duration: _backWindow,
        content: Text.rich(TextSpan(children: [
          TextSpan(
              text: 'Press back again to sign out\n',
              style: TextStyle(fontWeight: FontWeight.w600)),
          TextSpan(text: "You'll leave Tijori and need to sign in again."),
        ])),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final shell = _shell(context);
    if (!_androidBack || context.read<AppState>().cryptoRecoveryRequired) {
      return shell;
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_onBack());
      },
      child: shell,
    );
  }

  Widget _shell(BuildContext context) {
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
      return CallbackShortcuts(
        bindings: shortcuts,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: Row(
              children: [
                _Rail(index: _index, onSelect: _go, itemKeys: _railKeys),
                Expanded(
                  child: Column(
                    children: [
                      _WideHeader(
                        dest: _destinations[_index],
                        onSearch: _search,
                        plusKey: _plusKey,
                        familyKey: _familyKey,
                      ),
                      Expanded(child: body),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: shortcuts,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 14,
          title: Row(
            children: [
              const _Logo(compact: true),
              const SizedBox(width: 10),
              if (state.activeFamily != null)
                Flexible(
                  child: KeyedSubtree(
                    key: _familyKey,
                    child: _FamilyChip(
                      name: state.activeFamily!.name,
                      guest: state.activeFamily!.isGuest,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.search),
              tooltip: 'Search',
              onPressed: _search,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12, left: 2),
              child: KeyedSubtree(
                  key: _plusKey, child: const _PlusButton(size: 36)),
            ),
          ],
        ),
        body: body,
        bottomNavigationBar: NavigationBar(
          key: _navBarKey,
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
    );
  }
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
  _Dest(Icons.wb_sunny_outlined, Icons.wb_sunny, 'Today', 'Today',
      'Your family compass', 'A little more certainty, every day'),
  _Dest(Icons.grid_view_outlined, Icons.grid_view_rounded, 'Kya Hai', 'Kya Hai',
      'Records · instructions · people', 'Everything we have'),
  _Dest(Icons.task_alt_outlined, Icons.task_alt, 'To-Do', 'Family To-Do',
      'All tasks · live progress', 'One step at a time'),
  _Dest(Icons.person_outline, Icons.person, 'Account', 'Account',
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
        Container(
          width: compact ? 32 : 40,
          height: compact ? 32 : 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: TijoriTheme.glyph,
            borderRadius: BorderRadius.circular(compact ? 10 : 13),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x355062DB),
                  blurRadius: 21,
                  offset: Offset(0, 7)),
            ],
          ),
          child: Text('✳',
              style:
                  TextStyle(color: Colors.white, fontSize: compact ? 18 : 22)),
        ),
        const SizedBox(width: 10),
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
                      text: '.', style: TextStyle(color: Color(0xFF6276F5))),
                ]),
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: TextStyle(
                  fontSize: compact ? 21 : 27,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.6,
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
                        color: Color(0xFF9BA4B6))),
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFFF8F9FC),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: TijoriTheme.line),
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

/// The round indigo "+" — add something important.
class _PlusButton extends StatelessWidget {
  const _PlusButton({this.size = 41});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Add something important',
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: () => showQuickAdd(context),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [Color(0xFF5B71FA), Color(0xFF3E55D9)]),
            borderRadius: BorderRadius.circular(11),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x3B4962F5),
                  blurRadius: 17,
                  offset: Offset(0, 6)),
            ],
          ),
          child: const Icon(Icons.add, color: Colors.white),
        ),
      ),
    );
  }
}

/// The light left-hand menu on wide screens.
class _Rail extends StatelessWidget {
  const _Rail(
      {required this.index, required this.onSelect, required this.itemKeys});

  final int index;
  final ValueChanged<int> onSelect;

  /// One per tab, for the app tour.
  final List<GlobalKey> itemKeys;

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
          key: itemKeys[i],
          color: on ? const Color(0xFFECF0FF) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: BorderSide(
                color: on ? const Color(0xFFDCE4FF) : Colors.transparent),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: () => onSelect(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Icon(on ? d.selectedIcon : d.icon,
                      size: 21,
                      color: on
                          ? const Color(0xFF4A5CDD)
                          : const Color(0xFF798198)),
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
                                    ? const Color(0xFF3348AC)
                                    : const Color(0xFF646D80))),
                        Text(d.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10,
                                color: on
                                    ? const Color(0xFF7787C2)
                                    : const Color(0xFFA0A7B3))),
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
        color: Color(0xFFFCFDFF),
        border: Border(right: BorderSide(color: Color(0xFFE7E9EE))),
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
                  colors: [Color(0xFFF0F2FF), Color(0xFFFFF9F6)]),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFE3E7F8)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Image.asset('assets/images/tijori_safe.png',
                    height: 112, excludeFromSemantics: true),
                const SizedBox(height: 4),
                const Text('Every detail matters.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontWeight: FontWeight.w800, color: Color(0xFF2D3657))),
                const SizedBox(height: 5),
                const Text(
                  'From what you own to what your loved ones need to know.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF747E98)),
                ),
                const SizedBox(height: 11),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 38),
                    backgroundColor: const Color(0xFF4459D8),
                  ),
                  onPressed: () => showQuickAdd(context),
                  // The size goes on the Text, not styleFrom's textStyle:
                  // a textStyle with no font family drew nothing on the web.
                  child: const Text('+ Add something important',
                      style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w800)),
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
  const _WideHeader({
    required this.dest,
    required this.onSearch,
    required this.plusKey,
    required this.familyKey,
  });

  final _Dest dest;
  final VoidCallback onSearch;

  /// For the app tour.
  final GlobalKey plusKey;
  final GlobalKey familyKey;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Container(
      height: 78,
      padding: const EdgeInsets.symmetric(horizontal: 35),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE8ECF2))),
      ),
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
            borderRadius: BorderRadius.circular(13),
            onTap: onSearch,
            child: Container(
              width: 220,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFF8F9FC),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: const Color(0xFFE7EAF0)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.search, size: 18, color: Color(0xFF61488A)),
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
          KeyedSubtree(key: plusKey, child: const _PlusButton()),
          const SizedBox(width: 12),
          if (state.activeFamily != null)
            ConstrainedBox(
              key: familyKey,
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
