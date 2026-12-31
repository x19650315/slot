-- 不良のたまり場：三麻の「今のアドレス」を一覧ページに知らせる仕組み
-- ・三麻を動かすPCだけが、合言葉を使ってアドレスを書ける
-- ・読めるのは、Googleでログインした人だけ
-- ・150秒知らせが来なければ「お休み中」とみなす（PCを急に切ったときのため）
-- 既存の表（wallets・wallet_log・docs）には触らない。もう一度流すと合言葉が新しくなる。

create table if not exists public.sanma_host (
  id int primary key check (id = 1),
  key_hash text not null,
  url text,
  seen_at timestamptz
);
alter table public.sanma_host enable row level security;           -- 直接の読み書きは誰にも許可しない
revoke all on public.sanma_host from public, anon, authenticated;

-- PCから：u にアドレスを入れると「開いている」、null で「お休み中」
create or replace function public.sanma_announce(k text, u text default null) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if u is not null and u !~ '^https://[a-z0-9-]{1,63}\.trycloudflare\.com$' then
    raise exception 'bad url' using errcode = '22023';
  end if;
  update sanma_host set url = u, seen_at = now()
    where id = 1 and key_hash = encode(sha256(convert_to(coalesce(k, ''), 'UTF8')), 'hex');
  if not found then raise exception 'bad key' using errcode = '42501'; end if;
  return true;
end $$;

-- 一覧ページから：開いていればアドレス、お休み中なら null
create or replace function public.sanma_where() returns text
language sql stable security definer set search_path = public as $$
  select url from sanma_host where id = 1 and url is not null and seen_at > now() - interval '150 seconds'
$$;

revoke all on function public.sanma_announce(text, text) from public, anon, authenticated;
revoke all on function public.sanma_where() from public, anon, authenticated;
grant execute on function public.sanma_announce(text, text) to anon;
grant execute on function public.sanma_where() to authenticated;

-- 合言葉を作る。結果に1回だけ表示される（データベースには元に戻せない形でしか残らない）
with g as materialized (
  select replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '') as k
), saved as (
  insert into public.sanma_host (id, key_hash)
  select 1, encode(sha256(convert_to(k, 'UTF8')), 'hex') from g
  on conflict (id) do update set key_hash = excluded.key_hash, url = null, seen_at = null
  returning 1
)
select k as "合言葉" from g;
