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
