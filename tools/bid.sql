-- 不良のたまり場：入札情報（社内限定）
-- ・中身はこのデータベースにだけ置く。公開しているページには入れない
-- ・見られるのは、オーナーと、オーナーが選んだ人だけ。選ぶのも入れ替えるのもオーナーだけ
-- ・既存の表（wallets・wallet_log・docs・sanma_host）には触らない

create table if not exists public.bid_data (
  id bigserial primary key,
  data jsonb not null,
  at timestamptz not null default now()
);
create table if not exists public.bid_members (
  uid uuid primary key,
  at timestamptz not null default now()
);
alter table public.bid_data enable row level security;            -- 直接の読み書きは誰にも許可しない
alter table public.bid_members enable row level security;
revoke all on public.bid_data, public.bid_members from public, anon, authenticated;
revoke all on sequence public.bid_data_id_seq from public, anon, authenticated;

-- 中身を読む（オーナーか、選ばれた人だけ）
create or replace function public.bid_get() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not (coalesce(public.is_slot_owner(), false)
      or exists (select 1 from bid_members m where m.uid = auth.uid())) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  return (select jsonb_build_object('at', at, 'data', data) from bid_data order by id desc limit 1);
end $$;

-- 中身を入れ替える（オーナーだけ）。直前の2回分は残す
create or replace function public.bid_put(d jsonb) returns timestamptz
language plpgsql security definer set search_path = public as $$
declare t timestamptz;
begin
  if not coalesce(public.is_slot_owner(), false) then raise exception 'owner only' using errcode = '42501'; end if;
  if d is null or jsonb_typeof(d) <> 'object' or jsonb_typeof(d->'purchase') is distinct from 'array'
     or jsonb_typeof(d->'sources') is distinct from 'array' then
    raise exception 'bad data' using errcode = '22023';
  end if;
  insert into bid_data(data) values (d) returning at into t;
  delete from bid_data where id not in (select id from bid_data order by id desc limit 3);
  return t;
end $$;

-- 見せる人を選ぶための一覧（オーナーだけ）。名前とメールは本人が書き換えられない元データから取る
create or replace function public.bid_people() returns table (uid uuid, email text, name text, last_seen timestamptz, allowed boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(public.is_slot_owner(), false) then raise exception 'owner only' using errcode = '42501'; end if;
  return query
    select u.id, u.email::text,
           coalesce(u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name', '')::text,
           u.last_sign_in_at, exists (select 1 from bid_members m where m.uid = u.id)
    from auth.users u where u.id <> auth.uid() order by u.last_sign_in_at desc nulls last;
end $$;

-- 見せる／見せない（オーナーだけ）
create or replace function public.bid_allow(target uuid, allow boolean) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_slot_owner(), false) then raise exception 'owner only' using errcode = '42501'; end if;
  if allow then insert into bid_members(uid) select u.id from auth.users u where u.id = target on conflict (uid) do nothing;
  else delete from bid_members m where m.uid = target; end if;
  return exists (select 1 from bid_members m where m.uid = target);
end $$;

revoke all on function public.bid_get(), public.bid_put(jsonb), public.bid_people(), public.bid_allow(uuid, boolean) from public, anon, authenticated;
grant execute on function public.bid_get(), public.bid_put(jsonb), public.bid_people(), public.bid_allow(uuid, boolean) to authenticated;

select
  (select bool_and(relrowsecurity) from pg_class where oid in ('public.bid_data'::regclass, 'public.bid_members'::regclass)) as rls_on,
  has_table_privilege('authenticated', 'public.bid_data', 'select') as table_auth,
  has_function_privilege('anon', 'public.bid_get()', 'execute') as get_anon,
  has_function_privilege('authenticated', 'public.bid_get()', 'execute') as get_auth,
  (select count(*) from public.bid_members) as members;
