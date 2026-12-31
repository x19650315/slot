-- 入札情報の自動更新：合言葉を持つプログラム（Google Apps Script）だけが、中身を入れ替えられる
-- 合言葉でできるのは入れ替えだけ。読むことはできない。合言葉そのものは保存せず、照合用の値（SHA-256）だけを置く
create table if not exists public.bid_key (
  id int primary key check (id = 1),
  key_hash text not null check (key_hash ~ '^[0-9a-f]{64}$')
);
alter table public.bid_key enable row level security;
revoke all on public.bid_key from public, anon, authenticated;

create or replace function public.bid_put_key(k text, d jsonb) returns timestamptz
language plpgsql security definer set search_path = public set statement_timeout = '30s' as $$
declare t timestamptz;
begin
  if not exists (select 1 from bid_key where id = 1
      and key_hash = encode(sha256(convert_to(coalesce(k, ''), 'UTF8')), 'hex')) then
    raise exception 'bad key' using errcode = '42501';
  end if;
  if d is null or jsonb_typeof(d) <> 'object' or jsonb_typeof(d->'purchase') is distinct from 'array'
     or jsonb_typeof(d->'sources') is distinct from 'array' then
    raise exception 'bad data' using errcode = '22023';
  end if;
  insert into bid_data(data) values (d) returning at into t;
  delete from bid_data where id not in (select id from bid_data order by id desc limit 3);
  return t;
end $$;
revoke all on function public.bid_put_key(text, jsonb) from public, anon, authenticated;
grant execute on function public.bid_put_key(text, jsonb) to anon;

select (select relrowsecurity from pg_class where oid = 'public.bid_key'::regclass) as rls_on,
  has_table_privilege('anon', 'public.bid_key', 'select') as key_anon,
  has_function_privilege('anon', 'public.bid_put_key(text,jsonb)', 'execute') as put_anon,
  has_function_privilege('anon', 'public.bid_get()', 'execute') as get_anon;
