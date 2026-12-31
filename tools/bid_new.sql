-- 入札情報の「新着」：データが入れ替わるたびに、初めて出た案件とその日時を記録する
-- 見分け方は「種類＋題名＋リンク」。今ある案件は最初からあったもの（base）として、新着に数えない
create table if not exists public.bid_seen (
  kind text not null,
  title text not null,
  url text not null,
  first_at timestamptz not null,
  base boolean not null default false,
  primary key (kind, title, url)
);
alter table public.bid_seen enable row level security;
revoke all on public.bid_seen from public, anon, authenticated;

create or replace function public.bid_note_seen(d jsonb, t timestamptz) returns void
language sql security definer set search_path = public as $$
  insert into bid_seen(kind, title, url, first_at, base)
  select k, left(btrim(coalesce(r->>'title', '')), 500), left(coalesce(r->>'url', ''), 1000), t,
         not exists (select 1 from bid_seen s where s.kind = k)          -- その種類が初めて入る回は新着にしない
  from unnest(array['purchase', 'work', 'hints', 'mercari', 'grants']) k,
       jsonb_array_elements(case when jsonb_typeof(d->k) = 'array' then d->k else '[]'::jsonb end) r
  where btrim(coalesce(r->>'title', '')) <> ''
  on conflict do nothing
$$;
revoke all on function public.bid_note_seen(jsonb, timestamptz) from public, anon, authenticated;

create or replace function public.bid_data_seen() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform bid_note_seen(new.data, new.at); return new; end $$;
revoke all on function public.bid_data_seen() from public, anon, authenticated;
create or replace trigger bid_data_seen after insert on public.bid_data for each row execute function public.bid_data_seen();

-- 今入っている分を、古い順に記録しておく
do $$ declare r record; begin
  for r in select data, at from public.bid_data order by id loop perform public.bid_note_seen(r.data, r.at); end loop;
end $$;

-- 中身を読むときに、直近30日の新着も一緒に渡す（見られる人の条件は今までと同じ）
create or replace function public.bid_get() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not (coalesce(public.is_slot_owner(), false)
      or exists (select 1 from bid_members m where m.uid = auth.uid())) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  return (select jsonb_build_object('at', b.at, 'data', b.data, 'fresh', coalesce((
      select jsonb_agg(jsonb_build_object('k', s.kind, 't', s.title, 'u', s.url, 'at', s.first_at))
      from bid_seen s where not s.base and s.first_at > now() - interval '30 days'), '[]'::jsonb))
    from bid_data b order by b.id desc limit 1);
end $$;

select kind, count(*) as n, count(*) filter (where not base) as fresh from public.bid_seen group by kind order by kind;
