import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../core/supabase.dart';
import '../auth/account_button.dart';

/// 辞典導入店マップ。
/// 現在地を取得して周辺の辞典導入店を検索する（近傍検索は PostGIS の RPC が担当）。
/// 現在地が取れない / 周辺に店が無い場合は会津若松での検索にフォールバックできる。
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  // 羊皮紙調のテーマカラー
  static const _parchment = Color(0xFFF0E4C8);
  static const _parchmentBar = Color(0xFFEFE6CF);
  // 地図上のボタンのアイコン色（辞典テーマの茶色）
  static const _mapControlInk = Color(0xFF4A3526);

  /// タイルの彩度を 65% に落とす色マトリクス（Rec.709 輝度）。
  /// これにクリーム色の乗算を重ねて「古地図/羊皮紙」調にする。
  static const List<double> _desaturate = [
    0.724, 0.250, 0.025, 0, 0, //
    0.074, 0.900, 0.025, 0, 0, //
    0.074, 0.250, 0.675, 0, 0, //
    0, 0, 0, 1, 0, //
  ];

  /// 会津若松駅周辺（フォールバックの中心）
  static const _aizu = LatLng(37.4948, 139.9296);
  static const double _radiusNear = 5000; // 現在地周辺の検索半径(m)
  static const double _radiusAizu = 100000; // 会津全体を見るための広い半径(m)

  final _mapController = MapController();

  LatLng? _currentLocation;
  List<Marker> _restaurantMarkers = [];
  bool _loading = true;
  String? _error;
  bool _noResults = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final pos = await _getCurrentPosition();
    final center = pos != null ? LatLng(pos.latitude, pos.longitude) : _aizu;
    if (pos != null) _currentLocation = center;
    await _search(center, pos != null ? _radiusNear : _radiusAizu);
    _safeMove(center, pos != null ? 14 : 12);
  }

  Future<Position?> _getCurrentPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      return await Geolocator.getCurrentPosition();
    } catch (_) {
      return null;
    }
  }

  Future<void> _search(LatLng center, double radiusM) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await supabase.rpc(
        'nearby_restaurants',
        params: {
          'lat': center.latitude,
          'lng': center.longitude,
          'radius_m': radiusM.toInt(),
        },
      ) as List;

      if (!mounted) return;
      setState(() {
        _restaurantMarkers = rows.map((row) {
          final r = row as Map<String, dynamic>;
          final id = r['id'] as String;
          final name = r['name'] as String? ?? '';
          final address = r['address'] as String? ?? '';
          return Marker(
            point: LatLng(
              (r['lat_out'] as num).toDouble(),
              (r['lng_out'] as num).toDouble(),
            ),
            width: 46,
            height: 54,
            // ピンの「先端（下）」を座標に合わせる
            alignment: Alignment.bottomCenter,
            child: GestureDetector(
              onTap: () => _showRestaurantSheet(id, name, address),
              child: const _RestaurantPin(),
            ),
          );
        }).toList();
        _noResults = rows.isEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _safeMove(LatLng center, double zoom) {
    try {
      _mapController.move(center, zoom);
    } catch (_) {
      // マップ未構築時は無視（initialCenter が使われる）
    }
  }

  Future<void> _goToCurrent() async {
    final pos = await _getCurrentPosition();
    if (pos == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('現在地を取得できませんでした（位置情報の許可を確認してください）')),
        );
      }
      return;
    }
    final center = LatLng(pos.latitude, pos.longitude);
    setState(() => _currentLocation = center);
    await _search(center, _radiusNear);
    _safeMove(center, 14);
  }

  Future<void> _goToAizu() async {
    await _search(_aizu, _radiusAizu);
    _safeMove(_aizu, 12);
  }

  /// ピンをタップしたときの店舗情報シート（お祭り仕様）。
  /// 赤いのれん風ヘッダー＋金の「祭」エンブレムで、提灯ピンと世界観をそろえる。
  void _showRestaurantSheet(String id, String name, String address) {
    const paper = Color(0xFFF3ECDD); // 本体の辞典ページ色（辞典詳細と同じ紙色）
    const gold = Color(0xFFEAC45A); // 金アクセント
    const goldDim = Color(0xFFD9B24A); // のれんの金トリム
    const ink = Color(0xFF3A2A1C); // 辞典の文字色（茶）

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        child: Container(
          decoration: const BoxDecoration(
            color: paper,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            boxShadow: [
              BoxShadow(
                color: Colors.black38,
                blurRadius: 12,
                offset: Offset(0, -2),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── 赤いのれん風ヘッダー（金トリム＋「祭」エンブレム）──
              Container(
                width: double.infinity,
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFFEA3A3C), Color(0xFFC0171E)],
                  ),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                  border: Border(
                    bottom: BorderSide(color: goldDim, width: 2),
                  ),
                ),
                child: Stack(
                  children: [
                    // 背景に打ち上げ花火（金・白）を描画
                    const Positioned.fill(
                      child: CustomPaint(painter: _FireworksPainter()),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                      child: Column(
                        children: [
                          // つまみ
                          Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: gold,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              // 金丸＋「祭」（提灯ピンと同じモチーフ）
                              Container(
                                width: 40,
                                height: 40,
                                alignment: Alignment.center,
                                decoration: const BoxDecoration(
                                  color: gold,
                                  shape: BoxShape.circle,
                                ),
                                child: const Text(
                                  '祭',
                                  style: TextStyle(
                                    color: Color(0xFF9E1319),
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  name,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // ── 本体（クリーム地）──
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (address.isNotEmpty) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.place,
                              size: 18, color: Color(0xFFC0171E)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              address,
                              style: const TextStyle(color: ink, fontSize: 14),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                    ],
                    SizedBox(
                      width: double.infinity,
                      // 辞典を見るボタンはアプリ標準（辞典テーマ）の色に戻す
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          context.push('/restaurant/$id');
                        },
                        icon: const Icon(Icons.menu_book),
                        label: const Text('辞典を見る'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Marker> get _allMarkers {
    final markers = [..._restaurantMarkers];
    final loc = _currentLocation;
    if (loc != null) {
      markers.add(
        Marker(
          point: loc,
          width: 22,
          height: 22,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF2E7DF6),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                BoxShadow(color: Colors.black38, blurRadius: 4),
              ],
            ),
          ),
        ),
      );
    }
    return markers;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _parchment,
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: const MapOptions(
              initialCenter: _aizu,
              initialZoom: 12,
              backgroundColor: _parchment,
            ),
            children: [
              TileLayer(
                // キー不要の OpenStreetMap 標準タイル（CORS(*) 対応）。
                // 本番では利用規約・レート制限に配慮した提供元を検討する。
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.foodfolio.foodfolio',
                // 彩度を落として → クリーム色を乗算し、古地図/羊皮紙調に。
                tileBuilder: (context, tileWidget, tile) => ColorFiltered(
                  colorFilter: const ColorFilter.mode(
                    Color(0xFFF2E8CE),
                    BlendMode.multiply,
                  ),
                  child: ColorFiltered(
                    colorFilter: const ColorFilter.matrix(_desaturate),
                    child: tileWidget,
                  ),
                ),
              ),
              MarkerLayer(markers: _allMarkers),
            ],
          ),
          // 右上の検索・アカウント（ヘッダーの代わりに地図の上へ直接置く）
          Positioned(
            top: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Container(
                  decoration: BoxDecoration(
                    color: _parchmentBar,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: const Color(0xFFB8860B),
                      width: 2,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 5,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  // アカウントボタン（PopupMenuButton）のアイコン色もそろえる
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      popupMenuTheme: Theme.of(context)
                          .popupMenuTheme
                          .copyWith(iconColor: _mapControlInk),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '会津若松で探す',
                          icon: const Icon(Icons.search),
                          color: _mapControlInk,
                          onPressed: _goToAizu,
                        ),
                        const AccountButton(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 右下の方位磁石（タップで現在地へ）
          Positioned(
            right: 16,
            bottom: 16,
            child: Tooltip(
              message: '現在地へ',
              child: GestureDetector(
                onTap: _goToCurrent,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _parchmentBar,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFB8860B),
                      width: 2,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 5,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.explore,
                    color: Color(0xFFB8860B),
                    size: 30,
                  ),
                ),
              ),
            ),
          ),
          if (_loading) const Center(child: CircularProgressIndicator()),
          if (!_loading && _noResults)
            Positioned(
              left: 12,
              right: 12,
              // 右上の検索・アカウント（高さ約 52 + 余白）と重ならない位置
              top: MediaQuery.paddingOf(context).top + 76,
              child: Material(
                elevation: 2,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Expanded(child: Text('近くに辞典導入店がありません。')),
                      TextButton(
                        onPressed: _goToAizu,
                        child: const Text('会津若松で探す'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_error != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Material(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '店舗の取得に失敗しました:\n$_error',
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 辞典導入店を示す「お祭りの赤提灯（ちょうちん）」型ピン。
/// 赤い提灯の中央に金色の「祭」。上下に黒いキャップ、下に房（ふさ）。
/// ピンの先端（房の下端）が座標に合うよう bottomCenter で配置される。
class _RestaurantPin extends StatelessWidget {
  const _RestaurantPin();

  @override
  Widget build(BuildContext context) {
    const cap = Color(0xFF3A2A1E); // 上下キャップの黒
    const gold = Color(0xFFEAC45A); // 「祭」と房の金
    const goldDim = Color(0xFFD9B24A); // 提灯の金リング

    return SizedBox(
      width: 46,
      height: 54,
      child: Column(
        // 房（下端）を座標に合わせるため下寄せ
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          // 上キャップ
          Container(
            width: 20,
            height: 5,
            decoration: BoxDecoration(
              color: cap,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // 提灯本体（赤のグラデ＋金の「祭」＋上下の金リング）
          Container(
            width: 42,
            height: 32,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFEA3A3C), Color(0xFFC0171E)],
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF9E1319)),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 4,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: const [
                Positioned(
                  top: 5,
                  left: 5,
                  right: 5,
                  child: SizedBox(
                    height: 1.5,
                    child: ColoredBox(color: goldDim),
                  ),
                ),
                Positioned(
                  bottom: 5,
                  left: 5,
                  right: 5,
                  child: SizedBox(
                    height: 1.5,
                    child: ColoredBox(color: goldDim),
                  ),
                ),
                Text(
                  '祭',
                  style: TextStyle(
                    color: gold,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    height: 1.0,
                  ),
                ),
              ],
            ),
          ),
          // 下キャップ
          Container(
            width: 20,
            height: 4,
            decoration: BoxDecoration(
              color: cap,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // 房（ふさ）
          Container(
            width: 2.5,
            height: 8,
            decoration: const BoxDecoration(
              color: gold,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(2)),
            ),
          ),
        ],
      ),
    );
  }
}

/// 店舗シートのヘッダー赤地の背景に描く打ち上げ花火（金・白）。
/// 放射状の光線＋先端の光点で数発を配置する。文字の背面に薄く描画する。
class _FireworksPainter extends CustomPainter {
  const _FireworksPainter();

  static const _gold = Color(0xFFEAC45A);
  static const _white = Color(0xFFFFF4D6);

  @override
  void paint(Canvas canvas, Size size) {
    // (中心の相対位置, 半径, 色, 光線数)
    _burst(canvas, Offset(size.width * 0.15, size.height * 0.42), 16, _gold, 12);
    _burst(
        canvas, Offset(size.width * 0.86, size.height * 0.32), 19, _white, 14);
    _burst(canvas, Offset(size.width * 0.50, size.height * 0.16), 11, _gold, 10);
  }

  void _burst(Canvas canvas, Offset c, double r, Color color, int rays) {
    final line = Paint()
      ..color = color.withValues(alpha: 0.5)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final dot = Paint()..color = color.withValues(alpha: 0.85);
    final innerR = r * 0.35;
    for (var i = 0; i < rays; i++) {
      final a = (2 * math.pi / rays) * i;
      final dx = math.cos(a);
      final dy = math.sin(a);
      final tip = Offset(c.dx + dx * r, c.dy + dy * r);
      canvas.drawLine(Offset(c.dx + dx * innerR, c.dy + dy * innerR), tip, line);
      canvas.drawCircle(tip, 1.4, dot); // 先端の光点
    }
    canvas.drawCircle(c, 1.8, dot); // 中心
  }

  @override
  bool shouldRepaint(covariant _FireworksPainter oldDelegate) => false;
}
