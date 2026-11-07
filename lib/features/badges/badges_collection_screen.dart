import 'package:flutter/material.dart';

import '../../core/supabase.dart';
import 'badge_style.dart';

/// 獲得したバッジのコレクション画面（クーポンタブのヘッダーから開く）。
class BadgesCollectionScreen extends StatefulWidget {
  const BadgesCollectionScreen({super.key});

  @override
  State<BadgesCollectionScreen> createState() => _BadgesCollectionScreenState();
}

class _BadgesCollectionScreenState extends State<BadgesCollectionScreen> {
  static const _paper = Color(0xFFF3ECDD);
  static const _ink = Color(0xFF3A2A1C);

  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  Future<List<Map<String, dynamic>>> _fetch() async {
    final rows = await supabase
        .from('user_badges')
        .select('id, earned_at, badges(name, description, icon, color)')
        .order('earned_at', ascending: false);
    return (rows as List).cast<Map<String, dynamic>>();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _paper,
      appBar: AppBar(title: const Text('獲得したバッジ')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _message('取得に失敗しました:\n${snapshot.error}');
          }
          final items = snapshot.data ?? [];
          if (items.isEmpty) {
            return _message(
                'まだバッジがありません。\n辞典のグループでチェキを揃えて獲得できます。');
          }
          return GridView.builder(
            padding: const EdgeInsets.all(20),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 20,
              crossAxisSpacing: 12,
              childAspectRatio: 0.78,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final badge = items[i]['badges'] as Map<String, dynamic>?;
              final name = badge?['name'] as String? ?? 'バッジ';
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BadgeMedal(
                    icon: badgeIconFromKey(badge?['icon'] as String?),
                    color: badgeColorFromHex(badge?['color'] as String?),
                    size: 72,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700, color: _ink),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _message(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _ink, height: 1.6)),
        ),
      );
}
