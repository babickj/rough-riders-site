-- Rough Riders team site: database schema, access rules, and storage.
-- Run once in Supabase: Dashboard > SQL Editor > New query > paste > Run.
-- Safe to re-run: it uses IF NOT EXISTS / OR REPLACE where it can.

-- ---------- tables ----------
create table if not exists public.teams (
  id          text primary key,                 -- short slug, e.g. 'rough-riders'
  name        text not null,
  season      text default '',
  league      text default '',
  innings     int  default 6,
  pitch_max   int  default 85,
  logo_path   text,                              -- path in the public 'logos' bucket
  created_at  timestamptz default now()
);

create table if not exists public.site_admins (
  user_id uuid primary key references auth.users on delete cascade
);

create table if not exists public.memberships (
  user_id      uuid references auth.users on delete cascade,
  team_id      text references public.teams on delete cascade,
  role         text not null check (role in ('admin','scorekeeper','parent')),
  display_name text default '',
  email        text default '',
  created_at   timestamptz default now(),
  primary key (user_id, team_id)
);

create table if not exists public.players (
  id       uuid primary key default gen_random_uuid(),
  team_id  text not null references public.teams on delete cascade,
  name     text not null,
  num      int  default 0,
  active   boolean default true
);

create table if not exists public.games (
  id       uuid primary key default gen_random_uuid(),
  team_id  text not null references public.teams on delete cascade,
  date     date not null,
  time     text default '',
  opp      text not null,
  home     boolean default true,
  loc      text default '',
  status   text default 'scheduled' check (status in ('scheduled','final')),
  us       int,
  them     int,
  lineup   jsonb
);

create table if not exists public.game_lines (
  game_id    uuid primary key references public.games on delete cascade,
  team_id    text not null references public.teams on delete cascade,
  bat        jsonb default '{}'::jsonb,
  pit        jsonb default '{}'::jsonb,
  fld        jsonb default '{}'::jsonb,
  updated_by uuid,
  updated_at timestamptz default now()
);

create table if not exists public.plays (
  id         uuid primary key default gen_random_uuid(),
  game_id    uuid not null references public.games on delete cascade,
  team_id    text not null references public.teams on delete cascade,
  t          bigint not null,
  ev         jsonb not null,
  created_by uuid default auth.uid(),
  created_at timestamptz default now()
);
create index if not exists plays_game_idx on public.plays (game_id, t);

create table if not exists public.media (
  id         uuid primary key default gen_random_uuid(),
  team_id    text not null references public.teams on delete cascade,
  kind       text not null check (kind in ('photo','video')),
  path       text,          -- storage path for photos
  url        text,          -- YouTube link for videos
  caption    text default '',
  game_id    uuid references public.games on delete set null,
  created_by uuid default auth.uid(),
  created_at timestamptz default now()
);

create table if not exists public.activity (
  id       bigint generated always as identity primary key,
  team_id  text not null references public.teams on delete cascade,
  by_user  uuid default auth.uid(),
  by_name  text default '',
  what     text not null,
  at       timestamptz default now()
);

-- ---------- helper: does the signed-in user hold one of these roles on a team? ----------
create or replace function public.has_role(t text, roles text[])
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.site_admins where user_id = auth.uid())
      or exists (select 1 from public.memberships
                 where user_id = auth.uid() and team_id = t and role = any(roles));
$$;

-- ---------- row level security ----------
alter table public.teams       enable row level security;
alter table public.site_admins enable row level security;
alter table public.memberships enable row level security;
alter table public.players     enable row level security;
alter table public.games       enable row level security;
alter table public.game_lines  enable row level security;
alter table public.plays       enable row level security;
alter table public.media       enable row level security;
alter table public.activity    enable row level security;

-- Public: anyone can read schedule, results, stats, roster (first names and numbers only) and live plays.
drop policy if exists "read teams" on public.teams;            create policy "read teams" on public.teams for select using (true);
drop policy if exists "read players" on public.players;        create policy "read players" on public.players for select using (true);
drop policy if exists "read games" on public.games;            create policy "read games" on public.games for select using (true);
drop policy if exists "read lines" on public.game_lines;       create policy "read lines" on public.game_lines for select using (true);
drop policy if exists "read plays" on public.plays;            create policy "read plays" on public.plays for select using (true);

-- Team admins change team settings.
drop policy if exists "admin edits team" on public.teams;
create policy "admin edits team" on public.teams for update using (public.has_role(id, array['admin'])) with check (public.has_role(id, array['admin']));

-- Admins and scorekeepers change roster, schedule, stats, and live plays.
drop policy if exists "staff writes players" on public.players;
create policy "staff writes players" on public.players for all using (public.has_role(team_id, array['admin','scorekeeper'])) with check (public.has_role(team_id, array['admin','scorekeeper']));
drop policy if exists "staff writes games" on public.games;
create policy "staff writes games" on public.games for all using (public.has_role(team_id, array['admin','scorekeeper'])) with check (public.has_role(team_id, array['admin','scorekeeper']));
drop policy if exists "staff writes lines" on public.game_lines;
create policy "staff writes lines" on public.game_lines for all using (public.has_role(team_id, array['admin','scorekeeper'])) with check (public.has_role(team_id, array['admin','scorekeeper']));
drop policy if exists "staff writes plays" on public.plays;
create policy "staff writes plays" on public.plays for all using (public.has_role(team_id, array['admin','scorekeeper'])) with check (public.has_role(team_id, array['admin','scorekeeper']));

-- Photos and videos: only signed-in team members (parents included) can see or add them.
drop policy if exists "members read media" on public.media;
create policy "members read media" on public.media for select using (public.has_role(team_id, array['admin','scorekeeper','parent']));
drop policy if exists "members add media" on public.media;
create policy "members add media" on public.media for insert with check (public.has_role(team_id, array['admin','scorekeeper','parent']) and created_by = auth.uid());
drop policy if exists "owner or admin removes media" on public.media;
create policy "owner or admin removes media" on public.media for delete using (created_by = auth.uid() or public.has_role(team_id, array['admin']));

-- Memberships: people see their own; team admins see their team's. Changes go through the admin API (service key).
drop policy if exists "see memberships" on public.memberships;
create policy "see memberships" on public.memberships for select using (user_id = auth.uid() or public.has_role(team_id, array['admin']));

drop policy if exists "see self admin" on public.site_admins;
create policy "see self admin" on public.site_admins for select using (user_id = auth.uid());

-- Activity log: staff read and write.
drop policy if exists "staff read activity" on public.activity;
create policy "staff read activity" on public.activity for select using (public.has_role(team_id, array['admin','scorekeeper']));
drop policy if exists "staff log activity" on public.activity;
create policy "staff log activity" on public.activity for insert with check (public.has_role(team_id, array['admin','scorekeeper']));

-- ---------- live updates for the Live tab ----------
do $$ begin
  alter publication supabase_realtime add table public.plays;
exception when duplicate_object then null; end $$;

-- ---------- storage ----------
insert into storage.buckets (id, name, public) values ('media','media', false) on conflict (id) do nothing;
insert into storage.buckets (id, name, public) values ('logos','logos', true)  on conflict (id) do nothing;

-- media/<team_id>/<file>: members read and upload; uploader or team admin deletes.
drop policy if exists "members read media files" on storage.objects;
create policy "members read media files" on storage.objects for select
  using (bucket_id = 'media' and public.has_role((storage.foldername(name))[1], array['admin','scorekeeper','parent']));
drop policy if exists "members upload media files" on storage.objects;
create policy "members upload media files" on storage.objects for insert
  with check (bucket_id = 'media' and public.has_role((storage.foldername(name))[1], array['admin','scorekeeper','parent']));
drop policy if exists "owner or admin deletes media files" on storage.objects;
create policy "owner or admin deletes media files" on storage.objects for delete
  using (bucket_id = 'media' and (owner = auth.uid() or public.has_role((storage.foldername(name))[1], array['admin'])));

-- logos/<team_id>/<file>: public read, team admins upload.
drop policy if exists "admins upload logos" on storage.objects;
create policy "admins upload logos" on storage.objects for insert
  with check (bucket_id = 'logos' and public.has_role((storage.foldername(name))[1], array['admin']));
drop policy if exists "admins replace logos" on storage.objects;
create policy "admins replace logos" on storage.objects for update
  using (bucket_id = 'logos' and public.has_role((storage.foldername(name))[1], array['admin']));

-- ---------- Spond sync (same as 002_spond.sql) ----------
alter table public.teams add column if not exists spond_group text;
alter table public.teams add column if not exists spond_group_name text;
alter table public.teams add column if not exists spond_synced_at timestamptz;
alter table public.games add column if not exists spond_id text;
create unique index if not exists games_spond_id_key on public.games (spond_id);

-- ---------- access requests (same as 003_access_requests.sql) ----------
create table if not exists public.access_requests (
  id         uuid primary key default gen_random_uuid(),
  team_id    text not null references public.teams on delete cascade,
  name       text not null check (char_length(name) between 1 and 80),
  email      text not null check (char_length(email) between 3 and 200),
  player     text default '' check (char_length(player) <= 80),
  role       text not null default 'parent' check (role in ('parent','scorekeeper')),
  note       text default '' check (char_length(note) <= 300),
  status     text not null default 'pending' check (status in ('pending','approved','declined')),
  created_at timestamptz default now()
);
alter table public.access_requests enable row level security;
-- Anyone can send a request; nobody but the team's admins can read or change them.
drop policy if exists "anyone can request" on public.access_requests;
create policy "anyone can request" on public.access_requests for insert with check (status = 'pending');
drop policy if exists "admins read requests" on public.access_requests;
create policy "admins read requests" on public.access_requests for select using (public.has_role(team_id, array['admin']));
drop policy if exists "admins update requests" on public.access_requests;
create policy "admins update requests" on public.access_requests for update using (public.has_role(team_id, array['admin']));
drop policy if exists "admins delete requests" on public.access_requests;
create policy "admins delete requests" on public.access_requests for delete using (public.has_role(team_id, array['admin']));

-- ---------- per-team pitch rules (same as 004_multi_team.sql) ----------
alter table public.teams add column if not exists pitch_rest jsonb;

-- ---------- player pages, notes, media tags (same as 005_players_media.sql) ----------
alter table public.media add column if not exists players uuid[] not null default '{}';
alter table public.media add column if not exists team_tag boolean not null default false;
alter table public.media add column if not exists mime text;
create index if not exists media_players_idx on public.media using gin (players);
drop policy if exists "owner or admin edits media" on public.media;
create policy "owner or admin edits media" on public.media for update
  using (created_by = auth.uid() or public.has_role(team_id, array['admin','scorekeeper']))
  with check (created_by = auth.uid() or public.has_role(team_id, array['admin','scorekeeper']));

-- Coach notes. Only the team's admins (coaches) can read or write them.
create table if not exists public.player_notes (
  id         uuid primary key default gen_random_uuid(),
  team_id    text not null references public.teams on delete cascade,
  player_id  uuid not null references public.players on delete cascade,
  topic      text not null default 'general' check (topic in ('general','hitting','pitching','fielding','baserunning','effort')),
  body       text not null check (char_length(body) between 1 and 4000),
  created_by uuid default auth.uid(),
  by_name    text default '',
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create index if not exists player_notes_player_idx on public.player_notes (player_id, created_at desc);
alter table public.player_notes enable row level security;
drop policy if exists "coaches read notes" on public.player_notes;
create policy "coaches read notes" on public.player_notes for select using (public.has_role(team_id, array['admin']));
drop policy if exists "coaches add notes" on public.player_notes;
create policy "coaches add notes" on public.player_notes for insert with check (public.has_role(team_id, array['admin']) and created_by = auth.uid());
drop policy if exists "coaches edit notes" on public.player_notes;
create policy "coaches edit notes" on public.player_notes for update using (public.has_role(team_id, array['admin'])) with check (public.has_role(team_id, array['admin']));
drop policy if exists "coaches delete notes" on public.player_notes;
create policy "coaches delete notes" on public.player_notes for delete using (public.has_role(team_id, array['admin']));

-- ---------- outside games and measurements (same as 006_player_extras.sql) ----------
create table if not exists public.player_games (
  id         uuid primary key default gen_random_uuid(),
  team_id    text not null references public.teams on delete cascade,
  player_id  uuid not null references public.players on delete cascade,
  date       date not null,
  event      text not null check (char_length(event) between 1 and 120),
  bat        jsonb,
  pit        jsonb,
  fld        jsonb,
  created_by uuid default auth.uid(),
  created_at timestamptz default now()
);
create index if not exists player_games_player_idx on public.player_games (player_id, date);
alter table public.player_games enable row level security;
-- Same visibility as team stats: anyone can read; coaches and scorekeepers write.
drop policy if exists "read player games" on public.player_games;
create policy "read player games" on public.player_games for select using (true);
drop policy if exists "staff write player games" on public.player_games;
create policy "staff write player games" on public.player_games for all
  using (public.has_role(team_id, array['admin','scorekeeper'])) with check (public.has_role(team_id, array['admin','scorekeeper']));

create table if not exists public.player_metrics (
  id         uuid primary key default gen_random_uuid(),
  team_id    text not null references public.teams on delete cascade,
  player_id  uuid not null references public.players on delete cascade,
  metric     text not null check (char_length(metric) between 1 and 60),
  unit       text default '',
  value      numeric not null,
  date       date not null,
  note       text default '' check (char_length(note) <= 200),
  created_by uuid default auth.uid(),
  created_at timestamptz default now()
);
create index if not exists player_metrics_player_idx on public.player_metrics (player_id, metric, date);
alter table public.player_metrics enable row level security;
-- Measurements are for signed-in team members only; coaches and scorekeepers write.
drop policy if exists "members read metrics" on public.player_metrics;
create policy "members read metrics" on public.player_metrics for select using (public.has_role(team_id, array['admin','scorekeeper','parent']));
drop policy if exists "staff write metrics" on public.player_metrics;
create policy "staff write metrics" on public.player_metrics for all
  using (public.has_role(team_id, array['admin','scorekeeper'])) with check (public.has_role(team_id, array['admin','scorekeeper']));

-- ======== coach role, visibility, AI (same as 007_coach_ai.sql) ========
-- ---------- roles ----------
alter table public.memberships drop constraint if exists memberships_role_check;
alter table public.memberships add constraint memberships_role_check check (role in ('admin','coach','scorekeeper','parent'));
alter table public.access_requests drop constraint if exists access_requests_role_check;
alter table public.access_requests add constraint access_requests_role_check check (role in ('parent','scorekeeper','coach'));

-- ---------- new columns ----------
alter table public.games   add column if not exists live jsonb;                       -- public live summary (line score, inning, outs)
alter table public.players add column if not exists ai_ok boolean not null default false; -- family agreed to AI review of photos/video

-- ---------- individual stats: staff only ----------
drop policy if exists "read lines" on public.game_lines;
create policy "read lines" on public.game_lines for select using (public.has_role(team_id, array['admin','coach','scorekeeper']));
drop policy if exists "staff writes lines" on public.game_lines;
create policy "staff writes lines" on public.game_lines for all using (public.has_role(team_id, array['admin','coach','scorekeeper'])) with check (public.has_role(team_id, array['admin','coach','scorekeeper']));

drop policy if exists "read plays" on public.plays;
create policy "read plays" on public.plays for select using (public.has_role(team_id, array['admin','coach','scorekeeper']));
drop policy if exists "staff writes plays" on public.plays;
create policy "staff writes plays" on public.plays for all using (public.has_role(team_id, array['admin','coach','scorekeeper'])) with check (public.has_role(team_id, array['admin','coach','scorekeeper']));

drop policy if exists "staff writes players" on public.players;
create policy "staff writes players" on public.players for all using (public.has_role(team_id, array['admin','coach','scorekeeper'])) with check (public.has_role(team_id, array['admin','coach','scorekeeper']));
drop policy if exists "staff writes games" on public.games;
create policy "staff writes games" on public.games for all using (public.has_role(team_id, array['admin','coach','scorekeeper'])) with check (public.has_role(team_id, array['admin','coach','scorekeeper']));

drop policy if exists "read player games" on public.player_games;
create policy "read player games" on public.player_games for select using (public.has_role(team_id, array['admin','coach']));
drop policy if exists "staff write player games" on public.player_games;
create policy "staff write player games" on public.player_games for all using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));

drop policy if exists "members read metrics" on public.player_metrics;
create policy "members read metrics" on public.player_metrics for select using (public.has_role(team_id, array['admin','coach']));
drop policy if exists "staff write metrics" on public.player_metrics;
create policy "staff write metrics" on public.player_metrics for all using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));

drop policy if exists "coaches read notes" on public.player_notes;
create policy "coaches read notes" on public.player_notes for select using (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches add notes" on public.player_notes;
create policy "coaches add notes" on public.player_notes for insert with check (public.has_role(team_id, array['admin','coach']) and created_by = auth.uid());
drop policy if exists "coaches edit notes" on public.player_notes;
create policy "coaches edit notes" on public.player_notes for update using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches delete notes" on public.player_notes;
create policy "coaches delete notes" on public.player_notes for delete using (public.has_role(team_id, array['admin','coach']));

drop policy if exists "staff read activity" on public.activity;
create policy "staff read activity" on public.activity for select using (public.has_role(team_id, array['admin','coach','scorekeeper']));
drop policy if exists "staff log activity" on public.activity;
create policy "staff log activity" on public.activity for insert with check (public.has_role(team_id, array['admin','coach','scorekeeper']));

-- Team totals per game for the public Stats page (sums every player's line; no names).
create or replace function public.team_totals(t text)
returns table(game_id uuid, bat jsonb, pit jsonb, fld jsonb)
language sql stable security definer set search_path = public as $$
  select gl.game_id,
    (select coalesce(jsonb_object_agg(k, s), '{}'::jsonb) from (select kv.key k, sum(kv.value::numeric) s
       from jsonb_each(coalesce(gl.bat,'{}'::jsonb)) p, jsonb_each_text(p.value) kv where kv.value ~ '^-?[0-9.]+$' group by kv.key) x),
    (select coalesce(jsonb_object_agg(k, s), '{}'::jsonb) from (select kv.key k, sum(kv.value::numeric) s
       from jsonb_each(coalesce(gl.pit,'{}'::jsonb)) p, jsonb_each_text(p.value) kv where kv.value ~ '^-?[0-9.]+$' group by kv.key) x),
    (select coalesce(jsonb_object_agg(k, s), '{}'::jsonb) from (select kv.key k, sum(kv.value::numeric) s
       from jsonb_each(coalesce(gl.fld,'{}'::jsonb)) p, jsonb_each_text(p.value) kv where kv.value ~ '^-?[0-9.]+$' group by kv.key) x)
  from public.game_lines gl where gl.team_id = t;
$$;
grant execute on function public.team_totals(text) to anon, authenticated;

-- ---------- photos and video ----------
-- Anyone sees photos tagged Team. Coaches and admins see and manage everything.
drop policy if exists "members read media" on public.media;
create policy "members read media" on public.media for select using ((kind = 'photo' and team_tag) or public.has_role(team_id, array['admin','coach']));
drop policy if exists "members add media" on public.media;
create policy "members add media" on public.media for insert with check (public.has_role(team_id, array['admin','coach']) and created_by = auth.uid());
drop policy if exists "owner or admin edits media" on public.media;
create policy "owner or admin edits media" on public.media for update using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));
drop policy if exists "owner or admin removes media" on public.media;
create policy "owner or admin removes media" on public.media for delete using (public.has_role(team_id, array['admin','coach']));

drop policy if exists "members read media files" on storage.objects;
create policy "members read media files" on storage.objects for select using (
  bucket_id = 'media' and (
    public.has_role((storage.foldername(name))[1], array['admin','coach'])
    or exists (select 1 from public.media m where m.path = storage.objects.name and m.kind = 'photo' and m.team_tag)));
drop policy if exists "members upload media files" on storage.objects;
create policy "members upload media files" on storage.objects for insert
  with check (bucket_id = 'media' and public.has_role((storage.foldername(name))[1], array['admin','coach']));
drop policy if exists "owner or admin deletes media files" on storage.objects;
create policy "owner or admin deletes media files" on storage.objects for delete
  using (bucket_id = 'media' and public.has_role((storage.foldername(name))[1], array['admin','coach']));

-- ---------- AI reports (coaches and admins only) ----------
create table if not exists public.ai_reports (
  id         uuid primary key default gen_random_uuid(),
  team_id    text not null references public.teams on delete cascade,
  kind       text not null check (kind in ('player','clip','gameday')),
  player_id  uuid references public.players on delete cascade,
  game_id    uuid references public.games on delete set null,
  media_id   uuid references public.media on delete set null,
  output     jsonb not null,
  created_by uuid default auth.uid(),
  by_name    text default '',
  created_at timestamptz default now()
);
create index if not exists ai_reports_player_idx on public.ai_reports (player_id, created_at desc);
alter table public.ai_reports enable row level security;
drop policy if exists "coaches read ai" on public.ai_reports;
create policy "coaches read ai" on public.ai_reports for select using (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches write ai" on public.ai_reports;
create policy "coaches write ai" on public.ai_reports for insert with check (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches delete ai" on public.ai_reports;
create policy "coaches delete ai" on public.ai_reports for delete using (public.has_role(team_id, array['admin','coach']));

-- ======== living write-ups (same as 008_living_writeups.sql) ========
alter table public.ai_reports drop constraint if exists ai_reports_kind_check;
alter table public.ai_reports add constraint ai_reports_kind_check check (kind in ('player','clip','gameday','deepdive','team'));
alter table public.ai_reports add column if not exists status text not null default 'draft';
alter table public.ai_reports drop constraint if exists ai_reports_status_check;
alter table public.ai_reports add constraint ai_reports_status_check check (status in ('draft','reviewed','discarded'));
alter table public.ai_reports add column if not exists ai_output jsonb;            -- the AI's original, kept when a coach edits
alter table public.ai_reports add column if not exists edited boolean not null default false;
alter table public.ai_reports add column if not exists comments jsonb not null default '[]'::jsonb;
alter table public.ai_reports add column if not exists reviewed_by_name text;
alter table public.ai_reports add column if not exists reviewed_at timestamptz;
alter table public.ai_reports add column if not exists basis jsonb;               -- what data the version was built from
alter table public.ai_reports add column if not exists source text not null default 'manual'; -- manual | nightly | upload
create index if not exists ai_reports_team_kind_idx on public.ai_reports (team_id, kind, created_at desc);

drop policy if exists "coaches update ai" on public.ai_reports;
create policy "coaches update ai" on public.ai_reports for update
  using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));

-- ---------- when did each player last get new data? ----------
alter table public.players add column if not exists data_changed_at timestamptz;

create or replace function public.touch_players(ids uuid[]) returns void
language sql security definer set search_path = public as $$
  update public.players set data_changed_at = now() where id = any(ids);
$$;

create or replace function public.trg_touch_from_lines() returns trigger
language plpgsql security definer set search_path = public as $$
declare ids uuid[];
begin
  select array_agg(distinct k::uuid) into ids from (
    select jsonb_object_keys(coalesce(new.bat,'{}'::jsonb)) k
    union select jsonb_object_keys(coalesce(new.pit,'{}'::jsonb))
    union select jsonb_object_keys(coalesce(new.fld,'{}'::jsonb))) s
  where k ~ '^[0-9a-f-]{36}$';
  if ids is not null then perform public.touch_players(ids); end if;
  return new;
end $$;
drop trigger if exists touch_from_lines on public.game_lines;
create trigger touch_from_lines after insert or update on public.game_lines for each row execute function public.trg_touch_from_lines();

create or replace function public.trg_touch_from_player_id() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.player_id is not null then perform public.touch_players(array[new.player_id]); end if;
  return new;
end $$;
drop trigger if exists touch_from_outside on public.player_games;
create trigger touch_from_outside after insert or update on public.player_games for each row execute function public.trg_touch_from_player_id();
drop trigger if exists touch_from_metrics on public.player_metrics;
create trigger touch_from_metrics after insert or update on public.player_metrics for each row execute function public.trg_touch_from_player_id();
drop trigger if exists touch_from_notes on public.player_notes;
create trigger touch_from_notes after insert or update on public.player_notes for each row execute function public.trg_touch_from_player_id();

create or replace function public.trg_touch_from_clip_review() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'clip' and new.player_id is not null then perform public.touch_players(array[new.player_id]); end if;
  return new;
end $$;
drop trigger if exists touch_from_clip_review on public.ai_reports;
create trigger touch_from_clip_review after insert on public.ai_reports for each row execute function public.trg_touch_from_clip_review();

create or replace function public.trg_touch_from_media() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(array_length(new.players,1),0) > 0 then perform public.touch_players(new.players); end if;
  return new;
end $$;
drop trigger if exists touch_from_media on public.media;
create trigger touch_from_media after insert or update of players on public.media for each row execute function public.trg_touch_from_media();

-- ======== school, events, roster reveal (same as 009_school_events_reveal.sql) ========
alter table public.teams add column if not exists school text;             -- groups squads (Varsity, JV) on the team list
alter table public.teams add column if not exists announcement text;       -- banner on the team's pages
alter table public.teams add column if not exists roster_reveal_at timestamptz; -- roster hidden from the public until then

-- Games and other events (tryouts, meetings, picture day) share the schedule. Events never count in stats.
alter table public.games add column if not exists kind text not null default 'game';
alter table public.games drop constraint if exists games_kind_check;
alter table public.games add constraint games_kind_check check (kind in ('game','event'));

-- The roster stays hidden from visitors until the reveal time. Staff always see it.
drop policy if exists "read players" on public.players;
create policy "read players" on public.players for select using (
  public.has_role(team_id, array['admin','coach','scorekeeper'])
  or exists (select 1 from public.teams t where t.id = players.team_id and (t.roster_reveal_at is null or t.roster_reveal_at <= now())));

-- ======== HS tools (same as 010_hs_tools.sql) ========
-- ---------- call-ups: a player from another squad, recorded on the team they played for ----------
alter table public.players add column if not exists call_up_of uuid references public.players on delete set null;

-- ---------- rainouts and postponements ----------
alter table public.games drop constraint if exists games_status_check;
alter table public.games add constraint games_status_check check (status in ('scheduled','final','cancelled','postponed'));

-- ---------- tryouts ----------
create table if not exists public.tryouts (
  id            uuid primary key default gen_random_uuid(),
  team_id       text not null references public.teams on delete cascade,   -- the squad hosting it (usually Varsity)
  title         text not null check (char_length(title) between 1 and 80),
  date          date,
  location      text default '',
  signups_open  boolean not null default false,
  created_at    timestamptz default now()
);
alter table public.tryouts enable row level security;
drop policy if exists "read tryouts" on public.tryouts;
create policy "read tryouts" on public.tryouts for select using (signups_open or public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches manage tryouts" on public.tryouts;
create policy "coaches manage tryouts" on public.tryouts for all using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));

create table if not exists public.tryout_players (
  id               uuid primary key default gen_random_uuid(),
  tryout_id        uuid not null references public.tryouts on delete cascade,
  team_id          text not null references public.teams on delete cascade,
  first_name       text not null check (char_length(first_name) between 1 and 40),
  last_name        text not null check (char_length(last_name) between 1 and 40),
  grade            text default '' check (char_length(grade) <= 10),
  positions        text default '' check (char_length(positions) <= 60),
  bats             text default '' check (char_length(bats) <= 10),
  throws           text default '' check (char_length(throws) <= 10),
  parent_name      text default '' check (char_length(parent_name) <= 80),
  parent_email     text default '' check (char_length(parent_email) <= 200),
  parent_phone     text default '' check (char_length(parent_phone) <= 30),
  family_note      text default '' check (char_length(family_note) <= 300),
  status           text not null default 'registered' check (status in ('registered','placed','not_placed')),
  placed_team_id   text references public.teams on delete set null,
  placed_player_id uuid references public.players on delete set null,
  ai_summary       text,
  created_at       timestamptz default now()
);
create index if not exists tryout_players_tryout_idx on public.tryout_players (tryout_id);
alter table public.tryout_players enable row level security;
-- Families can sign up while sign-ups are open. Only coaches can see the list.
drop policy if exists "families sign up" on public.tryout_players;
create policy "families sign up" on public.tryout_players for insert with check (
  status = 'registered' and placed_team_id is null and placed_player_id is null and ai_summary is null
  and exists (select 1 from public.tryouts t where t.id = tryout_id and t.team_id = tryout_players.team_id and t.signups_open));
drop policy if exists "coaches add tryout players" on public.tryout_players;
create policy "coaches add tryout players" on public.tryout_players for insert with check (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches read tryout players" on public.tryout_players;
create policy "coaches read tryout players" on public.tryout_players for select using (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches edit tryout players" on public.tryout_players;
create policy "coaches edit tryout players" on public.tryout_players for update using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches delete tryout players" on public.tryout_players;
create policy "coaches delete tryout players" on public.tryout_players for delete using (public.has_role(team_id, array['admin','coach']));

create table if not exists public.tryout_scores (
  id               uuid primary key default gen_random_uuid(),
  tryout_player_id uuid not null references public.tryout_players on delete cascade,
  team_id          text not null references public.teams on delete cascade,
  coach_id         uuid not null default auth.uid(),
  coach_name       text default '',
  arm int check (arm between 1 and 5), speed int check (speed between 1 and 5), fielding int check (fielding between 1 and 5),
  hitting int check (hitting between 1 and 5), pitching int check (pitching between 1 and 5),
  sixty numeric, velo numeric, pop numeric,
  note             text default '' check (char_length(note) <= 500),
  updated_at       timestamptz default now(),
  unique (tryout_player_id, coach_id)
);
alter table public.tryout_scores enable row level security;
drop policy if exists "coaches read scores" on public.tryout_scores;
create policy "coaches read scores" on public.tryout_scores for select using (public.has_role(team_id, array['admin','coach']));
drop policy if exists "coaches write own scores" on public.tryout_scores;
create policy "coaches write own scores" on public.tryout_scores for insert with check (public.has_role(team_id, array['admin','coach']) and coach_id = auth.uid());
drop policy if exists "coaches update own scores" on public.tryout_scores;
create policy "coaches update own scores" on public.tryout_scores for update using (coach_id = auth.uid()) with check (coach_id = auth.uid());
drop policy if exists "coaches delete scores" on public.tryout_scores;
create policy "coaches delete scores" on public.tryout_scores for delete using (public.has_role(team_id, array['admin','coach']));

-- ---------- recruiting profiles (off unless the family agrees; shared only by secret link) ----------
create table if not exists public.recruit_profiles (
  player_id          uuid primary key references public.players on delete cascade,
  team_id            text not null references public.teams on delete cascade,
  enabled            boolean not null default false,
  share_token        text unique,
  full_name          text default '',
  grad_year          int,
  positions          text default '',
  bats               text default '',
  throws             text default '',
  height             text default '',
  weight             text default '',
  gpa                text default '',
  school             text default '',
  bio                text default '' check (char_length(bio) <= 2000),
  highlight_media_id uuid references public.media on delete set null,
  highlight_url      text default '',
  contact_name       text default '',
  contact_email      text default '',
  show_stats         boolean not null default true,
  show_measurements  boolean not null default true,
  updated_at         timestamptz default now()
);
alter table public.recruit_profiles enable row level security;
drop policy if exists "coaches manage recruiting" on public.recruit_profiles;
create policy "coaches manage recruiting" on public.recruit_profiles for all using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));

-- ---------- showcases and camps on a player's calendar ----------
create table if not exists public.player_events (
  id         uuid primary key default gen_random_uuid(),
  team_id    text not null references public.teams on delete cascade,
  player_id  uuid not null references public.players on delete cascade,
  date       date not null,
  title      text not null check (char_length(title) between 1 and 120),
  location   text default '',
  note       text default '' check (char_length(note) <= 300),
  created_at timestamptz default now()
);
create index if not exists player_events_player_idx on public.player_events (player_id, date);
alter table public.player_events enable row level security;
drop policy if exists "coaches manage player events" on public.player_events;
create policy "coaches manage player events" on public.player_events for all using (public.has_role(team_id, array['admin','coach'])) with check (public.has_role(team_id, array['admin','coach']));


-- ===== 012_roster_positions =====
-- Roster for signed-in team members only, plus primary and backup positions.
-- Run once in Supabase SQL Editor (safe to re-run).

-- Each player can have several primary and several backup positions (P, C, 1B, 2B, 3B, SS, LF, CF, RF).
alter table public.players add column if not exists pos_primary text[] not null default '{}';
alter table public.players add column if not exists pos_backup  text[] not null default '{}';

-- Who can see player names: coaches, scorekeepers and admins always; parents once the roster is posted.
-- Visitors who aren't signed in can't see the roster at all.
drop policy if exists "read players" on public.players;
create policy "read players" on public.players for select using (
  public.has_role(team_id, array['admin','coach','scorekeeper'])
  or (public.has_role(team_id, array['parent'])
      and exists (select 1 from public.teams t where t.id = players.team_id and (t.roster_reveal_at is null or t.roster_reveal_at <= now()))));

-- ===== 013_player_logins =====
-- Player logins, private roster, and positions. Run once in Supabase SQL Editor (safe to re-run).
-- This includes everything in 012_roster_positions.sql, so you only need this file.

-- ---------- positions (kids can have several primary and backup spots) ----------
alter table public.players add column if not exists pos_primary text[] not null default '{}';
alter table public.players add column if not exists pos_backup  text[] not null default '{}';

-- ---------- player role, linked to a roster spot ----------
alter table public.memberships add column if not exists player_id uuid references public.players on delete set null;
alter table public.memberships drop constraint if exists memberships_role_check;
alter table public.memberships add constraint memberships_role_check check (role in ('admin','coach','scorekeeper','parent','player'));
alter table public.access_requests drop constraint if exists access_requests_role_check;
alter table public.access_requests add constraint access_requests_role_check check (role in ('parent','scorekeeper','coach','player'));

-- The roster spot(s) the signed-in person is linked to on a team (a player, or a parent linked to their kid).
create or replace function public.my_players(t text) returns setof uuid
language sql stable security definer set search_path = public as $$
  select m.player_id from public.memberships m
  where m.user_id = auth.uid() and m.team_id = t and m.player_id is not null and m.role in ('player','parent');
$$;
grant execute on function public.my_players(text) to authenticated;

-- ---------- roster: signed-in team members only ----------
drop policy if exists "read players" on public.players;
create policy "read players" on public.players for select using (
  public.has_role(team_id, array['admin','coach','scorekeeper'])
  or id in (select public.my_players(team_id))
  or (public.has_role(team_id, array['parent','player'])
      and exists (select 1 from public.teams t where t.id = players.team_id and (t.roster_reveal_at is null or t.roster_reveal_at <= now()))));

-- ---------- a player (or their linked parent) sees their own stats and info ----------
-- Game stats: only that player's numbers from each game, never teammates'.
create or replace function public.my_lines(t text)
returns table (game_id uuid, player_id uuid, bat jsonb, pit jsonb, fld jsonb)
language sql stable security definer set search_path = public as $$
  select gl.game_id, mp.id, gl.bat -> mp.id::text, gl.pit -> mp.id::text, gl.fld -> mp.id::text
  from public.game_lines gl
  join (select public.my_players(t) as id) mp on true
  where gl.team_id = t;
$$;
grant execute on function public.my_lines(text) to authenticated;

drop policy if exists "own player games" on public.player_games;
create policy "own player games" on public.player_games for select using (player_id in (select public.my_players(team_id)));
drop policy if exists "own metrics" on public.player_metrics;
create policy "own metrics" on public.player_metrics for select using (player_id in (select public.my_players(team_id)));

-- Coach notes stay private unless a coach marks one "share with player".
alter table public.player_notes add column if not exists shared boolean not null default false;
drop policy if exists "own shared notes" on public.player_notes;
create policy "own shared notes" on public.player_notes for select using (shared and player_id in (select public.my_players(team_id)));

-- Development write-ups a coach has reviewed.
drop policy if exists "own reviewed write-ups" on public.ai_reports;
create policy "own reviewed write-ups" on public.ai_reports for select using (kind = 'player' and status = 'reviewed' and player_id in (select public.my_players(team_id)));

-- Tryout placement for that player.
drop policy if exists "own tryout result" on public.tryout_players;
create policy "own tryout result" on public.tryout_players for select using (placed_player_id is not null and placed_player_id in (select public.my_players(placed_team_id)));

-- ===== 014_tryout_days =====
-- Tryout day tools: check-in numbers, multi-day scoring, makeup and home-to-first, scoring guide, hidden scores.
-- Needs 010_hs_tools.sql first. Run once in Supabase SQL Editor (safe to re-run).

alter table public.tryout_players add column if not exists tryout_no int;
alter table public.tryout_players add column if not exists checked_in_days date[] not null default '{}';

alter table public.tryout_scores add column if not exists makeup int check (makeup between 1 and 5);
alter table public.tryout_scores add column if not exists h2f numeric;
-- One score row per coach, per player, per tryout day (tryouts run several days).
alter table public.tryout_scores add column if not exists day date not null default current_date;
alter table public.tryout_scores drop constraint if exists tryout_scores_tryout_player_id_coach_id_key;
create unique index if not exists tryout_scores_day_key on public.tryout_scores (tryout_player_id, coach_id, day);

alter table public.tryouts add column if not exists rubric jsonb;
alter table public.tryouts add column if not exists blind boolean not null default true;
alter table public.tryouts add column if not exists revealed boolean not null default false;

-- ===== 015_public_stats =====
-- Player names and stats are public; photos and videos need a team login.
-- Run once in Supabase SQL Editor (safe to re-run). Needs 013_player_logins.sql first.

-- ---------- roster: public (high school rosters still stay hidden until the posting time) ----------
drop policy if exists "read players" on public.players;
create policy "read players" on public.players for select using (
  public.has_role(team_id, array['admin','coach','scorekeeper'])
  or id in (select public.my_players(team_id))
  or exists (select 1 from public.teams t where t.id = players.team_id and (t.roster_reveal_at is null or t.roster_reveal_at <= now())));

-- ---------- game stats: public ----------
drop policy if exists "read lines" on public.game_lines;
create policy "read lines" on public.game_lines for select using (true);
-- Stats from games played outside the team (tournaments) show on player pages too.
drop policy if exists "read player games" on public.player_games;
create policy "read player games" on public.player_games for select using (true);

-- ---------- photos and videos: signed-in team members only ----------
-- Team photos and videos: anyone on the team (parents, players, staff). Clips of one player: coaches, plus that player's family on My page.
drop policy if exists "members read media" on public.media;
create policy "members read media" on public.media for select using (
  public.has_role(team_id, array['admin','coach'])
  or (team_tag and public.has_role(team_id, array['admin','coach','scorekeeper','parent','player'])));
drop policy if exists "members read media files" on storage.objects;
create policy "members read media files" on storage.objects for select using (
  bucket_id = 'media' and (
    public.has_role((storage.foldername(name))[1], array['admin','coach'])
    or exists (select 1 from public.media m where m.path = storage.objects.name and m.team_tag
               and public.has_role(m.team_id, array['admin','coach','scorekeeper','parent','player']))));
