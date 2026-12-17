import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/data.dart';
import '../../core/phase_one/models.dart';
import '../../core/phase_one/sync.dart';
import '../../core/theme.dart';
import '../../ui/components.dart';

part 'widgets/status.dart';

class FastAttendanceScreen extends StatefulWidget {
  const FastAttendanceScreen({super.key, this.embedded = false});
  final bool embedded;
  @override
  State<FastAttendanceScreen> createState() => FastAttendanceScreenState();
}

class FastAttendanceScreenState extends State<FastAttendanceScreen>
    with WidgetsBindingObserver {
  String? classId;
  String query = '';
  DateTime day = DateUtils.dateOnly(DateTime.now());
  bool saving = false, initialized = false;
  String get dayKey => DateFormat('yyyy-MM-dd').format(day);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!initialized) {
      initialized = true;
      final c = AppScope.of(context);
      classId = c.selectedClassId ?? c.snapshot.classes.firstOrNull?.id;
      if (classId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) c.phaseOne?.loadRoster(classId!);
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      AppScope.of(context).phaseOne?.sync();
    }
  }

  final drafts =
      <
        String,
        ({AttendanceStatus status, AttendanceReason? reason, String? base})
      >{};
  bool get dirty => drafts.isNotEmpty;
  void stage(
    PhaseOneController p,
    RosterStudent student,
    AttendanceStatus status, [
    AttendanceReason? reason,
  ]) {
    final old = p.entries['${student.id}/$dayKey'];
    if (old?.status == status && old?.reason == reason) {
      drafts.remove(student.id);
    } else {
      drafts[student.id] = (
        status: status,
        reason: reason,
        base: drafts.containsKey(student.id)
            ? drafts[student.id]!.base
            : old?.operationId,
      );
    }
  }

  Future<bool> confirmExit() async {
    if (saving) return false;
    if (!dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard attendance changes?'),
        content: const Text(
          'The changes in this register have not been saved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) setState(drafts.clear);
    return leave == true;
  }

  Future<void> save(PhaseOneController p, List<RosterStudent> roster) async {
    if (saving || !dirty) return;
    final changes = <(RosterStudent, AttendanceStatus, AttendanceReason?)>[];
    for (final student in roster) {
      final draft = drafts[student.id];
      if (draft == null) continue;
      if (p.entries['${student.id}/$dayKey']?.operationId != draft.base) {
        tell(
          context,
          'The mark for ${student.name} changed. Discard and review the latest register.',
        );
        return;
      }
      changes.add((student, draft.status, draft.reason));
    }
    if (changes.length != drafts.length) {
      tell(
        context,
        'The class list changed. Discard and review the latest register.',
      );
      return;
    }
    setState(() => saving = true);
    try {
      await p.mark(changes, dayKey);
      if (!mounted) return;
      setState(drafts.clear);
      HapticFeedback.lightImpact();
      tell(context, 'Attendance saved on this device');
    } catch (_) {
      if (mounted) tell(context, 'Could not save. Your draft is still here.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> reasonSheet(PhaseOneController p, RosterStudent s) async {
    final draft = drafts[s.id];
    final current = p.entries['${s.id}/$dayKey'];
    var status = draft?.status ?? current?.status ?? AttendanceStatus.absent;
    final approved =
        AppScope.of(context).features
            ?.rows('leaves')
            .any(
              (r) =>
                  r['student_id'] == s.id &&
                  r['status'] == 'approved' &&
                  (r['starts_on']?.toString() ?? 'z').compareTo(dayKey) <= 0 &&
                  (r['ends_on']?.toString() ?? '').compareTo(dayKey) >= 0,
            ) ??
        false;
    if (current == null && draft == null && approved) {
      status = AttendanceStatus.leave;
    }
    AttendanceReason? reason = draft != null
        ? draft.reason
        : current?.reason ?? (approved ? AttendanceReason.excused : null);
    final result =
        await showModalBottomSheet<(AttendanceStatus, AttendanceReason?)>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (context) => StatefulBuilder(
            builder: (context, setSheet) => SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (approved)
                        const InfoBanner('Approved leave for this date'),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ActionChip(
                          label: const Text('Bus delay · late, excused'),
                          onPressed: () => setSheet(() {
                            status = AttendanceStatus.late;
                            reason = AttendanceReason.excused;
                          }),
                        ),
                      ),
                      Text(
                        s.name,
                        style: textStyle(22, weight: FontWeight.w800),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Attendance status',
                        style: textStyle(13, color: context.tones.muted),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: AttendanceStatus.values
                            .map(
                              (v) => ChoiceChip(
                                label: Text(_label(v.name)),
                                selected: status == v,
                                onSelected: (_) => setSheet(() => status = v),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: AttendanceReason.values
                            .map(
                              (v) => ChoiceChip(
                                label: Text(_label(v.name)),
                                selected: reason == v,
                                onSelected: (_) => setSheet(
                                  () => reason = reason == v ? null : v,
                                ),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, (
                          status,
                          status == AttendanceStatus.present ? null : reason,
                        )),
                        child: const Text('Apply to draft'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
    if (result != null && mounted) {
      setState(() => stage(p, s, result.$1, result.$2));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final p = c.phaseOne;
    final embedded = widget.embedded;
    final t = context.tones;
    return PopScope(
      canPop: embedded || (!dirty && !saving),
      onPopInvokedWithResult: (popped, _) async {
        if (!popped && !embedded && await confirmExit() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: embedded ? null : AppBar(title: const Text('Class attendance')),
        body: SafeArea(
          top: !embedded,
          bottom: !embedded,
          child: !c.workspace.canMarkAttendance
              ? const Center(
                  child: Text(
                    'This register is available to authorized school staff.',
                  ),
                )
              : p == null
              ? const ContentList(
                  children: [
                    EmptyPanel(
                      icon: LucideIcons.users,
                      title: 'No register linked yet',
                      message: 'Choose a class while online to download its register.',
                    ),
                  ],
                )
              : ListenableBuilder(
                  listenable: p,
                  builder: (context, _) {
                    final roster =
                        p.students.where((s) => s.classId == classId).toList()
                          ..sort((a, b) {
                            final ar = int.tryParse(a.roll ?? ''),
                                br = int.tryParse(b.roll ?? '');
                            if (ar != null && br == null) return -1;
                            if (ar == null && br != null) return 1;
                            final cmp = ar != null && br != null
                                ? ar.compareTo(br)
                                : (a.roll ?? '').compareTo(b.roll ?? '');
                            return cmp == 0 ? a.name.compareTo(b.name) : cmp;
                          });
                    AttendanceStatus? mark(RosterStudent s) =>
                        drafts[s.id]?.status ??
                        p.entries['${s.id}/$dayKey']?.status;
                    final filtered = roster
                        .where(
                          (s) => '${s.name} ${s.roll ?? ""}'
                              .toLowerCase()
                              .contains(query.trim().toLowerCase()),
                        )
                        .toList();
                    final remaining = roster
                        .where((s) => mark(s) == null)
                        .toList();
                    final present = roster
                        .where((s) => mark(s) == AttendanceStatus.present)
                        .length;
                    final exceptions =
                        roster.length - present - remaining.length;
                    final locked = saving || dirty;
                    final validClass = c.snapshot.classes.any(
                      (cl) => cl.id == classId,
                    );
                    final controls = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                key: ValueKey(classId),
                                initialValue: validClass ? classId : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Class',
                                  isDense: true,
                                ),
                                items: c.snapshot.classes
                                    .map(
                                      (e) => DropdownMenuItem(
                                        value: e.id,
                                        child: Text(
                                          e.title ?? 'Class',
                                          overflow: TextOverflow.ellipsis,
                                          style: textStyle(
                                            13,
                                            weight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: locked || p.rosterLoading
                                    ? null
                                    : (v) {
                                        setState(() => classId = v);
                                        if (v != null) {
                                          c.chooseClass(v);
                                          p.loadRoster(v);
                                        }
                                      },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  backgroundColor: t.paper,
                                ),
                                icon: const Icon(
                                  LucideIcons.calendarDays,
                                  size: 16,
                                ),
                                label: Text(
                                  DateFormat('d MMM yyyy').format(day),
                                  style: textStyle(12, weight: FontWeight.w700),
                                ),
                                onPressed: locked
                                    ? null
                                    : () async {
                                        final date = await showDatePicker(
                                          context: context,
                                          initialDate: day,
                                          firstDate: DateTime.now().subtract(
                                            const Duration(days: 365),
                                          ),
                                          lastDate: DateTime.now(),
                                        );
                                        if (date != null && mounted) {
                                          setState(() => day = date);
                                        }
                                      },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('roster-search'),
                          style: textStyle(14),
                          decoration: const InputDecoration(
                            hintText: 'Search name or roll number',
                            prefixIcon: Icon(LucideIcons.search, size: 18),
                          ),
                          onChanged: (v) => setState(() => query = v),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${filtered.length} ${filtered.length == 1 ? 'student' : 'students'}',
                              style: textStyle(15, weight: FontWeight.w800),
                            ),
                            if (remaining.isNotEmpty)
                              TextButton.icon(
                                onPressed: saving || query.isNotEmpty
                                    ? null
                                    : () => setState(() {
                                        for (final s in remaining) {
                                          stage(p, s, AttendanceStatus.present);
                                        }
                                      }),
                                icon: const Icon(LucideIcons.check, size: 17),
                                label: const Text('Mark remaining present'),
                              ),
                          ],
                        ),
                        if (!embedded)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: SyncBadge(controller: p),
                          ),
                        if (p.blockedCount > 0)
                          Text(
                            '${p.blockedCount} changes need attention. Tap sync to retry.',
                            style: textStyle(12, color: t.danger),
                          ),
                        if (p.error != null)
                          Text(p.error!, style: textStyle(12, color: t.danger)),
                        if (p.rosterLoading)
                          const LinearProgressIndicator(minHeight: 2),
                        const SizedBox(height: 8),
                      ],
                    );
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: Column(
                          children: [
                            Expanded(
                              child: CustomScrollView(
                                key: PageStorageKey('roll-$classId-$dayKey'),
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                slivers: [
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      14,
                                      16,
                                      0,
                                    ),
                                    sliver: SliverToBoxAdapter(child: controls),
                                  ),
                                  if (filtered.isEmpty)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.all(20),
                                        child: Text(
                                          roster.isEmpty
                                              ? 'Choose an assigned class while online to download its roster.'
                                              : 'No students match your search.',
                                        ),
                                      ),
                                    ),
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      0,
                                      16,
                                      12,
                                    ),
                                    sliver: SliverList.builder(
                                      itemCount: filtered.length,
                                      itemBuilder: (context, i) {
                                        final s = filtered[i],
                                            status = mark(s),
                                            entry =
                                                p.entries['${s.id}/$dayKey'];
                                        final isPresent =
                                            status == AttendanceStatus.present;
                                        final reason = drafts.containsKey(s.id)
                                            ? drafts[s.id]!.reason
                                            : entry?.reason;
                                        final label = status == null
                                            ? 'Unmarked'
                                            : status == AttendanceStatus.leave
                                            ? 'On leave'
                                            : _label(status.name);
                                        final duration = schoolMotion(
                                          context,
                                          190,
                                          70,
                                        );
                                        return Padding(
                                          key: ValueKey(s.id),
                                          padding: const EdgeInsets.only(
                                            bottom: 7,
                                          ),
                                          child: Surface(
                                            padding: const EdgeInsets.fromLTRB(
                                              12,
                                              8,
                                              6,
                                              8,
                                            ),
                                            onTap: saving
                                                ? null
                                                : () => reasonSheet(p, s),
                                            child: Row(
                                              children: [
                                                if (MediaQuery.sizeOf(context)
                                                        .width >=
                                                    360) ...[
                                                  CircleAvatar(
                                                    radius: 17,
                                                    backgroundColor: t.mint,
                                                    child: Text(
                                                      s.name
                                                          .trim()
                                                          .split(RegExp(r'\s+'))
                                                          .where(
                                                            (w) => w.isNotEmpty,
                                                          )
                                                          .take(2)
                                                          .map(
                                                            (w) => w
                                                                .characters
                                                                .first,
                                                          )
                                                          .join()
                                                          .toUpperCase(),
                                                      style: textStyle(
                                                        11,
                                                        color: t.forest,
                                                        weight: FontWeight.w800,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 10),
                                                ],
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        s.name,
                                                        style: textStyle(
                                                          14,
                                                          weight:
                                                              FontWeight.w800,
                                                        ),
                                                      ),
                                                      if (s.roll != null)
                                                        Text(
                                                          'Roll ${s.roll}',
                                                          style: textStyle(
                                                            11,
                                                            color: t.muted,
                                                          ),
                                                        ),
                                                      AnimatedSwitcher(
                                                        duration: duration,
                                                        child: Text(
                                                          [
                                                            label,
                                                            if (reason != null)
                                                              _label(
                                                                reason.name,
                                                              ),
                                                            if (drafts
                                                                .containsKey(
                                                                  s.id,
                                                                ))
                                                              'Draft'
                                                            else if (entry
                                                                    ?.pending ==
                                                                true)
                                                              'Queued',
                                                          ].join(' · '),
                                                          key: ValueKey(status),
                                                          style: textStyle(
                                                            12,
                                                            color: isPresent
                                                                ? t.teal
                                                                : t.muted,
                                                            weight:
                                                                FontWeight.w700,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                IconButton(
                                                  tooltip:
                                                      'Status and reason for ${s.name}',
                                                  onPressed: saving
                                                      ? null
                                                      : () => reasonSheet(p, s),
                                                  icon: const Icon(
                                                    LucideIcons.chevronDown,
                                                    size: 17,
                                                  ),
                                                ),
                                                Semantics(
                                                  label:
                                                      'Present for ${s.name}',
                                                  child: Switch(
                                                    key: ValueKey(
                                                      'present-${s.id}',
                                                    ),
                                                    value: isPresent,
                                                    onChanged: saving
                                                        ? null
                                                        : (on) => setState(
                                                            () => stage(
                                                              p,
                                                              s,
                                                              on
                                                                  ? AttendanceStatus
                                                                        .present
                                                                  : AttendanceStatus
                                                                        .absent,
                                                            ),
                                                          ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (roster.isNotEmpty &&
                                MediaQuery.viewInsetsOf(context).bottom == 0)
                              Container(
                                color: t.paper,
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  10,
                                  16,
                                  8,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      '$present present · $exceptions ${exceptions == 1 ? 'exception' : 'exceptions'} · ${remaining.length} unmarked',
                                      style: textStyle(
                                        12,
                                        color: t.muted,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 7),
                                    TweenAnimationBuilder<double>(
                                      duration: schoolMotion(context, 320, 80),
                                      tween: Tween(
                                        end:
                                            1 -
                                            remaining.length / roster.length,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      builder: (context, value, _) =>
                                          LinearProgressIndicator(
                                            value: value,
                                            color: t.forest,
                                            backgroundColor: t.mint,
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                          ),
                                    ),
                                    if (dirty) ...[
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          TextButton(
                                            onPressed: saving
                                                ? null
                                                : () => setState(drafts.clear),
                                            child: const Text('Discard'),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: FilledButton(
                                              onPressed: saving
                                                  ? null
                                                  : () => save(p, roster),
                                              child: Text(
                                                saving
                                                    ? 'Saving…'
                                                    : 'Save attendance (${drafts.length})',
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}
