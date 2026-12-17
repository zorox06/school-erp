import 'package:supabase_flutter/supabase_flutter.dart';

/// The dashboard RPCs return at most 100 rows. Use the same signed-in
/// session and RLS for every subsequent page. Never use a partial total.
Future<List<Map<String, dynamic>>> schoolPages(
  SupabaseClient client,
  String table,
  String columns,
  Map<String, Object> scope,
) async {
  final rows = <Map<String, dynamic>>[];
  String? after;
  while (true) {
    final filter = client.from(table).select(columns).match(scope);
    final batch = await (after == null ? filter : filter.gt('id', after))
        .order('id', ascending: true)
        .limit(100)
        .timeout(const Duration(seconds: 20));
    rows.addAll(batch);
    if (batch.length < 100) return rows;
    after = batch.last['id'] as String;
  }
}
