import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/supabase.dart';
import '../badges/badge_style.dart';

/// グループ作成 / 編集フォーム。
/// グループ名・対象メニュー・達成時クーポンを1画面で扱う。
/// - 新規(groupId == null): groups → group_items → coupons の順に作成
/// - 編集(groupId != null): 既存内容を読み込み、更新 / クーポンは upsert / 削除も可能
class GroupFormScreen extends StatefulWidget {
  const GroupFormScreen({super.key, this.groupId});

  /// 編集対象のグループID。null なら新規作成。
  final String? groupId;

  @override
  State<GroupFormScreen> createState() => _GroupFormScreenState();
}

class _GroupFormScreenState extends State<GroupFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _groupName = TextEditingController();
  final _groupDesc = TextEditingController();
  final _couponTitle = TextEditingController();
  final _couponDesc = TextEditingController();
  final _discountValue = TextEditingController(text: '200');
  final _validDays = TextEditingController(text: '30');

  // 達成時の報酬タイプ: 'coupon'（会津コイン導入店）/ 'badge'（その他店）
  String _rewardType = 'coupon';
  final _badgeName = TextEditingController();
  final _badgeDesc = TextEditingController();
  String _badgeIcon = 'medal';
  String _badgeColor = badgeColorHexes.first;

  List<Map<String, dynamic>> _menus = [];
  final Set<String> _selected = {};
  String? _restaurantId;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.groupId != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await supabase.rpc('get_my_restaurant') as List;
      if (rows.isEmpty) {
        setState(() {
          _error = '先に店舗を登録してください';
          _loading = false;
        });
        return;
      }
      final rid = (rows.first as Map)['id'] as String;
      final menus = await supabase
          .from('menu_items')
          .select('id, name')
          .eq('restaurant_id', rid)
          .order('sort_order');

      // 編集時は既存のグループ・メニュー選択・クーポンを読み込んで初期値にする
      if (_isEdit) {
        final g = await supabase
            .from('groups')
            .select(
                'name, description, group_items(menu_item_id), coupons(title, description, discount_value, valid_days), badges(name, description, icon, color)')
            .eq('id', widget.groupId!)
            .single();
        _groupName.text = g['name'] as String? ?? '';
        _groupDesc.text = g['description'] as String? ?? '';
        final items = (g['group_items'] as List?) ?? [];
        _selected
          ..clear()
          ..addAll(items.map((e) => (e as Map)['menu_item_id'] as String));
        final couponRaw = g['coupons'];
        final coupon = couponRaw is List
            ? (couponRaw.isNotEmpty ? couponRaw.first as Map<String, dynamic> : null)
            : couponRaw as Map<String, dynamic>?;
        if (coupon != null) {
          _couponTitle.text = coupon['title'] as String? ?? '';
          _couponDesc.text = coupon['description'] as String? ?? '';
          if (coupon['discount_value'] != null) {
            _discountValue.text = coupon['discount_value'].toString();
          }
          if (coupon['valid_days'] != null) {
            _validDays.text = coupon['valid_days'].toString();
          }
        }
        // バッジがあれば報酬タイプをバッジに切り替えて初期値を反映
        final badgeRaw = g['badges'];
        final badge = badgeRaw is List
            ? (badgeRaw.isNotEmpty ? badgeRaw.first as Map<String, dynamic> : null)
            : badgeRaw as Map<String, dynamic>?;
        if (badge != null) {
          _rewardType = 'badge';
          _badgeName.text = badge['name'] as String? ?? '';
          _badgeDesc.text = badge['description'] as String? ?? '';
          _badgeIcon = badge['icon'] as String? ?? 'medal';
          _badgeColor = badge['color'] as String? ?? badgeColorHexes.first;
        }
      }

      if (!mounted) return;
      setState(() {
        _restaurantId = rid;
        _menus = (menus as List).cast<Map<String, dynamic>>();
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

  @override
  void dispose() {
    _groupName.dispose();
    _groupDesc.dispose();
    _couponTitle.dispose();
    _couponDesc.dispose();
    _discountValue.dispose();
    _validDays.dispose();
    _badgeName.dispose();
    _badgeDesc.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selected.isEmpty) {
      setState(() => _error = 'メニューを1つ以上選択してください');
      return;
    }
    if (_restaurantId == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // 1) グループ本体（作成 or 更新）
      final String gid;
      if (_isEdit) {
        gid = widget.groupId!;
        await supabase.from('groups').update({
          'name': _groupName.text.trim(),
          'description': _groupDesc.text.trim(),
        }).eq('id', gid);
      } else {
        final group = await supabase
            .from('groups')
            .insert({
              'restaurant_id': _restaurantId,
              'name': _groupName.text.trim(),
              'description': _groupDesc.text.trim(),
            })
            .select('id')
            .single();
        gid = group['id'] as String;
      }

      // 2) 対象メニューを入れ替え（全削除 → 選択分を再登録）
      await supabase.from('group_items').delete().eq('group_id', gid);
      await supabase.from('group_items').insert(
            _selected
                .map((mid) => {'group_id': gid, 'menu_item_id': mid})
                .toList(),
          );

      // 3) 報酬は「クーポン or バッジ」の排他。選んでいない側は削除してから upsert。
      if (_rewardType == 'badge') {
        await supabase.from('coupons').delete().eq('group_id', gid);
        await supabase.from('badges').upsert({
          'group_id': gid,
          'name': _badgeName.text.trim(),
          'description': _badgeDesc.text.trim(),
          'icon': _badgeIcon,
          'color': _badgeColor,
        }, onConflict: 'group_id');
      } else {
        await supabase.from('badges').delete().eq('group_id', gid);
        await supabase.from('coupons').upsert({
          'group_id': gid,
          'title': _couponTitle.text.trim(),
          'description': _couponDesc.text.trim(),
          'discount_type': 'amount',
          'discount_value': int.tryParse(_discountValue.text.trim()),
          'valid_days': int.tryParse(_validDays.text.trim()),
        }, onConflict: 'group_id');
      }

      if (!mounted) return;
      context.pop();
    } catch (e) {
      setState(() {
        _error = e.toString();
        _saving = false;
      });
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('グループを削除'),
        content: const Text(
          'このグループと紐づく報酬（クーポン／バッジ）設定を削除します。\n'
          'ユーザーに既に発行済みのクーポン・獲得済みバッジも削除されます。元に戻せません。よろしいですか？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // groups 削除で group_items / coupons / user_coupons まで cascade 削除される
      await supabase.from('groups').delete().eq('id', widget.groupId!);
      if (!mounted) return;
      context.pop();
    } catch (e) {
      setState(() {
        _error = e.toString();
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'グループ編集' : 'グループ作成'),
        actions: [
          if (_isEdit)
            IconButton(
              tooltip: 'グループを削除',
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : _delete,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Label('グループ'),
                    TextFormField(
                      controller: _groupName,
                      decoration: const InputDecoration(
                          labelText: 'グループ名（例: 塩ラーメン制覇）',
                          border: OutlineInputBorder()),
                      validator: _required,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _groupDesc,
                      decoration: const InputDecoration(
                          labelText: '説明', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 20),
                    const _Label('対象メニュー（集めると達成）'),
                    if (_menus.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('メニューがありません。先にメニューを追加してください。'),
                      )
                    else
                      ..._menus.map((m) {
                        final id = m['id'] as String;
                        return CheckboxListTile(
                          value: _selected.contains(id),
                          title: Text(m['name'] as String? ?? ''),
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _selected.add(id);
                            } else {
                              _selected.remove(id);
                            }
                          }),
                        );
                      }),
                    const SizedBox(height: 20),
                    const _Label('達成時の報酬'),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(
                          value: 'coupon',
                          label: Text('クーポン'),
                          icon: Icon(Icons.local_offer),
                        ),
                        ButtonSegment(
                          value: 'badge',
                          label: Text('バッジ'),
                          icon: Icon(Icons.military_tech),
                        ),
                      ],
                      selected: {_rewardType},
                      onSelectionChanged: (s) =>
                          setState(() => _rewardType = s.first),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _rewardType == 'coupon'
                          ? '会津コイン導入店向け。達成でクーポンを発行します。'
                          : 'その他の店舗向け。達成でバッジ（コレクション）を付与します。',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 16),
                    if (_rewardType == 'coupon')
                      ..._couponFields()
                    else
                      ..._badgeFields(),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_isEdit ? '保存する' : '作成する'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  List<Widget> _couponFields() => [
        TextFormField(
          controller: _couponTitle,
          decoration: const InputDecoration(
              labelText: 'クーポン名', border: OutlineInputBorder()),
          validator: _required,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _couponDesc,
          decoration: const InputDecoration(
              labelText: '内容（例: 次回200円引き）', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _discountValue,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: '割引額（円）', border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _validDays,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: '有効日数', border: OutlineInputBorder()),
              ),
            ),
          ],
        ),
      ];

  List<Widget> _badgeFields() => [
        TextFormField(
          controller: _badgeName,
          decoration: const InputDecoration(
              labelText: 'バッジ名（例: 塩ラーメンマスター）',
              border: OutlineInputBorder()),
          validator: _required,
          onChanged: (_) => setState(() {}), // プレビューの名前を更新
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _badgeDesc,
          decoration: const InputDecoration(
              labelText: '説明（任意）', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        const Text('アイコン', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final e in badgeIcons.entries) _iconChoice(e.key, e.value),
          ],
        ),
        const SizedBox(height: 16),
        const Text('色', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [for (final hex in badgeColorHexes) _colorChoice(hex)],
        ),
        const SizedBox(height: 20),
        Center(
          child: Column(
            children: [
              const Text('プレビュー',
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 8),
              BadgeMedal(
                icon: badgeIconFromKey(_badgeIcon),
                color: badgeColorFromHex(_badgeColor),
                size: 72,
              ),
              const SizedBox(height: 6),
              Text(
                _badgeName.text.trim().isEmpty
                    ? 'バッジ名'
                    : _badgeName.text.trim(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ];

  Widget _iconChoice(String key, IconData icon) {
    final selected = _badgeIcon == key;
    final accent = badgeColorFromHex(_badgeColor);
    return InkWell(
      onTap: () => setState(() => _badgeIcon = key),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.15) : null,
          border: Border.all(
            color: selected ? accent : const Color(0x33000000),
            width: selected ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: const Color(0xFF4A3526)),
      ),
    );
  }

  Widget _colorChoice(String hex) {
    final selected = _badgeColor == hex;
    final c = badgeColorFromHex(hex);
    return InkWell(
      onTap: () => setState(() => _badgeColor = hex),
      borderRadius: BorderRadius.circular(24),
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: c,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? Colors.black : Colors.white,
            width: selected ? 3 : 2,
          ),
          boxShadow: const [
            BoxShadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 1)),
          ],
        ),
        child: selected
            ? const Icon(Icons.check, color: Colors.white, size: 20)
            : null,
      ),
    );
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? '入力してください' : null;
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
      );
}
