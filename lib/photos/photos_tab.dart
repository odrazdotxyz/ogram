import 'package:flutter/material.dart';

import '../phone/phone_library.dart';
import '../services.dart';
import '../shell/top_bar.dart';
import '../theme/palette.dart';
import 'filter_sheet.dart';
import 'photo_tile.dart';
import 'timeline_model.dart';

/// The Photos tab: one timeline, newest first, grouped by day, 3 columns. It
/// refreshes when shown, when pulled down and when the app comes back.
class PhotosTab extends StatefulWidget {
  const PhotosTab({super.key});

  @override
  State<PhotosTab> createState() => _PhotosTabState();
}

class _PhotosTabState extends State<PhotosTab> with WidgetsBindingObserver {
  TimelineModel? _model;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_model == null) {
      _model = Services.of(context).timeline;
      _model!.refresh();
    }
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final m = _model!;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) => Scaffold(
        appBar: TopBar(below: _FilterRow(model: m)),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            slivers: [
              if (m.access == PhoneAccess.denied)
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
              if (m.error != null &&
                  m.error != 'offline' &&
                  m.error != 'partial')
                SliverToBoxAdapter(
                  child: _Note(
                    icon: Icons.error_outline,
                    text: 'Some pictures could not be shown (${m.error})',
                  ),
                ),
              for (final s in m.sections) ...[
                SliverToBoxAdapter(child: _DayHeader(label: s.label)),
                SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 2,
                    crossAxisSpacing: 2,
                  ),
                  itemCount: s.entries.length,
                  itemBuilder: (context, i) => PhotoTile(entry: s.entries[i]),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _allow() async {
    await Services.of(context).phone.request();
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

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.label});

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
