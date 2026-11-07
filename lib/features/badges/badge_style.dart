import 'package:flutter/material.dart';

/// バッジの見た目（アイコン＋色）の共通定義とウィジェット。
/// オーナーのバッジ作成・グループ報酬表示・獲得ダイアログ・コレクション画面で共有する。

/// プリセットのアイコン（key は DB の badges.icon に保存する文字列）。
/// Web でも確実に描画できる Material アイコンのみを使う。
const Map<String, IconData> badgeIcons = {
  'medal': Icons.military_tech,
  'trophy': Icons.emoji_events,
  'star': Icons.star,
  'crown': Icons.workspace_premium,
  'fire': Icons.local_fire_department,
  'ramen': Icons.ramen_dining,
  'heart': Icons.favorite,
  'sparkle': Icons.auto_awesome,
};

/// プリセットの色（hex は DB の badges.color に保存する文字列）。
const List<String> badgeColorHexes = [
  '#C9A227', // 金
  '#D2521E', // 朱
  '#B71C1C', // 赤
  '#2E7D32', // 緑
  '#1565C0', // 青
  '#6A1B9A', // 紫
  '#00838F', // 青緑
  '#4A3526', // 茶
];

/// アイコンキー → IconData（不明なら medal）。
IconData badgeIconFromKey(String? key) =>
    badgeIcons[key] ?? Icons.military_tech;

/// hex 文字列 → Color（不明なら金）。
Color badgeColorFromHex(String? hex) {
  if (hex == null || hex.isEmpty) return const Color(0xFFC9A227);
  var h = hex.replaceAll('#', '').trim();
  if (h.length == 6) h = 'FF$h';
  return Color(int.tryParse(h, radix: 16) ?? 0xFFC9A227);
}

/// メダル風のバッジ表示（円形＋アイコン）。
/// [locked] が true のときは未獲得としてグレーで表示する。
class BadgeMedal extends StatelessWidget {
  const BadgeMedal({
    super.key,
    required this.icon,
    required this.color,
    this.size = 64,
    this.locked = false,
  });

  final IconData icon;
  final Color color;
  final double size;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final base = locked ? const Color(0xFFBDB5A6) : color;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base, Color.lerp(base, Colors.black, 0.28)!],
        ),
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: Icon(
        locked ? Icons.lock_outline : icon,
        color: Colors.white,
        size: size * 0.5,
      ),
    );
  }
}
