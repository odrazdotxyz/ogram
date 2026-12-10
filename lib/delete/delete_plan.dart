import '../core/models.dart';
import '../photos/timeline_model.dart';

/// Which copy a delete removes, by the view it was asked from: Phone the
/// phone copy, Server the server copy, All asks for a picture on both. A
/// phone folder deletes as Phone, a server folder as Server, Favorites as All.
enum DeleteScope { phone, server, all }

/// The answer to "Delete from where?" for pictures on both.
enum Copies { phone, server, both }

DeleteScope scopeOf(Show show) => switch (show) {
  Show.all => DeleteScope.all,
  Show.phone => DeleteScope.phone,
  Show.server => DeleteScope.server,
};

/// What a delete removes: phone pictures (to Android's trash) and server
/// files (to the server's trash), in the order given.
class DeletePlan {
  const DeletePlan({
    required this.phoneIds,
    required this.server,
    required this.bothCount,
    required this.needsAsking,
  });

  final List<String> phoneIds;
  final List<ServerFile> server;

  /// Pictures with both copies.
  final int bothCount;

  /// All, with a picture on both, and no answer yet.
  final bool needsAsking;

  bool get isEmpty => phoneIds.isEmpty && server.isEmpty;
}

/// The plan for [entries] seen in [scope]; [copies] answers for pictures on
/// both under [DeleteScope.all]. Archive-only pictures are left out.
DeletePlan planDelete(
  List<TimelineEntry> entries,
  DeleteScope scope, {
  Copies? copies,
}) {
  final phone = <String>[];
  final server = <ServerFile>[];
  var both = 0;
  for (final e in entries) {
    final p = e.phone, s = e.server;
    if (p != null && s != null) both++;
    final takePhone = switch (scope) {
      DeleteScope.phone => p != null,
      DeleteScope.server => false,
      DeleteScope.all => p != null && (s == null || copies != Copies.server),
    };
    final takeServer = switch (scope) {
      DeleteScope.phone => false,
      DeleteScope.server => s != null,
      DeleteScope.all => s != null && (p == null || copies != Copies.phone),
    };
    if (takePhone) phone.add(p!.id);
    if (takeServer) server.add(s!);
  }
  return DeletePlan(
    phoneIds: phone,
    server: server,
    bothCount: both,
    needsAsking: scope == DeleteScope.all && both > 0 && copies == null,
  );
}
