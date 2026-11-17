// Layout of the Living family map (the Tijori_AutoFit_Mindmap design):
// where each circle, card and connector goes at each level. Pure geometry,
// so it can be tested without drawing. World coordinates are centred on
// (0, 0); each level reports how far it reaches so the screen can fit it.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'life_pillars.dart';
import '../models/activity_models.dart';
import '../models/models.dart';

enum LivingLevel { home, pillar, category, record }

/// Where the map is: the family, a pillar, a category or a record.
@immutable
class LivingTarget {
  const LivingTarget._(this.level, this.id);
  const LivingTarget.home() : this._(LivingLevel.home, '');
  const LivingTarget.pillar(String id) : this._(LivingLevel.pillar, id);
  const LivingTarget.category(String id) : this._(LivingLevel.category, id);
  const LivingTarget.record(String id) : this._(LivingLevel.record, id);

  final LivingLevel level;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is LivingTarget && other.level == level && other.id == id;

  @override
  int get hashCode => Object.hash(level, id);
}

/// What tapping a node does besides moving the map.
enum LivingAction { go, addRecord, openRecord }

class LivingNode {
  const LivingNode({
    required this.at,
    required this.size,
    required this.title,
    required this.color,
    this.subtitle = '',
    this.icon,
    this.target,
    this.action = LivingAction.go,
    this.categoryId,
    this.badge,
    this.circle = false,
    this.faint = false,
  });

  final Offset at;
  final Size size;
  final String title;
  final String subtitle;
  final IconData? icon;
  final Color color;
  final LivingTarget? target;
  final LivingAction action;

  /// For [LivingAction.addRecord]: the category to add to.
  final String? categoryId;

  /// "Overdue" / "Open task".
  final String? badge;

  /// A round pillar node (otherwise a card).
  final bool circle;

  /// A placeholder, such as "+ Add a record".
  final bool faint;
}

class LivingEdge {
  const LivingEdge(this.points, this.color,
      {this.sub = false, this.curve = false});

  /// An elbow (or, if [curve], a quadratic curve through the middle point).
  final List<Offset> points;
  final Color color;

  /// Thinner, lighter: from a branch to its leaves.
  final bool sub;
  final bool curve;
}

class LivingLayout {
  const LivingLayout({
    required this.nodes,
    required this.edges,
    required this.reach,
    required this.centreTitle,
    required this.centreSubtitle,
  });

  final List<LivingNode> nodes;
  final List<LivingEdge> edges;

  /// Half the width and height the level needs around (0, 0).
  final Size reach;
  final String centreTitle;
  final String centreSubtitle;
}

/// A pillar with the categories the family's Tijori has.
class LivingPillar {
  const LivingPillar(this.pillar, this.categories);
  final LifePillar pillar;
  final List<Category> categories;
}

/// One fact on a record's page of the map.
class LivingFact {
  const LivingFact(this.label, this.value);
  final String label;
  final String value;
}

/// Everything the layout reads, already filtered (member, search).
class LivingData {
  LivingData({
    required this.familyName,
    required this.pillars,
    required this.recordsIn,
    required this.openTasksFor,
    required this.factsFor,
    required this.categoryIcon,
  });

  final String familyName;
  final List<LivingPillar> pillars;
  final List<Record> Function(String categoryId) recordsIn;

  /// Open tasks, soonest first.
  final List<ActivityItem> Function(String recordId) openTasksFor;
  final List<LivingFact> Function(Record record) factsFor;
  final IconData Function(Category category) categoryIcon;

  int countIn(LivingPillar p) =>
      p.categories.fold(0, (n, c) => n + recordsIn(c.id).length);

  int get total => pillars.fold(0, (n, p) => n + countIn(p));

  LivingPillar? pillarOf(String categoryId) => pillars
      .where((p) => p.categories.any((c) => c.id == categoryId))
      .firstOrNull;

  Category? category(String id) {
    for (final p in pillars) {
      for (final c in p.categories) {
        if (c.id == id) return c;
      }
    }
    return null;
  }

  /// "Overdue" when a task is past due, "Open task" when one is open.
  String? badgeFor(Iterable<Record> records) {
    final today = DateUtils.dateOnly(DateTime.now());
    var open = false;
    for (final r in records) {
      for (final t in openTasksFor(r.id)) {
        final due = t.due;
        if (due != null && DateUtils.dateOnly(due).isBefore(today)) {
          return 'Overdue';
        }
        open = true;
      }
    }
    return open ? 'Open task' : null;
  }
}

String _records(int n) => '$n ${n == 1 ? 'record' : 'records'}';

/// Vertical positions for [counts] stacked blocks of leaves, centred on 0:
/// each block's centre, and the total height.
(List<double>, double) _stack(
    List<int> counts, double leafGap, double blockGap) {
  final heights = [for (final n in counts) math.max(1, n) * leafGap];
  final total = heights.fold<double>(0, (a, h) => a + h) +
      blockGap * math.max(0, counts.length - 1);
  final centres = <double>[];
  var y = -total / 2;
  for (final h in heights) {
    centres.add(y + h / 2);
    y += h + blockGap;
  }
  return (centres, total);
}

List<Offset> _elbow(Offset a, Offset b) {
  final mid = (a.dx + b.dx) / 2;
  return [a, Offset(mid, a.dy), Offset(mid, b.dy), b];
}

/// The map at [target]. [tall] is a portrait screen (narrower columns).
LivingLayout layoutLiving(LivingData data, LivingTarget target,
    {required bool tall}) {
  switch (target.level) {
    case LivingLevel.home:
      return _home(data, tall);
    case LivingLevel.pillar:
      final p = data.pillars.where((p) => p.pillar.id == target.id).firstOrNull;
      return p == null ? _home(data, tall) : _pillar(data, p, tall);
    case LivingLevel.category:
      final c = data.category(target.id);
      return c == null ? _home(data, tall) : _category(data, c, tall);
    case LivingLevel.record:
      for (final p in data.pillars) {
        for (final c in p.categories) {
          for (final r in data.recordsIn(c.id)) {
            if (r.id == target.id) return _record(data, r, p, tall);
          }
        }
      }
      return _home(data, tall);
  }
}

LivingLayout _home(LivingData data, bool tall) {
  final nodes = <LivingNode>[];
  final edges = <LivingEdge>[];
  final n = data.pillars.length;
  final leftCount = (n / 2).ceil();
  final sides = [
    data.pillars.take(leftCount).toList(),
    data.pillars.skip(leftCount).toList(),
  ];
  const leafGap = 46.0;
  const blockGap = 34.0;
  var reachY = 340.0;
  for (final (s, pillars) in sides.indexed) {
    final side = s == 0 ? -1.0 : 1.0;
    final m = pillars.length;
    final (centres, total) = _stack(
        [for (final p in pillars) p.categories.length], leafGap, blockGap);
    reachY = math.max(reachY, total / 2 + 40);
    final outerX = side * (tall ? 470 : 610);
    for (final (k, p) in pillars.indexed) {
      // The pillars sit on a ring: the top and bottom ones closer in.
      final ringY = m <= 1 ? 0.0 : -260 + 520 * k / (m - 1);
      final cx = side * ((k == 0 || k == m - 1) ? 205 : 278);
      final dist = math.max(1.0, math.sqrt(cx * cx + ringY * ringY));
      final from = Offset(cx / dist * 92, ringY / dist * 92);
      edges.add(LivingEdge([
        from,
        Offset(cx * .48, ringY * .48),
        Offset(cx, ringY)
      ], p.pillar.color, curve: true));
      nodes.add(LivingNode(
        at: Offset(cx, ringY),
        size: const Size(142, 142),
        title: p.pillar.name,
        subtitle: _records(data.countIn(p)),
        icon: p.pillar.icon,
        color: p.pillar.color,
        target: LivingTarget.pillar(p.pillar.id),
        circle: true,
      ));
      final count = p.categories.length;
      for (final (j, c) in p.categories.indexed) {
        final ly = centres[k] + (j - (count - 1) / 2) * leafGap;
        final ex = cx + side * 71;
        final tx = outerX - side * 95;
        edges.add(LivingEdge([
          Offset(ex, ringY),
          Offset((ex + tx) / 2, ringY),
          Offset((ex + tx) / 2, ly),
          Offset(tx, ly),
        ], p.pillar.color, sub: true));
        final recs = data.recordsIn(c.id);
        nodes.add(LivingNode(
          at: Offset(outerX, ly),
          size: const Size(190, 40),
          title: c.name,
          subtitle: _records(recs.length),
          icon: data.categoryIcon(c),
          color: p.pillar.color,
          target: LivingTarget.category(c.id),
          badge: data.badgeFor(recs),
        ));
      }
    }
  }
  return LivingLayout(
    nodes: nodes,
    edges: edges,
    reach: Size(tall ? 585 : 725, reachY),
    centreTitle: data.familyName,
    centreSubtitle: '${_records(data.total)} · ${data.pillars.length} pillars',
  );
}

LivingLayout _pillar(LivingData data, LivingPillar p, bool tall) {
  final nodes = <LivingNode>[];
  final edges = <LivingEdge>[];
  final color = p.pillar.color;
  final col = tall ? 225.0 : 280.0;
  final outer = tall ? 430.0 : 595.0;
  final leafGap = tall ? 62.0 : 54.0;
  const blockGap = 36.0;
  final cats = p.categories;
  final leftCount = (cats.length / 2).ceil();
  var reachY = 280.0;
  for (final (s, list) in [
    cats.take(leftCount).toList(),
    cats.skip(leftCount).toList()
  ].indexed) {
    final side = s == 0 ? -1.0 : 1.0;
    // Up to five records each; a sixth slot says how many more.
    List<Record> shown(Category c) => data.recordsIn(c.id).take(5).toList();
    final (centres, total) = _stack(
        [for (final c in list) math.max(1, shown(c).length)],
        leafGap,
        blockGap);
    reachY = math.max(reachY, total / 2 + 60);
    for (final (i, c) in list.indexed) {
      final cy = centres[i];
      final x = side * col;
      edges.add(LivingEdge([
        Offset(side * 86, 0),
        Offset(side * 150, 0),
        Offset(side * 150, cy),
        Offset(x - side * 95, cy)
      ], color));
      final all = data.recordsIn(c.id);
      nodes.add(LivingNode(
        at: Offset(x, cy),
        size: const Size(190, 58),
        title: c.name,
        subtitle: _records(all.length),
        icon: data.categoryIcon(c),
        color: color,
        target: LivingTarget.category(c.id),
        badge: data.badgeFor(all),
      ));
      final recs = shown(c);
      final leaves = recs.isEmpty ? 1 : recs.length;
      for (var j = 0; j < leaves; j++) {
        final ly = cy + (j - (leaves - 1) / 2) * leafGap;
        final lx = side * outer;
        edges.add(LivingEdge(
            _elbow(Offset(x + side * 95, cy), Offset(lx - side * 85, ly)),
            color,
            sub: true));
        if (recs.isEmpty) {
          nodes.add(LivingNode(
            at: Offset(lx, ly),
            size: const Size(170, 42),
            title: '+ Add a record',
            subtitle: c.name,
            color: color,
            action: LivingAction.addRecord,
            categoryId: c.id,
            faint: true,
          ));
          continue;
        }
        final r = recs[j];
        // The fifth slot itself says how many aren't shown.
        final more = all.length - 4;
        final last = j == 4 && all.length > 5;
        nodes.add(LivingNode(
          at: Offset(lx, ly),
          size: const Size(170, 42),
          title: last ? '+$more more' : _title(r),
          subtitle: last ? 'Open ${c.name}' : _owner(r),
          color: color,
          target:
              last ? LivingTarget.category(c.id) : LivingTarget.record(r.id),
          badge: last ? null : data.badgeFor([r]),
        ));
      }
    }
  }
  return LivingLayout(
    nodes: nodes,
    edges: edges,
    reach: Size(outer + 110, reachY),
    centreTitle: p.pillar.name,
    centreSubtitle: '${cats.length} categories · ${_records(data.countIn(p))}',
  );
}

LivingLayout _category(LivingData data, Category c, bool tall) {
  final nodes = <LivingNode>[];
  final edges = <LivingEdge>[];
  final color = data.pillarOf(c.id)?.pillar.color ?? Colors.blueGrey;
  final recs = data.recordsIn(c.id);
  final step = tall ? 105.0 : 94.0;
  final x = tall ? 250.0 : 325.0;
  final items = recs.isEmpty ? 1 : recs.length;
  final perLeft = (items / 2).ceil();
  for (var i = 0; i < items; i++) {
    final side = i.isEven ? -1.0 : 1.0;
    final k = i ~/ 2;
    final sideCount = side < 0 ? perLeft : items - perLeft;
    final y = (k - (sideCount - 1) / 2) * step;
    edges.add(LivingEdge([
      Offset(side * 86, 0),
      Offset(side * 150, 0),
      Offset(side * 150, y),
      Offset(side * x - side * 97, y)
    ], color));
    if (recs.isEmpty) {
      nodes.add(LivingNode(
        at: Offset(side * x, y),
        size: const Size(194, 64),
        title: '+ Add a record',
        subtitle: 'Nothing here yet',
        color: color,
        action: LivingAction.addRecord,
        categoryId: c.id,
        faint: true,
      ));
      continue;
    }
    final r = recs[i];
    nodes.add(LivingNode(
      at: Offset(side * x, y),
      size: const Size(194, 64),
      title: _title(r),
      subtitle: [if (r.subtype.isNotEmpty) r.subtype, _owner(r)].join(' · '),
      icon: data.categoryIcon(c),
      color: color,
      target: LivingTarget.record(r.id),
      badge: data.badgeFor([r]),
    ));
  }
  return LivingLayout(
    nodes: nodes,
    edges: edges,
    reach: Size(tall ? 370 : 455, math.max(275, (perLeft + 1) * step / 2 + 70)),
    centreTitle: c.name,
    centreSubtitle: _records(recs.length),
  );
}

LivingLayout _record(LivingData data, Record r, LivingPillar p, bool tall) {
  final nodes = <LivingNode>[];
  final edges = <LivingEdge>[];
  final color = p.pillar.color;
  final facts = data.factsFor(r);
  final step = tall ? 110.0 : 98.0;
  final x = tall ? 245.0 : 310.0;
  final leftCount = (facts.length / 2).ceil();
  for (final (i, f) in facts.indexed) {
    final side = i < leftCount ? -1.0 : 1.0;
    final j = i < leftCount ? i : i - leftCount;
    final count = side < 0 ? leftCount : facts.length - leftCount;
    final y = (j - (count - 1) / 2) * step;
    edges.add(LivingEdge([
      Offset(side * 85, 0),
      Offset(side * 150, 0),
      Offset(side * 150, y),
      Offset(side * x - side * 90, y)
    ], color, sub: true));
    nodes.add(LivingNode(
      at: Offset(side * x, y),
      size: const Size(180, 60),
      title: f.label,
      subtitle: f.value,
      color: color,
    ));
  }
  // Below the centre: open the record itself.
  edges.add(LivingEdge([const Offset(0, 98), const Offset(0, 150)], color));
  nodes.add(LivingNode(
    at: const Offset(0, 185),
    size: const Size(180, 58),
    title: 'Open record',
    subtitle: 'Details, tasks, files',
    icon: Icons.open_in_new,
    color: color,
    action: LivingAction.openRecord,
    target: LivingTarget.record(r.id),
  ));
  final rows = math.max(leftCount, facts.length - leftCount);
  return LivingLayout(
    nodes: nodes,
    edges: edges,
    reach: Size(x + 110, math.max(260, (rows + 1) * step / 2 + 40)),
    centreTitle: _title(r),
    centreSubtitle:
        [if (r.subtype.isNotEmpty) r.subtype, _owner(r)].join(' · '),
  );
}

String _title(Record r) =>
    r.title.isEmpty ? (r.subtype.isEmpty ? 'Untitled' : r.subtype) : r.title;

String _owner(Record r) => r.ownerName.isEmpty ? 'You' : r.ownerName;
