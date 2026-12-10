import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../delete/delete_plan.dart';
import '../selection/selection.dart';
import '../selection/selection_bars.dart';
import '../services.dart';
import '../shell/top_bar.dart';
import '../theme/palette.dart';
import 'filter_sheet.dart';
import 'photo_tile.dart';
import '../viewer/viewer_page.dart';
import 'timeline_model.dart';

/// The Photos tab: one timeline, newest first, grouped by day, 3 columns. It
/// refreshes when shown, when pulled down and when the app comes back.
class PhotosTab extends StatefulWidget {
  const PhotosTab({super.key});

  @override
  State<PhotosTab> createState() => _PhotosTabState();
}

/// One row of the grid: a day's header, or up to three pictures.
class _Row {
  const _Row.header(this.label) : entries = const [];
  const _Row.tiles(this.entries) : label = null;

  final String? label;
  final List<TimelineEntry> entries;
}

/// The day sections as one flat list of rows: the list builds only the rows
/// on screen, however many days there are.
List<_Row> _rowsOf(List<DaySection> sections) => [
  for (final s in sections) ...[
    _Row.header(s.label),
    for (var i = 0; i < s.entries.length; i += 3)
      _Row.tiles(
        s.entries.sublist(
          i,
          i + 3 > s.entries.length ? s.entries.length : i + 3,
        ),
      ),
  ],
];

class _PhotosTabState extends State<PhotosTab> with WidgetsBindingObserver {
  TimelineModel? _model;
  List<DaySection>? _rowsFor;
  List<_Row> _rows = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_model == null) {
      final s = Services.of(context);
      _selection = s.selection;
      _model = s.timeline
        ..loaded.addListener(_loaded)
        ..addListener(_filterChanged);
      _filter = (_model!.show, _model!.favoritesOnly);
      _model!.refresh();
    }
  }

  Selection? _selection;
  (Show, bool)? _filter;

  /// What was selected and is gone (deleted elsewhere) is no longer.
  void _loaded() => _selection!.keepOnly(_model!.all);

  /// Another filter shows other pictures: the selection ends.
  void _filterChanged() {
    final now = (_model!.show, _model!.favoritesOnly);
    if (now == _filter) return;
    _filter = now;
    _selection!.clear();
  }

  @override
  void dispose() {
    _model?.loaded.removeListener(_loaded);
    _model?.removeListener(_filterChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() {
    Services.of(context).thumbnails.forgetFailures();
    return _model!.refresh();
  }

  List<_Row> _rowsNow(TimelineModel m) {
    final sections = m.sections;
    if (!identical(sections, _rowsFor)) {
      _rowsFor = sections;
      _rows = _rowsOf(sections);
    }
    return _rows;
  }

  @override
  Widget build(BuildContext context) {
    final m = _model!;
    final sel = _selection!;
    return ListenableBuilder(
      listenable: Listenable.merge([m, sel]),
      builder: (context, _) {
        final rows = _rowsNow(m);
        final denied =
            m.access == PhoneAccess.denied || m.access == PhoneAccess.blocked;
        return Scaffold(
          appBar: sel.active
              ? SelectionTopBar(count: sel.count, onClose: sel.clear)
              : TopBar(below: _FilterRow(model: m)),
          body: RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(
              slivers: [
                if (denied)
                  SliverToBoxAdapter(child: _AllowRow(onAllow: _allow)),
                if (m.access == PhoneAccess.limited)
                  const SliverToBoxAdapter(
                    child: _Note(
                      icon: Icons.photo_outlined,
                      text: 'Showing the photos you allowed',
                    ),
                  ),
                if (m.partial || m.error == 'offline' || m.error == 'partial')
                  const SliverToBoxAdapter(
                    child: _Note(
                      icon: Icons.cloud_off_outlined,
                      text: 'Server not reachable',
                    ),
                  ),
                if (m.error == 'phone')
                  const SliverToBoxAdapter(
                    child: _Note(
                      icon: Icons.phone_android,
                      text: "This phone's pictures could not be read",
                    ),
                  ),
                if (m.error != null &&
                    !const ['offline', 'partial', 'phone'].contains(m.error))
                  SliverToBoxAdapter(
                    child: _Note(
                      icon: Icons.error_outline,
                      text: 'Some pictures could not be shown (${m.error})',
                    ),
                  ),
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    if (r.label != null) return DayHeader(label: r.label!);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Row(
                        children: [
                          for (var k = 0; k < 3; k++) ...[
                            if (k > 0) const SizedBox(width: 2),
                            Expanded(
                              child: AspectRatio(
                                aspectRatio: 1,
                                child: k < r.entries.length
                                    ? PhotoTile(
                                        entry: r.entries[k],
                                        selected: sel.contains(r.entries[k]),
                                        onLongPress: () =>
                                            sel.toggle(r.entries[k]),
                                        onTap: sel.active
                                            ? () => sel.toggle(r.entries[k])
                                            : () => openViewer(
                                                context,
                                                [
                                                  for (final s in m.sections)
                                                    ...s.entries,
                                                ],
                                                r.entries[k],
                                                scope: scopeOf(m.show),
                                              ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Asks for access; when the system no longer asks (denied for good), opens
  /// the app's settings page, where it can still be allowed.
  Future<void> _allow() async {
    final phone = Services.of(context).phone;
    if (await phone.request() == PhoneAccess.blocked) {
      await phone.openSettings();
    }
    await _model!.refresh();
  }
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.model});

  final TimelineModel model;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    final n = model.count;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Semantics(
            button: true,
            label:
                'Show ${FilterSheet.label(model.show)}${model.favoritesOnly ? ', favorites only' : ''}',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => FilterSheet(model: model),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: p.raised,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: p.line),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (model.favoritesOnly)
                          Icon(Icons.star, size: 16, color: p.ink),
                        Text(FilterSheet.label(model.show)),
                        Icon(Icons.arrow_drop_down, size: 18, color: p.ink),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              n == 1 ? '1 photo' : '$n photos',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// A day's header in the grid.
class DayHeader extends StatelessWidget {
  const DayHeader({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
    child: Semantics(
      header: true,
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.line),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: p.muted),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

class _AllowRow extends StatelessWidget {
  const _AllowRow({required this.onAllow});

  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Material(
        color: p.raised,
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          minTileHeight: 56,
          leading: Icon(Icons.photo_library_outlined, color: p.ink),
          title: const Text('Allow access to your photos'),
          subtitle: Text(
            'To show this phone\'s pictures beside your server\'s',
            style: TextStyle(color: p.muted),
          ),
          onTap: onAllow,
        ),
      ),
    );
  }
}
