-- =============================================================
-- バッジ機能（会津コイン非導入店向けの報酬）
--   - グループの報酬を「クーポン or バッジ」の二択にする。
--   - バッジはクーポンと同じ「チェキをセット → 達成」で獲得するコレクション。
--   - 獲得は 1ユーザー1バッジ 1回のみ（コレクション）。
--     使ったチェキはクーポン同様 used_at で「使用済み」になる。
-- 実行: `supabase db push` もしくは Supabase SQL Editor に貼り付け。
-- 前提: 0001〜0007 が適用済み（is_group_owner / set_updated_at / group_selections 等）。
-- =============================================================

-- -------------------------------------------------------------
-- 1) バッジ定義（1グループ1件。coupons と同じ構造）
-- -------------------------------------------------------------
create table if not exists badges (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null unique references groups on delete cascade,
  name        text not null,
  description text,
  icon        text not null default 'medal',   -- プリセットのアイコンキー
  color       text not null default '#C9A227', -- バッジ色（hex）
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

drop trigger if exists badges_set_updated_at on badges;
create trigger badges_set_updated_at
  before update on badges
  for each row execute function set_updated_at();

alter table badges enable row level security;
-- 公開閲覧 / グループ所有者（＝店舗オーナー）のみ編集
drop policy if exists badges_select on badges;
drop policy if exists badges_write  on badges;
create policy badges_select on badges for select using (true);
create policy badges_write  on badges for all
  using (is_group_owner(group_id))
  with check (is_group_owner(group_id));

-- -------------------------------------------------------------
-- 2) ユーザーが獲得したバッジ（1ユーザー1バッジ 1回）
-- -------------------------------------------------------------
create table if not exists user_badges (
  id        uuid primary key default gen_random_uuid(),
  user_id   uuid not null default auth.uid() references auth.users on delete cascade,
  badge_id  uuid not null references badges on delete cascade,
  group_id  uuid references groups on delete cascade, -- 検索用に非正規化
  earned_at timestamptz not null default now(),
  unique (user_id, badge_id)
);
create index if not exists user_badges_user_idx on user_badges (user_id);

alter table user_badges enable row level security;
drop policy if exists user_badges_select on user_badges;
drop policy if exists user_badges_insert on user_badges;
create policy user_badges_select on user_badges for select using (auth.uid() = user_id);
create policy user_badges_insert on user_badges for insert with check (auth.uid() = user_id);

-- -------------------------------------------------------------
-- 3) RPC: グループ報酬の獲得（クーポン / バッジ を統一処理）
--    報酬がクーポンならクーポン発行、バッジならバッジ付与。
--    いずれも全メニュー枠が未使用チェキで埋まっていることを確認し、
--    使用チェキに「使用済み」を刻印 → グループ枠をリセット。
--    （security definer: user_coupons/user_badges への発行と cards の刻印を行うため）
-- -------------------------------------------------------------
create or replace function claim_group_reward(p_group_id uuid)
returns table (
  out_type       text,   -- 'coupon' | 'badge'
  out_coupon_id  uuid,
  out_code       text,
  out_badge_id   uuid,
  out_badge_name text
)
language plpgsql security definer set search_path = public as $$
declare
  v_coupon  coupons;
  v_badge   badges;
  v_total   int;
  v_filled  int;
  v_code    text;
  v_expires timestamptz;
begin
  select * into v_coupon from coupons where group_id = p_group_id and is_active = true limit 1;
  select * into v_badge  from badges  where group_id = p_group_id and is_active = true limit 1;

  if v_coupon.id is null and v_badge.id is null then
    raise exception 'このグループに有効な報酬がありません';
  end if;

  -- バッジのみの場合: 既に獲得済みならチェキを消費せず終了
  if v_coupon.id is null and v_badge.id is not null
     and exists (select 1 from user_badges
                 where user_id = auth.uid() and badge_id = v_badge.id) then
    raise exception 'このバッジは獲得済みです';
  end if;

  select count(*) into v_total from group_items where group_id = p_group_id;
  if v_total = 0 then
    raise exception 'グループにメニューがありません';
  end if;

  -- 埋まっている枠数（セット済みかつ、そのカードが未使用）
  select count(*) into v_filled
  from group_items gi
  join group_selections gs
    on gs.group_id = gi.group_id
   and gs.menu_item_id = gi.menu_item_id
   and gs.user_id = auth.uid()
  join cards c on c.id = gs.card_id and c.used_at is null
  where gi.group_id = p_group_id;

  if v_filled < v_total then
    raise exception 'まだ全てのメニューにチェキがセットされていません';
  end if;

  if v_coupon.id is not null then
    -- クーポン発行（従来どおり）
    v_code := replace(gen_random_uuid()::text, '-', '');
    v_expires := case when v_coupon.valid_days is not null
                      then now() + (v_coupon.valid_days || ' days')::interval
                      else null end;
    insert into user_coupons (user_id, coupon_id, group_id, code, expires_at)
    values (auth.uid(), v_coupon.id, p_group_id, v_code, v_expires);
    out_type := 'coupon';
    out_coupon_id := v_coupon.id;
    out_code := v_code;
  else
    -- バッジ付与
    insert into user_badges (user_id, badge_id, group_id)
    values (auth.uid(), v_badge.id, p_group_id);
    out_type := 'badge';
    out_badge_id := v_badge.id;
    out_badge_name := v_badge.name;
  end if;

  -- 使用したチェキに「使用済み」印
  update cards set used_at = now()
   where id in (
     select card_id from group_selections
     where user_id = auth.uid() and group_id = p_group_id
   );

  -- グループ枠をリセット（再挑戦可能に）
  delete from group_selections
   where user_id = auth.uid() and group_id = p_group_id;

  return next;
end $$;
