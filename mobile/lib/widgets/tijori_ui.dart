/// The building blocks of Tijori's look: overlines, white surfaces, pill
/// tabs, rings, tracks, status pills and the navy spotlight. Screens compose
/// these so the whole app shares one visual language.
library;

import 'package:flutter/material.dart';

import '../theme.dart';

// =============================================================================
// Text
// =============================================================================

/// Small upper-case label above a heading ("KEEP THINGS MOVING").
class Overline extends StatelessWidget {
  const Overline(this.text, {super.key, this.live = false, this.color});

  final String text;

  /// Shows the small green "live" dot before the text.
  final bool live;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (live) ...[const LiveDot(), const SizedBox(width: 8)],
        Flexible(
          child: Text(
            text.toUpperCase(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w800,
              color: color ?? TijoriTheme.overline,
            ),
          ),
        ),
      ],
    );
  }
}

class LiveDot extends StatelessWidget {
  const LiveDot({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      decoration: const BoxDecoration(
        color: TijoriTheme.live,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Color(0xFFE8F1E8), spreadRadius: 4)],
      ),
    );
  }
}

/// A headline whose second part is in italic serif, e.g.
/// "Good morning. *Make room for life.*"
class AccentHeadline extends StatelessWidget {
  const AccentHeadline(
    this.plain,
    this.accent, {
    super.key,
    this.size = 30,
    this.color = TijoriTheme.ink,
    this.accentColor = TijoriTheme.serifAccent,
  });

  final String plain;
  final String accent;
  final double size;
  final Color color;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: plain),
          if (accent.isNotEmpty)
            TextSpan(
              text: plain.isEmpty ? accent : ' $accent',
              style: TextStyle(
                fontFamily: 'serif',
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.w400,
                color: accentColor,
              ),
            ),
        ],
      ),
      style: TextStyle(
        fontSize: size,
        height: 1.14,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.04 * size,
        color: color,
      ),
    );
  }
}

/// Overline + title + optional subtitle, with an optional arrow button.
class SectionHead extends StatelessWidget {
  const SectionHead({
    super.key,
    this.overline,
    required this.title,
    this.subtitle,
    this.action,
    this.onAction,
    this.count,
  });

  final String? overline;
  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (overline != null) ...[
                  Overline(overline!),
                  const SizedBox(height: 4),
                ],
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.7,
                          color: TijoriTheme.ink,
                          height: 1.2,
                        ),
                      ),
                    ),
                    if (count != null) ...[
                      const SizedBox(width: 8),
                      SoftCount(count!),
                    ],
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!,
                      style: const TextStyle(
                          fontSize: 12.5, color: TijoriTheme.muted)),
                ],
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: 10),
            ArrowButton(action!, onTap: onAction),
          ],
        ],
      ),
    );
  }
}

class SoftCount extends StatelessWidget {
  const SoftCount(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: TijoriTheme.softAccent,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text('$count',
          style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF7382AA))),
    );
  }
}

// =============================================================================
// Buttons
// =============================================================================

/// Pale indigo "All tasks →" button.
class ArrowButton extends StatelessWidget {
  const ArrowButton(this.label, {super.key, this.onTap, this.icon});

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF5F7FF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFFE4E9FA)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF4C5EB1))),
              const SizedBox(width: 6),
              Icon(icon ?? Icons.arrow_forward,
                  size: 15, color: const Color(0xFF4C5EB1)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The peach (primary) or glass (secondary) button used on navy cards.
class SpotlightButton extends StatelessWidget {
  const SpotlightButton(
    this.label, {
    super.key,
    required this.onTap,
    this.primary = false,
    this.icon,
  });

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? TijoriTheme.peachInk : const Color(0xFFF0F3FF);
    return Material(
      color: primary ? TijoriTheme.peach : Colors.white.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(
            color: primary
                ? TijoriTheme.peach
                : Colors.white.withValues(alpha: 0.16)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: fg,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 7),
              Icon(icon ?? (primary ? Icons.arrow_forward : Icons.north_east),
                  size: 15, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Surfaces
// =============================================================================

/// The frosted white card: a large radius, a thin white edge and a soft
/// violet shadow over the lavender page.
class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color = TijoriTheme.glass,
    this.borderColor = TijoriTheme.glassEdge,
    this.gradient,
    this.radius = 24,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Color borderColor;
  final Gradient? gradient;
  final double radius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    return Container(
      decoration: BoxDecoration(
        color: gradient == null ? color : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor),
        boxShadow: TijoriTheme.cardShadow,
      ),
      // Its own Material so list tiles and ink inside paint above the card.
      child: Material(
        type: MaterialType.transparency,
        child: onTap == null
            ? content
            : InkWell(
                borderRadius: BorderRadius.circular(radius),
                onTap: onTap,
                child: content,
              ),
      ),
    );
  }
}

/// The deep navy card with soft orbit rings — the screen's single focus.
class Spotlight extends StatelessWidget {
  const Spotlight({super.key, required this.child, this.minHeight = 0});

  final Widget child;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: TijoriTheme.spotlight,
        borderRadius: BorderRadius.circular(25),
      ),
      child: Stack(
        children: [
          const Positioned(
            right: -110,
            top: -150,
            child: IgnorePointer(child: _Orbits(size: 420)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
            child: child,
          ),
        ],
      ),
    );
  }
}

class _Orbits extends StatelessWidget {
  const _Orbits({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    Widget ring(double inset, double alpha) => Positioned.fill(
          child: Padding(
            padding: EdgeInsets.all(inset),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                    color: Colors.white.withValues(alpha: alpha)),
              ),
            ),
          ),
        );
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          ring(0, 0.15),
          ring(55, 0.10),
          ring(110, 0.08),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.all(size * 0.3),
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                      colors: [Color(0x347296FF), Color(0x007296FF)]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A pill on navy ("✦ YOUR NEXT BEST MOVE").
class GlassPill extends StatelessWidget {
  const GlassPill(this.text, {super.key, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: const Color(0xFFE9EDFF)),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(text,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Color(0xFFE5EAFA),
                    fontSize: 11,
                    fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Pill tabs
// =============================================================================

class PillTab {
  const PillTab(this.icon, this.label);
  final IconData icon;
  final String label;
}

/// The grey segmented tabs ("Today · All tasks · My family · Updates").
class PillTabs extends StatelessWidget {
  const PillTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelect,
  });

  final List<PillTab> tabs;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFE9EDF3),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (var i = 0; i < tabs.length; i++)
            Expanded(
              child: GestureDetector(
                onTap: () => onSelect(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: i == selected ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: i == selected
                        ? const [
                            BoxShadow(
                                color: Color(0x20172D62),
                                blurRadius: 11,
                                offset: Offset(0, 3)),
                          ]
                        : null,
                  ),
                  child: Column(
                    children: [
                      Icon(tabs[i].icon,
                          size: 16,
                          color: i == selected
                              ? TijoriTheme.accentInk
                              : const Color(0xFF6F7C92)),
                      const SizedBox(height: 3),
                      Text(
                        tabs[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: i == selected
                              ? TijoriTheme.accentInk
                              : const Color(0xFF6F7C92),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A row of filter chips with counts ("To do 12"), dark when selected.
class CountChips extends StatelessWidget {
  const CountChips({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
  });

  /// (key, label, count)
  final List<(String, String, int)> items;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: [
        for (final (key, label, count) in items)
          GestureDetector(
            onTap: () => onSelect(key),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: key == selected ? TijoriTheme.chipActive : Colors.white,
                borderRadius: BorderRadius.circular(25),
                border: Border.all(
                    color: key == selected
                        ? TijoriTheme.chipActive
                        : const Color(0xFFE6EAF1)),
              ),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: label),
                  TextSpan(
                    text: '  $count',
                    style: TextStyle(
                        fontSize: 10.5,
                        color: key == selected
                            ? const Color(0xFFC9D3F0)
                            : const Color(0xFF8693AE)),
                  ),
                ]),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: key == selected
                      ? Colors.white
                      : const Color(0xFF7A8699),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// =============================================================================
// Progress
// =============================================================================

/// The indigo progress ring with a number in the middle.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    required this.label,
    this.caption,
    this.size = 128,
    this.stroke = 11,
    this.color = TijoriTheme.ringFill,
    this.track = TijoriTheme.ringTrack,
    this.textColor = TijoriTheme.ink,
    this.captionColor = const Color(0xFF919BAC),
  });

  /// 0..1
  final double value;
  final String label;
  final String? caption;
  final double size;
  final double stroke;
  final Color color;
  final Color track;
  final Color textColor;
  final Color captionColor;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0, 1).toDouble()),
      duration: const Duration(milliseconds: 1000),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: size,
              height: size,
              child: CircularProgressIndicator(
                value: v,
                strokeWidth: stroke,
                strokeCap: StrokeCap.round,
                backgroundColor: track,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: TextStyle(
                        fontSize: size * 0.24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1,
                        color: textColor,
                        height: 1)),
                if (caption != null) ...[
                  const SizedBox(height: 4),
                  Text(caption!,
                      style: TextStyle(fontSize: 11, color: captionColor)),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A thin rounded progress track with the indigo gradient.
class ProgressTrack extends StatelessWidget {
  const ProgressTrack({super.key, required this.value, this.height = 6});

  final double value;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Container(color: const Color(0xFFECF0F8)),
            FractionallySizedBox(
              widthFactor: value.clamp(0, 1).toDouble(),
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                      colors: [Color(0xFF96A5FC), Color(0xFF506BDB)]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Status and identity
// =============================================================================

enum PillTone { neutral, done, review, blocked, accent }

/// A small rounded status ("In progress", "Completed", "Overdue").
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, this.tone = PillTone.neutral});

  final String text;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      PillTone.neutral => (const Color(0xFFF2F5FC), const Color(0xFF6D7D9B)),
      PillTone.done => (const Color(0xFFEDF8EF), const Color(0xFF537E64)),
      PillTone.review => (const Color(0xFFFFF4E6), const Color(0xFF965F25)),
      PillTone.blocked => (const Color(0xFFFFF1E8), const Color(0xFFAD6D54)),
      PillTone.accent => (TijoriTheme.softAccent, TijoriTheme.accentInk),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(30)),
      child: Text(text,
          maxLines: 1,
          style: TextStyle(
              fontSize: 10.5, fontWeight: FontWeight.w800, color: fg)),
    );
  }
}

const _avatarTones = [
  (Color(0xFFE1E8FF), Color(0xFF4764BD)),
  (Color(0xFFFFE9DC), Color(0xFFA9654F)),
  (Color(0xFFE7ECF1), Color(0xFF4D7987)),
  (Color(0xFFF3E7FA), Color(0xFF9762A2)),
];

/// A rounded-square initial in one of four soft tones.
class InitialAvatar extends StatelessWidget {
  const InitialAvatar(this.name, {super.key, this.tone = 0, this.size = 44});

  final String name;
  final int tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _avatarTones[tone % _avatarTones.length];
    final letter = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.33),
      ),
      child: Text(letter,
          style: TextStyle(
              color: fg, fontWeight: FontWeight.w800, fontSize: size * 0.4)),
    );
  }
}

/// A rounded square holding an icon ("iconbox").
class IconTile extends StatelessWidget {
  const IconTile(
    this.icon, {
    super.key,
    this.size = 43,
    this.bg = const Color(0xFFF0F3FC),
    this.fg = TijoriTheme.accent,
  });

  final IconData icon;
  final double size;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.29),
      ),
      child: Icon(icon, color: fg, size: size * 0.48),
    );
  }
}

/// The illustrations made so far, by category id; other categories keep
/// their icon until theirs arrive.
const _categoryArt = {
  'bank': 'assets/images/art_bank.png',
  'investments': 'assets/images/art_investments.png',
  'loans': 'assets/images/art_loans.png',
  'property': 'assets/images/art_cat_property.png',
  'insurance': 'assets/images/art_cat_insurance.png',
  'vehicles': 'assets/images/art_cat_vehicles.png',
  'savings': 'assets/images/art_cat_savings.png',
  'crypto': 'assets/images/art_cat_crypto.png',
  'collectibles': 'assets/images/art_cat_collectibles.png',
  'companies': 'assets/images/art_cat_companies.png',
  'legal': 'assets/images/art_cat_legal.png',
  'wills': 'assets/images/art_cat_wills.png',
  'emergency': 'assets/images/art_cat_emergency.png',
  'caution': 'assets/images/art_cat_caution.png',
  'relatives': 'assets/images/art_cat_relatives.png',
  'friends': 'assets/images/art_cat_friends.png',
  'providers': 'assets/images/art_cat_providers.png',
  'health': 'assets/images/art_cat_health.png',
  'pets': 'assets/images/art_cat_pets.png',
  'recipes': 'assets/images/art_cat_recipes.png',
  'tax': 'assets/images/art_cat_tax.png',
  'career': 'assets/images/art_cat_career.png',
  'utilities': 'assets/images/art_cat_utilities.png',
  'memories': 'assets/images/art_cat_memories.png',
};

/// A category's illustration if it has one, otherwise its [IconTile].
class CategoryBadge extends StatelessWidget {
  const CategoryBadge({
    super.key,
    required this.categoryId,
    required this.icon,
    this.size = 43,
    this.bg = const Color(0xFFF0F3FC),
    this.fg = TijoriTheme.accent,
  });

  final String categoryId;
  final IconData icon;
  final double size;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final art = _categoryArt[categoryId];
    if (art == null) return IconTile(icon, size: size, bg: bg, fg: fg);
    // Drawn a little larger than the tile, as the art has soft edges, but
    // laid out at the tile's size so no card grows.
    final s = size + 14;
    return SizedBox.square(
      dimension: size,
      child: OverflowBox(
        maxWidth: s,
        maxHeight: s,
        child: Image.asset(art,
            width: s,
            height: s,
            excludeFromSemantics: true,
            // Never leave a hole if the image can't be read.
            errorBuilder: (_, __, ___) =>
                IconTile(icon, size: size, bg: bg, fg: fg)),
      ),
    );
  }
}

enum AttentionTone { coral, lilac, blue }

/// One of the three "What needs a little attention?" tiles.
class AttentionTile extends StatelessWidget {
  const AttentionTile({
    super.key,
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final AttentionTone tone;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      AttentionTone.coral => (const Color(0xFFFFF0E9), const Color(0xFFB8654A)),
      AttentionTone.lilac => (const Color(0xFFF0EDFF), const Color(0xFF695DBD)),
      AttentionTone.blue => (const Color(0xFFEAF3FC), const Color(0xFF4379AE)),
    };
    return Surface(
      radius: 17,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
      onTap: onTap,
      child: Row(
        children: [
          IconTile(icon, size: 42, bg: bg, fg: fg),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF27334D))),
                const SizedBox(height: 3),
                Text(subtitle,
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF778397))),
              ],
            ),
          ),
          const Icon(Icons.arrow_forward, size: 16, color: Color(0xFF778397)),
        ],
      ),
    );
  }
}

/// Keeps a screen's content readable on wide windows.
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child, this.max = 1100});

  final Widget child;
  final double max;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: max),
        child: child,
      ),
    );
  }
}

/// Lays children in [columns] equal columns when wide, else one per row.
class ResponsiveGrid extends StatelessWidget {
  const ResponsiveGrid({
    super.key,
    required this.children,
    this.minItemWidth = 260,
    this.spacing = 12,
  });

  final List<Widget> children;
  final double minItemWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = (c.maxWidth / minItemWidth).floor().clamp(1, 4);
      if (cols == 1) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: spacing),
              children[i],
            ],
          ],
        );
      }
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += cols) {
        rows.add(IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < cols; j++) ...[
                if (j > 0) SizedBox(width: spacing),
                Expanded(
                  child: i + j < children.length
                      ? children[i + j]
                      : const SizedBox(),
                ),
              ],
            ],
          ),
        ));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) SizedBox(height: spacing),
            rows[i],
          ],
        ],
      );
    });
  }
}

/// The lavender page behind the home and sign-up screens, with a faint
/// wave.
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
