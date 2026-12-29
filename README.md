# Daily Attendance App

A mobile app that replaces the paper attendance register in a firm. Supervisors record each employee's daily attendance and in/out times, and the director sees every team's records and uses the monthly report for salaries.

- **Platform:** Android app, shared directly as an APK (no Play Store needed)
- **Tech stack:** Flutter (app) + Firebase (login and online database)
- **Users:** Director / top-level admins, supervisors, and others (e.g. an accountant) with Custom access: what the director ticks for their designation. Employees do not log in.


## Running it yourself

The Firebase config files (`android/app/google-services.json` and `lib/firebase_options.dart`) are not in this repo. To build the app, create your own Firebase project (Authentication with Phone sign-in, plus Firestore; see "Phone login setup" below), then run:

```
dart pub global activate flutterfire_cli
flutterfire configure
flutter run
```

### Testing on this computer (no live data)

The firm uses the app every day, so the live data is real. Each change is tested on the Android emulator against the **Firebase emulators**, so the live project is never touched:

```
firebase emulators:start --project daily-attendance-b1b1e --import=./emulator-data --export-on-exit=./emulator-data
flutter run --dart-define=EMULATORS=true
```

- The first command runs the login, the database (with this repo's `firestore.rules`) and the Cloud Function locally, at http://localhost:4000. It needs Java (Android Studio's: `JAVA_HOME=D:\Android studio\Android studio\jbr`) and `npm install` in `functions/` once. Test data is saved to `emulator-data/` (not in git) when it is stopped with Ctrl+C
- Login codes aren't sent by SMS: any number works, and its code is in http://localhost:4000/auth (or the emulator's log)
- Only debug builds can use the emulators; a release APK always uses the live project
- The phone notification is the one thing it can't fully show: the function runs, but a real notification needs the live deploy

---

## Roles

Everyone who logs in, besides the director who set up the company, is added on the **People** tab under a **designation** the director creates in **Settings → Personnel** (e.g. Supervisor, Accountant, HR, Partner). Each designation has one of three accesses. **Everyone who logs in sees workers' daily rates and pay** (director, 2026-12-05); supervisors see their own teams' in a Reports tab.

| Access | Can do |
|---|---|
| **Same as director** | Everything the director does, except change the director who set up the company or delete the company |
| **Supervisor** | What the Supervisor row below describes |
| **Custom** | What the director ticks, area by area: attendance, employees, daily rates, teams, people, settings, reports, advance payments, wage payments (Phase 25), the machinery register (see Phase 10), team expenses (Phase 24). Ready-made sets: **See only** (sees everything, changes nothing) and **Accountant** (the row below). Personnel and deleting the company stay with Same as director |

| Role | Can do |
|---|---|
| **Director (Super Admin)** | See and edit all teams' attendance, create teams, add supervisors, **add, edit and deactivate employees** (only the director can), change settings, export monthly reports. Logs in with their **mobile number + SMS code**. |
| **Supervisor (Team Admin)** | Put existing employees on or off their teams' monthly lists, and mark daily attendance, for **their own teams only**. Can't add new employees, change their details or deactivate them. One supervisor can handle **several teams**, and one team can have several supervisors. Logs in with their **mobile number + SMS code**, the number the director added them with. |
| **Accountant (Custom)** | The link between the supervisors and the director. Sees what the director sees: the dashboard, every team's sheets, the teams, employees, people, settings, employee history and the monthly reports (and can share the Excel file). With the **Accountant** set: adds workers and changes their details and daily wage, deactivates and turns them back on; doesn't mark attendance and can't delete anything. Added, edited and deactivated by the director by **mobile number**, like a supervisor; logs in with **mobile number + SMS code**. |
| **Employee** | No login. A record (Emp ID, name, designation) that supervisors mark attendance for. Which team someone works in is set **month by month**: each team has a monthly list of people (see below). Someone can be on more than one team's list. |

## Company structure

```
Company
 ├── Marketing  → Supervisor(s) → Employees
 ├── Finance    → Supervisor(s) → Employees
 └── Legal      → Supervisor(s) → Employees
```

---

## App flow

### 1. One-time setup (Director)
```
Install app → Log in with mobile number + SMS code
   → A number not in any company yet is offered "Set up a new company"
     (company name + your name) and becomes its director
   → Create teams (Marketing, Finance, Legal…)
   → Settings → Personnel: create designations (e.g. Supervisor with
     Supervisor access, Accountant with Custom access)
   → People tab: add people under a designation (name + mobile number),
     and give supervisors one or more teams
   → Set office rules (office hours, late cutoff, edit window)
```

### 2. Supervisor setup
```
Install app → Log in with the mobile number the director added + the SMS code
   → Put existing employees on each of their teams' monthly lists
     (new employees are added by the director or the accountant)
```

### 3. Daily attendance (supervisor)
```
Open app → Today's Attendance → "You": mark yourself Present (in / out time) or Absent
   → pick a team from the selector
   For each employee:
      Status: Present (with in / out time) or Absent
      In time / Out time
   → Hours worked and the "Late" flag are calculated automatically
   → Save → data goes online instantly → switch to the next team
```
- The "All my teams" view shows which teams are done and which are pending today.
- Supervisors can edit the **last 7 days**. Only the director can change older records.
- There are no passwords or PINs to forget: each login on a new phone gets a fresh SMS code.
- A supervisor who changes their number is added again with the new number (and the old entry deactivated), then given their teams back.

### 4. Director dashboard
```
Dashboard
 ├── Today: present / absent / pending per team
 ├── Team view → that day's full log
 ├── Supervisors: each one's own day, where it was marked → their history
 ├── Employee view → history for any date range
 └── Reports → export to Excel
```

### 5. Month-end payroll
```
Reports → pick a month (or any dates) → all teams or one team → review → share the Excel file → process salaries
```
The report shows, per employee: days present, absent, late marks, hours and **Dihadi** (days' pay earned, see below). Each worker's daily rate is kept in the app (see Phase 9). The Excel file is one sheet laid out like the firm's paper sheet: a yellow title with the dates and teams, then each worker's block (Date, Name (rate), In, Out, Time in hr, Dihadi, Amount, D\*A; one row per day, absent days marked across In/Out/Time, yellow total), and at the bottom the team summary (each worker's Dihadi and Amount, and the grand total). The rate sits in the first Amount cell of each block; the other days, D\*A and all totals are formulas that follow it.

## Pay rule: Dihadi

Each day's hours earn a share of a day's pay, the **Dihadi**. Pay = total Dihadi × the worker's daily rate (set by the director on the employee's details; only the director and accountants see it).

| Hours | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Dihadi | 0.125 | 0.25 | 0.375 | 0.5 | 0.625 | 0.75 | 0.875 | 1 | 1.125 | 1.25 | 1.5 | 1.625 | 1.75 | 2 |

- **Lunch, 1 PM to 2 PM, isn't counted.** The hours are out-time − in-time, less 1 hour when all of lunch falls between them (coming at 1 PM or leaving at 2 PM still counts): 9 AM – 6 PM is 8 h (1 Dihadi); 8 AM – 8 PM is 11 h (1.5). Someone who comes or leaves during lunch has nothing taken off: 9 AM – 1:30 PM is 4 h 30 m; 1:30 PM – 6 PM is 4 h 30 m. 2 PM – 10 PM is 8 h. The app shows these hours everywhere (attendance, history, Reports, the Excel "Time in hr").
- Hours are rounded to the nearest half hour (8 h 15 m → 8 h 30 m; 8 h 14 m → 8 h). A half hour adds 0.0625 (8 h 30 m → 1.0625).
- Past 14 hours, each hour adds 0.125.
- Absent earns 0. Late marks are shown but don't reduce pay.
- A day with an in or out time missing earns 0 and is flagged, so it can be fixed.
- The rule is in [day_value.dart](lib/core/models/day_value.dart).

---

## Default rules (the director can change these in Settings)

| Rule | Default |
|---|---|
| Office hours | 9:30 AM – 6:30 PM |
| Late after | 9:45 AM |
| Supervisor edit window | Last 7 days |

---

## Data structure (Firebase Firestore)

| Path | Stores |
|---|---|
| **users/{phone}** | Director/supervisors/accountants: company ID, role (`director`, `supervisor` or `accountant`), name, phone, list of team IDs, active. Keyed by the mobile number in international form (`+919876543210`), which is also what the login token carries, so the app finds the company right after login and a director can add a supervisor before they ever log in. One number belongs to one company |
| **companies/{companyId}** | Name, creator's number, office rules (`settings`) |
| **companies/{companyId}/teams** | Team name. Who supervises a team is stored on each supervisor (`teamIds` in **users**), so the two can't disagree |
| **companies/{companyId}/employees** | Keyed by Emp ID (so IDs are unique in the company): Emp ID, name, designation (optional), active/inactive, `deleted` (kept for past attendance, shown in red). Every supervisor can read the staff list; only director access changes it |
| **companies/{companyId}/deletedPeople** | People who logged in and were deleted, keyed by their number: name, number, when. Their profile is gone (the number is free), but entries they marked still show their name, in red |
| **companies/{companyId}/rosters** | Each team's monthly list of people, keyed `{teamId}_{yyyy-MM}`: team, month, Emp IDs. A month with no list of its own uses the latest earlier month's, so a new month automatically starts with last month's people. Supervisors change their own teams' lists for this month or next; older ones only the director |
| **companies/{companyId}/supervisorDays** | A supervisor's own attendance, one per supervisor per day, keyed `{phone}_{yyyy-MM-dd}`: number, name, date, and one entry like a worker's (status, in/out time, minutes, late flag, who saved it, when and where), plus where and when they marked in (`inAt`, `inLocation`) and out (`outAt`, `outLocation`). No pay. A supervisor saves only their own, for today; director access corrects any day. Read by director access, Custom access with Attendance: See, and each supervisor (their own only) |
| **companies/{companyId}/advances** | Advance payments (Phase 12): Emp ID, name, the date given (`yyyy-MM-dd`), amount, an optional note, who entered it and when. Never changed: notes added later are kept in `notes` (a map; `lastNoteId` names the newest). Everyone in the company reads them, like rates; director access and Custom access with Advance payments: Add record them; only director access deletes one |
| **companies/{companyId}/machines** | Machinery register (Phase 13), keyed by the machine ID (`M-0001`, `M-0002`, …): name, quantity bought, purchase date, total price, supplier (optional), who entered it and when, and add-only `notes` (like advances). Never changed. Read by director access and Custom access with Machinery register: See; added by director access and Machinery register: Add; deleted only by director access (with its bill and issue entries) |
| **companies/{companyId}/counters/machines** | `last`: the last machine number given out. Goes up by one in the same write as each new machine, so an ID is never used twice, even after a delete |
| **companies/{companyId}/machineBills** | The photo of a machine's bill, keyed by machine ID (about 1,200 px, at most 800 KB). Kept apart so the register loads quickly. Added with the machine or later, never replaced |
| **companies/{companyId}/machineIssues** | Machines lent to a supervisor: machine ID and name, quantity, date issued, the supervisor (number and name), the team or site noted (ID and name, optional), who entered it and when. Returns, losses and breakages are added to `events` (a map; `lastEventId` names the newest: kind, quantity, date, optional note, who and when), and notes to `notes`; nothing else changes. A supervisor reads only entries naming them (or, for the 1.1.0 app, one of their teams) |
| **companies/{companyId}/chat** | The machinery chat (Phase 21): messages, requests for machines and Issued lines, with who sent them (number, name, designation) and the server time. A request also has its machine, quantity, team, note, `open` and how many are `issued`. Everyone active in the company reads and writes; nothing is changed or deleted except a request's progress (issued from the register, or cancelled) |
| **companies/{companyId}/payPeriods, wagePayments** | Locked pay periods with the rates they were paid at, and wages paid (Phase 25). See Phase 25, Data and security rules |
| **companies/{companyId}/expenses** | Team expenses (Phase 24), rent payments too, with `expenseBills` (photos), `expenseCategories`, `rentals` and `supervisorMoney`. Needs the indexes in `firestore.indexes.json`. See Phase 24, Data and security rules |
| **companies/{companyId}/chatPhotos** | A chat message's photo, under the message's ID (about 1,200 px, at most 800 KB). Sent with the message, never changed |
| **companies/{companyId}/machineNames** | One document, `all`: each kind of machine's ID and name, without prices, for supervisors to ask from. Kept up to date by director access and the Accountant set when they open the register |
| **companies/{companyId}/attendance** | One sheet per team per day, keyed `{teamId}_{yyyy-MM-dd}`: team, date, an entry per employee (status, in/out time, minutes worked, late flag; `guest` for someone lent from another team for the day; `workingIn` for someone absent because they worked in another team), who saved it last and when. One document per sheet, so a team's day is saved in one go. Every member can read all sheets (to see who was lent where); supervisors save their own teams' sheets within the edit window. The monthly report adds an employee's teams together |

**Phone login setup** (Firebase console, once per project):
1. Authentication → Sign-in method → turn on **Phone**.
2. Project settings → your Android app → add the **SHA-1 and SHA-256** fingerprints of both the debug key and the release key (`keytool -list -v -keystore <keystore>`, or `./gradlew signingReport` in `android/`). Without them Android can't send codes.
3. For testing without real SMS: Authentication → Sign-in method → Phone → **Phone numbers for testing** (e.g. `+91 90000 00001`, code `123456`). Real SMS need the Blaze (pay-as-you-go) plan: without a billing account Firebase refuses with `BILLING_NOT_ENABLED`.

**Security rules:** supervisors can change only the teams on their list (they can read the whole company's staff lists and sheets, to see who works where). The director can read and write everything. Custom access can read everything in their company and write only what its designation's rights allow (checked on the server). Nobody can access anything without logging in.
The rules live in [firestore.rules](firestore.rules). To test and publish them (Java is needed; Android Studio's copy works: `D:\Android studio\Android studio\jbr`):
```
cd firestore_tests
npm install        # first time only
npm test           # runs the rules tests on a local emulator
cd ..
firebase deploy --only firestore --project daily-attendance-b1b1e
```

### Built for many firms
The app starts with one firm but is meant to be offered to other firms later. So, from the first version:
- The app is branded **"Daily Attendance"**, not with any one firm's name. Each firm's name is stored in its `companies` record and shown after login.
- Every user, team, employee and attendance record belongs to exactly one company. A firm's teams, employees and attendance are stored under its own `companies/{companyId}` record.
- Security rules keep firms completely separate: a director's "everything" means everything **in their own company**.
- Each new firm's director logs in with their number and sets up their own company.

## Screens

1. **Login**
2. **Director:** Dashboard · Teams · Employees · People (supervisors and accountants) · Reports · Settings
3. **Supervisor:** Today · Employees · Past days · Reports (their own teams)
4. **Custom access (e.g. Accountant):** the director's tabs that their designation lets them see (Dashboard with employee history · Teams · Employees · People · Reports · Settings), with only the changes it ticks
5. **Top bar, for everyone who logs in:** Machinery chat · Machinery register (for Custom access, only if their designation sees it; supervisors see only what is issued to them) · My profile (photo, Log out)

---

## Build phases

Each phase is finished and tested on a real phone before moving to the next.

### Phase 0: Prepare the tools
- [x] Install **Android Studio** and put the Android SDK on the **D: drive** (`D:\Android\SDK`)
- [x] Install the **Flutter SDK** to `D:\Flutter` and add it to PATH
- [x] Run `flutter doctor` and fix any issues
- [x] Create a **Firebase project** (console.firebase.google.com)
  - Project ID: `daily-attendance-b1b1e` · Spark (free) plan
  - Authentication: Phone enabled on 2026-11-27 (Phase 9; Email/Password was used before)
  - Firestore: `(default)` database, Standard edition, `asia-south2 (Delhi)`, production mode
- [ ] On the Android phone: turn on **Developer options** and **USB debugging** (deferred: testing on the emulator `Medium_Phone_API_37.0` until before Phase 5)

**Done when:** a sample Flutter app runs on the phone.

### Phase 1: Project foundation
- [x] Create the Flutter project in this folder (app ID: `com.dailyattendance.app`)
- [x] Connect the app to Firebase (Authentication + Firestore). Verified on the emulator; real phone still to test
- [x] Set up the folder structure, app theme (purple + blue) and navigation (placeholder screens for each role)

**Done when:** an empty app with the "Daily Attendance" name runs on the emulator (phone later) and is connected to Firebase.

### Phase 2: Login and roles
- [x] Login screen with a Supervisor / Director switch (replaced later by phone login, see Phase 9)
- [x] Director sign-up that creates the company
- [x] Open the director dashboard or the supervisor home depending on role
- [x] First version of the Firestore security rules (deployed; tested in [firestore_tests/](firestore_tests/))
- [x] Check on the emulator: Director sign-up shows the director dashboard
- [x] Check on the emulator: supervisor login (checked in Phase 3, with a supervisor added from the app)

**Done when:** the director and a test supervisor log in and land on different screens.


### Phase 3: Company setup (Director)
- [x] Create / rename / delete teams (a team with employees can't be deleted; deleting one takes it off its supervisors)
- [x] Add supervisors and assign them one or more teams (now by mobile number)
- [x] Edit a supervisor's name and teams; deactivate / reactivate a supervisor
- [x] Settings screen: company name, office hours, late cutoff, half-day hours, edit window
- [x] Security rules for teams and supervisors (tested in [firestore_tests/](firestore_tests/))
- [x] Deploy the updated security rules
- [x] Check on the emulator: add a team and a supervisor as director, then log in as that supervisor

**Done when:** the director has set up all teams and supervisors in the app.

<details>
<summary>How adding a supervisor works</summary>

The director saves the supervisor's profile under their mobile number (`users/{phone}`). No login is created in advance: the first time the supervisor logs in with that number and the SMS code, the app finds the profile waiting for them. The security rules refuse a number that's already in the app, in any company.
</details>

### Phase 4: Employees (supervisor)
- [x] Add / edit / deactivate employees (Emp ID, name, designation). The Emp ID is unique in the company and can't be changed after adding; employees are never deleted, only deactivated
- [x] Monthly team lists: the supervisor picks who works in each team for the month, and the next month starts as a copy. People can be added (new, or "From another team") or taken off during the month. Past months are view only; next month can be planned ahead
- [x] Team selector for supervisors with several teams (one team: just its name)
- [x] Security rules for employees and monthly lists: a supervisor changes only their own teams' lists, for this month or next (tested in [firestore_tests/](firestore_tests/))
- [x] Deploy the updated security rules
- [x] Check on the emulator: log in as a supervisor with two teams, add employees to each, put one person on both lists, check the next month starts with the same people

**Done when:** every team has its employee list.

### Phase 5: Daily attendance (core feature)
- [x] Today's Attendance screen with a team selector. It lists the team's monthly list, so the supervisor doesn't pick people each day
- [x] A worker lent to another team for the day: that team's supervisor adds them to the day's sheet ("Add someone from another team") and marks them present; they then show automatically as absent on their own team's sheet, labelled "Working in Team B"
- [x] Status buttons: Present / Absent / Half-day / Leave, plus "Mark everyone present" / "Mark the rest present"
- [x] In/out time pickers. Present starts at the office start time; "Out time for all" sets one out time for everyone without one
- [x] Automatic hours worked and late flag. A day shorter than the half-day hours becomes a half-day automatically
- [x] "All my teams" done/pending status (on the team selector)
- [x] Edit past days (the edit window from Settings, 7 days by default) on the Past days tab; older days are view only for supervisors
- [x] Security rules for attendance: a supervisor saves only their own teams' sheets, within the edit window; the director any (tested in [firestore_tests/](firestore_tests/))
- [x] Deploy the updated security rules
- [x] Check on the emulator: mark a team, save, lend a worker to a second team, correct yesterday from Past days

**Done when:** a supervisor can fully replace the paper register. ✅ *First usable version.*

### Phase 6: Director dashboard
- [x] Today's overview per team (present / absent / pending), plus whole-company totals that count each person once. Step back to any earlier day with the arrows or the calendar
- [x] Team view: that day's full log. It's the supervisors' sheet with every team to switch to, and the director can correct any day up to today (no edit window)
- [x] Employee history for any date range (up to a year at a time): days present, half-days, absent, leave, late marks, hours, and each day's team and times
- [x] Check on the emulator: as director, see today's counts, open a team, correct a day older than 7 days, look up one person's history

**Done when:** the director can monitor all attendance from the phone.

### Phase 7: Monthly reports
- [x] Monthly summary per employee (present, absent, half-days, leaves, late marks, total hours) on the director's Reports tab. Opens on last month; step to any month, or pick any dates. Lists everyone a team marked, plus active people on a team list with nothing marked
- [x] Dihadi: the firm's hours table, total per employee and for everyone. Warns about days with a missing in or out time
- [x] Export to an Excel file laid out like the firm's sheet: summary tab, all employees' blocks on one sheet (a printed page each), one tab per employee. The director types each daily rate once on the Summary tab; Amount, D\*A and pay totals are Excel formulas that fill in from it
- [ ] Check on the emulator: check Dihadi in Reports against the table, try Custom dates (1–15), share the Excel file, change a worker's rate in it (the first Amount cell of their block) and compare with the paper sheet
- [x] Check on the emulator: open Reports, step through months, share the Excel file and open it in a spreadsheet app

**Done when:** the director can process salaries from the report.

### Phase 8: Testing and release
- [x] Confirm the timing rules with the firm (what counts as a full day and a half-day, breaks, minimum hours) and update the app to match (see "Pay rule: Dihadi")
- [x] Finalise and test the security rules with sample data (re-tested and re-published for phone login in Phase 9)
- [x] Create the app signing key and **back it up safely** (it can't be recovered, and without it you can't release updates). Created 2026-11-15, backed up 2026-11-29
- [x] Build the release APK (1.0.1 on 2026-11-28, now 1.0.3)
- [x] Share the APK through one trusted channel (e.g. a Google Drive link)
- [x] Help supervisors install it

**Done when:** supervisors are using the app and the paper register is no longer needed.

### Phase 9: Changes after the first demo
Requested by the director after seeing the app. Every change made after Phase 8 is recorded here.
- [x] "CEO" renamed to **Director** everywhere: screens, Excel, code, the saved role (`director`), security rules
- [x] **Phone login** for directors and supervisors: mobile number + SMS code. No more email/password, company code, username or PIN
- [x] A new number is offered "Set up a new company"; a supervisor the director hasn't added yet is told to ask for it
- [x] Supervisors are added by mobile number
- [x] Security rules and tests updated (profiles keyed by phone number; 53 tests in [firestore_tests/](firestore_tests/))
- [x] SHA-1/SHA-256 fingerprints added to the Firebase Android app, debug and release (2026-11-27, with the Firebase CLI; `google-services.json` unchanged)
- [x] Firebase console: Phone sign-in turned on (2026-11-27), with test numbers for trying out the app (kept in the console only, not in this public repo). Test numbers send no SMS
- [ ] Turn off Email/Password in the Firebase console (Authentication → Sign-in method). After the last checks, delete the test numbers (same page, under Phone) and the last test company, Test Firm. The two old "ABCD" test companies were deleted 2026-12-21
- Note: **real SMS codes need the Blaze plan** (a billing account on the Firebase project). On the free Spark plan Firebase refuses to send them (`BILLING_NOT_ENABLED`, found 2026-11-28); only test numbers work. SMS are charged per message. People stay logged in, so a code is only needed on a new phone, after a reinstall or after logging out
- [x] Delete the old test data (`users`/`companies`/`companyCodes`, all of Firestore, 2026-11-27) and publish the new rules
- [ ] Delete the old email logins (Firebase console → Authentication → Users). Optional: they can't get into the phone-only app
- [ ] Check on the emulator / phone: set up a company with a test number, add a supervisor by number, log in as them
- [x] **Only the director adds, edits or deactivates employees** (app and security rules; rules published). The director has an Employees tab for every team; supervisors only put existing staff on or off their own teams' lists, and see details read-only
- [ ] Check on the phone: director adds an employee; a supervisor's "Add to team" offers only existing staff
- [x] **"Manager" renamed to Supervisor** everywhere (director's request): screens, Excel, code and folders (`lib/features/supervisor/`), the saved role (`supervisor`), the edit-window setting (`supervisorEditDays`), security rules and tests. App tests pass
- [x] Publish the renamed security rules, and remove the old records saved with the role `manager` (all test data deleted 2026-11-27)
- [x] Fixed the rules test "adding a new employee and putting them on a list in one batch": it now expects a supervisor to be refused and the director allowed (all 56 rules tests pass)
- [ ] Check on the phone: the director's People tab lists supervisors; add a supervisor and log in as them
- [x] **Accountant role** (director's request), the link between supervisors and the director, view only:
  - New role `accountant` in the app and the security rules
  - The director adds, edits and deactivates accountants by mobile number on the People tab ("Add" → Accountant), the same way as a supervisor but with no teams. They're listed under "Accountants"
  - The accountant's app reuses the director's screens with every edit button hidden: Dashboard (team sheets open view only, plus employee history), Teams (no add, rename or delete) and Reports (with the Excel export). No Employees, People or Settings tabs
  - No save button anywhere for the accountant. The rules also give them no write access: they can read their company's data and profiles, nothing else
  - Tests: the director adds and edits an accountant, and the accountant's screens are view only (app tests); the director adds and edits an accountant, and an accountant can read their firm (3 rules tests)
- [x] The director's **Supervisors tab renamed "People"**: it lists supervisors and accountants in their own sections, with one "Add" button (Supervisor or Accountant)
- [x] Publish the updated security rules (accountant role), 2026-11-27
- [ ] Check on the phone: the director adds an accountant; log in as them and check Dashboard, Teams and Reports are view only, and the Excel file shares

#### Director's second set of requests (2026-11-27)
- [x] **Entry time:** every person's entry saves when it was marked (Firebase server time, so a changed phone clock can't fake it), who marked it (number and name) and where. Each row shows "Marked 9:42 AM by Sunita". Only new or changed entries get a new stamp; the rest keep theirs
- [x] **Photos** (package `image_picker`): the director adds, changes or removes a photo on the employee form (Take photo or Gallery). Photos are shrunk on the phone to 240 px (about 10–20 KB) and saved on the employee record in Firestore, so no paid Storage plan is needed. Employees still **don't log in**
  - The photo shows next to the name on the Employees tab, the pickers, employee history and reports
  - On the supervisor's marking screen the photo is larger, with a ring in the colour it's marked (helps a supervisor who can't read names). Tap a photo to see it full size
  - Supervisors see an employee's photo but can't change it
- [x] **My profile** (button at the top right on every home screen, showing your photo once added): full name, the mobile number registered with the app, role, and photo. Everyone (director, supervisor, accountant) can take or remove their own photo there. The director can also set a supervisor's or accountant's photo on the People form
  - Rules: `photo` (bytes, at most 100 KB) on employees (director only) and on profiles (the director for their staff; each person for their own photo, nothing else, while active). 61 rules tests pass, 99 app tests pass
- [ ] Check on the phone: add an employee photo with the camera, see it on the supervisor's sheet; add your own photo on My profile
- [x] **Location of each entry:** when a supervisor saves attendance, the phone's GPS position is read once and saved on each new or changed entry. Never tracked in the background; the app explains this before Android's "Allow location?" prompt
  - If location is off or refused, **saving is blocked** (the marks are kept) until the supervisor turns it on. The director's own corrections don't need a location
  - The director and accountant see on each row the distance from the office and a **Map** link (opens Google Maps, no API key). Entries further than the limit, or that Android reports as coming from a location-faking app, are shown in red
  - Settings → **Office location**: "Use where I am now" (stand in the office), Remove, and "Flag entries further than" (default 200 m, 100 m–2 km; GPS indoors can be off by 20–100 m)
  - Packages `geolocator` and `url_launcher`; Android location permission added
  - Rules: settings may hold `office` {lat, lng} and `officeRadiusM` (100–2000). 57 rules tests pass, 93 app tests pass
- [ ] Check on the phone: set the office location, save as a supervisor, see the time, distance and map link as the director; try with location off
- [x] **Custom role names:** Settings → **Names in the app**: the director types the company's own word for Director, Supervisor, Accountant and Employee (e.g. Owner, Foreman, Munim, Worker; up to 30 characters). Blank keeps the usual name, so every company starts with the defaults. (Later only Director and Employee: designations name everyone else, see "Personnel and designations")
  - Every screen follows them live (tab names, headings, buttons, messages, My profile) and so does the Excel file ("All workers" tab). Default words stay lower case mid-sentence ("ask your director"); a firm's own word is kept as typed ("ask your Seth-ji"). Plurals are made by simple English rules (Foreman → Foremen, Mistry → Mistries)
  - Only the names on screen change: the saved roles (`director`, `supervisor`, `accountant`) and the rules stay the same. The login and company set-up screens use the defaults (no company is known yet)
  - Stored as `settings.roleNames` (only the renamed ones). 62 rules tests pass, 106 app tests pass
- [ ] Check on the phone: rename Supervisor and Employee in Settings, then look at a supervisor's tabs and the Excel file
- [x] Security rules published (2026-11-27): office location, photos and role names
- [x] **Enter office location (2026-11-28):** Settings → Office location → **Enter location**, for a director who isn't at the office. Paste a Google Maps link (Share → Copy link; short maps.app.goo.gl links are opened to find the spot) or the numbers Google Maps shows when you press and hold on the office ("28.6139, 77.2090", also "28.6139° N, 77.2090° E"). A Paste button fills the box. A shared link to a named place may not carry the exact spot: the app then asks to drop a pin on the office and share that. Check it with **Map**, then Save changes. No rules change (same `office` {lat, lng}). 112 app tests pass
- [ ] Check on the phone: paste a shared Google Maps link (a dropped pin and a named place) and open it with Map
- [x] **Fix (2026-11-28): "Could not load · Access was refused" right after Create company.** The app opened the director's screens as soon as the new profile was saved on the phone, before the server had confirmed it, so their first read of the company was refused and stayed refused. It now waits for the server's copy of the profile. Restarting the app cleared it before the fix. 112 app tests pass
- [ ] Check on the emulator: set up a new company and open Settings straight away
- [x] **A location per team (2026-11-28, director's request):** a firm has several offices and sites, and each team works at one. Teams → a team's menu → **Set location**: "Use where I am now" (stand at the site), "Enter location" (Google Maps link or numbers, as in Settings) or "Use the main office" (removes it). Each team shows "Own site · Map", "Main office" or "No location set"
  - Each entry is measured from its team's own site ("35 m from site"); a team without one uses the main office from Settings ("from office"), renamed **Main office location** there. One "Flag entries further than" distance for every site
  - Stored as `location` {lat, lng} on the team (`companies/{id}/teams/{teamId}`). Rules: only the director sets or removes it, and it must be a valid point. 63 rules tests pass, 114 app tests pass
- [x] Publish the updated security rules (team location), 2026-11-28
- [ ] Check on the emulator: give Team B its own site, save Team B's attendance there, see "from site" as the director
- [x] **Only Present and Absent (2026-11-28, director's request):** Half-day and Leave removed. Present takes the in and out time; Absent has none. A short day stays Present: pay already goes by the hours (Dihadi), so Half-day was only a label. Leave is marked Absent (both earned 0 anyway)
  - Gone from the marking screen, the Dashboard counts, employee history, Reports and the Excel file (Summary tab: no Half-days or Leave columns, so Dihadi, Daily rate and Pay move two columns left). Settings no longer has the Half day rule
  - Entries saved earlier as half-day read as Present, and as leave read as Absent
  - `halfDayBelowHours` is still stored in the settings, unused, because the security rules require it (no rules change needed). 115 app tests pass
- [ ] Check on the emulator: a supervisor sees only Present and Absent; the Excel file has no Half-days or Leave columns
- [x] Version **1.0.1** (build 2), 2026-11-28: release APK with everything above, installed over the 27 Nov build
- [x] Login errors Firebase reports as "unknown" now show Firebase's own explanation under "Details:", so the cause can be read on the phone (a real number failed on a real phone with "Something went wrong (unknown)"; test numbers work). Version **1.0.2** (build 3)
- [x] Found why a real number can't get an SMS code: the emulator's log shows `BILLING_NOT_ENABLED`. The project is on the free Spark plan, which sends no real SMS
- [x] Firebase project upgraded to **Blaze** (2026-11-28), with a Google Cloud free-trial billing account ($300 credit for 90 days, until about 2027-02-26). After the trial, activate the full paid account or real SMS stop again
- [x] Budget alert set (Google Cloud console → Billing → Budgets & alerts), 2026-11-29
- [x] Checked on the phone (2026-11-29): logged in with a real number and the SMS code arrived

#### Daily pay in the app (2026-11-29, director's request)
The app worked out Dihadi, but the director typed each daily rate in the Excel file every month. Rates now live in the app:
- [x] Each worker's **daily rate** (₹ for 1 Dihadi) is kept in a separate place (`companies/{id}/rates/{empId}`), never on the employee record, so supervisors can't see pay. The **director and accountants** read it; only the director sets or removes it. Rules check it's a number above 0 and up to ₹1,00,000, for an existing employee (4 new rules tests; all 67 pass)
- [x] "Daily rate (₹)" field on the director's employee form (optional; up to 2 decimals). Supervisors never see it, and their app never reads rates
- [x] Reports: pay per person (Dihadi × rate, to the paisa) and a "Total pay" figure, in Indian digit grouping (₹1,23,456). Someone with no rate shows "No daily rate" and is counted in a warning. The accountant sees the same
- [x] Excel: the Summary tab's rate cells come filled in, with the pay already worked out. A rate can still be changed there for a one-off; anyone without one is left empty to type. 123 app tests pass
- [x] Publish the updated security rules (rates), 2026-11-30
- [ ] Check on the phone: set a rate on an employee, see their pay in Reports as the director and as an accountant, share the Excel file; log in as a supervisor and check the rate is nowhere
- Kept simple: one **current rate** per worker, so changing a rate changes past reports too. If rates change mid-month often, later keep dated rates ("₹550 from 15 Nov") so each day is paid at the rate it had. Phase 25 keeps the rates of locked pay periods
- Not included: deductions, bonuses (advances are taken off from Phase 12)

#### Personnel and designations (2026-11-30, director's request)
The director wanted to add other kinds of people besides supervisors and accountants, each with its own access:
- [x] **Settings → Personnel:** the director creates designations (`companies/{id}/designations`): a name (e.g. Supervisor, Accountant, HR, Partner; up to 40 characters), an **access** (Same as director, View only or Supervisor) and a **Can see pay** switch (always on for Same as director). Changing a designation changes it for everyone who has it (someone moved off Supervisor access loses their teams). A designation someone has can't be deleted
- [x] **People tab:** Add asks for the designation first, then the name and mobile number (and teams, for Supervisor access). Without designations it points to Personnel. People are listed under their designation; the director who set up the company is shown first and can't be changed. Someone can be moved to another designation on their form
- [x] **Same as director** access works everywhere the director's does (the security rules check the role, not the person). Nobody can change, deactivate or rename the director who set up the company, or take the company from them; nobody can delete the company
- [x] **Can see pay:** daily rates are readable only with director access or the switch on (rules, `canSeePay` on each profile). View only without it sees Reports and the Excel file without any rates or pay columns. A **supervisor** with it gets a **Reports** tab for their own teams and sees rates read-only on employee details. The rules let such a supervisor read every employee's rate; the app shows only their own teams' (agreed with the director)
- [x] **Accountant** is no longer separate: it's a designation with View only access. Settings → Names in the app now renames only Director and Employee; everyone else is named by their designation
- [x] Existing people move over by themselves: the first time the director opens the app, supervisors and accountants without a designation get "Supervisor" and "Accountant" (named as in Settings), keeping their teams and access; accountants keep seeing pay. Profiles from before keep working until then
- [x] Security rules and tests updated (75 rules tests, 134 app tests pass)
- [x] Publish the updated security rules (designations, director access, pay switch), 2026-11-30
- [ ] Check on the phone: create an "HR" designation (View only, no pay) and add someone; log in as them and check there's no pay. Give the Supervisor designation pay and check a supervisor's Reports tab shows only their teams. Add a "Partner" with Same as director and check they can't change the director

#### Excel in the firm's own layout (2026-11-30, director's request)
The director shared the firm's sheet for Team Jasola (16–31 Oct) and asked for the Excel file in exactly that format:
- [x] **One sheet** instead of Summary, All employees and a tab per worker: yellow title (dates and teams), each worker's block one after another, and the **team summary at the bottom** (Name, Dihadi, Amount, grand Total), all formulas
- [x] Each block: Date, Name with designation and rate ("Labour Akhilesh (550)"), In, Out, Time in hr, Dihadi, Amount, D\*A, and a Note column (Late, Time missing, Worked in two teams). Absent days show "Absent" across In/Out/Time with Dihadi 0. Grey headings, yellow totals
- [x] **Every date** of the period gets a row, as on the paper sheet. A date nobody marked the worker on shows "Not marked" across In/Out/Time and earns 0, so a forgotten day stands out
- [x] The rate is in the first Amount cell of each block; changing it there changes that worker's D\*A, totals and the summary
- [ ] Check on the phone: share the Excel file for a team and compare it with the paper sheet
- [x] Version **1.0.3** (build 4), 2026-11-30: release APK with daily pay, Personnel designations and the new Excel layout, signed with the app's key (installs over 1.0.2)

#### Deleting people, employees and the company (2026-12-02, director's request)
The director set up a company with one number, then had to start again with another. The supervisors' numbers were still in the first company, and a number can only be in one, so they couldn't be added to the new one. Deactivating kept the number taken. Now there is a **Delete**, for the director and anyone with "Same as director" access only:
- [x] **Delete a person** (People tab → their form → Delete): their profile is removed, so they're logged out and the **number is free** for this or another company. Their past entries are kept: their name and number go to `companies/{id}/deletedPeople/{phone}`, and anything they marked shows "by Ravi (deleted)" in red. People tab: a **Deleted** list at the bottom, in red; tap one to **add the number again** (name and number filled in), which removes them from the list so their old entries are theirs again. Nobody can delete the director who set up the company, or themselves
- [x] **Delete an employee** (Employees tab → their form → Delete): they're **marked deleted** (and inactive), never removed, so past attendance, pay and Excel keep them, with "Name (deleted)" **in red** (also in red in the Excel file). They come off this month's list and next month's (if already planned). Their Emp ID stays theirs. The director's Employees tab has a **Deleted** section at the bottom: tap someone and **Restore** them (onto the team on screen)
- [x] Designations: unchanged (delete already existed; only when nobody has it)
- [x] **Delete the company** (Settings → bottom → Delete company): first **Download Excel** (one file, a sheet for every month with attendance), then type the company name to confirm. Everything is deleted: people (all their numbers are free, the director's too), employees, teams, designations, rates, lists and attendance. The director then lands on company set-up. If it stops half way (e.g. no internet), running it again carries on
- [x] Security rules: a profile can be deleted only with a `deletedPeople` record in the same batch; `deleted` on employees (must be inactive too); attendance, lists and employees can be deleted only after the company is marked `closing`, and the company only then; your own profile once your company is gone. 7 new rules tests (82 pass, including a 200-record batch), 8 new app tests (142 pass)
- [ ] Check on the phone: delete a supervisor and add their number to another company; delete and restore an employee and look at their red name in Reports and the Excel file; delete a test company after downloading its Excel
- [x] Done (checked in the live data 2026-12-21: the old company is gone): to fix the case above, log in with the **old** director number and delete "Manish Jain And Associates" (or just its supervisors), then add the supervisors to "Manish Jain & Associates"
- [x] Security rules published (deleting people, employees and the company), 2026-12-02
- [x] Version **1.0.4** (build 5), 2026-12-02: release APK with Delete for people, employees and the company, signed with the app's key (installs over 1.0.3)
- [x] Version **1.1.0** (build 6), 2026-12-06: release APK with Phases 10–13 (access and designations, Alerts and phone notifications, supervisors' own attendance, advance payments, machinery register), signed with the app's key (installs over 1.0.4); rules and the `sendAlert` function deployed the same day
- [x] Release APK 1.1.0 checked on the emulator against the live project (real SMS login), 2026-12-06: everything works
- [x] 1.1.0 installed on the phones and in use at the firm (confirmed 2026-12-11)
- [x] Version **1.2.0** (build 7), 2026-12-13: release APK with Phases 15–21 (visits to several teams, borrowing for some hours, workers with no team and search, machinery issued to a supervisor, machinery totals across purchases, the attendance lock, the machinery chat), the Dihadi changes of 2026-12-10, the splash screen fix, chat alerts for everyone and the Accountant set switch. Signed with the app's key (installs over 1.1.0). All rules and both Cloud Functions were already deployed
- [x] Browser version republished as 1.2.0, 2026-12-13 (`flutter build web --release`, `firebase deploy --only hosting`): iPhone users have everything in 1.2.0 except phone alerts
- [x] Release APK 1.2.0 checked on the emulator against the live project, 2026-12-13: logged in as a supervisor with a test number, the app asked to allow notifications, and Today, the machinery chat and Reports opened
- [x] Done (confirmed 2026-12-21): share 1.2.0 and install it on every phone at the firm, supervisors first: until a supervisor updates, the attendance lock doesn't fully hold for them, and a worker borrowed for some hours shows as borrowed all day on their phone. The director opens the new app once, which gives the Accountant designation the Accountant set; then the director or the accountant opens the machinery register once, so supervisors can Ask in the chat

- [x] **Fix: My profile showed the access, not the designation** (2026-12-05). Someone with the designation "IT" and Same as director access saw "Role: Director". The row is now "Designation" and shows their own ("IT"). The director who set up the company has none and still shows Director. No rules change (everyone in the company can already read designations). 3 new app tests (145 pass)
- [ ] Check on the phone: open My profile as the "IT" person; it should say IT

- [x] **Dihadi: 15 hours is now 2** (was 1.75), 2026-12-08. 16 hours stays 2, and past 16 hours each hour still adds 0.125. So 14 h 45 m to 16 h 14 m all earn 2; 15 h 30 m earns 2.0625
- [ ] Check on the emulator: a 15-hour day shows Dihadi 2 in Reports and the Excel file
- [x] **Dihadi: lunch not counted, and the firm's new table** (2026-12-10). Lunch (1 PM to 2 PM) comes off the hours; if someone is there for only part of it, only that part comes off. New table: 3 h 0.375, 9 h 1.125, 11 h 1.5, 12 h 1.625, 13 h 1.75, 14 h 2, then 0.125 an hour (see "Pay rule: Dihadi"). Hours are worked out again from the in and out times when read, so **past days follow the new rule too** (their Reports change). A day inside lunch only saves no hours, as the rules take only hours above 0. No rules change. 5 new app tests (215 pass)
- [ ] Check on the emulator: 9 AM – 6 PM shows 8 h and Dihadi 1; 8 AM – 8 PM shows 11 h and 1.5, in Reports and the Excel file
- [x] **Lunch: coming or leaving during it** (2026-12-10). Someone who comes or leaves between 1 PM and 2 PM has no lunch taken off (9 AM – 1:30 PM is 4 h 30 m, not 4 h). The hour comes off only when all of lunch is inside their day; coming at exactly 1 PM or leaving at exactly 2 PM still counts. 215 tests pass
- [ ] Check on the emulator: 9 AM – 1:30 PM shows 4 h 30 m; 1 PM – 6 PM shows 4 h
- [x] **Two supervisors on one team** (found 2026-12-11; solved differently in Phase 20: the first to save a team's day owns it). Their **own** attendance never clashes, since each has their own entry. The **workers' sheet** does: a team has one sheet a day, and Save writes the whole sheet as it was on that phone when they started changing it. If A opens the sheet, B saves, then A saves, A's copy replaces B's for **every** worker, even ones A didn't touch, without a warning (each entry still shows who marked it). Fix: save only the workers that phone changed; if the other supervisor saved the same worker since, ask which to keep ("Ravi marked Ramesh Absent at 9:40. Keep his, or use yours?"). The rules stay as they are
- [x] **Stuck on the splash screen** (found 2026-12-12, fixed 2026-12-13): someone logged in whose profile got no answer from the server (no connection, or a connection that hangs) waited on the splash screen for good. Now, after 20 seconds, "Can't open your account" says to check the internet connection, with **Try again** and **Back to login**; if the profile arrives later, the app opens by itself. A profile that can't be read (an error) also gets Try again. App tests: 1 new, all 276 pass
- [x] **Log out is in My profile** (asked for by the director and built 2026-12-21), not an icon in the top bar, for everyone. It asks "Log out?" first, since logging in again needs an SMS code. App tests: 1 changed, all 281 pass. Checked on the emulator 2026-12-21 with the Test Firm's director login: Cancel stays on My profile, Log out goes to the login screen. In the browser version since 2026-12-21; on Android it's in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)
- [x] **In store button in the machinery register** (2026-12-21), at the top of the Machines tab: shows only machines with some in the store, not issued to anyone, with how many of each and the total. Tap again for all machines. For everyone who sees the register (not supervisors, who see only what is issued to them). No rules change. App tests: 2 new, all 302 pass. In the browser version since 2026-12-21 (from commit `c1c3e46`); on Android it's in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)
- [ ] Check on the emulator: tap In store in the machinery register; machines that are all issued disappear
- [x] **Dates typed in the calendars are DD/MM/YYYY** (2026-12-29). They were MM/DD/YYYY, the US style, so 05/12 typed for 5 December was read as 12 May. The app is now set to English (India), whatever the phone's own region. Dates on screen (15 Nov 2026) and in the Excel files (16-10-2026) were already day first. No rules change. App tests: 1 new, all pass
- [ ] Check on the emulator: open a calendar, tap the pencil and type a date
- [x] Browser version published 2026-12-29, from commit `faec360` (1.3.0, build 10). The live site was checked to be that build
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)

**Done when:** the director's requested changes are working on the phone. Small fixes and tweaks are added to this list. The director's larger new scope (2026-12-05) is in Phase 10 onwards.

### Expanded scope (director's requests, 2026-12-05)
Phases 10–13 are built and checked on the emulator (2026-12-05 and 2026-12-06), and released as version 1.1.0 on 2026-12-06. All are released together. More requests are still to come, so the order and contents may change before work starts. Each phase lists the questions to settle with the director first.

### Phase 10: Access levels and worker details
Before Phase 10 a designation's access was Same as director, View only or Supervisor, with a "Can see pay" switch. The director wants:
- [x] **Same as director:** unchanged
- [x] **Supervisor:** unchanged, except that supervisors now always have a Reports tab with their own teams' pay
- [x] **Custom:** the director ticks what this designation can do, area by area (Settings → Personnel). Stored as a list of rights (`perms`, e.g. `employees.edit`) on the designation, and copied onto each person who has it
  - **Attendance:** See (Dashboard and history) · Mark and correct, any team, any day (like the director, without a location)
  - **Employees:** See · Add and change (with their team lists) · Deactivate and turn back on · Delete and restore
  - **Daily rates and pay:** Set and change daily rates (everyone sees them)
  - **Teams:** See · Add and change · Delete
  - **People who log in:** See · Add and change · Deactivate and turn back on · Delete. Never anyone with Same as director access, never giving it, and never themselves
  - **Settings:** See · Change (not Personnel, and never deleting the company)
  - **Reports and Excel:** See and share
  - Ticking a right ticks its area's See; unticking See unticks the area. Each See shows that tab; with nothing ticked the app says to ask the director
  - **Advance payments:** Add, and add notes to them (Phase 12; in the Accountant set)
  - **Machinery register:** See; Add machines, issue them, record returns and losses, add notes (Phase 13; See in the See only set, both in the Accountant set)
- [x] **View only** is now a ready-made Custom set, **See only**. A second ready-made set, **Accountant**, is the director's accountant below
- [x] **"Can see pay" removed completely:** everyone in the app sees workers' daily rates and pay (director, 2026-12-05). The switch is gone from Personnel; the rules let everyone in the company read rates; `canSeePay` is removed from a profile the next time it's saved
- [x] Security rules check each right on the server, not only in the app: every write needs the right (`rightsIn`/`can` in [firestore.rules](firestore.rules)), and a profile's access and rights must be its designation's, so nobody can give themselves or others rights no designation has (8 new rules tests; all 90 pass)
- [x] Existing designations move over by themselves: a View only designation without a saved list counts as See only, in the app and the rules, so nobody's access changes
- [x] App tests: Custom access sees only its ticked tabs, the Accountant set changes workers, wages and Active but can't delete, attendance rights mark like the director and See only marks nothing, ticking a right ticks See (all 147 pass)
- [x] **Rules published with APK 1.1.0** (2026-12-06). The old app still writes the pay switch, so a director on the old app couldn't change people's designations under the new rules (everything else keeps working)
- [x] Emulator, 2026-12-05: the Accountant set picks the right ticks; the accountant has all six tabs and no Alerts, sees the full Aadhaar, has no Delete, adds a worker with a ₹700 wage, deactivates and turns a worker back on (only the deactivation leaves an alert), and sees attendance as View only (the Present and Absent buttons are now faded there, so they don't look tappable). A "Timekeeper" with only Attendance ticked gets just the Dashboard, and marks and saves a team's attendance ("Marked by Gita")
- [x] Ask the director: the existing Accountant designation stays **See only** until they pick the Accountant set in Personnel (one tap). Should the app switch it over itself instead? **Decided 2026-12-13: yes.** The first time director access opens the new app, the Accountant designation (if it still has See only, or View only from before Phase 10) gets the Accountant set, and so does everyone with it. It's then marked (`accountantSet`), as it is whenever it's saved, so it's switched only once: whatever the director picks in Personnel afterwards is kept. Rules allow the marker (deploy needed); app tests 1 new, all 277 pass; rules tests all 153 pass
- [x] **Deploy the rules** for the marker (deployed 2026-12-13; `firebase deploy --only firestore:rules`)
- [ ] Check after the release: the director opens the new app; the firm's Accountant designation shows "Accountant" in Personnel and the accountant gets the new tabs and buttons. (Test Firm has no Accountant designation, so it couldn't be checked there)

**The Accountant (a Custom preset, director, 2026-12-05):**
- Adds workers and their details (Emp ID, photo, name, designation, daily wage, and the new Aadhaar and phone number below), and changes them
- **Doesn't mark or change attendance.** Only supervisors (for their teams), the director and "Same as director" access do
- Sees everything they can see today as View only
- **Can't delete anything:** no workers, no attendance entries, no supervisors or other people. Deleting stays with the director and "Same as director" access
- **Can deactivate and reactivate a worker.** Each time a worker is deactivated, the director gets a **note**: who was deactivated, by whom, when
- **Designations** (Settings → Personnel) stay with the director and "Same as director" access only

**New worker details (director, 2026-12-05):**
- [x] **Aadhaar number** and **phone number** on the employee form (both optional). The phone must be 10 digits (a +91 or leading 0 typed is dropped). The Aadhaar number must be 12 digits, not starting with 0 or 1, with a correct **check digit** (Verhoeff), so most typing mistakes are caught before saving
- [x] **Not in the Excel file:** neither the Aadhaar nor the phone number goes in the attendance and Dihadi Excel file, which stays exactly as it is now (director, 2026-12-05). A test checks it
- [x] The **full Aadhaar number** is kept (director, 2026-12-05). Aadhaar is sensitive, and Indian law limits who may keep it and how, so it's stored apart from the employee record (`companies/{id}/aadhaar/{empId}`, like rates), and only the director, "Same as director" and Custom access with **Employees: Add and change** can read it. Supervisors' phones never download it. Everyone else sees **XXXX XXXX 1234**, from the last 4 digits kept on the employee record. The rules check the number and its last 4 digits are always saved and removed together
- [x] The **phone number** is on the employee record: everyone in the company sees it (read only), and only those who edit workers change it
- [x] Rules tests: who reads and saves the Aadhaar number, matching last 4 digits, phone format (4 new; all 94 pass). App tests: number checks, the director adds both and sees the full number, a supervisor sees only the phone and the masked Aadhaar (5 new; all 152 pass)
- [x] Emulator, 2026-12-05: a wrong Aadhaar digit is refused; +91 is dropped from the phone; the full number is stored apart with the last 4 on the record; the supervisor sees XXXX XXXX 2346 and the phone, read only. The shared Excel file has neither number, in full or in part

**The director's deactivation note (director, 2026-12-05): both kinds**
- [x] **In the app:** an **Alerts** card at the top of the Dashboard (named "Alerts" so it isn't mixed up with the accountant's machine notes in Phase 13; director, 2026-12-05), with a badge of the number not yet seen. It opens the list, newest first: "Asha (E14) deactivated · By Meena · 5 Dec, 3:40 PM", the new ones marked New. Opening it counts them as seen (`notesSeenAt` on the person's profile). Your own changes are listed but never counted as new
  - For director access only (the director and Same as director): the rules let nobody else read notes
  - Deleting a worker who is still active also leaves a note ("deleted"), since it deactivates them too
  - Kept in `companies/{id}/notes` and written **in the same write** as the change: the rules refuse a deactivation without its note (a new `noteId` on the worker's record), and a note without a deactivation, so even an older or changed app can't deactivate someone silently. Notes are never changed or removed (only with the whole company)
  - Rules tests: who reads notes, no deactivation without a note and no note without one, notes can't be changed, the seen time (4 new; all 98 pass). App tests: the badge counts only others' new notes, opening Notes marks them seen, deactivating and deleting leave notes, Custom access has no Notes (3 new; all 155 pass)
- [x] Emulator, 2026-12-05: the accountant deactivated Asha; the director saw "1 new", the Alerts list showed "Asha (E14) deactivated · By Meena" marked New, and the badge went after opening it
- [x] **Phone notification**, even when the app is closed (built 2026-12-05): "Deactivated · Asha (E14) deactivated by Meena", with a bell icon. Tapping it opens the app on the Dashboard, where the Alerts badge shows. Goes to the company's active director access, except whoever made the change
  - The app asks for notification permission once, when someone with director access logs in (Android 13 and later), and saves the phone's notification address in `devices/{token}` under their number. Whoever logs in on a phone last owns it, so a phone passed on never gets the last person's alerts. Logging out removes it
  - A Cloud Function (`functions/`, `sendAlert`, in asia-south2 like the database) runs when an alert is written and sends it with Firebase Cloud Messaging. Phones that no longer have the app are dropped
  - Cost: inside the free allowances at this size (about 2 million function runs a month free; messages are free). Budget set by the director: ₹200 a month, which this won't come near; the SMS login codes are the only real cost
  - Rules tests: saving, taking over and removing a phone (3 new; all 101 pass). Function tests: the wording and who gets it (4, `cd functions; npm test`). App tests all 155 pass
- [x] **Deployed** 2026-12-06: `firebase deploy --only firestore:rules,functions --project daily-attendance-b1b1e`, with APK 1.1.0. The first deploy turned on Cloud Functions, Cloud Build, Artifact Registry, Eventarc and Cloud Run; it needed `FUNCTIONS_DISCOVERY_TIMEOUT=60` and a retry a few minutes later (Eventarc permissions take time the first time). Old function builds are deleted after 1 day (`firebase functions:artifacts:setpolicy`)
- [ ] Check on a real phone: deactivate a worker as someone else; the director's phone gets the alert
- [x] Checked 2026-12-21: the **budget alert** (set 2026-11-29) is ₹200 a month in Google Cloud Console → Billing → Budgets & alerts (emails at 50%, 90%, 100%; it warns, it doesn't stop anything)
- [x] Emulator, 2026-12-05: the app asks for notifications right after the director logs in (not for a supervisor); logging out removes the phone; with the app closed, an alert arrived as "Deleted · Sunita (E16) deleted by Meena" (sent through real Firebase Cloud Messaging from the local function). Still worth one look on a real phone after the release, for battery-saving phones

### Phase 11: Supervisor's own attendance
Built 2026-12-05, to be tested on the emulator and released together with Phases 10–13.
- [x] A supervisor marks their own attendance (Present with in and out time, or Absent), with the time, location and distance from the site saved, like workers' entries. Each tap saves straight away, with where the phone is (the in time starts at office time, like workers'; the out time is set later the same day)
- [x] **Both places are kept** (director, 2026-12-05): where the phone was when the supervisor marked **in** (tapping Present, or changing the in time) and where it was when they marked **out** (setting the out time). Setting the out time no longer replaces the morning's location. The director sees two lines: "In marked 9:04 AM · 20 m from site · Map" and "Out marked 6:02 PM · 1.2 km from site · Map", each measured from the nearest of the supervisor's teams' sites. Absent has neither. A director's correction keeps both as they were
- [x] **Before marking workers each day, the supervisor marks themselves.** A supervisor who is absent marks themselves Absent and can still mark their workers (director, 2026-12-05)
- [x] **Where:** a card at the **top of Today's Attendance** ("You: not marked yet", outlined in amber, then "You: Present / Absent"). Until it's filled, the workers' Save button says **Mark yourself first** and saves nothing; the marks already made are kept. Past days don't ask (2026-12-05)
- [x] The director sees **where** each entry was made, for the supervisor's own entry and the workers' entries (distance and Map link, as now). A supervisor's own entry is measured from the **nearest of their teams' sites** (a team without its own uses the main office; no team, no distance)
- [x] The director (and Custom access with Attendance: See) sees supervisors' attendance on the **Dashboard**, below the teams ("Supervisors · 2 of 3 marked", each with Present 9:00 AM – 6:00 PM, Not marked, or Absent), for any day picked there. Tapping a supervisor opens **their history** for any dates (this month, last month or a range)
- [x] **Record keeping only:** supervisors are paid differently from daily-wage workers, so their attendance gets no Dihadi or pay, and they don't appear in the workers' Reports or Excel file (director, 2026-12-05). It's kept apart (`companies/{id}/supervisorDays`), so Reports and Excel are unchanged
- [x] **Today only:** a supervisor can't correct their own past days (director, 2026-12-05). The director and "Same as director" access can (the pencil on the Dashboard or in the history), any day up to today, without a location. A supervisor who forgot can be filled in this way
- [x] **Only supervisors** mark their own attendance; accountants and other staff don't (director, 2026-12-05). Custom access, even with Attendance: Mark and correct, only sees supervisors' days; correcting them stays with director access
- [x] Security rules: a supervisor writes only their own entry, for today only (a day either side for time zones, as with sheets), always with a location, stamped with their number and the server time; no other fields (so no pay). An in or out place is either new (the location saved now, at the server's time) or exactly as before, so it can't be moved or back-dated later, and only when Present; director corrections keep or drop them, never make new ones; never deleted except with the company. Director access corrects any supervisor's day in its own company. Read: director access and Attendance: See all, a supervisor only their own. Deleting the company deletes these too. 7 new rules tests (all 108 pass)
- [x] App tests: the save waits for the supervisor's own mark, Absent still lets them save the team, past days don't ask, changing their own mark the same day, the director sees the section with distance and Map, corrects a day without a location, opens the history, See only access has no pencil, the nearest site, in and out places kept apart, a correction keeps them, no distance without a team (13 new; all 170 pass)
- [x] Emulator, 2026-12-05: Suresh saw "You: not marked yet"; the team's Save said "Mark yourself first" and saved nothing, keeping his changes. He marked himself Present at the site (the location prompt explained why), then saved the team, then set his out time 1 km away: the in place stayed as it was and a new out place was added (checked in the database, through the rules). Kiran marked himself Absent and still saved his team. The director saw "Supervisors · 2 of 2 marked", Suresh's "In marked · 0 m from site · Map" and "Out marked · 1.0 km from site" in red, corrected Kiran to Present ("by Ravi · no location"), and opened Suresh's history
- [x] **Rules published with APK 1.1.0** (2026-12-06, with Phase 10's): the old app never writes supervisors' days, so nothing breaks before then
- [x] **Excel file of supervisors' hours** (director, 2026-12-29). No Dihadi or pay, and no overtime for now: it differs from supervisor to supervisor. The share button next to Supervisors on the Dashboard asks for the dates and has a sheet for each supervisor and a Summary; the one in a supervisor's history has only theirs. One row per date: sites, in, out, hours, note (e.g. Out time missing), with the total hours at the bottom. Hours are the time at sites, without travel between them, and no lunch is taken off, as in the app.
- [x] Check on the emulator and in the browser version (2026-12-29, local Firebase emulators, a made-up company, as the director): a plain 9 h day, a day at two sites (9 h 30 m, without the hour between them), a missing out time, an absent day and days not marked. Both files opened in Excel with the same hours as the app (18.5 in total, and 8.25 for the other supervisor), and the browser's files were the same as the phone's
- [x] **A supervisor with no team** still marks themselves (the card shows above "No teams yet"). Their location and Map link are kept, but **no distance** is shown, since there's no fixed place they're meant to be (director, 2026-12-05). The same for an entry by someone who is no longer a supervisor. A faked location is still flagged

### Phase 12: Advance payments
Built 2026-12-06, to be tested on the emulator and released together with Phases 10–13. The director sometimes pays workers part of their wages in the middle of the 15-day pay period and wants to keep track of these payments:
- [x] **Record an advance:** worker, the **date it was given**, amount, a short note, and who entered it (time and name saved, like attendance entries). Workers are paid every 15 days (the 1st–15th and the 16th–end of the month); an advance given on, say, the 7th is recorded on the 7th and taken off the pay of the 15-day period that date falls in (director, 2026-12-05). The date can be today or up to about two months back. Before saving, the app shows what will be saved (worker, date, amount, which pay period) and that it can't be changed afterwards, so a ₹5,000 typed for ₹500 can be caught
- [x] **No changes** once saved, and the accountant can't delete (director, 2026-12-05). A mistake is written in an add-only **note** on the advance (who and when kept; notes are never changed or removed). A **wrong advance** can be **deleted by the director or "Same as director" access**, and then entered again correctly
- [x] **Who can do what:** a new right in Phase 10's Custom access, **Advance payments: Add, and add notes to them**, ticked in the ready-made **Accountant** set. Director access always can. Supervisors see, read only, each of their own teams' workers' advances, **the amount, the balance to pay, and each advance's note and the notes added to it**, on their Reports tab (director, 2026-12-05; notes added 2026-12-06)
  - Custom access with Add but without Reports gets an **Advances** tab of its own; everyone else opens **Advance payments** from Reports
  - A designation already saved with the Accountant set doesn't get the new right by itself: the director ticks it, or picks the Accountant set again, in Settings → Personnel
- [x] An advance is never more than the worker earns in the period (director, 2026-12-05), so nothing is carried forward. When saving, the app **warns** if the advance (with any earlier ones in the period) is more than the worker has earned so far ("₹200 over · Save anyway"); without a daily rate it says it can't check
- [x] **A list of advances** (Reports → Advance payments) for any pay period (arrows step 1–15, 16–end) or any dates: per worker and in total, each with its note, who entered it and when, and its notes. "Add a note" and (director access) "Delete" are on each advance
- [x] **Reports:** each worker's card shows **Advance** (with the dates) and **Balance to pay** (Earned − Advance, in red below zero), and the totals card Advances and Balance to pay. New **1–15** and **16–end** chips pick a pay period of the month shown. An advance for someone who isn't in the report (on no list and never marked) is pointed out, so it isn't missed
- [x] **Excel:** under each worker's yellow total, a row for each advance (date, "Advance", amount, note) and a yellow **Balance to pay** (`total − SUM(advances)`, a formula). The team summary gets **Advance** and **Balance to pay** columns (Amount − Advance), with totals. A period with no advances gives exactly the same file as before
- [x] Security rules (`companies/{id}/advances`, stored apart from employee records): Add needs the right; a worker of this company, an amount above ₹0 and up to ₹10,00,000, a date up to today, stamped with who and the server time; never changed except adding one note at a time (stamped the same way); deleted only by director access (and with the company). Everyone in the company reads them, like rates: the rules can't tell which team a worker is on in a given month, so the app shows supervisors only their own teams' workers. 5 new rules tests (all 113 pass)
- [x] App tests: pay periods, an advance comes off the period it's dated in, the balance, the Excel rows, formulas and summary columns, the Reports cards and totals, a supervisor sees only their teams' (with the notes), the list per worker, See only changes nothing, adding notes, only the director deletes, the warning when over what was earned, the Advances tab (19 new; all 189 pass)
- [x] Emulator (2026-12-06): the director ticked the new right on the Accountant designation saved before Phase 12 (it showed as Custom until then); the accountant added advances (warning shown, ₹0 earned so far), added a note, had no Delete; the director saw them in Reports and the Excel file (advance rows, Balance to pay, summary columns) and deleted a wrong one; the supervisor saw their team's advance, balance and the notes, with no Advance payments button
- [x] **Rules published with APK 1.1.0** (2026-12-06, with Phases 10 and 11)
- [x] Supervisors also see each advance's note and the notes added later, one line per advance on the Reports cards (director, 2026-12-06)
- [x] The Excel file's advance rows carry the notes added later too, after the note typed with it: "for a wedding; Note by Meena: should be ₹500" (director, 2026-12-06; checked on the emulator)

Feasibility: all of this is possible with the current setup (Flutter + Firestore). The director's phone notification needs Cloud Functions and Cloud Messaging, which the Blaze plan already allows. Order: Phase 10 first, because the accountant's new access, advances and the machinery register depend on it.

### Phase 13: Machinery register (purchase and issue, like a library)
Built 2026-12-06 and released in 1.1.0 with Phases 10–12. A separate section of the app; daily attendance stays as it is. The firm buys machinery and lends it to supervisors, the way a library lends books, and wants a record of what was bought, where it is, and what happened to it (director, 2026-12-05).

*Updated 2026-12-21 to describe the register as it is now. At first machines were issued to a **team**; since Phase 18 they are issued to a **supervisor**. Since Phase 19 each kind of machine has one ID with all its purchases. Lines about tests and the emulator are kept as they were written.*

How it works today: a supervisor buys a machine and tells the accountant; when a supervisor needs a machine, they ask the accountant (since Phase 21, in the machinery chat), who issues it to them.

- [x] **Where:** a **wrench button in the top bar** (next to My profile) opens the **Machinery register**, for director access, Custom access that sees it, and supervisors. No new bottom tab: the director already has six (2026-12-06)
- [x] **Add a machine (accountant):** name, **quantity bought**, **purchase date**, **total price** (for all of them together, not per machine; ₹0 allowed for a gift), **supplier** (optional) and a **photo of the bill** (optional, can be added later). Before saving, the app shows what will be saved and that it can't be changed. Supervisors make no entries at all, and who bought it is not recorded (director, 2026-12-05)
- [x] **Machine ID:** the app gives each kind of machine the next ID (M-0001, M-0002, …) when it's added; buying more of it later stays under the same ID (Phase 19). Nobody can change it, and it's never reused, even after a delete (a counter that only goes up, checked by the rules)
- [x] **No corrections:** once saved, an entry can't be changed. Each machine **and each issue entry** has **Notes** for mistakes ("price should be ₹42,000", "this was for Team B"). Notes are added, never changed, and each keeps its date and who wrote it (director, 2026-12-05)
- [x] **Issue (accountant):** from a machine's page, **Issue to a supervisor**: **quantity**, **date issued** (not before the purchase date), the **supervisor**, and the **team or site** it is for (optional, only noted: one of that supervisor's teams, or none). A supervisor with no team can be given machines too. The app checks there are enough in the store, again just before saving
- [x] **Return:** on an issue entry, **Returned to store**: how many and when (all of them by default)
- [x] **Lost or broken:** on an issue entry, **Lost** or **Broken**: how many, the date and what happened (optional); they leave the count for good. Only machines out with a supervisor can be marked lost or broken
- [x] **Where everything is:** each machine shows how many were bought, are in the store, out (and with which supervisors), lost and broken, and its full history (every issue entry with its returns, losses and notes). The **Issued** tab lists every issue entry, those still out first. The **In store** button on the Machines tab shows only machines not issued to anyone (Phase 9)
- [x] **Who can do what:**
  - Accountant (the Accountant set): adds machines, bills, notes, and issue, return, lost and broken entries; **can't change or delete** anything
  - Director and **"Same as director"** access: everything, and are the only ones who can **delete a machine** (with its bill and issue entries) **or an issue entry** (director, 2026-12-05)
  - **Supervisor:** sees, read only, what is issued to **them** (how many still out, returns, losses and notes), not to other supervisors, even of the same team, and nothing else of the register (director, 2026-12-05; by supervisor since Phase 18)
  - Every entry saves when it was made and by whom, like attendance entries
- [x] **Bill photos:** about 1,200 px (usually 150–300 KB), so the writing stays readable; tap **See the bill** to zoom. Kept in Firestore (`machineBills`, at most 800 KB each) rather than Firebase Storage, so nothing new needs setting up
- [x] **Excel file of the register** (share button on the register), for anyone who sees it: a **Machines** sheet (one line per kind: ID, name, bought, total price, **average price per machine** as a formula (total ÷ quantity, to value a lost or broken one), in store, out, lost, broken, notes, with totals), a **Purchases** sheet (each purchase: date, quantity, price, price per machine, supplier, who entered it) and an **Issues** sheet (every issue entry, the supervisor first: team or site noted, machine, quantity, date, returned, lost, broken, **still out** as a formula, what happened and when, notes)
- [x] **Rights:** a new area in Phase 10's Custom access, **Machinery register: See** and **Add machines, issue them, record returns and losses, add notes**, so they can be given to another designation later (e.g. a store keeper). **See only** now includes See, and **Accountant** includes both
  - A designation already saved with See only or the Accountant set doesn't get them by itself (it shows as Custom): the director ticks them, or picks the set again, in Settings → Personnel. A designation from before Phase 10 (no list of rights) keeps the old View only rights, without the register
- [x] Security rules (`machines`, `counters/machines`, `machineBills`, `machineIssues`): adding needs Machinery register: Add; a machine only under the next number, written with the counter; valid name, quantity (1–10,000, whole), date up to today, price ₹0–₹10 crore; an issue only of a real machine, no more than were bought, not before it was bought, to a supervisor of this company (the team is optional and, when given, one of theirs); one return, loss, breakage or note added at a time, never more than were issued, not before the issue date; everything stamped with who and the server time; nothing ever changed; deleted only by director access (and with the company). Read: director access and See; supervisors only the issue entries naming them (or, for the 1.1.0 app, one of their teams). The shared note checks are now one set of rules for advances and the register. 11 new rules tests (all 124 pass)
- [x] App tests: IDs, price per machine, where the machines are, reading entries back, both Excel sheets and their formulas, adding machines (next ID, not reused after a delete), the checks on the form, issuing (no more than in store, the supervisor's teams), returns, breakages and notes, adding a bill later, a bill too large, See only changes nothing, the director deletes a machine (with its issue entries) or an issue entry, sharing the Excel file, a supervisor sees only their teams', who gets the wrench (21 new; all 210 pass)
- [x] Emulator (2026-12-06): the accountant adds a machine with a bill photo (M-0001), issues some to a supervisor's team, records a return and a breakage, adds notes and shares the Excel file; the director deletes a wrong entry; the supervisor sees only their team's machines; Personnel shows the new rights
- [x] **Rules published with APK 1.1.0** (2026-12-06, with Phases 10–12)
- [x] **No return date:** issues have no expected return date and no overdue warning (director, 2026-12-05)
- Not included: machines broken while in the store (only those out with a supervisor can be marked lost or broken); a store keeper's own designation (the rights are ready for one)

**Additions after the release** (2026-12-22 and 23). They build on the register rather than adding a new part of the app, so they are kept here rather than as phases of their own.

#### Added 2026-12-22: machinery issued, team-wise
Asked for 2026-12-22; built 2026-12-22. Machines are issued to a supervisor (Phase 18), and the team or site is noted only for information, so until now the Issued tab was one list of every entry, with no way to see what is at each site.

- [x] **Team chips on the Issued tab:** All · each team or site noted on an entry (A to Z, by its name on its latest entry) · **No team** (entries issued with no team noted). A chip keeps only that team's entries, still "Out with supervisors" first, with "3 machines out" above them. The chip stays picked when going to the Machines tab and back
- [x] **By team** (a switch at the top of the Issued tab, next to **Entries**): one card for each team with machines still out, most first, No team last. Each card shows how many of each machine are out ("3 × Drill machine · M-0001"), the supervisors who have them, and the total ("5 out"). Tapping a card opens that team's entries. Teams with nothing out aren't listed; with nothing out anywhere it says "Nothing out with any team now"
- [x] A machine joined into another (Phase 19) is counted under the one it was joined into
- [x] Nothing new is saved and the security rules don't change: it only arranges the entries already there. The supervisor's own page is unchanged
- [x] App tests (2 new, all 380 pass, 2026-12-22)
- [x] Check on the emulator (2026-12-22, current code, local Firebase emulators with a made-up company, as the director): 3 machines, 2 supervisors, 3 teams and an entry with no team. The chips (All · Noida site · Office · Sector 122 · No team) each kept only their entries, with "5 machines out" or "Nothing out here now" (Office, all returned). By team showed Sector 122 (3 drills and 2 mixers, with Ravi, 5 out), Noida site (3 out) and No team (1 out), and tapping Noida site opened its entries. Then issued 2 mixers to Suresh for Office in the app: Office appeared in By team with 2 out, and the chip picked stayed when going to the Machines tab and back
- [x] Check in the browser version (2026-12-22, current code in Chrome at phone width, local Firebase emulators, the same made-up company, as the director): the same chips and By team cards as on the emulator. Then recorded Noida site's last 3 drills as returned: its chip said "Nothing out here now" and it left By team, leaving Sector 122 (5 out) and No team (1 out). Not checked: Safari on an iPhone
- [x] Found on the way and fixed (2026-12-22): in the **Returned to store / Lost / Broken** dialog, the "How many" box's label ran into the last line of the text above it (most visible in the browser version). A small gap now separates them, as in the Add a note dialog. Checked on the emulator (a return saved as before) and in the browser version (Returned and Broken)
- [x] Browser version published 2026-12-23, with the purchase delete (below)
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)

#### Added 2026-12-22: delete a purchase added by mistake
Asked for 2026-12-22; built 2026-12-22. At the firm, 50 jacks bought on 1 October (M-0008) were entered again with **Buy more** on 22 December, so M-0008 counted 100. A purchase couldn't be changed or removed (Phase 19), and deleting the machine would remove everything, issue entries included.

- [x] **Delete this purchase** (a bin on the purchase's card, **director access only**): asks first ("50 bought on Tue, 22 Dec 2026, ₹85,550 (Balaji Scaffolding). For a purchase entered by mistake. Jack (M-0008) will count 50 bought. This can't be undone."), then removes that purchase and its bill. The machine's other purchases, its issue entries and its notes stay; the totals go down
- [x] **Only a purchase added with Buy more.** The first purchase is the machine entry itself: removing it is deleting the machine, as now. Not on a purchase from an entry joined into another (shown "Entered as M-0007"), which is counted there
- [x] **The store can't go below zero:** if fewer are in the store than the purchase's quantity, it says so ("only 40 are in the store … Record 10 more as returned to the store first") and deletes nothing
- [x] Security rules (director access only; exactly one Buy more purchase removed, named in `lastRemovedPurchaseId`; `bought` goes down by exactly its quantity; nothing else changes; not on an entry joined away), rules tests (all 199 pass) and app tests (3 new, all 383 pass, 2026-12-22)
- [x] Check on the emulator and in the browser version (2026-12-22, local Firebase emulators with the new rules, a made-up Jack entry like M-0008: 50 + 50, 50 out): deleted the 22 Dec purchase, Jack counted 50, 0 in store, 50 out, and its issue entry stayed. In the browser, with 10 more out it refused first ("only 40 are in the store"); after recording those 10 as returned it deleted and counted 50
- [x] **Rules deployed** 2026-12-23 (`firebase deploy --only firestore:rules`), from commit `81c8fb2`. Apps without it aren't affected by the new rules
- [x] **Browser version published** 2026-12-23 (`flutter build web --release`, `firebase deploy --only hosting`), from commit `81c8fb2`, still numbered 1.3.0, with Phases 26 and 27. The live site was checked to have both
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)
- [ ] At the firm: the Director deletes the 22 Dec purchase of M-0008 (Balaji Scaffolding, ₹85,550). It needs at least 50 jacks in the store at that moment

#### Added 2026-12-23: search the Machines tab
Asked for 2026-12-23; built 2026-12-23. The Machines tab listed every kind of machine with only the In store button to narrow it, which gets slow once the register has dozens.

- [x] **A search box** at the top of the Machines tab ("Search by name or ID"): the list narrows as you type. It finds part of a name ("drill" finds "Drill machine"), an ID ("M-0012", "m-12", "m12") or just the number ("12" or "0012" finds M-0012, not M-0112)
- [x] A machine joined into another is found by its old ID too: "M-0007" finds M-0003 once M-0007 was joined into it
- [x] **Works with In store:** both together keep machines that match and have some in the store. With nothing found it says so: 'No machine matches "saw".' (or "No machine in the store matches …")
- [x] The search stays when going to the Issued tab and back; the X clears it
- [x] Tapping a machine, a tab or the In store button closes the keyboard, so it doesn't come back over the list on the way back from a machine (found on the emulator)
- [x] Nothing new is saved and the security rules don't change
- [x] App tests (2 new, all 385 pass, 2026-12-23)
- [x] Check on the emulator and in the browser version (2026-12-23, local Firebase emulators, a made-up company with Drill machine M-0001 (M-0005 joined into it), Mixer M-0002, Ladder M-0003, Jack M-0004 and "Mixer 12 inch" M-0012): "12" and "m-12" found only M-0012; "M-0005" found M-0001; "m4" found the jacks; "7" and "saw" said nothing matches; "mixer" with In store showed both mixers and "5 machines in the store"; the search stayed after opening a machine and after switching tabs; the X showed all five again
- [x] **Browser version published** 2026-12-23 (`flutter build web --release`, `firebase deploy --only hosting`), from commit `e1dac73`, still numbered 1.3.0. The live site was checked to have the search
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)

### Phase 14: Browser version (for iPhone users)
Planned 2026-12-08, **live 2026-12-12** at **https://daily-attendance-b1b1e.web.app**. One person in the firm uses an iPhone. An iPhone app would need a Mac and an Apple Developer account ($99 a year), and no-code builders like AppCreator24 make Android apps only and can't take this app's code. So the same Flutter code is built as a **web app** instead: the iPhone user opens the link in Safari and adds it to the home screen, so it opens like an app. Firebase Hosting is free at this size, and the Android APK stays as it is.

- [x] **Firebase web setup:** a web app "daily_attendance (web)" is added to the Firebase project, its settings are in `firebase_options.dart`, and the `web/` folder has the app's name ("Daily Attendance", "Attendance" under the home-screen icon) and purple colour. `localhost` and `daily-attendance-b1b1e.web.app` were already allowed to log in (Authentication → Settings → Authorized domains)
- [x] **SMS login in the browser:** the browser uses `signInWithPhoneNumber` instead of `verifyPhoneNumber`, with Firebase's invisible "I'm not a robot" check (a picture puzzle only if it isn't sure). Entering the code works as on the phone. If the check fails, the message shows Firebase's code and details
- [x] **Pasting short Maps links:** the code that opens short `maps.app.goo.gl` links moved to `follow_link_io.dart`, used by the phone app only. In the browser, a short link asks for the numbers from Google Maps instead. Full Maps links and numbers work in both
- [x] **Notifications off in the browser:** no permission prompt and no notification address is saved. Android notifications are unchanged
- [x] **Android unchanged:** every change applies only in the browser (`kIsWeb`). Analyzer clean, all 223 app tests pass, the APK builds, and package versions weren't upgraded
- [x] **Checked on the live site** (2026-12-12): login by SMS, the Dashboard, location (Settings → Move to where I am now, not saved), photos, Excel files, short Maps link message, narrow and wide windows, and on the iPhone in Safari (login, marking attendance, Add to Home Screen)
- **Notifications: skipped** (2026-12-12). Alerts go only to director access, and the iPhone user is a supervisor, so nobody using the browser would get one. If someone with director access uses the browser later, it needs a web key in Firebase Cloud Messaging, a `firebase-messaging-sw.js` service worker, and `PushRegistration` turned on for the web. On iPhone, Safari shows them only when the app is added to the Home Screen (iOS 16.4 or later)

**How it works:**
- The browser version is built from the same code as the APK. Whatever is on `main` when it's published goes live for browser users at once, with no install. So it can be ahead of the APK: since 2026-12-21 it has Phases 22 to 25, Log out in My profile and the In store button, which Android phones on 1.2.0 don't have yet
- It uses the same Firestore data and security rules as the app, so it can do nothing the app can't
- Browsers check for the newest app files every time they open the site (`no-cache` in [firebase.json](firebase.json)), so an update shows up the next time someone opens it. Only the graphics engine (`canvaskit`), which doesn't change between versions, is kept for an hour

**To publish an update** (only the website; rules, functions and the APK aren't touched):
```
flutter build web --release
firebase deploy --only hosting --project daily-attendance-b1b1e
```
Build only when no `flutter run` is running or stopping: on 2026-12-12 a build made while the Chrome test app was closing was missing files and showed a white page.

**Things to know:**
- `lib/firebase_options.dart` is kept out of git, so the web settings exist only on this computer. On another computer, run `flutterfire configure` (Android + Web) or copy the file before building
- **Login doesn't work on `localhost`** (`flutter run -d chrome`): Firebase rejects the robot check there (`invalid-app-credential`), because the project has no reCAPTCHA Enterprise and the older check fails on `localhost`. It works on the real address. So test on the site, or set up reCAPTCHA Enterprise (free up to 10,000 checks a month) to make `localhost` work
- A computer's location is a rough guess from Wi-Fi, often a few hundred metres off. Phones use GPS
- If a browser still shows a white page, Ctrl+Shift+R or an Incognito window loads the newest files

### Phase 15: Supervisor visits to several teams in a day
Suggested by the director 2026-12-11; built and checked on the emulator 2026-12-11; the release is left. A supervisor can have several teams, each at its own site, and goes from one site to the next during the day. For example: Team A at site A from 9:00 AM to 12:00 PM, Team B at site B from 12:30 PM to 3:00 PM, then Team C at site C. Today (Phase 11) a supervisor marks **one** in and out a day, measured from the nearest of their teams' sites. Instead, they would mark **one visit per team**, each with its own in and out time and place.

It can be done: each team already has its own site, and a supervisor's day already keeps an in place and an out place. The day would hold a list of visits instead of a single in and out.

- [x] **Marked the same way as workers** (director, 2026-12-11): on Today's Attendance the supervisor taps a team (site) at the top to mark its workers, as now. The "You" card under it then belongs to **that team**: "You at Team A: not marked yet", with In and Out as for a worker. Tapping Team B shows "You at Team B", marked separately. So they mark **In** at Team A's site, later **Out**, then tap Team B and mark In there. Each visit saves the team, the in and out times, and where the phone was each time, with the distance measured from **that team's** site (not the nearest one)
- [x] **The director sees** each supervisor's day as a list: "Team A · 9:00 AM – 12:00 PM · 20 m from site · Map", "Team B · 12:30 PM – 3:00 PM · …", with the total time at sites, on the Dashboard and in the supervisor's history
- [x] **Absent** stays one tap for the whole day
- [x] **Corrections:** director access can add, change or remove a visit for any day up to today, without a location, as now
- [x] **Old entries:** days saved with a single in and out (Phase 11) still show as they are
- [x] **Old app:** phones on 1.1.0 still save one in and out a day. The rules must accept both until everyone has updated, or the update must go out to all supervisors on the same day. *Done: the rules accept both, so the new rules can be deployed first and phones can update when they like. A phone still on 1.1.0 sees the day's first In and last Out*
- [x] Security rules and app tests
- [x] Check on the emulator (2026-12-11): a supervisor visited 3 teams (Site A, B, C, each about 1–2 km apart); each In closed the open visit; the director saw all 3, each measured from its own team's site; a correction refused an overlap, then removed two visits, keeping the places; old single In/Out days still show (9 h, no lunch off): a supervisor visits 3 teams in a day; the director sees all 3 with their distances; a correction; an old single entry still shows

**How it works:**
- A day is still one record per supervisor. It now also has a list of visits (team, In and Out time, where each was marked) and the places where the phone was. A save can add one place, at the server's time, where the phone is now. A place can't be changed once it's saved, and the director's corrections never add one
- The day also keeps one In and Out, so phones on 1.1.0 and older screens can still show it: In at the first visit, Out at the last once every visit is closed
- Tapping **Present** (or **In at Team B**, or **In again**) marks In at the current time. The first visit of the day, marked by the late cutoff, starts at the office start time, as before
- Marking In at a new team closes the open visit at that time, without a place, because the supervisor is no longer there
- Time at a visit is Out minus In. **Supervisors have no fixed lunch time** (director, 2026-12-11), so no lunch is taken off their time anywhere: not from visits, and not from a day with one In and Out (that one used to lose 1–2 PM like workers' hours)
- The security rules don't check each visit one by one: a rule can't loop, and checking 12 visits goes past Firestore's limit of 1000 checks per save. They check that there are at most 12 visits, only on a Present day. The places are checked strictly

**Settled with the director (2026-12-11):**
- [x] Marking In at a team is **not** needed before saving that team's workers. Marking themselves for the day (any visit, or Absent) is still asked first, as now
- [x] **The same team twice in a day is allowed.** Team A's card lists the earlier visit ("9:00 AM – 12:00 PM") with an **In again** button, and each visit is kept separately
- [x] **Visits don't overlap.** Visits can overlap only when the supervisor is at one site and taps In at another. Since **the next In closes the open visit** at that time (below), two visits are never open together. When the director corrects a day, the app stops a visit that overlaps another and says which one
- [x] **Travel time** between sites isn't shown anywhere; only the time at each site and the day's total
- [x] **Forgot to mark Out:** the next In (at any team) closes the open visit at that time. The last visit of the day stays open until they mark Out, or the director fixes it
- [x] **A supervisor with no team** still marks one plain in and out, as now

### Phase 16: Borrowing a worker for some hours
Suggested by the director 2026-12-11; built and checked on the emulator 2026-12-12; the release is left. Until now a worker could be borrowed by another team **for the whole day** only: Team B's supervisor adds them ("Add someone from another team"), and on Team A's sheet they show as absent, "Working in Team B". Instead, a worker can also be borrowed **for some hours**. For example: Worker A works in Team A from 9 AM to 3 PM and in Team B from 4 PM to 7 PM. Supervisor A marks the 9–3 on Team A's sheet and Supervisor B marks the 4–7 on Team B's.

It can be done: each team already has its own sheet a day, so the two supervisors never save over each other's entry. The work is in keeping the times apart and in working out Dihadi for the whole day.

- [x] **Borrow for some hours:** when Team B's supervisor adds someone from another team, they choose **Whole day** (as now) or **Some hours** and mark that worker's in and out on Team B's sheet. With some hours, the worker stays on Team A's sheet as normal, with a note "Also in Team B 4:00 PM – 7:00 PM"
- [x] **No overlap:** a worker's times on the two sheets can't overlap. The app checks the other team's entry before saving and says which one clashes ("Ramesh is in Team A until 3:00 PM"). The same check runs whoever saves second, and in the director's corrections
- [x] **Each team pays its own part** (director, 2026-12-11): Supervisor A pays the worker for Team A's hours and Supervisor B for Team B's. So Dihadi is worked out **separately for each part**, from the table, at the worker's daily rate: 9–3 is 5 h after lunch (0.625) in Team A, 4–7 is 3 h (0.375) in Team B. The gap between the parts (3–4 PM) isn't counted. The lunch rule is checked against each part
  - Up to 10 hours in all this is the same as adding the hours first (the table goes up 0.125 an hour). On a longer day it gives a little less: 6 h + 6 h is 0.75 + 0.75 = 1.5, where 12 h in one team is 1.625 (agreed: each team pays its own part)
- [x] **Excel (end of the 15 days):** the worker's block has **two rows on that date**, one per team, each with its team, in, out, hours, Dihadi and Amount, so nothing is counted twice. In the team summary at the bottom, the worker shows under **each team** with that team's Dihadi and Amount. Shared for one team, the file has only that team's part, which is what that supervisor pays
- [x] **Reports:** the worker's row shows their parts per team and the total. The Dashboard counts them present once for the day (as with whole-day borrowing now), and their history shows both parts
- [x] **Absent in Team A, hours in Team B:** paid only for Team B's hours, by Team B
- [x] **Old app:** phones on 1.1.0 would treat a worker borrowed for some hours as borrowed for the whole day, and saving Team A's sheet there would mark their 9–3 as absent. So all supervisors must update before anyone borrows for some hours
- [x] Security rules and app tests. *The rules don't check each entry (a sheet can hold 600 and a rule can't loop), so they needed no change; a rules test saves a some-hours entry. 17 new app tests*
- [x] Check on the emulator (2026-12-12, "Test Firm"): Ravi marked Ramesh 9:00 AM – 3:00 PM on Site A (5 h after lunch); Suresh borrowed him for some hours on Site B, starting at 3:00 PM by default; 2:00–7:00 PM was refused ("Ramesh Test is in Site A from 9:00 AM until 3:00 PM. Times in two teams can't overlap."); 4:00–7:00 PM saved, with "Also in Site A 9:00 AM – 3:00 PM" on Site B's sheet. The director's Reports: present once, "Site A 0.625 = ₹375 · Site B 0.375 = ₹225"; the Excel file has two rows on 12-12 (Site A 0.625 ₹375, Site B 0.375 ₹225) and a summary line per team. Suresh's Reports and Excel file show only Site B's part (0.375, ₹225). *The overlap is checked once both times are picked, not as soon as the In time is*

**How it works:**
- A worker borrowed for some hours is saved on the borrowing team's sheet as a guest entry with `forHours: true`. Only a whole-day guest (without it) makes them "Working in Team B (absent here)" on their own team's sheet
- **Add someone from another team** now asks **Whole day** or **Some hours**. With some hours it asks the In time (starting where their other part ends) and the Out time
- Each sheet shows the other parts under the worker: "Also in Team B 4:00 PM – 7:00 PM"
- **No overlap** is checked against the other teams' saved sheets: when an In or Out time is picked, and again on Save (the other team may have saved in between). A part with no Out time yet counts as its In time only. The director's corrections use the same screen, so the same check
- A part borrowed for some hours is **never marked late**: they come when they're needed
- **Dihadi is worked out for each team's part** and added up, on every day someone is marked by more than one team (also two teams' lists, not only borrowing), so each team's part matches what that team pays
- **Excel:** a split day has a row per team, earliest first, with the team in the Note (instead of "Worked in two teams"). In the summary, someone who worked in more than one team in the period has a line per team, "Ramesh (600) · Team B", whose Dihadi and Amount add up that team's rows. Their advances come off on their own team's line. A supervisor's file has only their teams' sheets, so only their part
- **Reports page:** a worker who worked in more than one team shows each team's Dihadi (and pay): "Team A 0.625 = ₹375 · Team B 0.375 = ₹225"
- **History:** each part shows its team, "(lent for some hours)", times and hours

**Settled with the director (2026-12-11):**
- [x] **More than two teams in a day** is allowed (Team A, then B, then C). Each team marks and pays its own part, the times can't overlap across any of them, and the Excel block has one row per team on that date. The note on each sheet lists the others ("Also in Team B 12–3, Team C 4–7")

### Phase 17: Workers with no team, and searching workers
Suggested by the director 2026-12-11; built and checked on the emulator 2026-12-12. A worker could already be in the database without a team: when they're taken off every team's list, their details, rate and history are kept, and a supervisor's "Add to team" shows them as "Not on any team this month". But a new worker could only be added from a team's Employees tab (so always onto that team), and there was nowhere to see who has no team.

- [x] **Add a worker with no team:** on the Employees tab, **Add** asks for the team with **No team** as a choice (default: the team on screen, as now). They're saved with their details, rate and photo, on no list. *The choice is the team on screen or No team; to put them on another team, open that team's tab first*
- [x] **Search workers:** a search box on the Employees tab, across the whole company: by name, Emp ID, designation or mobile number. Each result shows their team(s) this month, or "No team"
- [x] **No team filter:** a chip next to the search, **No team**, that lists only the workers on no team's list this month (with the count). Tapping one opens their details, with **Add to team** to put them on a team's list. *Built as **Put on {team}'s list** for the team on screen, which also works for someone on another team. Only active workers are counted under No team; search also finds inactive ones, marked Inactive, but never deleted ones (they have their own Deleted list)*
- [x] Workers with no team aren't on any attendance sheet, so nobody marks them until they're put on a team (or borrowed for the day, see Phase 16). Reports and the Excel file list them only when they have attendance or an advance in the period, as now
- [x] Security rules: let the director (and the Accountant set, which adds workers) add a worker without putting them on a list in the same write. Rules tests for both. *The rules already allowed it (adding a worker never had to write a list), so only a rules test was added: the director and the Accountant set add one, a supervisor and view-only access can't*
- [x] App tests (2 new). *Adding a worker now takes the team as optional*
- [x] Check on the emulator (2026-12-12, "Test Firm"): added Ramesh Test (E01, ₹600) with No team; "No team (1)", Site A's list still empty; search "rame" found "Ramesh Test, E01, No team"; the No team chip listed him; **Put on Site A's list** moved him, then "No team (0)" and "Everyone has a team"

**Settled with the director (2026-12-11):**
- [x] **Everyone** can search all workers and see the No team list: director, accountants, other staff and supervisors. Supervisors already read every worker's details (for "Add to team"), so the rules don't change for this. Rates and pay show only to those allowed to see pay, as now
- [x] **A supervisor can borrow a worker with no team** for the day or for some hours (Phase 16) without putting them on their team's list. That team marks and pays them for those hours, and they stay on No team
- [x] **"No team" means no team this month:** not on any team's list for the month on screen (lists are kept by month), even if they were on one before

### Phase 18: Machinery issued to a supervisor, not a team
Suggested by the director 2026-12-11; built and checked on the emulator 2026-12-12; the release is left. Until now (Phase 13) the accountant issued machines to a **team**: they pick the supervisor, then one of that supervisor's teams, and every supervisor of that team sees the entry. Instead, machines are issued to the **supervisor**, who is responsible for them wherever they go (a supervisor moves between sites, see Phase 15).

- [x] **Issue to a supervisor:** on a machine's page, **Issue to a supervisor**: quantity, date, the supervisor, and **which team or site it's for** (optional, for information: one of that supervisor's teams, or none). A supervisor with no team can be given machines too (today they're pointed to the People tab)
- [x] **The supervisor sees** everything issued to **them**: how many are still with them, returns, losses and notes, read only, as now. A second supervisor of the same team no longer sees it
- [x] **Where everything is:** each machine shows how many are with each supervisor (instead of each team). The Issued tab and the Excel Issues sheet list the supervisor first; the team column shows the team or site noted (empty when none was)
- [x] **Old entries:** every issue entry already saves the supervisor's number and name, so past entries move over by themselves: they show under that supervisor, with their team still shown
- [x] **Returns, lost and broken** work as now
- [x] **Old app:** supervisors on 1.1.0 look up machines by their teams, so they wouldn't see entries made without a team. The rules let a supervisor read an entry that names them **or** one of their teams, until everyone has updated. The accountant should update before issuing to supervisors
- [x] Security rules (an issue names a supervisor of this company; the team is optional and, when given, one of theirs; a supervisor reads entries naming them, or their teams' for the 1.1.0 app), rules tests and app tests (2026-12-12)
- [x] **Deactivate or delete with a warning:** "Ravi still has 3 × Drill machine (M-0004). The machines stay listed under them until the accountant records them as returned, lost or broken", then **Deactivate anyway** / **Delete anyway**. Custom access that can't see the register gets no warning
- [x] **Deploy the rules first** (deployed 2026-12-12; `firebase deploy --only firestore:rules`), before anyone uses an app with Phase 18: it asks for machines by the supervisor's number, which the old rules refuse
- [x] Check on the emulator (2026-12-12, "Test Firm"): issued 2 sticks to Suresh while he had no team ("Suresh Test has no teams. The machines are issued to them."); then put him on Site A with Ravi: Suresh sees only his 2, Ravi only his 9 (Site A noted); switching Suresh to inactive warned "Suresh Test still has 2 × Stick (M-0001)…" with **Deactivate anyway** (cancelled). *An old team entry (from before Phase 18) couldn't be made in a new company; the app tests cover it*

**Settled with the director (2026-12-11):**
- [x] **The team or site is still noted** on an issue, for information (director, 2026-12-11). It doesn't decide who sees the entry: only the supervisor does
- [x] **No hand over:** machines always go **back to the store** before being issued to another supervisor, as now (director, 2026-12-11)
- [x] **A supervisor who still has machines can be deactivated or deleted, with a warning** (director, 2026-12-11): "Suresh still has 3 Drills (M-0004). Deactivate anyway?" The machines stay listed under them, with their name, until the accountant records them as returned, lost or broken

### Phase 19: Machinery totals across purchases
Suggested by the director 2026-12-11; built, checked on the emulator and its rules deployed 2026-12-12; the release is left. Until now each purchase is its own machine entry with its own ID. Buying 7 sticks gives M-0003; buying 5 more two days later gives M-0007. The Machines tab lists them as two rows, and nothing shows that there are **12 sticks** in all, or how many of them are in the store.

Two ways to do it:
- **A. Buy more of the same machine (chosen):** each kind of machine has **one ID**. On a machine's page, **Buy more** adds a purchase (quantity, date, total price, supplier, bill photo) under the same ID. The machine shows the totals (12 bought: 7 on 1 Dec, 5 on 3 Dec), and issuing takes from all 12 without asking which purchase. Adding a machine first offers the names already in the register, so "Stick" isn't added again as "Sticks"
- **B. Keep separate IDs, add up by name:** every purchase keeps its own ID, as now, and the Machines tab adds up entries with the same name ("Stick · 12 in all · M-0003, M-0007"). Simpler, but a different spelling counts as a different machine, and the accountant still picks which ID to issue from

- [x] **Totals for each kind:** bought, in store, out with supervisors, lost and broken, across every purchase, on the Machines tab and the machine's page. *The page shows "12 in 2 purchases", the total price and the **average** per machine, then a **Purchases** list (each with its own price per machine and bill) with **Buy more** next to it*
- [x] **Each purchase keeps** its own date, quantity, price (so the price per machine for each purchase), supplier and bill, and can't be changed, as now (notes for mistakes)
- [x] **Adding a machine offers the names already in the register:** as the name is typed, "Already in the register: Stick · M-0003, 7 bought" with **Buy more**. Saving a name that is the same apart from spelling ("Sticks", "stick ") asks first: **Buy more of M-0003** or **Add as a new machine**
- [x] **Old entries:** each existing machine stays as it is until the director joins it into another (below)
- [x] **Excel:** the Machines sheet has one line per kind with the totals (and an **average price per machine** formula), and a **Purchases** sheet with every purchase (its price per machine as a formula, and "Entered as" M-0007 for one from a joined entry). The Issues sheet is now the third
- [x] Security rules, rules tests (5 new, all 137 pass) and app tests (7 new, all 252 pass)
- [x] **Deploy the rules** (deployed 2026-12-12; `firebase deploy --only firestore:rules`) before anyone uses an app with Phase 19: Buy more and joining are refused by the old rules. The new rules still accept everything the 1.1.0 app does
- [x] Check on the emulator (2026-12-12, new test company "Test Firm", live rules): bought 7 sticks, then 5 more (12 in 2 purchases, ₹6,500, average ₹541.67, ₹500 and ₹600 each); issued 9 to a supervisor (more than the first 7, so the rules counted all 12), 3 left in the store; typing "Sticks" offered Buy more of M-0001, and saving it asked first; added it anyway as M-0002 (2), then joined it into M-0001 as the director: "(was M-0002)", 14 in 3 purchases, 5 in store, 9 out, its purchase "Entered as M-0002", and M-0002 gone from the list

**How it works:**
- A machine entry is now one **kind** of machine. Its first purchase is saved with it, as before; **Buy more** adds the others to a `purchases` map on it (added only, like notes), and keeps a running `bought` total on it so the rules can check an issue against all of them
- A later purchase's bill is kept as `machineBills/M-0003~{purchase}`; the first one's stays `machineBills/M-0003`
- **Joining** (director access, the merge icon on a machine's page): M-0007 is marked "joined into M-0003", and M-0003 lists M-0007 and counts its machines. Nothing else moves: M-0007's purchase, bill, notes and issue entries stay where they are and are counted under M-0003, so returns on its old issue entries still work. M-0007 disappears from the Machines tab; opening it shows M-0003. An entry that had others joined into it brings them along. It can't be undone
- New issues are always made from the kind's own ID (M-0003). The rules refuse issuing from, or buying more of, an entry that was joined away
- Issuing is allowed from the first purchase date of the kind's own entry (as before). Joining an older entry into a newer one doesn't make earlier dates possible
- **Old app:** an accountant on 1.1.0 sees only each entry's first purchase, so its "in store" would be wrong after Buy more, and it shows joined entries separately (issuing from one is refused). The accountant should update before anyone uses Buy more or joins

**Settled with the director (2026-12-11):**
- [x] **A: one ID per kind of machine, with Buy more**
- [x] **Old entries are joined by the director, never automatically:** on a machine's page, **Join into another machine** (director access only, like deleting) moves its purchase, issues, returns, losses and notes under the machine picked. Joining M-0007 into M-0003 makes M-0003 show 12 sticks. M-0007 isn't reused, and M-0003 shows "(was M-0007)" so old Excel files and notes still make sense. Same names aren't always the same machine (two sizes of "Drill"), and the same machine can be spelled differently ("Stick", "Sticks"), so the app doesn't guess

### Phase 20: One supervisor's day is locked to the others
Asked for by the director 2026-12-13; built and its rules deployed 2026-12-13. Found in Phase 9: when two supervisors share a team, the second Save could overwrite the first supervisor's marks without a warning. The director chose to lock it instead: **once someone has saved a team's attendance for a day, nobody else can change it**, unless they have director access or the director allows it.

- [x] **The first to save owns the day:** the first supervisor to save a team's sheet for a day is its owner (`ownedBy` on the sheet, with their name as `ownedByName`, so the others see who it is even after every entry has been changed). They keep changing it within the edit window, as before
- [x] **Everyone else only looks:** another supervisor of the team sees the sheet with "Ravi saved Site A's attendance first, so it's view only for you. Ask your director if it needs changing", and the buttons are off. Their own attendance (Phase 11) and visits (Phase 15) are separate and not locked
- [x] **Saving late is refused:** if both open the empty sheet and Ravi saves first, Suresh's Save is refused with "Ravi saved this team's attendance for the day first, so only they can change it." Nothing of Ravi's is overwritten. The app checks and saves in one step (a transaction), and the rules check it too
- [x] **Director access and Custom access with "Mark and correct"** change any sheet, as before. The sheet stays the supervisor's: their correction doesn't take it over. A sheet only the director has saved has no owner, so the first supervisor to save it after them owns it
- [x] **Permission from the director:** Settings > Personnel, a designation with **Supervisor** access has a tick **"Can change attendance another person saved first"**. Everyone with that designation can then change their teams' sheets that someone else saved (within the edit window), without taking them over. The People and Personnel lists show it as "Supervisor · changes others' attendance". To give it to one person only, make a designation (e.g. "Lead supervisor") with the tick and give it to them
- [x] **Old sheets** (saved before Phase 20) have no owner: the next supervisor to save one owns it
- [x] Security rules (the owner can't be changed once set; only Supervisor access can have the new `attendance.others` right), rules tests (8 new, all 144 pass) and app tests (8 new, all 260 pass)
- [x] **Deploy the rules** (deployed 2026-12-13, then again the same day for the owner's name; `firebase deploy --only firestore:rules`). The 1.1.0 app keeps working: it saves without an owner, which the rules allow while a sheet has none, but it can't change a sheet someone owns (the save is refused with a "permission" message). So the lock only fully works once every supervisor has updated
- [x] Check on the emulator (2026-12-13, Test Firm, live rules, before the owner's name was added): Ravi saved Site A; Suresh saw "Ravi Test saved Site A's attendance first, so it's view only for you", the buttons did nothing, and his own attendance still saved; the director corrected Ramesh to Absent; with the tick on the Supervisor designation, Suresh changed Ramesh back to Present and saved; with the tick off again Site A was still locked for Suresh (still Ravi's), but the note said "Another supervisor", which the owner's name fixes. Not checked on the emulator (needs two phones): a save started before the other supervisor's is refused (app and rules tests cover it)
- [x] Check on the emulator after deploying the owner's name (2026-12-13): Ravi saved Site A for 11 Dec; the director changed Ramesh (now "by Abc"); Suresh opening 11 Dec saw "Ravi Test saved Site A's attendance first, so it's view only for you". A sheet saved before the name was kept (Site A on 13 Dec) still says "Another supervisor" once its entries are changed

**Known effect:** when a supervisor leaves or their team is given to someone else, the days they already saved stay theirs. The new supervisor can't change those (within the edit window); the director corrects them, or gives the new supervisor's designation the tick.

### Phase 21: Machinery chat (asking for machines)
Suggested 2026-12-12; built, and its rules and Cloud Function deployed, 2026-12-13. A chat that is mainly for **asking for machinery**. Supervisors at different sites often need a machine that is lying unused with another team. Today they phone around. Instead, a supervisor **asks in the chat** ("Team B needs 3 drills"), everyone sees which team needs what, whoever has spare ones returns them to the accountant (Phase 13 returns), and the accountant issues them to the supervisor who asked from the machinery register, as now. When they're issued, the chat shows it and the request is done by itself.

The layout is like the chat panel in many mobile games: two buttons at the top, **View all** and **Requests only**, the messages in the middle, and an **Ask** button and a message box at the bottom.

It can be done with what the app already has: the machine list and issuing are in the machinery register (Phase 13), messages are kept in Firestore and appear live, as attendance does, and alerts use the same Cloud Function and phone notifications as Phase 12. Workers don't log in, so they aren't in it. There is one chat for the whole firm, with no private chats or team groups.

- [x] **Chat button next to the machinery icon:** a chat icon in the top bar, right beside the machinery register's icon, on the director's, supervisors' and Accountant set's home screens. Everyone who logs in sees it, even someone whose designation doesn't open the machinery register (then it's on its own in that spot). A small badge shows how many messages are unread (9+ past nine)
- [x] **View all:** every message and request, oldest to newest, with the sender's name, designation (as set in Settings > Personnel) and time. Your own are on the right. It opens at the newest; **Show older messages** at the top loads 50 more. *The sender's photo isn't shown, only the first letter of their name: supervisors can't read other people's profiles (where photos are kept), so it would need a copy of every photo where everyone can read it*
- [x] **Requests only:** just the requests still waiting, grouped by supervisor, so anyone can see at a glance what each supervisor (and team) needs. A request leaves this list once it's fully issued or cancelled
- [x] **Ask (supervisors):** pick a machine from the register's list (names only, no prices), the **quantity**, and which of your teams it's for (picked for you when you have one; "None" is allowed). It's sent to the chat as a request card: "Ravi (Team B) asks for 3 × Drill". A note can be added ("needed by Monday")
- [x] **Message box:** anyone can also type a normal message, e.g. "I have 2 spare drills, returning them today". Text and photos (camera or gallery), shrunk to about 1,200 px like a bill's photo. Tap a photo to see it whole
- [x] **Issuing ends the request (Accountant set):** machinery is always issued from the **machinery register**, as now, never from the chat. When the accountant issues a machine to a supervisor who has an open request for it, the chat shows it by itself: the request card says **Issued** (or "2 of 3 issued · 1 more needed", and stays open), an "Issued: 3 × Drill to Ravi (Team B) · by Meena · 10:15 AM" line appears in View all, and the request leaves Requests only. The confirmation before saving says "It answers Ravi's request for 3 in the chat". An issue with no open request for it doesn't show in the chat
- [x] **Open requests on the issue form:** "Asked for in the chat" lists the supervisors who have asked for that machine, with how many are still needed; picking one fills in the supervisor, their team and the quantity. Issuing to someone who asked without picking it answers their oldest request for it
- [x] **Cancel:** the supervisor who asked can cancel a request that isn't needed any more; it's marked **Cancelled by Ravi** and leaves Requests only
- [x] **Alerts** on Android phones: a new request goes to everyone (so whoever has spare machines sees it); a normal message too, but not to the sender; "Your 3 × Drill issued" goes to the supervisor who asked. Tapping it opens the chat. The browser version gets no alert (browser notifications were skipped in Phase 14); it shows new messages when opened. A new Cloud Function, `sendChat`, beside the Alerts one
- [x] **Leaving the firm:** someone deactivated or deleted can't read or send any more; their old messages stay with their name, and their open requests are cancelled by whoever deactivated or deleted them
- [x] Security rules: only people who log in can read; you can only send as yourself; only supervisors can ask, for a machine on the names list and one of their own teams; a request is marked issued only by an issue saved in the machinery register in the same write, to the supervisor who asked, with the right count; text (1,000 characters) and photo (800 KB) limits; nobody can change or delete a message. Rules tests (9 new, all 153 pass), app tests (15 new, all 275 pass) and Cloud Function tests (2 new, all 6 pass)
- [x] **Deploy the rules** (deployed 2026-12-13; `firebase deploy --only firestore:rules`). The 1.1.0 app is unaffected
- [x] **Deploy the Cloud Function** (deployed 2026-12-13; `firebase deploy --only functions`): `sendChat` created, `sendAlert` updated (same behaviour)
- [x] Check on the emulator (2026-12-13, Test Firm, live rules and function): the director opened the register, which filled the names list; Ravi asked for 3 × Stick for Site A ("needed by Monday"), shown as Waiting with Cancel; Suresh saw "Ravi Test · 1 waiting" in Requests only and wrote "I have 2 spare sticks, returning them today"; the director's chat icon showed 2 unread; the issue form listed "Ravi Test (Site A): 3 needed", and picking it filled Ravi Test, Site A and 3; the confirmation said "It answers Ravi Test's request for 3 in the chat"; after saving, the card said Issued, an "Issued: 3 × Stick to Ravi Test (Site A) · by Abc" line appeared, and Requests only said Nothing waiting. The director had no Ask. `sendChat` ran for each of the three, but found no phone to send to: one emulator is logged in as one person at a time, and nobody is sent their own messages
- [x] **Alerts for everyone** (fixed 2026-12-13): the app only registered director access's phones for notifications (Phase 10 Alerts), so supervisors and the Accountant set would never have got the chat's alerts. Every phone is now registered at login; Alerts still go only to director access
- [ ] Check the alerts on two phones (or a phone and the emulator): a request reaches the other one, and tapping it opens the chat; "Your 3 × Stick issued" reaches the supervisor who asked
- [x] Check on the live browser version (2026-12-13, republished as 1.2.0, opened in the emulator's Chrome): logged in as Suresh with the test number; the chat icon showed 1 unread; the chat showed Ravi's request as Issued, Suresh's message on the right and the Issued line, with Ask at the bottom. Today showed the Phase 20 view-only note

**How it works:**
- Messages are kept in `chat`, one document each: a message (`kind: text`, with its text and whether it has a photo), a request (`kind: request`: machine ID and name, quantity, team, note, `open` and how many `issued` so far) or an Issued line (`kind: issued`, written with the issue entry that answered a request). Each has who sent it (number, name, designation) and the server time
- A photo is kept apart in `chatPhotos`, under the message's ID, and read when it's shown, like a bill
- **The names list:** supervisors can't read the machinery register (it has prices), so they ask from `machineNames/all`, a list of each kind of machine's ID and name only. It's brought up to date whenever director access or the Accountant set opens the register (after adding, Buy more, joining or deleting a machine). Until someone has opened the register once with the new app, Ask says so
- **Issuing with a request:** the issue entry, the request's new count (`issued`, `open`, `lastIssueId`) and the Issued line are saved in one write. The rules check the issue exists only in that write, is for the supervisor who asked, and adds exactly its quantity. If the request was cancelled or fully issued meanwhile, the issue isn't saved and the accountant is told to issue again without it
- **Unread:** each person's profile keeps `chatSeenAt`, set when they open and close the chat; the badge counts the newest 50 messages from others since then

**Settled (2026-12-12):**
- [x] **For asking for machinery,** with the View all / Requests only / Ask layout described above, next to the machinery icon
- [x] **Everyone can send messages:** the director, every supervisor and the Accountant set. Only supervisors use Ask
- [x] **Nothing is deleted, messages are kept forever:** nobody can delete or change a sent message, and the app never clears old ones. A request that's issued or cancelled leaves **Requests only** but stays in **View all**, marked Issued or Cancelled, so there's a record of who asked for what and when it was given. Photos (about 150–300 KB each) are what make the data grow. Firestore keeps 1 GB free, which is about 3,000–6,000 photos; past that it costs about ₹15 a GB a month on the Blaze plan

**Goes with:** Phase 18 (machinery issued to a supervisor, not a team). Requests are made by a supervisor, so issuing to the supervisor fits best. If this is built before Phase 18, the request's team is used for the issue, as today.

### Phase 22: Reports for one team
Asked for by the director 2026-12-20; built 2026-12-20. Reports always covered every team together. The director can now pick one team and get **that team's attendance only**. If a Team A worker spends 2 days in Team B, those 2 days are in Team B's report and not in Team A's.

- [x] **Team list on Reports,** under the dates: All teams, or one team. It stays picked when the dates change. Supervisors with two or more teams get it too, for their own teams; with one team there is nothing to pick, so it isn't shown
- [x] **One team's report** has only what that team marked: its days, hours, Dihadi and pay. A day split between two teams (Phase 16) shows only that team's hours. Someone on the team's list who only worked in other teams on those dates is left out
- [x] **The Excel file** follows the team picked, with the team in its title and file name (`attendance-2026-12-Site B.xlsx`). A date someone worked in another team has no row. Someone lent to the team has only the dates it marked, not a month of "Not marked"
- [x] **Advances** (Phase 12) aren't given for a team, so they come off in one team's report only: the worker's own list team if they worked in it, otherwise the team they did work in. The other team's report says so, with the amount, on screen and in its Excel file (since 2026-12-21: a line under the person's total and one under the summary), so nobody paying from that file alone misses it
- [x] App tests: 4 new, all 281 pass. No rules change
- [x] Check on the emulator (2026-12-21, Test Firm, December): Ramesh, who split 12 Dec between two teams, showed Dihadi 1 and ₹600 in All teams, 0.625 and ₹375 in Site A, 0.375 and ₹225 in Site B. Site B's Excel file had only his 16:00–19:00 on 12 Dec
- [x] **No team** (2026-12-21): the last choice in the Team list, for everyone who sees all teams (not supervisors). It shows active workers who were on no team's list and marked by no team on the dates picked, and anyone else like that who was given an advance. They have no attendance, only their advances. In Excel each has one row, "Not in any team", then their advances. All teams still leaves them out, and its warning about their advances now says to pick No team
- [x] **Advances in the full attendance copy** (2026-12-21): the Excel file downloaded before deleting the company left out all advances without saying so. Each month's sheet now has them, with Balance to pay, as in the normal report. Advances to people in no team that month are on a sheet of their own ("November 2026 No team"), and a month with advances but no attendance is kept too
- [x] App tests for No team and the full copy: 6 new, all 287 pass
- [x] Check in the browser version (2026-12-21, test build with local Firebase emulators): a worker lent for 2 whole days, with an advance, in both teams' reports and Excel files (before No team was added)
- [x] **Screen readers** (2026-12-21): the Team list was read as one button together with the month and date buttons above it. It's now a button of its own
- [x] Check No team in the browser version (2026-12-21, test build with local Firebase emulators): No team showed only Esha (on no list) and Farid (no longer active, ₹700 advance); its Excel file had a "Not in any team" row for each, then Farid's advance and a balance of -₹700; All teams left both out and its warning named Farid's ₹700. The full attendance copy wasn't tried in the browser (app tests cover it)
- [x] Check on the emulator (2026-12-21, Test Firm, commit `c6b7129`): No team for November showed Ramesh, with one "Not in any team" row in its Excel file; for December it was empty. An advance to someone in no team wasn't tried on the emulator (checked in the browser)
- [x] Check on the emulator (2026-12-21, Test Firm): Ramesh, from Site A, marked in Site B for the whole of 14 and 15 Dec, with a ₹500 advance on 21 Dec. Site B: Dihadi 2.375, ₹1,425, and a note that the advance comes off in Site A. Site A: 0.625, ₹375, less ₹500 = -₹125, with no rows for 14 and 15 Dec in its Excel file. All teams and the full attendance copy: ₹1,800 less ₹500 = ₹1,300
- [x] App test for the advance note in the other team's Excel file: 1 new, all 300 pass (2026-12-21, after Phase 23's tests)
- [x] Browser version republished twice on 2026-12-21 (still numbered 1.2.0). First: one team's report, No team, advances in the full attendance copy, and Log out in My profile (Phase 9). Then, from commit `94e66db`: the advance note in the other team's Excel file, and one worker's Excel file (Phase 23). All 300 app tests pass on that commit
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)

**Known effect:** the teams' reports add up to the All teams report, except that attendance from a team that has since been deleted is only in All teams.

### Phase 23: One worker's Excel file
Asked for by the director and built 2026-12-21. A worker's history (Dashboard, then the worker) can be shared as an Excel file of its own, for the dates shown.

- [x] **Share as Excel file** on the worker's history. It has their pay, so only those who may see Reports get it. It isn't there when they have no attendance and no advance on those dates
- [x] **A table for each team, side by side,** with the same date on the same row: in, out, hours, Dihadi, amount and note, and a total. A date worked in another team shows dashes. "Absent" shows only in the team that marked it, and "Not marked" only in the worker's own team
- [x] **Summary below:** Dihadi and amount for each team, the total, advances and the balance to pay. The daily rate is in one cell (B3), and every amount follows it
- [x] The figures come from the same code as Reports. The Reports Excel file keeps its layout
- [x] App tests: 12 new, all 299 pass. No rules change. A file made by the app opened in Excel with the right totals (2026-12-21)
- [x] Check on the emulator (2026-12-21, Test Firm, 1 to 21 December): Ramesh, with days in Site A and Site B, one of them split, and an advance. His file had both tables side by side, and its totals matched Reports: Dihadi 3, ₹1,800, advance ₹500, balance ₹1,300
- [x] In the browser version since 2026-12-21
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)

### Phase 24: Team expenses and rentals
Asked for 2026-12-21; **built 2026-12-21 and live in the browser version the same day; Android phones get it with the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)**. A daily record of what each team buys, with the bill, kept in a section of its own like the machinery register (Phase 13). It is separate from advances (Phase 12) and never changes Dihadi, pay or Balance to pay. Rentals (things hired for a team and paid for by the day, week or month) were asked for the same day and are part of it.

**Decided 2026-12-21** (no questions left open):
- Supervisors add expenses for their own teams; the Accountant set and director access for any team
- A bill photo is optional. Expenses without one show "No bill"
- The Accountant set and director access record money given to supervisors
- Goods bought from shops on credit are left out completely (changed 2026-12-23: they can now be saved as **pending payments**, below)
- Supervisors add rentals for their own teams and record payments; only the Accountant set and director access end one or change its rent
- A deposit is only noted on the rental, not counted as an expense
- No alert for unpaid rent; it shows in the app

**Settled while building** (not in the plan; tell the developer if one should be different):
- Rent for a month or week counts as unpaid from its **first day**. The next one can be paid early
- Part rents are rounded to the whole rupee
- The day a rental goes back is counted as a day of rent
- Renaming and hiding categories comes with the right **Add** (Custom access); supervisors can't
- A rental's payments keep its category even if it is hidden or deleted later
- **See only** now includes seeing team expenses, for designations given it from now on

**Before starting to use it:**
- [ ] Ask whether any supervisor already holds the firm's money or is owed some, and enter it as their opening balance (below)

**Categories** (decided 2026-12-21: none come with the app; the firm makes its own)
- [x] The list starts empty. The director, supervisors and the accountant can each create categories, with **New category** in the Add expense form, so the first expense needs one created first
- [x] One list for the whole firm: a category made by one person can be picked by everyone, for any team, so totals can be compared between teams
- [x] A name already on the list isn't added again, whatever its capitals or spaces ("food" and "Food"); the one already there is picked instead
- [x] Supervisors can create categories, but only the Accountant set and director access can rename one (past expenses follow) or hide one no longer needed. A hidden one can't be picked for new expenses but stays on past ones, and can be brought back
- [x] Only director access can **delete** a category, after a confirmation that says how many expenses use it. It goes from the list for good, but past expenses and their totals keep its name. The same name can be created again later, as a new category

**Viewing**
- [x] **Expenses button** in the top bar, with Machinery and Chat, for everyone who can see expenses
- [x] **A card for each team** with its total and number of bills today and its total this month, and an **All teams** card. A supervisor sees only their own teams; with one team, they go straight to its page
- [x] **A team's page:** its expenses day by day with a total for each day, for a day, a month or any dates, and a filter by category. All teams shows everything together, with the team's name on each expense
- [x] **An expense's page:** all its details, the bill (tap to zoom), who entered it and when, and its notes

**Adding**
- [x] **Add expense,** one entry per bill. From a team's page the team is filled in; from the main page it must be picked (filled in for a supervisor with one team)
  - Required: team, date (today unless changed, never in the future), what was bought, category, total amount
  - Optional: quantity and unit (e.g. 5 bags), shop or supplier, bill number, payment method (cash, UPI, bank transfer, card or cheque), bill photo, note
- [x] Before saving, the app shows what will be saved and that it can't be changed afterwards
- [x] **Bill photo** from the camera or gallery, with the entry or added later, never replaced
- [x] **No changes** once saved. A mistake is written in an add-only note, or director access deletes the expense and it is entered again
- [x] A bill shared by two teams is entered once for each team, with that team's share and a note saying so

**Rentals**

Something hired for a team, such as a mixer or scaffolding, instead of bought. It is entered once, like a machine, and its rent is paid by the day, week or month. It isn't in the machinery register: it isn't the firm's, so it has no purchase, store or issue to a supervisor.

Decided 2026-12-21: how rent is charged, when it is due and how a part month is charged differ from rental to rental, so whoever adds the rental is asked. A rental doesn't change team in the middle of a month. There can be any number of rentals, as with machines.

- [x] **Rentals** on a team's page, and for all teams under All teams: those running now first, then the ended ones, each with its rent and what is unpaid
- [x] **Add rental** (supervisors for their own teams; the Accountant set and director access for any team): required: team, what is rented, quantity, rent (for all of them together), the terms below, start date, category (used for its payments). Optional: who it's rented from, their phone number, deposit, note
- [x] **The terms,** asked for each rental, with nothing picked beforehand:
  - **Rent is charged:** by the day, week or month
  - **When is it due?** (week or month) On a fixed day (e.g. the 1st, or every Monday), or counted from the start date (rented on the 10th: 10th to 9th, due on the 10th). In a month without that date, the last day of the month
  - **Part month or week:** full rent, or only the days used (monthly rent ÷ days in that month × days used)
- [x] **Before saving,** the app shows the terms and the first rent worked out, e.g. "10–31 December, 22 days: ₹5,677 of ₹8,000"
- [x] **Rent by the day** adds up from the start date until the rental ends, less what was paid, and can be paid at any time
- [x] **Record payment:** the month or week it is for (not asked for rent by the day), date paid, amount (filled in with what is left to pay), payment method, bill photo, note. Each payment is saved as an **ordinary expense** of that team, marked with the rental and the month or week, so it counts once in the team's totals, categories and Excel, and in the supervisor's balance if a supervisor entered it
- [x] **Payments are never added by themselves:** the app can't know the rent was really paid. Each month or week shows **Paid**, **Part paid** (₹2,000 of ₹5,000) or **Unpaid**. Paying more than is due asks first, so rent isn't paid twice by mistake
- [x] An expense counts on the **date it was paid**; the month or week the rent is for is shown next to it
- [x] **Part months and weeks** (the first or last one) are worked out from the terms, and the last one again when the rental ends
- [x] **Change the rent** from a month, week or day onwards: added to the rental with its date; rent before that date stays as it was
- [x] **End rental:** the date it went back. No rent is charged after it, except the rest of a month or week when the terms say full rent; unpaid rent before it still shows
- [x] **No moving to another team mid-month.** From the start of a new month, end it and add it again for the new team, so each team's cost stays right
- [x] **No changes** once saved, as for expenses: add-only notes, and only director access deletes a wrong one. A rental with payments can't be deleted until its payments are, so no expense is left without its rental
- [x] Excel: a **Rentals** sheet with each rental, its team, rent and terms, dates, paid and unpaid

**Supervisor balance** (called Supervisors' money until 2026-12-21)

Supervisors get money from the director to spend. Sometimes they pay from their own pocket and are paid back later. Each supervisor has one balance, like a cash book (khata), across all their teams: money given, less what they spent and what they returned.

| What happened | Amount | Balance |
|---|---|---|
| Director gives money | +₹5,000 | ₹5,000 with the supervisor |
| Buys cement | −₹3,200 | ₹1,800 with the supervisor |
| Buys lunch | −₹600 | ₹1,200 with the supervisor |
| Pays for a repair | −₹2,000 | ₹800 to pay the supervisor |
| Director pays them back | +₹800 | ₹0, settled |

- [x] **Who paid is not asked** (changed 2026-12-21; it was a Who paid? box on Add expense and on a rental's Record payment): an expense counts as paid by whoever enters it. A supervisor's entry comes off their balance; one by the Accountant set or director access is paid by the firm and changes no balance. So supervisors enter what they spent themselves. Entries saved before this keep who paid. In the browser version since 2026-12-21; on Android it's in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet). Nobody has to say whether it was the firm's money or their own: the balance works it out
- [x] **Give money:** supervisor, date, amount and a note. Paying a supervisor back is the same entry
- [x] **Money returned:** unused money a supervisor hands back, which comes off their balance
- [x] **Opening balance:** once for each supervisor who needs it, either money with them or money to be paid to them
- [x] A supervisor sees only their own balance ("₹1,200 with you" or "₹800 to be paid to you") and the entries behind it. The Accountant set and director access see every supervisor's
- [x] These entries follow the same rules as expenses: shown before saving, never changed, notes can be added, and only director access deletes a wrong one. Deleting an entry or an expense corrects the balance
- [x] Money given isn't a team expense, so it is never in a team's totals. It is also separate from wages and advances
- [x] Excel: a sheet for each supervisor with every entry and the balance after it (a supervisor's own file has only theirs)

**Who can do what**

| | See | Add, and add notes and bills | Delete |
|---|---|---|---|
| Supervisor | Own teams | Own teams | No |
| Accountant set | All teams | All teams | No |
| Director access | All teams | All teams | Yes |

Supervisors see and add rentals for their own teams and record payments for them, but ending one or changing its rent is for the Accountant set and director access.

Custom access gets four new rights, for all teams and supervisors: **Team expenses: See** (rentals too), **Add** (rentals too), **Manage rentals** (end one, change its rent), and **Record supervisor balance**. A designation already saved with the Accountant set doesn't get them by itself: the director ticks them in Settings → Personnel.

**Excel**
- [x] One team or all teams, for the dates shown: a row for each expense, with totals by category. All teams has a summary comparing the teams, then a sheet for each team

**Data and security rules**
- [x] `companies/{id}/expenses`: team ID and name, the details above, who entered it, the server time and add-only `notes`. The team's current name is shown; the saved name is used once the team is deleted, and its expenses stay in All teams
- [x] `companies/{id}/expenseBills`: the photo, under the expense's ID (about 1,200 px, at most 800 KB), kept apart so lists load quickly
- [x] `companies/{id}/expenseCategories`: name, hidden or not, `deleted` (the record is kept so past expenses still show the name), who created it and when. Each expense keeps the category's ID and its name at the time. Everyone who can add expenses can create one; the rules allow only the Accountant set and director access to rename or hide, and only director access to delete
- [x] `companies/{id}/supervisorMoney`: the supervisor (number and name), kind (given, returned or opening), date, amount, note, who entered it, the server time and add-only `notes`. The balance is worked out from these and the expenses the supervisor paid, never typed or stored
- [x] `companies/{id}/rentals`: team ID and name, what is rented, quantity, start and end dates, the rent and its later changes with their dates, the terms (by the day, week or month; the due day; full rent or days used), category, supplier, deposit, who entered it, the server time and add-only `notes`. A payment is an entry in `expenses` with `rentalId` and `rentalPeriod` (the first day of the month or week it is for; none for rent by the day); what is paid and unpaid is worked out from these, never stored
- [x] Rules for rentals: supervisors read and add only their own teams', and can't end one or change its rent. A payment must name a real rental of the same team
- [x] Rules for supervisors' money: a supervisor reads only their own entries, and also every expense they paid, even for a team they no longer have, or their balance would be wrong. They can't record money given to themselves, or put an expense on another supervisor's balance
- [x] Rules: supervisors read and add only for their own teams, bills included, so the app must ask for expenses by team (this may need a Firestore index). Each entry is stamped with who and the server time, only one note is added at a time, and only director access deletes
- [x] Add the new rights to `knownPerms()`, all five collections to the exceptions in the last rule of `firestore.rules` (or the director skips the checks), and all five to the list deleted with the company

**Testing and release**
- [x] Tested 2026-12-21: rules tests all pass (new file `firestore_tests/expenses.test.js`), app tests all pass (`test/expense_models_test.dart`, `test/expenses_test.dart`), and the app's own database code was run against the real rules on the Firebase emulators as a supervisor, the accountant and the director (indexes aren't checked there)
- [x] Rules tests and app tests, with the rent worked out: by the day, week and month, both ways of being due, part months, months of 28 to 31 days, part payments, a changed rent and ended rentals
- [x] Looked at in Chrome with local test data, 2026-12-21 (a supervisor with two teams, the accountant and the director): the team cards, a team's page, Add expense, an expense, a rental and My money, at phone width, and a team's page at desktop width
- [x] Check on the emulator (2026-12-22, the code of commit `0ddbd47` and later, with Who paid no longer asked; local Firebase emulators with a made-up company), as a supervisor with one team, a supervisor with two, the accountant and the director: expenses with a bill from the gallery and from the camera, categories (added, a repeated name, renamed, hidden, deleted), a rental with part months, part payment, paying too much, a changed rent and its end, supervisors' money (given, returned, opening balance), what each may delete, and the Excel files
- [ ] Try it on the live site and an Android phone, as a supervisor with one team, a supervisor with several, the accountant and the director: add an expense with a bill photo, add a rental and record its rent, give a supervisor money, and share the Excel files
- [x] Published 2026-12-21: the rules, then the two indexes (they took a few minutes to build), then the browser version (from commit `36030fd`)
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)
- [ ] After the release: the director ticks the Team expenses rights for the firm's Accountant in Settings → Personnel (they aren't added by themselves)

**Storage:** at 150–300 KB a bill, 15 bills a day come to 1 GB in about 8–15 months. The free 1 GB is shared with all other data; past it, about ₹15 a GB a month.

**Later, if wanted:** approval by the director, splitting one bill between teams, and wages and expenses together as a team's total cost.

**Additions after the release** (2026-12-23). They build on team expenses rather than adding a new part of the app, so they are kept here rather than as phases of their own.

#### Added 2026-12-23: pending payments (goods got, paid later)
Asked for 2026-12-23; built 2026-12-23. A supervisor sometimes takes goods from a shop and pays later. Every expense counted as paid on its date, so either it came off their money before they had paid, or nothing showed what was owed until then.

**Decided 2026-12-23:** a pending purchase counts **only once it is paid**, on the day it was paid.

- [x] **Paid now / Pay later** at the top of Add expense (Paid now to begin with). Pay later asks the date the goods came, what was bought, category, amount to pay, and optionally quantity, shop or supplier, bill number and a note. No payment method or bill photo yet: they are asked when it is paid
- [x] A pending purchase is **in no total, category, Excel expense sheet or supervisor's balance** until it is paid
- [x] **Pending payments** card on the main Team expenses page (all teams) and on each team's page: "Nothing to pay" or "2 to pay · ₹12,400". It opens the list, the longest waiting first, with the team (under All teams), category, supplier and "came 3 days ago", the total to pay, and a **Pay later** button to add one
- [x] **Mark as paid** on a pending purchase (supervisors of that team, the Accountant set and director access): date paid (not before the goods came, not in the future), amount paid (filled in, and can be changed if the final bill differs), payment method, bill number and bill photo. It is shown before saving. It then becomes an ordinary expense on the **day it was paid**, paid by **whoever marks it**, as for any expense: a supervisor's comes off their balance, the accountant's or director's is paid by the firm. It leaves the pending list
- [x] The expense shows **Date paid** and **Goods came** (the date and who entered it then), and "goods came 20 Dec" in the list. Notes added while pending go with it
- [x] **No changes** while pending, as for expenses: notes are added, and only director access deletes one entered by mistake
- [x] Excel: a **Pending payments** sheet (when anything is pending) with each one, the days waiting and the total to pay. On the expense sheets, Paid by says "(goods came …)" for one paid later
- [x] Data: `companies/{id}/pendingExpenses`, the same fields as an expense without payer, method or bill. Marking as paid saves the expense **under the same ID**, with `received`, `receivedByPhone`, `receivedByName` and the notes, and deletes the pending one **in the same write**, so it can't be paid twice or stay pending once paid
- [x] Security rules: read and add like expenses (supervisors only their own teams); only notes are added; the paid expense must match the pending one (team, item, category, the day the goods came and who entered them, the notes), paid on or after that day, and the pending one must go in the same write; only director access deletes otherwise. Added to the exceptions in the last rule and to the list deleted with the company. Rules tests (9 new, all 208 pass) and app tests (5 new, all 390 pass, 2026-12-23)
- [x] Check on the emulator (2026-12-25, commit `e5454c9`, local Firebase emulators with the new rules and a made-up company). As supervisor Ravi (₹20,000 with him): Sand, ₹9,000, goods came 22 Dec, from Sharma Traders, saved with Pay later. It showed "1 to pay · ₹9,000" and "came 3 days ago", the expenses stayed ₹0 and his money ₹20,000. A note was added. Mark as paid let only 22–25 Dec be picked; he paid ₹8,800 on 24 Dec in cash, with a bill number and a camera photo. It was then an expense on 24 Dec (not 22 Dec), his money went to ₹11,200, and the expense showed Date paid, Goods came (22 Dec, entered by him), the bill and the note. As the accountant: 50 bags of cement for Noida site, ₹15,000, added from the main page, then paid by UPI, "Paid by the firm"; Noida site's total went to ₹15,000 and no supervisor's balance changed. As the Director: one added from the pending list's Pay later button, then deleted
- [x] Check in the browser version (2026-12-29, local Firebase emulators, a made-up company, as a supervisor): Sand, ₹9,000, saved with Pay later, changed no total and no money; the Excel file's Pending payments sheet had it. Marked as paid at ₹8,800 in cash, it became an expense and came off the supervisor's money (₹20,000 to ₹11,200)
- [x] Rules deployed 2026-12-29 (`firebase deploy --only firestore:rules`). Apps without it aren't affected: they never read or write `pendingExpenses`
- [x] Browser version published 2026-12-29, from commit `c8bbb20` (1.3.0, build 9), with supervisors' hours in Excel (Phase 11). The live site was checked to be that build
- [ ] Release: in the 1.3.0 APK, build 10 (built 2026-12-29, not shared yet)

### Phase 25: Lock a pay period and mark workers paid
Asked for 2026-12-21; **built 2026-12-21; the rules and the reminder are live, the app isn't released yet**. Two things for each pay period (the 1st–15th, and the 16th–end of the month):
- **Mark as paid:** the app works out Balance to pay, but doesn't record that it was paid. It will keep the amount, date and method for each worker
- **Lock the period:** once it is paid, its attendance, rates and advances can't change

**Why the lock matters:** the app keeps one current rate per worker, so raising someone from ₹550 to ₹600 today also changes their past reports, which then no longer match what they were paid. Locking keeps the rate that was used.

**How a pay period goes:** the period ends → attendance is checked and corrected → workers are paid and marked paid → the director locks it.

**Decided 2026-12-21** (no questions left open):
- **Only director access** locks and unlocks: the director who set up the company, and anyone with "Same as director" access. Nobody else can
- They are **reminded on the 1st and the 16th** of every month, in the morning, to lock the pay period that has just ended
- Director access and the Accountant set mark workers paid
- A period can be locked while someone is still unpaid, after a warning with their names. They can still be paid and marked paid afterwards
- Supervisors see who has been paid, for their own teams' workers only, read only, like advances
- The Excel file's team summary gets two more columns: Paid and Left to pay
- Periods from before this phase are locked only if their rates are still the ones paid. Locking saves today's rates, so it can't bring back an older one

**Pay periods page** (Reports → Pay periods)
- [x] A list of periods, newest first, each with its total to pay, paid, left to pay, how many workers are unpaid, and **Open** or **Locked**
- [x] **A period's page:** each worker with earned, advance, balance to pay, paid and left to pay, and a filter for unpaid workers. One line per worker for all their teams together, so nobody is paid twice

**Mark as paid**
- [x] **Record payment** for a worker: amount (filled in with what is left to pay), date paid (today unless changed, never in the future), **cash or UPI**, and an optional note (e.g. the UPI reference)
- [x] **Several workers at once:** tick them, or everyone unpaid, and pick one date and method. Each gets what is left to pay to them, saved as a separate payment. Someone with no daily rate or nothing left to pay can't be ticked
- [x] Only after the period has ended. Money given before that is an advance (Phase 12)
- [x] Each worker shows **Paid**, **Part paid** (₹2,000 of ₹5,000) or **Unpaid**, worked out from their payments. Someone with nothing to pay shows "Nothing to pay"
- [x] Paying more than is left asks first, so nobody is paid twice by mistake
- [x] If attendance, the rate or an advance changes after a payment and before the lock, the difference shows: "₹300 left to pay" or "₹300 paid extra"
- [x] **No changes** once saved, as for advances: shown before saving, add-only notes, and only director access deletes a wrong one
- [x] Reports: with a whole pay period picked, each worker's card also shows Paid and Left to pay. **Balance to pay** still means earned less advances. Supervisors see the same on their own Reports tab, for their teams' workers
- [x] Someone in two teams: their cards show what is left for all their teams together; in Excel a payment is shared between their teams, so the teams add up
- [x] Excel: with a whole pay period picked, **Paid** and **Left to pay** columns in the team summary, after Balance to pay, with totals. A period with no payments gives exactly the same file as before
- [x] The app only records payments; it doesn't send money

**Lock**
- [x] **Lock period,** for director access only, once the period has ended (from the 16th for 1–15, from the 1st for 16–end). Everyone else sees only whether it is locked. First it shows the totals and what needs attention: workers unpaid, part paid or paid extra, with no daily rate, or with a time missing. Unpaid workers don't stop the lock
- [x] **Locking a period from before this phase** also asks: "This saves today's rates. Are they the ones that were paid?" Such a period can simply be left open
- [x] **What a lock stops,** for everyone including the director: marking or correcting workers' attendance on those days, and adding or deleting an advance dated in them. The screens show "Locked by Meena on 18 Dec" in place of the buttons
- [x] **What it keeps:** each worker's rate, Dihadi, earned, advance and balance at that moment. Reports, history and Excel use the saved rate for those days, whatever the rate is now
- [x] **What stays possible:** recording a payment to someone still unpaid, adding notes, and changing a daily rate, which then counts only for periods that aren't locked
- [x] A supervisor's own attendance (Phase 11) isn't locked, as it has no pay
- [x] **Unlock,** for director access only, with a reason. The saved rates **stay in use** while it is unlocked, so correcting one day doesn't bring in today's rate for the whole period. A rate for that period can be changed on its page. Locking again saves the new figures
- [x] **History** on the period's page: every lock and unlock, with who, when and the reason. Never changed or deleted
- [x] **Changing a daily rate** while a period that has ended isn't locked warns first: "1–15 December isn't locked. Its pay will change too." A raise from the 16th is entered after 1–15 is locked

**Reminder to lock**
- [x] **Phone notification at 10 AM on the 1st and the 16th,** every month, to everyone with director access, even when the app is closed. Tapping it opens that period's page
  - **1st:** "16–31 December isn't locked. Check it, pay the workers, then lock it"
  - **16th:** "1–15 December isn't locked. Check it, pay the workers, then lock it"
- [x] An older period still open is named in the same reminder. If everything is already locked, none is sent
- [x] **On the Dashboard,** for director access only: "1–15 December isn't locked", from the day after the period ends until it is locked. This also covers a missed notification, and the browser version, which gets none
- [x] Reminders start with 16–31 December 2026 (`firstTrackedPeriod` in `pay_period.dart` and `FIRST_PERIOD` in `functions/periods.js`), so old periods don't cause any. **If the release is after 31 December, move both on.** A firm is never reminded about periods from before it was set up
- [x] Sent by a new scheduled Cloud Function (`remindToLock`), on India time, to the phones that people with director access are logged in on (like the alerts in Phase 10)

**Not dated rates:** a raise in the middle of a pay period counts for the whole of it. If the firm needs raises from any date ("₹600 from 10 Dec"), dated rates can be added later; locked periods wouldn't change.

**Reports across several periods**
- [x] For a month or any dates, each day is paid at its own period's rate: saved for a locked period, current for an open one. So a worker can have two rates in one report
- [x] Excel: a worker with two rates gets each day's amount at the right one, and the rate cell still works for changing it. Someone with one rate gets the same block as now

**Who can do what**

| | See | Record payments, add notes | Delete a payment | Lock and unlock |
|---|---|---|---|---|
| Supervisor | Own teams' workers | No | No | No |
| Accountant set | All | Yes | No | No |
| Director access | All | Yes | Yes | Yes |

Custom access gets one new right, **Wage payments: Record, and add notes to them**. A designation already saved with the Accountant set doesn't get it by itself: the director ticks it in Settings → Personnel (**to do after the release**, for the firm's Accountant). Someone with it but without Reports gets a Pay periods tab.

**Data and security rules**
- [x] `companies/{id}/payPeriods`, keyed `{yyyy-MM}-1` (1st–15th) or `{yyyy-MM}-2` (16th–end): locked or not, each worker's saved figures, and the add-only history of locks and unlocks. A period that was never locked has no record
- [x] `companies/{id}/wagePayments`: period, Emp ID and name, amount, date paid, method, note, who entered it, the server time and add-only `notes`. Paid and left to pay are worked out from these, never stored
- [x] Rules: the period is worked out from the entry's date, and a write to `attendance`, or adding or deleting in `advances`, is refused while that period is locked. Checked on the server, so an older app can't get past it
- [x] Rules: only director access (`isDirectorOf`) locks and unlocks, only after the period has ended, stamped with who and the server time. Nobody can delete a period's record, except when the whole company is deleted, which a lock doesn't stop
- [x] Locking first closes the period, then reads the attendance again and saves the figures, so a sheet saved at the same moment isn't missed. If the phone loses its connection in between, the page asks to finish the lock
- [x] Add the new right to `knownPerms()`, both collections to the exceptions in the last rule of `firestore.rules` (or the director skips the checks), and both to the list deleted with the company

**Testing and release**
- [x] App tests (`test/pay_periods_test.dart`, 35 new, all 378 pass, 2026-12-21): a rate raised after a lock leaves that period's reports and Excel unchanged; unlock, correct a day, lock again; part, extra and several payments at once; a report across a locked and an open period; February and months of 30 and 31 days
- [x] Rules tests (`firestore_tests/periods.test.js`, all 198 pass, 2026-12-21): nobody, the director included, changes attendance or advances in a locked period; only director access (including "Same as director") locks, unlocks or deletes a payment; the right is needed to record one
- [x] Reminder tests (`functions/periods.test.js`; the notification itself hasn't been sent to a phone yet): the right dates and period (the 1st of January names 16–31 December), only director access gets it, none when everything is locked
- [x] The app's own database code was run in Chrome against the real rules on the Firebase emulators, 2026-12-21, as the director, the accountant and a supervisor: lock, refused changes, 120 payments at once, unlock, a corrected rate, lock again, delete the company. The new pages were looked at in Chrome at phone width
- [x] Found on the way and fixed: in the browser version, messages such as "Emp ID 14 is already used" or that another supervisor saved the day first never showed, as Firestore wraps them there (`transact` in `firestore_helpers.dart`)
- [x] Check on the emulator (2026-12-22, current code, local Firebase emulators with a made-up company): as the director, "Same as director", the accountant and supervisors of one and two teams. Part, extra and several payments, a note, a deleted payment; lock, unlock with a reason, a corrected day, a rate changed for that period only, lock again. After a raise from ₹600 to ₹650, the locked period stayed at ₹600 and the month's report used each rate for its own days. Locked attendance was read only for the director and a supervisor. The accountant recorded payments only once the new right was ticked. The Excel file had the saved rates, Paid and Left to pay. Not seen there, as they start once 16–31 December is over: the Dashboard reminder, the notification and the warning when changing a rate
- [x] Found in that check and fixed 2026-12-22: the description of Custom access in Personnel didn't mention wage payments (not in the browser version yet)
- [x] Check in the browser version (2026-12-22, test build of commit `e95acc0` in Chrome at phone width, local Firebase emulators, the four roles logged in at the same time): the same checks as on the emulator. Two people paying the same worker: the second save was refused. A sheet with unsaved changes when the period was locked: it turned read only and saving was refused. No advance could be dated in a locked period. The Excel file was the same as Android's, cell for cell. With the page's clock moved to 2 January: the Dashboard reminder showed for director access only and opened the period, changing a rate warned first, and the server refused a lock before the period was really over. Not checked: Safari on an iPhone, and the notification on a real phone
- [x] Published 2026-12-21, from commit `0ddbd47`: the rules and index settings (`--only firestore`), then the Cloud Function (`--only functions:remindToLock`)
- [x] Browser version published 2026-12-21, still numbered 1.2.0, together with Who paid no longer being asked (Phase 24). All 378 app tests pass on that code
- [x] Version **1.3.0** (build 8), 2026-12-22: release APK built with Phases 22–25 and everything in the browser version, plus the description of Custom access. Signed with the app's key (installed over 1.2.0 on the emulator). Checked there against the live project as Test Firm's supervisor, looking only: login, Today, Reports with Paid and Left to pay, and Team expenses opened. All rules, indexes and Cloud Functions were already deployed
- [x] Version 1.3.0 built again as **build 9**, 2026-12-29, from commit `c8bbb20`, as build 8 was never shared: it adds the machinery additions (Phase 13), pending payments (Phase 24) and supervisors' hours in Excel (Phase 11). Signed with the app's key; installed over 1.2.0 on the emulator, and it opened to the login screen
- [x] Version 1.3.0 built again as **build 10**, 2026-12-29, from commit `faec360`, before build 9 was shared: it adds DD/MM/YYYY in the calendars (Phase 9). Signed with the app's key; installed over build 9 on the emulator, and it opened to the login screen
- [ ] Share 1.3.0 (build 10) and install it, **before 1 January 2027, 10 AM**: the first reminder goes out then, also to phones still on 1.2.0, which have no Pay periods page. Install it on **every phone** before the first lock: 1.2.0 can't save to a locked period, but it doesn't explain why and still shows pay at today's rate
- [ ] After the release: the director ticks **Wage payments** for the firm's Accountant in Settings → Personnel (it isn't added by itself)
- [ ] On 1 January 2027, 10 AM: check on a real phone with director access that the reminder to lock 16–31 December arrives, and that tapping it opens that period
- [x] Browser version published again as 1.3.0, 2026-12-22, from commit `b950b34`, with the description of Custom access fixed that day

### Milestones
```
Phase 0 → 1 → 2 → 3 → 4 → 5   ← usable app (paper register replaced)
                         → 6 → 7   ← director dashboard + payroll ready
                              → 8   ← live in the firm
                                   → 9   ← director's changes after the demo
                                        → 10 → 11 → 12   ← expanded scope (built and checked)
                                        → 13   ← machinery register (built; team-wise view, purchase delete and search added 2026-12-22/23, live in the browser version)
                                        → 14   ← browser version for iPhone users (live)
                                        → 15   ← supervisor visits to several teams (built)
                                        → 16   ← borrowing a worker for some hours (built)
                                        → 17   ← workers with no team, and search (built)
                                        → 18   ← machinery issued to a supervisor (built)
                                        → 19   ← machinery totals across purchases (built)
                                        → 20   ← one supervisor's day is locked to others (built)
                                        → 21   ← machinery chat (built)
                                        → 22   ← reports for one team (built)
                                        → 23   ← one worker's Excel file (built)
                                        → 24   ← team expenses and rentals (live in the browser version; APK 1.3.0 built; pending payments added 2026-12-23)
                                        → 25   ← lock a pay period and mark workers paid (live in the browser version; APK 1.3.0 built)
```

---

## Distribution (APK)

- The app is shared as an **APK file** (the Android installer file) instead of through the Play Store, which is free and needs no review.
- Supervisors open the file, allow "Install unknown apps" once for that source (e.g. Drive), then install.
- Updates: share a new APK and install it over the old one. Data is kept because it's stored online.
- Share it only through one trusted channel, and tell supervisors not to install copies forwarded by others.
- APKs work on **Android only**. iPhone users use the browser version at https://daily-attendance-b1b1e.web.app (Safari → Share → Add to Home Screen; Phase 14).
- The app can move to the Play Store later ($25 one-time fee) without code changes.

## Future ideas (not in the first version)

- Reminder notification for supervisors to mark attendance
- Leave requests and approvals
- Holiday calendar
