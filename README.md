# Palmy Xmas Karaoke Night — audience voting

12 December · The Center, Massey Uni. People vote with the **ticket number** from their e-ticket: **3 votes per category** (Best Singer, Best Duet…), all to one act or spread out. Free to run: GitHub Pages hosts the pages, Supabase's free plan holds the votes.

```
docs/                  the website (GitHub Pages serves this folder)
  index.html           voting page (the QR poster opens this)
  results.html         big-screen live results with a QR to vote
  admin.html           control room
  tickets.html         printable door tickets (opened from admin)
  config.js            ← your Supabase URL + key, and the event line under the title
  app.js, style.css
supabase-setup.sql     run in Supabase: tables, security rules, vote checking
```

## How voters get in
- **Online tickets:** you upload the attendee list from your ticket platform. Each ticket number becomes a voting key. Fake numbers are rejected and each ticket gets 3 votes per category.
- **Door (cash) tickets:** the control room makes codes you print on slips, each with its own QR.
- **Email check (only if you need it):** if the platform's ticket numbers are short or in sequence (1001, 1002…), someone could guess other people's numbers. The upload screen warns you, and you can pick the email column too. Voters then enter ticket number + email. Emails are scrambled (SHA-256) on your laptop before upload, so real addresses are never stored.

## Setup

### 1. Supabase
1. <https://supabase.com> → **New project**, region **Sydney** (closest to Palmy).
2. **SQL Editor → New query**, paste all of `supabase-setup.sql`, then **Run**. If you ran an earlier version, just run this one again: it upgrades in place and keeps your data.
3. **Authentication → Users → Add user → Create new user** (your email + password, tick *Auto Confirm User*).
4. **Project Settings → API**: copy the Project URL and the anon/publishable key into `docs/config.js`.

### 2. GitHub Pages
1. New repository (e.g. `palmy-xmas-vote`), then upload everything in this folder.
2. **Settings → Pages**: *Deploy from a branch*, `main`, folder `/docs` → Save.
3. Site: `https://<username>.github.io/palmy-xmas-vote/`

### 3. Admin
Open `.../admin.html` and sign in. Run the one line of SQL it shows in Supabase's SQL Editor, then reload.

## Before the night
1. **Contestants:** add each singer or duet with their song.
2. **Ticket list:** in your ticket platform, export the attendees as CSV (in Excel, *Save As → CSV*). In admin → *Upload the ticket list*, choose the file and check it picked the **ticket number** column, not an order number shared by several tickets. Re-upload later to add new sales; existing tickets are skipped.
3. **Door slips:** *Door tickets* → make codes → *Tickets loaded* → **Print** (A4, 100% scale, 21 per page).
4. **QR poster:** make a QR of your site address (any free QR maker) for the posters and tables. `results.html` also shows one on the big screen.
5. **Test** a few days before: vote with a real ticket number and a door slip, and watch the results. Then **Start next category** to clear the test votes.
   *Free Supabase projects pause after a week of no use. Test on the 10th or 11th, and if the dashboard ever says Paused, click Restore.*

## On the night
- Type the category (e.g. *Best Singer*) → **Save** → **Open voting** after the performances → **Close voting**.
- Next category: type its name (e.g. *Best Duet*) → **Start next category**. Every ticket gets a fresh 3 votes, and earlier results are kept.
- "Hide until I reveal" keeps the totals off the big screen and phones until the prize moment.

## After
Results are in Supabase → Table Editor → `tally` (export as CSV). Delete the project when you're done.
