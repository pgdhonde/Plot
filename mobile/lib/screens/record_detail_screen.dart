import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/connected_information_registry.dart';
import '../core/family_worlds.dart';
import '../core/readiness.dart';
import '../core/record_tags.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/attachments_section.dart';
import '../widgets/category_experience.dart';
import '../widgets/connected_information_section.dart';
import '../widgets/flow_widgets.dart';
import '../widgets/grace_widgets.dart' show graceDate;
import '../widgets/record_form.dart';
import '../widgets/record_tags_card.dart';
import '../widgets/typed_record_form.dart';
import '../widgets/share_widgets.dart';
import '../widgets/shared_files.dart';
import '../widgets/tijori_ui.dart';
import '../widgets/workflow_widgets.dart';
import 'edit_record_screen.dart';
import 'lock_screen.dart';

const _ink = Color(0xFF1B2B4B);

/// A record's page: a hero in its world's colour, what's left to make it
/// complete, its details (decrypted on this device), who can see it, and
/// everything connected to it.
class RecordDetailScreen extends StatefulWidget {
  const RecordDetailScreen({
    super.key,
    required this.record,
    @visibleForTesting this.preloadedValues,
  });

  final Record record;

  /// Already-decrypted values (tests); normally decrypted on open.
  final Map<String, String>? preloadedValues;

  @override
  State<RecordDetailScreen> createState() => _RecordDetailScreenState();
}

enum _Tab { overview, todo, people, documents }

const _tabLabels = {
  _Tab.overview: 'Kya Hai',
  _Tab.todo: 'Kya Karna Hai',
  _Tab.people: 'Share',
  _Tab.documents: 'Documents',
};

class _RecordDetailScreenState extends State<RecordDetailScreen> {
  late Map<String, String>? _decrypted = widget.preloadedValues;
  late Record _record = widget.record;
  _Tab _tab = _Tab.overview;

  @override
  void initState() {
    super.initState();
    if (_decrypted == null) _decrypt();
  }

  Future<void> _edit() async {
    final values = _decrypted;
    if (values == null) return;
    if (_record.viewOnly) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('This record is view-only on the current plan. '
              'Subscribe to change it.')));
      return;
    }
    final result = await Navigator.of(context).push<RecordEditResult>(
      MaterialPageRoute(
        // Tags have their own card; the edit form leaves them as they are.
        builder: (_) =>
            EditRecordScreen(record: _record, values: withoutTags(values)),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _record = result.record;
      _decrypted = null;
    });
    await _decrypt();
  }

  Future<void> _decrypt() async {
    final Map<String, String> values;
    try {
      values = await context.read<AppState>().decryptRecord(_record);
    } on StateError {
      // This device doesn't hold the account's keys.
      if (mounted) setState(() => _decrypted = const {});
      return;
    }
    if (mounted) setState(() => _decrypted = values);
  }

  /// Asks first, then deletes the record for good and leaves its page.
  Future<void> _delete(Record r, String name) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text(
          'This permanently deletes the record with its details, attached '
          'files, tasks, plans, instruction and links. People you shared it '
          'with lose access straight away.\n\nThis cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB3261E)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    if (context.read<AppState>().passwordChecks.askBeforeDelete &&
        !await confirmWithPassword(context,
            reason: 'Deleting a record needs your password.')) {
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await context.read<AppState>().deleteRecord(r);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text("Couldn't delete this record: $e")),
      );
      return;
    }
    navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text('"$name" was deleted')));
  }

  void _show(_Tab tab) => setState(() => _tab = tab);

  /// Saves details changed on the category page (rent, checklist, memories…),
  /// encrypted on this device like any edit.
  Future<void> _saveDetails(Map<String, String> changed) async {
    final result = await context
        .read<AppState>()
        .editRecord(record: _record, changed: changed);
    if (!mounted) return;
    setState(() {
      _record = result.record;
      _decrypted = {
        ...?_decrypted,
        for (final e in changed.entries)
          if (e.value.isNotEmpty) e.key: e.value,
      }..removeWhere((k, _) => changed[k]?.isEmpty ?? false);
    });
  }

  /// Saves the record's tags (encrypted like any detail).
  Future<void> _saveTags(List<String> tags) async {
    try {
      await _saveDetails({tagsField: joinTags(tags)});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Couldn't save the tags: $e")));
      }
    }
  }

  void _goTo(RecordSpot spot) => switch (spot) {
        RecordSpot.edit => _edit(),
        RecordSpot.documents => _show(_Tab.documents),
        RecordSpot.people => _show(_Tab.people),
        RecordSpot.todo => _show(_Tab.todo),
      };

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    // The latest copy, so new fields count towards readiness.
    final r =
        state.records.where((x) => x.id == _record.id).firstOrNull ?? _record;
    final readiness = state.readiness.forRecord(r);
    final world = worldOf(r.category);
    final category =
        state.categories.where((c) => c.id == r.category).firstOrNull;
    final categoryLabel = category?.name ?? _readable(r.category);
    // Unnamed records are called by their type ("Apartment"), else category.
    final name = r.title.isNotEmpty
        ? r.title
        : r.subtype.isNotEmpty
            ? r.subtype
            : categoryLabel;
    // Keep content readable on tablets and desktop windows.
    // Desktop windows get a wider page so sections can sit side by side.
    final width = MediaQuery.sizeOf(context).width;
    final side = (width - (width >= 1100 ? 1180 : 760)) / 2;
    final gutter = side > 16 ? side : 16.0;
    final whose = _decrypted?[belongsToField];
    final tags = parseTags(_decrypted?[tagsField]);
    // Only the record's owner edits it, tags included, once it's open here.
    final canTag =
        r.ownerUserId == state.userId && (_decrypted?.isNotEmpty ?? false);
    final shownValues = _decrypted == null ? null : withoutTags(_decrypted!);

    final open =
        state.activities.where((x) => x.recordId == r.id && !x.isDone).length;
    Widget gap(Widget child) =>
        Padding(padding: const EdgeInsets.only(bottom: 22), child: child);
    final content = switch (_tab) {
      _Tab.overview => [
          if (r.viewOnly) gap(const _ViewOnlyNote()),
          if (canTag || tags.isNotEmpty)
            gap(RecordTagsCard(
                tags: tags, canEdit: canTag, onChanged: _saveTags)),
          // Property, Pets and Investments get their own living page; its
          // "Tijori noticed" card takes the completeness card's place.
          if (CategoryExperience.supports(r.category) && shownValues != null)
            gap(CategoryExperience(
              record: r,
              values: shownValues,
              readiness: readiness,
              onSave: _saveDetails,
              onGo: _goTo,
            ))
          else if (readiness.results.isNotEmpty && readinessEnabled)
            gap(_CompletenessCard(
              readiness: readiness,
              onAddDetail: _decrypted == null ? null : _edit,
              onConnect: () => _show(_Tab.documents),
            )),
          gap(_DetailsCard(
            values: shownValues,
            onEdit: _edit,
            category: categoryLabel,
            type: r.subtype,
            typeSpec: typedFormsEnabled
                ? typeSpecFor(category?.typeSpecs ?? const [], r.subtype)
                : null,
          )),
        ],
      _Tab.todo => [
          gap(InstructionCard(record: r)),
          if (state.instructions.containsKey(r.id) ||
              state.activities
                  .any((a) => a.recordId == r.id && a.instructionId != null))
            gap(RecordStepsSection(record: r)),
          gap(RecordActivitiesSection(record: r)),
          gap(RecordPlansSection(record: r)),
        ],
      _Tab.people => [
          gap(_RecordPeople(record: r)),
          gap(_SharingCard(record: r, onAddDetails: _edit)),
        ],
      _Tab.documents => [
          // Someone else's record shared with me: only the files they
          // shared, view only (ADR-013).
          if (r.ownerUserId.isNotEmpty && r.ownerUserId != state.userId)
            gap(SharedFilesSection(
                recordId: r.id, record: r, sharedBy: r.ownerName))
          else
            gap(AttachmentsSection(record: r)),
          gap(ConnectedInformationSection(record: r)),
        ],
    };

    return Scaffold(
      backgroundColor: TijoriTheme.bg,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 300,
            backgroundColor: TijoriTheme.brand,
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(Icons.edit_outlined),
                onPressed: _decrypted == null ? null : _edit,
              ),
              if (r.ownerUserId == state.userId)
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: (_) => _delete(r, name),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.delete_outline,
                            color: Color(0xFFB3261E)),
                        title: Text('Delete record'),
                      ),
                    ),
                  ],
                ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: const EdgeInsetsDirectional.only(
                  start: 56, bottom: 16, end: 56),
              title: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'serif',
                  color: Colors.white,
                  fontSize: 19,
                ),
              ),
              background: _Hero(
                accent: world?.color ?? const Color(0xFF7FA8FF),
                icon: ConnectedInformationRegistry.iconForCategory(
                    category?.icon ?? ''),
                chips: [
                  categoryLabel,
                  if (r.subtype.isNotEmpty) r.subtype,
                  if (whose != null && whose.trim().isNotEmpty)
                    'For ${whose.trim()}',
                ],
                worldName: world?.name,
                score: readiness.results.isEmpty || !readinessEnabled
                    ? null
                    : readiness.score,
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _StatRow(
                    items: [
                      (
                        'Kya Hai',
                        r.subtype.isNotEmpty ? r.subtype : categoryLabel,
                        _Tab.overview
                      ),
                      ('Kya Karna Hai', '$open open', _Tab.todo),
                      ('Share', 'Who can see', _Tab.people),
                    ],
                    onTap: _show,
                  ),
                  const SizedBox(height: 8),
                  _Tabs(selected: _tab, onSelect: _show),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 18, gutter, 32),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...content,
                  const _Footer(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Hero
// =============================================================================

class _Hero extends StatelessWidget {
  const _Hero({
    required this.accent,
    required this.icon,
    required this.chips,
    required this.worldName,
    required this.score,
  });

  final Color accent;
  final IconData icon;
  final List<String> chips;
  final String? worldName;
  final int? score;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            TijoriTheme.brand,
            Color.lerp(TijoriTheme.brand, accent, 0.45)!,
          ],
        ),
      ),
      child: Stack(
        children: [
          // Faint orbits, echoing the family universe.
          Positioned(
            right: -60,
            top: -30,
            child: _Ring(size: 220, color: accent.withValues(alpha: 0.18)),
          ),
          Positioned(
            right: 20,
            top: 50,
            child:
                _Ring(size: 120, color: Colors.white.withValues(alpha: 0.08)),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 48, 20, 58),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                                color: accent.withValues(alpha: 0.6)),
                          ),
                          child: Icon(icon, color: Colors.white, size: 28),
                        ),
                        const SizedBox(height: 12),
                        if (worldName != null)
                          Text(
                            worldName!.toUpperCase(),
                            style: TextStyle(
                              color: Color.lerp(accent, Colors.white, 0.4),
                              fontSize: 10.5,
                              letterSpacing: 1.6,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final c in chips) _HeroChip(text: c),
                            const _HeroChip(
                              text: 'Encrypted',
                              icon: Icons.lock_outline,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (score != null) _ScoreRing(score: score!, accent: accent),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 14),
        ),
      );
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({required this.text, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 4),
          ],
          Text(text,
              style: const TextStyle(color: Colors.white, fontSize: 11.5)),
        ],
      ),
    );
  }
}

class _ScoreRing extends StatelessWidget {
  const _ScoreRing({required this.score, required this.accent});

  final int score;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: score / 100),
      duration: const Duration(milliseconds: 1000),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => SizedBox(
        width: 74,
        height: 74,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 74,
              height: 74,
              child: CircularProgressIndicator(
                value: v,
                strokeWidth: 7,
                strokeCap: StrokeCap.round,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation(Color(0xFFFFD27A)),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${(v * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Text('ready',
                    style: TextStyle(color: Colors.white70, fontSize: 10)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Jump bar
// =============================================================================

/// Who is responsible for this record's work: the people its tasks are
/// assigned to, and their helpers.
class _RecordPeople extends StatelessWidget {
  const _RecordPeople({required this.record});

  final Record record;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final tasks = state.activities.where((a) => a.recordId == record.id);
    final owners = <String, List<String>>{};
    final helpers = <String>{};
    for (final a in tasks) {
      final who = a.assigneeName.isEmpty ? 'You' : a.assigneeName;
      owners.putIfAbsent(who, () => []).add(a.isDone ? 'done' : 'open');
      if (a.helperContactId != null) helpers.add(a.helperContactId!);
    }
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHead(
            overline: 'People connected to this record',
            title: 'Family owners & trusted support',
            subtitle: 'From the steps and tasks under Kya Karna Hai. '
                'Assigned people see their task only, not this record.',
          ),
          if (owners.isEmpty)
            const Text('No one is responsible for a task here yet.',
                style: TextStyle(color: TijoriTheme.muted))
          else
            for (final (i, e) in owners.entries.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    InitialAvatar(e.key, tone: i, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.key,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800)),
                          Text(
                            '${e.value.where((s) => s == 'open').length} open · '
                            '${e.value.length} responsibilities',
                            style: const TextStyle(
                                fontSize: 12, color: TijoriTheme.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          if (helpers.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Overline('Helpers on this record'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final id in helpers)
                  if (state.contacts.where((c) => c.id == id).firstOrNull
                      case final c?)
                    StatusPill(
                        c.relationship.isEmpty
                            ? c.displayName
                            : '${c.displayName} · ${c.relationship}',
                        tone: PillTone.accent),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Underlined tabs: Kya Hai · Kya Karna Hai · Share · Documents ·
/// Readiness.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.selected, required this.onSelect});

  final _Tab selected;
  final ValueChanged<_Tab> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE6EAF0))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final t in _Tab.values)
              InkWell(
                onTap: () => onSelect(t),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: 3,
                        color: t == selected
                            ? TijoriTheme.accent
                            : Colors.transparent,
                      ),
                    ),
                  ),
                  child: Text(
                    _tabLabels[t]!,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: t == selected
                          ? TijoriTheme.accentInk
                          : const Color(0xFF7B8EA5),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The four question cards above the tabs.
class _StatRow extends StatelessWidget {
  const _StatRow({required this.items, required this.onTap});

  final List<(String, String, _Tab)> items;
  final ValueChanged<_Tab> onTap;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: MediaQuery.sizeOf(context).width >= 700 ? 4 : 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 2.15,
      children: [
        for (final (label, value, tab) in items)
          Surface(
            radius: 16,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            onTap: () => onTap(tab),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 11, color: TijoriTheme.muted)),
                Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.brand)),
                const Text('View →',
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: TijoriTheme.accentInk)),
              ],
            ),
          ),
      ],
    );
  }
}

// =============================================================================
// Make it complete
// =============================================================================

class _CompletenessCard extends StatelessWidget {
  const _CompletenessCard({
    required this.readiness,
    required this.onAddDetail,
    required this.onConnect,
  });

  final RecordReadiness readiness;
  final VoidCallback? onAddDetail;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final missing = readiness.missing;
    final done = readiness.results.where((r) => r.done).length;
    if (missing.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFE6F4EA),
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Row(
          children: [
            Text('🎉', style: TextStyle(fontSize: 30)),
            SizedBox(width: 14),
            Expanded(
              child: Text(
                'This record is complete. Your family can rely on it.',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1E5E30),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [Color(0xFFFFF7E6), Color(0xFFFFFBF2)],
        ),
        border: Border.all(color: const Color(0xFFF3DFB5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flag_outlined, color: Color(0xFF8A5A12)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  missing.length == 1
                      ? '1 step to make this complete'
                      : '${missing.length} steps to make this complete',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
              ),
              Text(
                '$done/${readiness.results.length} done',
                style: const TextStyle(
                  color: Color(0xFF8A5A12),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Each one makes it easier for your family to act on this.',
            style: TextStyle(color: Color(0xFF6B5D45), fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final check in missing)
                ActionChip(
                  avatar: Icon(
                    check.isLink ? Icons.link : Icons.add,
                    size: 16,
                    color: const Color(0xFF8A5A12),
                  ),
                  label: Text(check.label),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFF3DFB5)),
                  shape: const StadiumBorder(),
                  onPressed: check.isLink ? onConnect : onAddDetail,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Details
// =============================================================================

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({
    required this.values,
    required this.onEdit,
    required this.category,
    required this.type,
    this.typeSpec,
  });

  final Map<String, String>? values;

  /// The record's per-type form (ADR-014): values show in its levels, with
  /// its labels. Null shows them grouped as before.
  final TypeSpec? typeSpec;

  /// Shown first, so the kind of record is always visible in the details.
  final String category;
  final String type;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final v = values;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Details',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
            ),
            if (v != null && v.isNotEmpty)
              TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Edit'),
              ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Icon(Icons.lock_outline, size: 14, color: TijoriTheme.muted),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Opened on this phone only. Tap the eye icon to show a hidden '
                  'number.',
                  style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        if (v == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (v.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'No readable details on this record yet.',
                style: TextStyle(color: TijoriTheme.muted),
              ),
            ),
          )
        else if (typeSpec case final spec?) ...[
          RecordDetailsView(values: {
            'Category': category,
            if (type.isNotEmpty) 'Type': type,
          }),
          TypedDetailsView(type: spec, values: v),
        ] else
          RecordDetailsView(values: {
            'Category': category,
            if (type.isNotEmpty) 'Type': type,
            ...v,
          }),
      ],
    );
  }
}

// =============================================================================
// Who can see this
// =============================================================================

class _SharingCard extends StatelessWidget {
  const _SharingCard({required this.record, required this.onAddDetails});

  final Record record;
  final VoidCallback onAddDetails;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Who can see this',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
            const SizedBox(height: 2),
            const Text(
              'Only you, and the people you choose — just the details you '
              'pick.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            SharedWithBar(record: record, onAddDetails: onAddDetails),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 8),
      child: Column(
        children: [
          Icon(Icons.shield_outlined, color: TijoriTheme.muted),
          SizedBox(height: 6),
          Text(
            'End-to-end encrypted. Not even Tijori can read these details.',
            textAlign: TextAlign.center,
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// "property" → "Property", for when the category list isn't loaded.
String _readable(String id) =>
    id.isEmpty ? id : id[0].toUpperCase() + id.substring(1);

/// On a record outside the family owner's plan (ADR-018 phase 3).
class _ViewOnlyNote extends StatelessWidget {
  const _ViewOnlyNote();

  @override
  Widget build(BuildContext context) {
    final plan = context.watch<AppState>().accountPlan;
    final when = plan?.graceEndsAt;
    final date = when == null ? null : graceDate(when);
    return Container(
      key: const ValueKey('view-only-note'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1EE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF4C7BE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.lock_clock_outlined, color: Color(0xFF8A1C12)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'View-only: this record is outside the current plan. You can '
              'open, download and delete it, but not change it.'
              '${date == null ? '' : ' It will be deleted on $date unless the plan is upgraded.'}',
              style: const TextStyle(height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}