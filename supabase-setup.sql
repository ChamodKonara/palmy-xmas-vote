-- Palmy Xmas Karaoke voting: run this whole file in Supabase → SQL Editor → New query → Run.
-- It creates the tables, the security rules, and the vote-checking functions.
-- Safe to run again (e.g. after an update): it keeps your contestants, tickets and votes.

create extension if not exists pgcrypto with schema extensions;

-- ---------- Tables ----------
create table if not exists public.config (
  id int primary key default 1 check (id = 1),
  title text not null default 'Palmy Xmas Karaoke Night' check (char_length(title) <= 60),
  round text not null default 'Round 1' check (char_length(round) <= 40),
  round_id text not null default 'r1',
  open boolean not null default false,
  show_results boolean not null default true
);
insert into public.config default values on conflict do nothing;
update public.config set title = 'Palmy Xmas Karaoke Night' where title = 'Star Voice';

create table if not exists public.contestants (
  id uuid primary key default gen_random_uuid(),
  num int not null default 0,
  name text not null check (char_length(name) between 1 and 60),
  song text not null default '' check (char_length(song) <= 80),
  created_at timestamptz not null default now()
);

create table if not exists public.batches (
  id uuid primary key default gen_random_uuid(),
  label text not null,
  count int not null,
  created_at timestamptz not null default now()
);
-- 'printed' = codes made here for door sales, 'imported' = ticket numbers from the ticket platform
alter table public.batches add column if not exists kind text not null default 'printed';

create table if not exists public.codes (
  code text primary key,
  batch_id uuid references public.batches(id) on delete cascade,
  round_id text,
  picks jsonb not null default '{}'::jsonb,
  voted_at timestamptz,
  changes int not null default 0
);
create index if not exists codes_batch_idx on public.codes(batch_id);
-- Scrambled (SHA-256) buyer email for imported tickets. The real email is never stored.
alter table public.codes add column if not exists check_hash text;

create table if not exists public.tally (
  round_id text not null,
  contestant_id uuid not null,
  votes int not null default 0,
  primary key (round_id, contestant_id)
);

create table if not exists public.round_voters (
  round_id text primary key,
  voters int not null default 0
);

create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- ---------- Security (Row Level Security) ----------
-- Phones can read settings and contestants. Everything else goes through the functions below.
alter table public.config       enable row level security;
alter table public.contestants  enable row level security;
alter table public.batches      enable row level security;
alter table public.codes        enable row level security;
alter table public.tally        enable row level security;
alter table public.round_voters enable row level security;
alter table public.admins       enable row level security;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

drop policy if exists "anyone reads config" on public.config;
create policy "anyone reads config" on public.config for select using (true);
drop policy if exists "admins change config" on public.config;
create policy "admins change config" on public.config for update using (public.is_admin()) with check (public.is_admin());

drop policy if exists "anyone reads contestants" on public.contestants;
create policy "anyone reads contestants" on public.contestants for select using (true);
drop policy if exists "admins add contestants" on public.contestants;
create policy "admins add contestants" on public.contestants for insert with check (public.is_admin());
drop policy if exists "admins edit contestants" on public.contestants;
create policy "admins edit contestants" on public.contestants for update using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admins remove contestants" on public.contestants;
create policy "admins remove contestants" on public.contestants for delete using (public.is_admin());

drop policy if exists "admins read batches" on public.batches;
create policy "admins read batches" on public.batches for select using (public.is_admin());
drop policy if exists "admins read codes" on public.codes;
create policy "admins read codes" on public.codes for select using (public.is_admin());
drop policy if exists "see own admin row" on public.admins;
create policy "see own admin row" on public.admins for select using (user_id = auth.uid());
-- tally and round_voters have no policies: nobody can touch them directly.

-- ---------- Functions the web pages call ----------
create or replace function public.norm_code(p text) returns text
language sql immutable as $$
  select upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g'));
$$;

-- Settings + contestant list in one request (the voting page checks this every few seconds).
create or replace function public.get_state() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'config', (select to_jsonb(c) - 'id' from public.config c where id = 1),
    'contestants', coalesce((
      select jsonb_agg(jsonb_build_object('id', id, 'num', num, 'name', name, 'song', song) order by num, created_at)
      from public.contestants), '[]'::jsonb));
$$;

-- Current round's totals. Hidden from the public when "show results" is off (admins always see them).
create or replace function public.get_results() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare cfg public.config%rowtype; shown boolean;
begin
  select * into cfg from public.config where id = 1;
  shown := cfg.show_results or public.is_admin();
  return jsonb_build_object(
    'round_id', cfg.round_id,
    'shown', shown,
    'voters', coalesce((select voters from public.round_voters where round_id = cfg.round_id), 0),
    'counts', case when shown then coalesce((
        select jsonb_object_agg(contestant_id, votes) from public.tally where round_id = cfg.round_id), '{}'::jsonb)
      else null end);
end $$;

-- Checks a ticket number (and, for imported tickets, the buyer's email).
drop function if exists public.my_votes(text);
drop function if exists public.cast_votes(text, jsonb);

create or replace function public.check_ticket(p_code text, p_email text) returns public.codes
language plpgsql stable security definer set search_path = public, extensions as $$
declare c public.codes%rowtype;
begin
  select * into c from public.codes where code = public.norm_code(p_code);
  if not found then raise exception 'We couldn''t find that ticket number. Check it and try again.'; end if;
  if c.check_hash is not null then
    if coalesce(trim(p_email), '') = '' then
      raise exception 'EMAIL_NEEDED' using hint = 'Enter the email you bought the ticket with.';
    end if;
    if encode(digest(lower(trim(p_email)), 'sha256'), 'hex') <> c.check_hash then
      raise exception 'That email doesn''t match this ticket. Use the email you bought the ticket with.';
    end if;
  end if;
  return c;
end $$;
revoke execute on function public.check_ticket(text, text) from public, anon, authenticated;

-- "What has this ticket already voted this round?"
create or replace function public.my_votes(p_code text, p_email text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.codes%rowtype; r text;
begin
  c := public.check_ticket(p_code, p_email);
  select round_id into r from public.config where id = 1;
  return jsonb_build_object('picks', case when c.round_id = r then c.picks else '{}'::jsonb end, 'max', 3);
end $$;

-- Save this ticket's votes (replaces what it voted before in this round).
create or replace function public.cast_votes(p_code text, p_picks jsonb, p_email text default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare
  v_code text := public.norm_code(p_code);
  cfg public.config%rowtype;
  c public.codes%rowtype;
  clean jsonb := '{}'::jsonb;
  old jsonb;
  k text; v jsonb; n int; total int := 0; d int;
begin
  if p_picks is null or jsonb_typeof(p_picks) <> 'object' then
    raise exception 'Votes were sent in the wrong format.';
  end if;
  if (select count(*) from jsonb_object_keys(p_picks)) > 50 then
    raise exception 'Too many singers in one vote.';
  end if;

  for k, v in select key, value from jsonb_each(p_picks) loop
    if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric <> trunc((v #>> '{}')::numeric) then
      raise exception 'Each singer can get 0 to 3 votes.';
    end if;
    n := (v #>> '{}')::numeric::int;
    if n < 0 or n > 3 then raise exception 'Each singer can get 0 to 3 votes.'; end if;
    if n > 0 then
      if k !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
         or not exists (select 1 from public.contestants where id = k::uuid) then
        raise exception 'One of those singers isn''t in this round. Refresh the page.';
      end if;
      clean := clean || jsonb_build_object(k, n);
      total := total + n;
    end if;
  end loop;
  if total > 3 then raise exception 'You can give at most 3 votes in total.'; end if;

  select * into cfg from public.config where id = 1;
  if not cfg.open then raise exception 'Voting is closed right now.'; end if;

  -- Check the ticket (and email), then lock it so two quick taps can't both count.
  perform public.check_ticket(v_code, p_email);
  select * into c from public.codes where code = v_code for update;

  old := case when c.round_id = cfg.round_id then c.picks else '{}'::jsonb end;

  -- Apply only the difference to the totals (in a fixed order, so busy moments can't deadlock).
  for k in select x from (select jsonb_object_keys(old) as x union select jsonb_object_keys(clean)) s order by x loop
    d := coalesce((clean ->> k)::int, 0) - coalesce((old ->> k)::int, 0);
    if d <> 0 then
      insert into public.tally (round_id, contestant_id, votes) values (cfg.round_id, k::uuid, d)
      on conflict (round_id, contestant_id) do update set votes = public.tally.votes + excluded.votes;
    end if;
  end loop;

  if (old = '{}'::jsonb) <> (clean = '{}'::jsonb) then
    insert into public.round_voters (round_id, voters) values (cfg.round_id, case when clean = '{}'::jsonb then -1 else 1 end)
    on conflict (round_id) do update set voters = public.round_voters.voters + excluded.voters;
  end if;

  update public.codes set round_id = cfg.round_id, picks = clean, voted_at = now(), changes = changes + 1
  where code = v_code;

  return jsonb_build_object('picks', clean, 'max', 3);
end $$;

-- Admin: make a batch of fresh ticket codes (8 characters, no 0/O or 1/I).
create or replace function public.make_codes(p_count int, p_label text) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  b uuid; alpha text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  made int := 0; s text; bytes bytea; i int; rc int;
begin
  if not public.is_admin() then raise exception 'Admins only.'; end if;
  if p_count is null or p_count < 1 or p_count > 3000 then
    raise exception 'Make between 1 and 3000 codes at a time.';
  end if;
  insert into public.batches (label, count)
  values (coalesce(nullif(left(trim(coalesce(p_label, '')), 40), ''), 'Batch'), p_count)
  returning id into b;
  while made < p_count loop
    bytes := gen_random_bytes(8); s := '';
    for i in 0..7 loop s := s || substr(alpha, (get_byte(bytes, i) % 32) + 1, 1); end loop;
    insert into public.codes (code, batch_id) values (s, b) on conflict do nothing;
    get diagnostics rc = row_count;
    made := made + rc;
  end loop;
  return jsonb_build_object('batch_id', b, 'count', made);
end $$;

-- Admin: load ticket numbers exported from the ticket platform.
-- p_rows = [{"code": "...", "hash": "<sha256 of lowercase email>" or null}, ...]
create or replace function public.import_codes(p_rows jsonb, p_label text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare b uuid; added int := 0; skipped int := 0; r jsonb; k text; h text; rc int;
begin
  if not public.is_admin() then raise exception 'Admins only.'; end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'No ticket numbers found in that file.';
  end if;
  if jsonb_array_length(p_rows) > 5000 then raise exception 'Upload at most 5000 tickets at a time.'; end if;
  insert into public.batches (label, count, kind)
  values (coalesce(nullif(left(trim(coalesce(p_label, '')), 40), ''), 'Ticket list'), 0, 'imported')
  returning id into b;
  for r in select value from jsonb_array_elements(p_rows) loop
    k := public.norm_code(r ->> 'code');
    h := nullif(lower(r ->> 'hash'), '');
    if char_length(k) between 3 and 40 and (h is null or h ~ '^[0-9a-f]{64}$') then
      insert into public.codes (code, batch_id, check_hash) values (k, b, h) on conflict (code) do nothing;
      get diagnostics rc = row_count;
      added := added + rc; skipped := skipped + (1 - rc);
    else
      skipped := skipped + 1;
    end if;
  end loop;
  update public.batches set count = added where id = b;
  return jsonb_build_object('batch_id', b, 'added', added, 'skipped', skipped);
end $$;

-- Who may call what
revoke execute on function public.make_codes(int, text) from public, anon;
grant execute on function public.make_codes(int, text) to authenticated;
revoke execute on function public.import_codes(jsonb, text) from public, anon;
grant execute on function public.import_codes(jsonb, text) to authenticated;
grant execute on function public.get_state(), public.get_results(), public.my_votes(text, text),
  public.cast_votes(text, jsonb, text), public.is_admin(), public.norm_code(text) to anon, authenticated;
