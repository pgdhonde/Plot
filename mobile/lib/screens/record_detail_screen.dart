import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/bank_badges.dart';
import '../core/record_title.dart';
import '../core/features.dart';
import '../core/connected_information_registry.dart';
import '../core/date_fields.dart';
import '../core/family_worlds.dart';
import '../core/readiness.dart';
import '../core/record_tags.dart';
import '../models/activity_models.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/attachments_section.dart';
import '../widgets/category_experience.dart';
import '../widgets/connected_information_section.dart';
import '../widgets/grace_widgets.dart' show graceDate;
import '../widgets/record_form.dart';
import '../widgets/record_phone_view.dart';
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

/// The page's sections: the four questions, then Share and Documents
/// (the buttons beside the question cards).
enum _Tab { overview, todo, people, when, share, documents }

class _RecordDetailScreenState extends State<RecordDetailScreen> {
  late Map<String, String>? _decrypted = widget.preloadedValues;
  late Record _record = widget.record;
  _Tab _tab = _Tab.overview;

  /// How many people the record is shared with, and its files; null until
  /// loaded (or when they can't be, e.g. someone else's record).
  int? _shareCount;
  int? _docCount;

  @override
  void initState() {
    super.initState();
    if (_decrypted == null) _decrypt();
    _loadCounts();
  }

  Future<void> _loadCounts() async {
    final state = context.read<AppState>();
    if (_record.ownerUserId.isNotEmpty &&
        _record.ownerUserId != state.userId) {
      return;
    }
    try {
      final shares = await state.loadRecordShares(_record.id);
      final docs = await state.countAttachments(_record.id);
      if (mounted) {
        setState(() {
          _shareCount = shares.length;
          _docCount = docs;
        });
      }
    } catch (_) {
      // The buttons just show no number.
    }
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

  void _show(_Tab tab) {
    setState(() => _tab = tab);
    // Files or shares may have changed in a section.
    _loadCounts();
  }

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
        RecordSpot.people => _show(_Tab.share),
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
    // Unnamed records are called by the person's name (people records),
    // else their type ("Apartment"), else the category.
    final name =
        recordTitle(r, categoryName: categoryLabel, values: _decrypted);
    // The page is at most 1212 px wide, centred on desktop and web.
    final width = MediaQuery.sizeOf(context).width;
    final side = (width - 1212) / 2;
    final gutter = side > 16 ? side : (width < 600 ? 12.0 : 16.0);
    final whose = _decrypted?[belongsToField];
    final tags = parseTags(_decrypted?[tagsField]);
    final isOwner = r.ownerUserId == state.userId;
    // Only the record's owner edits it, tags included, once it's open here.
    final canTag = isOwner && (_decrypted?.isNotEmpty ?? false);
    final shownValues = _decrypted == null ? null : withoutTags(_decrypted!);
    final typeSpec = typedFormsEnabled
        ? typeSpecFor(category?.typeSpecs ?? const [], r.subtype)
        : null;

    // What the four question cards say.
    final openTasks = [
      for (final a in state.activities)
        if (a.recordId == r.id && !a.isDone) a,
    ];
    final dated = [
      for (final a in openTasks)
        if (a.due != null) a,
    ]..sort((a, b) => a.due!.compareTo(b.due!));
    final responsible = <String>{
      for (final a in state.activities.where((a) => a.recordId == r.id))
        a.assigneeName.isEmpty ? 'You' : a.assigneeName,
    }.toList();
    final lead = _leadValue(typeSpec, shownValues);
    final kind = r.subtype.isNotEmpty ? r.subtype : categoryLabel;
    final detailCount =
        shownValues?.values.where((v) => v.trim().isNotEmpty).length ?? 0;
    final missing =
        readinessEnabled ? readiness.missing : const <ReadinessCheck>[];
    final next = dated.firstOrNull;
    final cards = [
      _Question(_Tab.overview, '01', 'Kya Hai', 'WHAT DO WE HAVE?',
          Icons.article_outlined, lead == null ? kind : '$lead · $kind',
          '$detailCount recorded detail${detailCount == 1 ? '' : 's'}'),
      _Question(
          _Tab.todo,
          '02',
          'Kya Karna Hai',
          'WHAT NEEDS TO BE DONE?',
          Icons.checklist_rtl,
          '${openTasks.length} open task${openTasks.length == 1 ? '' : 's'}',
          missing.isNotEmpty
              ? '${missing.first.label} needs attention'
              : openTasks.isEmpty
                  ? 'Nothing waiting'
                  : _taskTitle(openTasks.first)),
      _Question(
          _Tab.people,
          '03',
          'Kaun Karega',
          'WHO WILL DO IT?',
          Icons.groups_outlined,
          '${responsible.length} responsible '
              '${responsible.length == 1 ? 'person' : 'people'}',
          responsible.isEmpty ? 'No one assigned yet' : responsible.join(' · ')),
      _Question(
          _Tab.when,
          '04',
          'Kab',
          'WHEN IS IT DUE?',
          Icons.event_outlined,
          next == null ? 'No dates yet' : formatFieldDate(next.due!),
          next == null
              ? 'Add a task with a due date'
              : 'Next action · ${_taskTitle(next)}'),
    ];

    Widget gap(Widget child) =>
        Padding(padding: const EdgeInsets.only(bottom: 16), child: child);
    final experience =
        CategoryExperience.supports(r.category) && shownValues != null;
    final content = switch (_tab) {
      _Tab.overview => _SideBySide(
          main: [
            if (r.viewOnly) gap(const _ViewOnlyNote()),
            // Property, Pets and Investments get their own living page; its
            // "Tijori noticed" card takes the completeness card's place.
            if (experience)
              gap(CategoryExperience(
                record: r,
                values: shownValues,
                readiness: readiness,
                onSave: _saveDetails,
                onGo: _goTo,
              )),
            _DetailsCard(
              values: shownValues,
              onEdit: _edit,
              categoryId: r.category,
              category: categoryLabel,
              type: r.subtype,
              typeSpec: typeSpec,
            ),
          ],
          side: [
            if (!experience && readiness.results.isNotEmpty && readinessEnabled)
              gap(_CompletenessCard(
                readiness: readiness,
                onAddDetail: _decrypted == null ? null : _edit,
                onConnect: () => _show(_Tab.documents),
              )),
            if (canTag || tags.isNotEmpty)
              gap(RecordTagsCard(
                  tags: tags, canEdit: canTag, onChanged: _saveTags)),
            _ContinuityCard(
              openTasks: openTasks.length,
              shares: _shareCount,
              documents: _docCount,
              onTasks: () => _show(_Tab.todo),
              onShares: () => _show(_Tab.share),
              onDocuments: () => _show(_Tab.documents),
            ),
          ],
        ),
      // Guided plans are started from More → Guided help, not here.
      _Tab.todo => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            gap(InstructionCard(record: r)),
            if (state.instructions.containsKey(r.id) ||
                state.activities
                    .any((a) => a.recordId == r.id && a.instructionId != null))
              gap(RecordStepsSection(record: r)),
            RecordActivitiesSection(record: r),
          ],
        ),
      _Tab.people => _RecordPeople(record: r),
      _Tab.when => _WhenSection(
          tasks: [
            ...dated,
            for (final a in openTasks)
              if (a.due == null) a,
          ],
          values: shownValues ?? const {},
          typeSpec: typeSpec,
        ),
      _Tab.share => _SharingCard(record: r, onAddDetails: _edit),
      _Tab.documents => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Someone else's record shared with me: only the files they
            // shared, view only (ADR-013).
            if (r.ownerUserId.isNotEmpty && !isOwner)
              gap(SharedFilesSection(
                  recordId: r.id, record: r, sharedBy: r.ownerName))
            else
              gap(AttachmentsSection(record: r)),
            ConnectedInformationSection(record: r),
          ],
        ),
    };

    // Phones: the summary card, value tiles, a grid of details and the four
    // questions as a bottom bar.
    if (width < 600) {
      final picks = RecordPicks.of(typeSpec, shownValues);
      final icon =
          ConnectedInformationRegistry.iconForCategory(category?.icon ?? '');
      final phoneContent = _tab != _Tab.overview
          ? content
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (r.viewOnly) gap(const _ViewOnlyNote()),
                if (picks.tiles.isNotEmpty)
                  gap(RecordValueTiles(tiles: picks.tiles)),
                gap(RecordDetailGrid(
                  // "Account details", as in the design.
                  title: _detailsTitles(r.category, categoryLabel)
                      .$1
                      .replaceFirst(RegExp(r' information$'), ' details'),
                  cells: picks.rest,
                  loading: shownValues == null,
                  onEdit: _decrypted == null ? null : _edit,
                )),
                if (!experience &&
                    readiness.results.isNotEmpty &&
                    readinessEnabled)
                  gap(_CompletenessCard(
                    readiness: readiness,
                    onAddDetail: _decrypted == null ? null : _edit,
                    onConnect: () => _show(_Tab.documents),
                  )),
                gap(RecordLinkedCard(
                  openTasks: openTasks.length,
                  shares: _shareCount,
                  documents: _docCount,
                  onTasks: () => _show(_Tab.todo),
                  onShares: () => _show(_Tab.share),
                  onDocuments: () => _show(_Tab.documents),
                )),
                if (canTag || tags.isNotEmpty)
                  gap(RecordTagsCard(
                      tags: tags, canEdit: canTag, onChanged: _saveTags)),
                // Categories with their own page (property, …) add it
                // below the details.
                if (experience)
                  gap(CategoryExperience(
                    record: r,
                    values: shownValues,
                    readiness: readiness,
                    onSave: _saveDetails,
                    onGo: _goTo,
                  )),
              ],
            );
      return Scaffold(
        backgroundColor: recordPhoneBackground,
        bottomNavigationBar: RecordQuestionBar(
          items: [
            (_Tab.overview.name, icon, 'Kya Hai'),
            (_Tab.todo.name, Icons.task_alt_outlined, 'Kya Karna Hai'),
            (_Tab.people.name, Icons.groups_outlined, 'Kaun Karega'),
            (_Tab.when.name, Icons.calendar_month_outlined, 'Kab'),
          ],
          selected: _tab.name,
          onTap: (name) => _show(_Tab.values.byName(name)),
        ),
        body: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              RecordPhoneHeader(
                title: _sectionTitles[_tab]!.$1,
                line: _sectionTitles[_tab]!.$2,
                onEdit: _decrypted == null ? null : _edit,
                onDelete: isOwner ? () => _delete(r, name) : null,
              ),
              const SizedBox(height: 12),
              RecordHeroCard(
                name: name,
                kind: r.subtype.isNotEmpty ? r.subtype : categoryLabel,
                icon: icon,
                bank: r.category == 'bank' ? bankBadgeFor(_decrypted) : null,
                cells: picks.hero,
              ),
              const SizedBox(height: 16),
              phoneContent,
              const SizedBox(height: 8),
              const _Footer(),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _pageBg,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 32),
          children: [
            _Banner(
              name: name,
              worldName: world?.name,
              icon: ConnectedInformationRegistry.iconForCategory(
                  category?.icon ?? ''),
              bank: r.category == 'bank' ? bankBadgeFor(_decrypted) : null,
              chips: [
                categoryLabel,
                if (r.subtype.isNotEmpty) r.subtype,
                if (whose != null && whose.trim().isNotEmpty)
                  'For ${whose.trim()}',
              ],
              onEdit: _decrypted == null ? null : _edit,
              onDelete: isOwner ? () => _delete(r, name) : null,
            ),
            const SizedBox(height: 22),
            _FrameworkHead(
              shares: _shareCount,
              documents: _docCount,
              selected: _tab,
              onShare: () => _show(_Tab.share),
              onDocuments: () => _show(_Tab.documents),
            ),
            const SizedBox(height: 14),
            _QuestionCards(cards: cards, selected: _tab, onTap: _show),
            const SizedBox(height: 26),
            _SectionHead(_sectionTitles[_tab]!),
            const SizedBox(height: 14),
            content,
            const SizedBox(height: 8),
            const _Footer(),
          ],
        ),
      ),
    );
  }

  /// A task's title, or a neutral word when it couldn't be opened here.
  static String _taskTitle(ActivityItem a) =>
      a.readable && a.title.trim().isNotEmpty ? a.title.trim() : 'A task';

  /// The record's first plain key detail (e.g. the bank's name), shown on
  /// the Kya Hai card. Hidden numbers are never used.
  static String? _leadValue(TypeSpec? spec, Map<String, String>? values) {
    if (spec == null || values == null) return null;
    for (final f in spec.fieldsIn(FieldTier.essential)) {
      if (f.isLink || f.kind == 'masked' || isSensitiveField(f.key)) continue;
      final v = values[f.key]?.trim() ?? '';
      if (v.isEmpty || v.startsWith('••••') || v.length > 32) continue;
      return v;
    }
    return null;
  }
}

// =============================================================================
// Banner: the record's name, chips, Edit and Delete. One blue for every
// category.
// =============================================================================

const _pageBg = Color(0xFFF2F4F8);
const _blue = Color(0xFF1F4FA8);
const _blue2 = Color(0xFF2A5CC0);
const _gold = Color(0xFFD9A441);

class _Banner extends StatelessWidget {
  const _Banner({
    required this.name,
    required this.worldName,
    required this.icon,
    required this.chips,
    required this.onEdit,
    required this.onDelete,
    this.bank,
  });

  final String name;
  final String? worldName;
  final IconData icon;

  /// A bank account's badge, shown in place of [icon].
  final BankBadgeStyle? bank;
  final List<String> chips;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _BannerButton(
            label: 'Edit',
            icon: Icons.edit_outlined,
            tooltip: 'Edit',
            onTap: onEdit),
        if (onDelete != null)
          _BannerButton(
              label: 'Delete',
              icon: Icons.delete_outline,
              tooltip: 'Delete record',
              danger: true,
              onTap: onDelete),
      ],
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (worldName != null)
          Text(
            worldName!.toUpperCase(),
            style: const TextStyle(
                color: Color(0xFFF2C46B),
                fontSize: 10.5,
                letterSpacing: 1.6,
                fontWeight: FontWeight.w700),
          ),
        const SizedBox(height: 4),
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: Colors.white,
              fontSize: narrow ? 22 : 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final c in chips) _BannerChip(text: c),
            const _BannerChip(text: 'Encrypted', icon: Icons.lock_outline),
          ],
        ),
      ],
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(narrow ? 18 : 22),
        gradient: const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [Color(0xFF0F2350), Color(0xFF16357A), Color(0xFF2457B8)],
        ),
        boxShadow: const [
          BoxShadow(
              color: Color(0x2616357A), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      child: Stack(
        children: [
          const Positioned(right: -40, top: -50, child: _Circle(size: 240)),
          const Positioned(right: 60, bottom: -70, child: _Circle(size: 150)),
          Padding(
            padding: EdgeInsets.fromLTRB(8, 8, narrow ? 16 : 26, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  tooltip: 'Back',
                  color: Colors.white,
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                Padding(
                  padding: EdgeInsets.only(left: narrow ? 8 : 18),
                  child: Row(
                    children: [
                      if (bank != null)
                        BankBadge(bank!,
                            size: 52,
                            border: Colors.white.withValues(alpha: 0.28))
                      else
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.28)),
                          ),
                          child: Icon(icon, color: Colors.white, size: 26),
                        ),
                      const SizedBox(width: 16),
                      Expanded(child: text),
                      if (!narrow) ...[const SizedBox(width: 16), buttons],
                    ],
                  ),
                ),
                if (narrow)
                  Padding(
                      padding: const EdgeInsets.only(left: 8, top: 14),
                      child: buttons),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Circle extends StatelessWidget {
  const _Circle({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
              color: Colors.white.withValues(alpha: 0.06), width: 16),
        ),
      );
}

class _BannerChip extends StatelessWidget {
  const _BannerChip({required this.text, this.icon});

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

class _BannerButton extends StatelessWidget {
  const _BannerButton({
    required this.label,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? const Color(0xFFFFD6D1) : Colors.white;
    return Tooltip(
      message: tooltip,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 16, color: color),
        label: Text(label, style: TextStyle(color: color)),
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white.withValues(alpha: 0.14),
          side: BorderSide(
              color: danger
                  ? const Color(0x59FFA096)
                  : Colors.white.withValues(alpha: 0.22)),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      ),
    );
  }
}

// =============================================================================
// The Tijori framework: four questions
// =============================================================================

class _FrameworkHead extends StatelessWidget {
  const _FrameworkHead({
    required this.shares,
    required this.documents,
    required this.selected,
    required this.onShare,
    required this.onDocuments,
  });

  final int? shares;
  final int? documents;
  final _Tab selected;
  final VoidCallback onShare;
  final VoidCallback onDocuments;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    Widget button(String label, int? count, bool on, VoidCallback onTap) =>
        OutlinedButton(
          key: ValueKey('open-${label.toLowerCase()}'),
          onPressed: onTap,
          style: OutlinedButton.styleFrom(
            backgroundColor: on ? TijoriTheme.softAccent : Colors.white,
            foregroundColor: TijoriTheme.brand,
            side: BorderSide(
                color: on ? const Color(0xFFB9C5F2) : TijoriTheme.line),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          ),
          child: Text(count == null ? label : '$label · $count',
              style: const TextStyle(fontWeight: FontWeight.w600)),
        );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('THE TIJORI FRAMEWORK',
            style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.6,
                fontWeight: FontWeight.w800,
                color: Color(0xFF3B4660))),
        const SizedBox(height: 4),
        Text('Four questions. One prepared family.',
            style: TextStyle(
                fontSize: narrow ? 19 : 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: TijoriTheme.brand)),
      ],
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        button('Share', shares, selected == _Tab.share, onShare),
        button('Documents', documents, selected == _Tab.documents,
            onDocuments),
      ],
    );
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [heading, const SizedBox(height: 10), buttons],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [Expanded(child: heading), buttons],
    );
  }
}

/// One of the four question cards.
class _Question {
  const _Question(this.tab, this.number, this.title, this.ask, this.icon,
      this.big, this.small);

  final _Tab tab;
  final String number;
  final String title;
  final String ask;
  final IconData icon;
  final String big;
  final String small;
}

class _QuestionCards extends StatelessWidget {
  const _QuestionCards({
    required this.cards,
    required this.selected,
    required this.onTap,
  });

  final List<_Question> cards;
  final _Tab selected;
  final ValueChanged<_Tab> onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 900 ? 4 : 2;
      final gap = cols == 4 ? 14.0 : 10.0;
      final rows = <Widget>[];
      for (var i = 0; i < cards.length; i += cols) {
        if (i > 0) rows.add(SizedBox(height: gap));
        rows.add(IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = i; j < i + cols && j < cards.length; j++) ...[
                if (j > i) SizedBox(width: gap),
                Expanded(
                  child: _QuestionCard(
                    q: cards[j],
                    on: cards[j].tab == selected,
                    compact: cols == 2,
                    onTap: () => onTap(cards[j].tab),
                  ),
                ),
              ],
            ],
          ),
        ));
      }
      return Column(children: rows);
    });
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.q,
    required this.on,
    required this.compact,
    required this.onTap,
  });

  final _Question q;
  final bool on;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = on ? Colors.white : _blue;
    return Material(
      key: ValueKey('question-${q.tab.name}'),
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: on ? null : Colors.white,
          gradient: on
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [_blue, _blue2])
              : null,
          border: on ? null : Border.all(color: TijoriTheme.line),
          boxShadow: on
              ? const [
                  BoxShadow(
                      color: Color(0x331F4FA8),
                      blurRadius: 18,
                      offset: Offset(0, 8)),
                ]
              : null,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A pale blue line on top; gold under the chosen card.
              Container(
                height: 3,
                margin: const EdgeInsets.symmetric(horizontal: 14),
                color: on ? Colors.transparent : const Color(0xFFC9D4F2),
              ),
              if (!compact)
                Expanded(child: _wide(fg))
              else
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(compact ? 12 : 18,
                      compact ? 10 : 14, compact ? 12 : 18, compact ? 12 : 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: compact ? 32 : 40,
                            height: compact ? 32 : 40,
                            decoration: BoxDecoration(
                              color: on ? Colors.white : TijoriTheme.softAccent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(q.icon,
                                size: compact ? 17 : 20, color: _blue),
                          ),
                          const SizedBox(width: 10),
                          Text('${q.number} / 04',
                              style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1,
                                  color: fg)),
                          const Spacer(),
                          Icon(Icons.north_east, size: 18, color: fg),
                        ],
                      ),
                      SizedBox(height: compact ? 8 : 12),
                      Text(q.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: compact ? 19 : 26,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              color: fg)),
                      Text(q.ask,
                          style: TextStyle(
                              fontSize: 10.5,
                              letterSpacing: 1.2,
                              fontWeight: FontWeight.w800,
                              color: on
                                  ? Colors.white
                                  : const Color(0xFF3B4660))),
                      SizedBox(height: compact ? 8 : 12),
                      Text(q.big,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: compact ? 14 : 17,
                              fontWeight: FontWeight.w800,
                              color: on ? Colors.white : TijoriTheme.brand)),
                      const SizedBox(height: 4),
                      Text(q.small,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12.5,
                              color: on
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : TijoriTheme.muted)),
                    ],
                  ),
                ),
              ),
              Container(height: 3, color: on ? _gold : Colors.transparent),
            ],
          ),
        ),
      ),
    );
  }

  /// Wide screens (four in a row): one short card, about 90 px tall.
  /// Icon on the left; number and question on one small line; the
  /// status and its hint on one line.
  Widget _wide(Color fg) {
    final muted =
        on ? Colors.white.withValues(alpha: 0.85) : TijoriTheme.muted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 11, 14, 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: on ? Colors.white : TijoriTheme.softAccent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(q.icon, size: 18, color: _blue),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${q.number} / 04 · ${q.ask}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 0.3,
                        fontWeight: FontWeight.w800,
                        color: on
                            ? Colors.white.withValues(alpha: 0.85)
                            : const Color(0xFF5F6878))),
                const SizedBox(height: 2),
                Text(q.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: fg)),
                const SizedBox(height: 3),
                // The status first, in full; its hint fills what is left.
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: q.big,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: on ? Colors.white : TijoriTheme.brand)),
                    if (q.small.isNotEmpty) TextSpan(text: ' · ${q.small}'),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.north_east, size: 16, color: fg),
          ),
        ],
      ),
    );
  }
}

const _sectionTitles = {
  _Tab.overview: ('Kya Hai', 'What do we have?'),
  _Tab.todo: ('Kya Karna Hai', 'What needs to be done?'),
  _Tab.people: ('Kaun Karega', 'Who will do it?'),
  _Tab.when: ('Kab', 'When is it due?'),
  _Tab.share: ('Share', 'Who can see this?'),
  _Tab.documents: ('Documents', 'Files kept with this record'),
};

class _SectionHead extends StatelessWidget {
  const _SectionHead(this.text);

  final (String, String) text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(left: 14),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: _blue, width: 4)),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 12,
        children: [
          Text(text.$1,
              style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: _blue)),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(text.$2,
                style:
                    const TextStyle(color: TijoriTheme.muted, fontSize: 14)),
          ),
        ],
      ),
    );
  }
}

/// The main column and, on wide screens, a 340 px sidebar beside it.
class _SideBySide extends StatelessWidget {
  const _SideBySide({required this.main, required this.side});

  final List<Widget> main;
  final List<Widget> side;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final mainCol = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: main);
      final sideCol = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: side);
      if (c.maxWidth < 900) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [mainCol, const SizedBox(height: 16), sideCol],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: mainCol),
          const SizedBox(width: 16),
          SizedBox(width: 340, child: sideCol),
        ],
      );
    });
  }
}

/// "Everything connected": tasks, shared access and documents.
class _ContinuityCard extends StatelessWidget {
  const _ContinuityCard({
    required this.openTasks,
    required this.shares,
    required this.documents,
    required this.onTasks,
    required this.onShares,
    required this.onDocuments,
  });

  final int openTasks;
  final int? shares;
  final int? documents;
  final VoidCallback onTasks;
  final VoidCallback onShares;
  final VoidCallback onDocuments;

  @override
  Widget build(BuildContext context) {
    Widget row(IconData icon, String label, int? count, VoidCallback onTap) =>
        InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0xFFEDF0F5))),
            ),
            child: Row(
              children: [
                Icon(icon, size: 17, color: TijoriTheme.ink),
                const SizedBox(width: 10),
                Expanded(child: Text(label)),
                Text('${count ?? '–'}',
                    style: const TextStyle(
                        color: _blue, fontWeight: FontWeight.w700)),
                const SizedBox(width: 4),
                const Icon(Icons.arrow_forward, size: 15, color: _blue),
              ],
            ),
          ),
        );
    return _WhiteCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('FAMILY CONTINUITY',
              style: TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w800,
                  color: TijoriTheme.muted)),
          const SizedBox(height: 6),
          const Text('Everything connected',
              style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: TijoriTheme.brand)),
          const SizedBox(height: 4),
          const Text(
              'The people, actions and documents that make this record '
              'useful to your family.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5)),
          const SizedBox(height: 8),
          row(Icons.check, 'Open tasks', openTasks, onTasks),
          row(Icons.ios_share, 'Shared access', shares, onShares),
          row(Icons.description_outlined, 'Documents', documents, onDocuments),
        ],
      ),
    );
  }
}

/// Kab: open tasks by due date, then dates kept in the record.
class _WhenSection extends StatelessWidget {
  const _WhenSection({
    required this.tasks,
    required this.values,
    required this.typeSpec,
  });

  final List<ActivityItem> tasks;
  final Map<String, String> values;
  final TypeSpec? typeSpec;

  @override
  Widget build(BuildContext context) {
    final dates = <(String, DateTime)>[
      for (final e in values.entries)
        if (isDateField(e.key) || typeSpec?.field(e.key)?.kind == 'date')
          if (parseFieldDate(e.value) case final d?)
            (typeSpec?.field(e.key)?.label ?? e.key, d),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    Widget line(String when, String title, String sub) => Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0xFFEDF0F5))),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 104,
                child: Text(when,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, color: _blue)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (sub.isNotEmpty)
                      Text(sub,
                          style: const TextStyle(
                              fontSize: 12.5, color: TijoriTheme.muted)),
                  ],
                ),
              ),
            ],
          ),
        );
    return _SideBySide(
      main: [
        _WhiteCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Coming up',
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: TijoriTheme.brand)),
              const SizedBox(height: 8),
              if (tasks.isEmpty)
                const Text(
                    'Nothing is due. Add a task with a date under Kya Karna '
                    'Hai.',
                    style: TextStyle(color: TijoriTheme.muted))
              else
                for (final a in tasks)
                  line(
                      a.due == null ? 'No date' : formatFieldDate(a.due!),
                      _RecordDetailScreenState._taskTitle(a),
                      [
                        'Task',
                        if (a.assigneeName.isNotEmpty) a.assigneeName,
                      ].join(' · ')),
            ],
          ),
        ),
      ],
      side: [
        _WhiteCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('DATES IN THIS RECORD',
                  style: TextStyle(
                      fontSize: 10.5,
                      letterSpacing: 1.4,
                      fontWeight: FontWeight.w800,
                      color: TijoriTheme.muted)),
              const SizedBox(height: 8),
              if (dates.isEmpty)
                const Text('No dates in the details yet.',
                    style: TextStyle(color: TijoriTheme.muted))
              else
                for (final (label, d) in dates)
                  line(formatFieldDate(d), label, ''),
            ],
          ),
        ),
      ],
    );
  }
}

class _WhiteCard extends StatelessWidget {
  const _WhiteCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: TijoriTheme.line),
        ),
        child: child,
      );
}

// =============================================================================
// Kaun Karega: people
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
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              key: const ValueKey('complete-progress'),
              value: readiness.results.isEmpty
                  ? 0
                  : done / readiness.results.length,
              minHeight: 6,
              backgroundColor: const Color(0xFFEFE6D2),
              color: const Color(0xFFC08A2E),
            ),
          ),
          const SizedBox(height: 14),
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

/// The details card's title and its first box, per category: "Account
/// information" and "Account classification" for bank accounts.
(String, String) _detailsTitles(String categoryId, String category) {
  const nouns = {
    'bank': 'Account',
    'savings': 'Deposit',
    'property': 'Property',
    'insurance': 'Policy',
    'investments': 'Investment',
    'loans': 'Loan',
    'vehicles': 'Vehicle',
    'crypto': 'Holding',
    'jewellery': 'Valuables',
    'relatives': 'Contact',
    'friends': 'Contact',
    'contacts': 'Contact',
    'caution': 'Contact',
    'providers': 'Adviser',
    'health': 'Medical',
    'history': 'Medical',
    'ids': 'Document',
    'tax': 'Tax',
    'utilities': 'Connection',
    'companies': 'Business',
    'legal': 'Legal',
    'wills': 'Will',
    'pets': 'Pet',
    'education': 'Education',
    'career': 'Career',
  };
  final noun = nouns[categoryId];
  return noun == null
      ? ('$category details', 'Classification')
      : ('$noun information', '$noun classification');
}

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({
    required this.values,
    required this.onEdit,
    required this.categoryId,
    required this.category,
    required this.type,
    this.typeSpec,
  });

  final Map<String, String>? values;

  /// The record's per-type form (ADR-014): values show in its levels, with
  /// its labels. Null shows them grouped as before.
  final TypeSpec? typeSpec;

  final String categoryId;

  /// Shown first, so the kind of record is always visible in the details.
  final String category;
  final String type;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final v = values;
    final (title, classification) = _detailsTitles(categoryId, category);
    final boxes = <Widget>[];
    if (v != null && v.isNotEmpty) {
      boxes.add(_DetailBox(
        title: classification,
        icon: Icons.category_outlined,
        rows: [
          DetailRow(field: 'Category', value: category),
          if (type.isNotEmpty) DetailRow(field: 'Type', value: type),
        ],
      ));
      if (typeSpec case final spec?) {
        final shown = <String>{};
        for (final tier in FieldTier.values) {
          final rows = <Widget>[
            for (final f in spec.fieldsIn(tier))
              if (!f.isLink && (v[f.key] ?? '').trim().isNotEmpty)
                DetailRow(
                  field: f.key,
                  label: f.label,
                  value: v[f.key]!,
                  masked: f.kind == 'masked',
                ),
          ];
          for (final f in spec.fieldsIn(tier)) {
            shown.add(f.key);
          }
          if (rows.isNotEmpty) {
            boxes.add(_DetailBox(
                title: tierTitles[tier]!, icon: _tierIcon[tier]!, rows: rows));
          }
        }
        final rest = [
          for (final e in v.entries)
            if (!shown.contains(e.key) && e.value.trim().isNotEmpty)
              DetailRow(field: e.key, value: e.value),
        ];
        if (rest.isNotEmpty) {
          boxes.add(_DetailBox(
              title: 'Other details',
              icon: Icons.inventory_2_outlined,
              rows: rest));
        }
      } else {
        for (final group in groupFields(v.keys.toList())) {
          boxes.add(_DetailBox(
            title: group.title,
            icon: group.icon,
            rows: [
              for (final f in group.fields) DetailRow(field: f, value: v[f]!),
            ],
          ));
        }
      }
    }
    return _WhiteCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: TijoriTheme.brand,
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
            padding: EdgeInsets.only(top: 4, bottom: 14),
            child: Row(
              children: [
                Icon(Icons.lock_outline, size: 14, color: TijoriTheme.muted),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Opened on this device only. Sensitive numbers are '
                    'masked; use the eye icon to reveal.',
                    style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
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
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No readable details on this record yet.',
                style: TextStyle(color: TijoriTheme.muted),
              ),
            )
          else
            // Two columns of boxes on wider screens; they alternate.
            LayoutBuilder(
              builder: (context, c) => c.maxWidth < 620
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: boxes,
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final side in [0, 1]) ...[
                          if (side == 1) const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var i = side; i < boxes.length; i += 2)
                                  boxes[i],
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
        ],
      ),
    );
  }
}

const _tierIcon = {
  FieldTier.essential: Icons.badge_outlined,
  FieldTier.helpful: Icons.playlist_add_outlined,
  FieldTier.additional: Icons.more_horiz,
};

/// One box of details inside the details card.
class _DetailBox extends StatelessWidget {
  const _DetailBox({
    required this.title,
    required this.icon,
    required this.rows,
  });

  final String title;
  final IconData icon;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFBFCFE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TijoriTheme.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: TijoriTheme.softAccent,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 17, color: _blue),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...rows,
        ],
      ),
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