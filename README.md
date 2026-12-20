# Rough Riders team site

Schedule, live scoring, stats, lineups, printable scoresheets, photos and videos for youth baseball teams.
Static site and a small Worker on Cloudflare, data and logins in Supabase.

## What's where

- `public/`: the site (`index.html`, `app.css`, `app.js`, `config.js`, `logos/`)
- `public/config.js`: your Supabase address and public key
- `worker.js` and `wrangler.jsonc`: the Cloudflare Worker that serves the site and the `/api` routes
- `src/admin.js`: adding people, roles, password resets
- `src/ai.js`: optional scoresheet photo and Spond reading with Claude
- `src/spond.js`: Spond schedule sync (every 2 hours, plus a Sync button)
- `supabase/schema.sql`: database tables and access rules
- `supabase/seed.sql`: creates the team and makes you the owner
- `public/logos/rough-riders.jpg`: team logo (a second team's logo goes in `public/logos/<team-web-name>.jpg`, or upload it in Admin)

## Who can do what (after supabase/007_coach_ai.sql)

- Anyone: schedule, scores, live line score, team stat totals, roster (first names and numbers), photos tagged Team
- Scorekeepers: plus entering games, lineups, live scoring, roster and schedule changes
- Coaches: plus individual stats, player pages, all photos and video, uploads, coach notes, measurements, AI tools
- Admins: plus adding people, changing roles, resetting passwords, team settings, Spond

## Setup

### 1. Supabase
1. Open your project. In **SQL Editor**, paste all of `supabase/schema.sql` and click **Run**.
2. In **Authentication > Users**, click **Add user > Create new user** with your email and a password. Tick **Auto Confirm User**.
3. In **SQL Editor**, paste `supabase/seed.sql`, replace `YOUR_EMAIL` (twice) with that email, and click **Run**. The last line should show your email with role `admin`.
4. In **Authentication > Sign In / Providers > Email**, turn **off** "Allow new users to sign up". Only admins add people.
5. In **Project Settings > API**, copy the **Project URL**, the **anon public** key, and the **service_role** key (keep this one secret).

### 2. config.js
Paste the Project URL and anon key into `public/config.js` and commit it. Both are safe to publish.

### 3. Cloudflare Worker
1. **Workers & Pages > Create > Import a repository**, pick this repository. Leave the build and deploy commands as they are (`npx wrangler deploy`).
2. The Worker's name must match `name` in `wrangler.jsonc` (`rough-riders-site`).
3. In the Worker, **Settings > Variables and Secrets**, add:
   - `SUPABASE_URL` = Project URL (type Text)
   - `SUPABASE_SERVICE_ROLE_KEY` = service_role key (type Secret)
   - `ANTHROPIC_API_KEY` = optional, switches the AI from Cloudflare's free models to Claude (type Secret)
4. Every push to `main` redeploys. The site is live at `https://rough-riders-site.<your-subdomain>.workers.dev`.

### 4. Spond schedule sync (optional)
1. In Supabase **SQL Editor**, run `supabase/002_spond.sql` once.
2. In the Worker's **Settings > Variables and Secrets**, add `SPOND_EMAIL` and `SPOND_PASSWORD` (type **Secret**) for a Spond login that belongs to the team's group.
3. On the site, **Admin > Spond schedule sync > Show my Spond groups**, pick the group, press **Use this group**.

Spond has no official public API; this uses the same calls as the open-source Spond library, so it may need updating if Spond changes them. Only games sync (practices and similar events are skipped). Name games like "vs Cardinals" or "@ Padres".

### 5. More teams
1. In Supabase **SQL Editor**, run `supabase/004_multi_team.sql` once (per-team pitch rules).
2. Signed in as the site owner, go to **Admin > Teams**, enter the team name, a web name (e.g. `eastlake`), and the level, then **Add team**.
3. The team lives at `/<web-name>` (e.g. `/eastlake`). Upload its logo in that team's Admin, set its season, and connect its Spond group if it has one.
4. People, roles, photos, stats and access requests are separate per team. The site owner is admin on every team; other coaches can be added to every team at once with **Add to every team**.

### 6. Player pages, coach notes, photo tags
Run `supabase/005_players_media.sql` once. Player pages are at `/<team>#player-<id>` (tap a name on Roster or Stats).
Coach notes are visible only to the team's admins. Photos and clips are tagged with players or Team when uploaded,
and can be re-tagged with the Tag button. Clips up to 50 MB upload directly (the Supabase free plan's file limit);
longer video goes on YouTube as a link.

### 7. Trends, outside games, measurements
Run `supabase/006_player_extras.sql` once. On a player page, coaches and scorekeepers can add a game the player
played outside the team (shown only on that page; pitches count toward rest days) and measurements such as exit
velocity. Trends chart batting average, on-base percentage, pitches per outing, and each measurement over time.

### 8. Coach role and AI
Run `supabase/007_coach_ai.sql` once. AI runs on Cloudflare Workers AI by default (free daily allowance,
the `ai` binding in `wrangler.jsonc`, no key needed). To use Claude instead, add `ANTHROPIC_API_KEY` (type Secret).
- Player page > **Write a new report**: development report from stats, trends, measurements and coach notes.
- Photos > **AI review** on a clip or photo: about 10 frames are pulled in the browser and reviewed. Every tagged
  player needs **Family has OK'd AI review** checked on their page first.
- Enter game > lineup > **Suggest with AI**: batting order and pitching plan that respects rest days and the pitch limit.
Reports are saved per player and visible to coaches and admins only.

### 9. Living write-ups
Run `supabase/008_living_writeups.sql` once.
- Each player has one development write-up with every version kept. New versions arrive as drafts; a coach marks
  them reviewed, edits them, or comments. Coach edits and comments are treated as fact by the next version.
- Focus areas keep an id across versions with a status (new, improving, still working, resolved) and cite clip reviews.
- Database triggers stamp `players.data_changed_at` when stats, outside games, notes, measurements, tagged media or clip
  reviews change. A nightly job (10:23 UTC) drafts updates for up to 20 players with new data. **Update now** does it on demand.
- **Season review** looks back over every version; **Team review** (Stats tab) reads all write-ups and suggests a practice plan.
- Uploads can be AI-reviewed automatically (only for players whose family OK box is checked).

### 10. Schools, events, roster posting
Run `supabase/009_school_events_reveal.sql` once.
- Squads (Varsity, JV, Frosh) are separate teams with the same **School or program**; the team list groups them.
- The schedule holds games and other events (tryouts, meetings); events never count in stats. **Paste a schedule** reads any pasted text.
- **Roster posting** (Roster tab, coaches) hides the roster from visitors until a set time, enforced by the database; visitors see a countdown.
- **Announcement banner** in Team settings shows on the team's pages (good for the off-season).

### 11. High school tools
Run `supabase/010_hs_tools.sql` once.
- **Tryouts** tab: create a tryout, open sign-ups (public form; only coaches see entries), score players 1-5 on phones
  (averaged across coaches), AI summary, place each player on a squad (adds them to that roster; use roster posting to keep it
  private), and a ready-to-send message for each family.
- **Recruiting profile** on a player page: off until the family agrees; shared only by a private link (`/r/<token>`) with a
  printable page; AI drafts the bio and an intro email. **Showcases and camps** list on the player page and the profile.
- **Pitch count log** (Stats tab): every outing with rest days, CSV download and print.
- **Call-ups** (Enter game lineup): add a player from another squad of the same school; stats count for the team they played for.
- **Rainouts**: a game's status can be Postponed or Cancelled.
- **Calendar feed** `/cal/<team>.ics`: families subscribe once (Schedule tab) and get changes automatically.
- `hostSchools` in `public/config.js` limits an address to one school's squads.

### Later: your own web address
In the Worker, **Settings > Domains & Routes > Add > Custom domain**. Map each address in `public/config.js`, to one team or to one school's squads:
```js
hostTeams: { "riders.example.com": "rough-riders" },
hostSchools: { "otayranchbaseball.com": "Otay Ranch HS" }
```
Without that, each team is reachable at `/<web-name>`.

## Notes
- Free tiers: Supabase pauses a project after a week with no activity. Opening the site counts as activity; in the off-season, restore it from the Supabase dashboard if it pauses.
- Photos are resized to 2048px before upload to save space. Videos are YouTube links (upload as Unlisted).
- Pitch-count rest days follow Little League rules: 66+ pitches 4 days, 51–65 3, 36–50 2, 21–35 1.

### 12. TeamSnap (or any calendar link) schedule sync
No database changes needed.
1. In TeamSnap on a computer: open the team, **Schedule > Settings > Sync Calendar / Export**, copy the calendar link. (GameChanger, SportsEngine, Google Calendar and others work too: use their "subscribe" or iCal link.)
2. On the site, **Admin > TeamSnap or other calendar sync**, paste the link, press **Connect and sync**.
3. Games re-sync every two hours with Spond, or with **Sync now** on the Schedule tab. Practices are skipped; cancelled games show as cancelled; games deleted in TeamSnap come off. The link is saved as a private file (`media/_sync/<team>.json`) that only the server can read.

### 13. Private roster, positions, player logins
1. In Supabase **SQL Editor**, run `supabase/013_player_logins.sql` once (it includes 012).
2. The roster is now only for signed-in team members. Parents and players see it once it's posted.
3. In **Admin > Add a person**, pick **Player** and which player they are on the roster (or **Parent** and, optionally, their player). Players and linked parents get a **My page** tab: their own stats, trends, game log, measurements, reviewed write-up, tryout result, and any coach notes marked "Share with the player".

### 14. Tryout days
Run `supabase/014_tryout_days.sql` once (after 010). On the Tryouts tab, open a tryout's board and use the tools across the top:
- **Check-in**: kids get a tryout number the first time they check in and keep it every day. Walk-ups are added and checked in at once.
- **Stations**: each coach picks a station (Hitting, Infield/outfield, Pitching, Catching, Running, Makeup) and taps 1 to 5 per number. Running and Catching have a stopwatch; the best time counts. Scores are saved on the phone first and upload when there's signal.
- **Board**: hidden until an admin presses Reveal, then ranked by overall score across all coaches and days, with a flag when one coach scores well above or below the others.
- **Setup**: hide/show scores and edit the scoring guide (what a 1, 3, and 5 look like).

### 15. Sign in with Google (optional)
1. Google Cloud Console (console.cloud.google.com): create a project, set up the Google Auth Platform (app name, support email, audience External), then **Clients > Create client > Web application**.
   - Authorized JavaScript origins: the site's address, e.g. `https://rough-riders-site.<subdomain>.workers.dev` (add the custom domains later).
   - Authorized redirect URI: `https://<project-ref>.supabase.co/auth/v1/callback` (shown on Supabase's Google provider page).
2. Supabase: **Authentication > Sign In / Providers > Google**, turn it on, paste the Client ID and Client Secret, save.
3. Supabase: **Authentication > URL Configuration**: Site URL = the site's address; add `https://<site>/**` under Redirect URLs.
The "Continue with Google" button appears on the sign-in page by itself once Google is turned on. Logins still need an admin to add the person (or approve their request); with "Allow new users to sign up" off, an unknown Google account is refused with a friendly message.

### 16. Public player stats
Run `supabase/015_public_stats.sql` once (after 013). Player names, the roster, player pages and every player's game stats become public. Photos and videos need a team login: Team-tagged ones for any signed-in team member, clips of one player for coaches and that player's family. Coach notes, write-ups, measurements, tryouts and recruiting stay private. High school rosters still stay hidden until their posting time.
