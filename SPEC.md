# Interval Runner — App Specification

Status: **complete for version 1** · Platform: iPhone (Flutter), personal use + friends
· Language: **English** (menus and voice)

## 1. Goal

An iPhone running app that guides structured interval workouts, where each
step ends after a **distance** (e.g. 400 m) or a **time** (e.g. 2 min), and
uploads the finished run to Strava with one lap per step.

## 2. Workouts

### 2.1 Structure (decided: blocks + sets)
A workout is an ordered list of items. An item is either:

- **Step**: one segment of running.
- **Repeat block**: a list of items run N times. Blocks can be nested.

Example: `Warm-up 10 min → 3 × ( 4 × [400 m fast, 200 m jog] , 3 min rest ) → Cool-down 10 min`

### 2.2 Step fields
| Field | Values |
|---|---|
| Type | Warm-up, Easy, Fast, Jog (recovery), Rest, Cool-down (decides color + voice label) |
| Ends after | Distance (m / km) · Time (min:sec) · Manual (tap "next") |
| Target pace | Optional range, e.g. 4:00–4:10 /km |
| Name | Optional, otherwise generated from type |

### 2.3 Managing workouts
- Create, edit, duplicate, delete, reorder steps.
- Total distance / estimated duration shown while editing.
- Start from a **template** (see 2.4) and adjust it.

### 2.4 Built-in templates (from the "Training" Google Calendar plan)
Pace targets written as "~X" in the plan become a ±5 s range.

| # | Template | Steps |
|---|---|---|
| 1 | **Easy run + strides** | Easy 5 km @ 6:30–7:00 → 4 × ( 80 m strides, fast but no sprint · walk back, manual "next" ) |
| 2 | **Easy run** | Easy 7 km @ 6:30–7:00 (distance editable: 4, 6, 8, 9, 10 km in the plan) |
| 3 | **6 × 400 m** | Warm-up 15 min easy → 6 × ( 400 m @ 4:55–5:05 · 200 m jog ) → Cool-down 10 min |
| 4 | **4 × 1 km** | Warm-up 15 min → 4 × ( 1 km @ 5:15–5:25 · 2 min jog ) → Cool-down 10 min |
| 5 | **5 × 1 km** | Warm-up 15 min → 5 × ( 1 km @ 5:10–5:20 · 2 min jog ) → Cool-down 10 min |
| 6 | **3 km race-pace tempo** | Warm-up 15 min → 3 km @ 5:35–5:45 → Cool-down 10 min |
| 7 | **3 × 1.5 km race pace** | Warm-up 15 min → 3 × ( 1.5 km @ 5:35–5:45 · 2 min jog ) → Cool-down 10 min |
| 8 | **Race: Silvesterlauf 6.8 km** | Warm-up 12 min easy → 4 × ( 80 m strides · walk back ) → Race 6.8 km @ 5:40 (goal 38:30) |

Strength workouts in the calendar are not runs and are not included.

### 2.5 Today's run from the calendar (decided)
- The home screen shows **today's planned run** from the "Training" calendar,
  with a big **Start** button.
- Calendar access goes through the **iPhone's own Calendar** (Apple EventKit):
  the Google account is already synced to the iPhone, so no Google login or
  Google Cloud setup is needed. Settings: choose which calendar is the training calendar.
- Only events starting with 🏃 or 🏁 count as runs (💪 strength is ignored).
- Turning an event into a workout:
  1. If the description contains a **workout line** (format below), use it exactly.
  2. Otherwise try to read the plain text (e.g. "6× 400 m … 200 m traben").
  3. If that fails, show the event text and let you pick a template.
     A line that looks like a step (a number with m/km/min, or "6×") but
     can't be read also counts as failed: no workout is better than a wrong one.
- Workout line format (one line in the event description):
  `Workout: 15min easy; 6x(400m @5:00, 200m jog); 10min easy`
  Steps are separated by `;`, repeats are written `Nx( … )`, and the pace after `@` is per km.
  This line can be added to the existing calendar events, so the app reads the plan exactly.

### 2.6 Sharing
- A workout's menu → **Share** sends a text message (any messenger) with
  the workout's name and its `Workout:` line (format in 2.5). It is copied
  to the clipboard as well.
- The friend copies the message and taps **New workout → Paste workout**.
  The same line also works in a calendar event.
- No link / QR code (that would need a server or a registered link).

## 3. During the run

### 3.1 Screen
- Current step: type, remaining distance or time (large), current pace vs. target.
- Next step preview, overall progress (e.g. "Rep 3/8").
- Heart rate (if available), total time and distance.
- Buttons: pause/resume, skip step, end workout.
- **Auto-pause** (setting, off by default): stops timer and distance when you stand still.
- **Treadmill mode**: no GPS distance; distance steps end when you tap **Next**.

### 3.2 Cues (decided)
- **Voice announcements** at each step change ("Fast, 400 meters, target 4:05").
  Music volume is lowered while speaking.
- **Countdown beeps** 3-2-1 before each step change.
- **Pace warnings** when outside the target range (voice, rate-limited).
- Works with the **screen locked** (GPS + audio in background).

### 3.3 Heart rate (decided: from AirPods)
AirPods Pro 3 measure heart rate and Apple lets third-party apps read it
during a workout through **Apple Health (HealthKit)**. That means the app
starts an Apple Health workout session while running.
- ⚠ Needs testing early: whether the free-Apple-ID install (Sideloadly)
  keeps the Health permission, and whether the live heart rate actually
  arrives during the run (Apple's docs don't fully cover this). Without that,
  heart rate is a nice-to-have and the rest of the app does not depend on it.
- No heart rate variability (HRV) from AirPods; Apple only provides heart rate.
- Built (milestone 5): needs **iOS 26** (Apple Health workout sessions on
  iPhone). Run options: *Heart rate* switch (on by default). Shown on the run
  screen (♥ bpm), in the summary (average per step and overall), in the
  Strava file (heart rate graph) and in the description (♥ per rep).
  The Apple Health workout is discarded at the end; runs go to Strava only.

## 4. After the run

### 4.1 Summary
- Shown once right after the run: per-step table (distance, time, average pace,
  avg heart rate, hit target? ✓/✗) and route map.
- **No in-app history** (decided): Strava is the history. A run is kept on the
  phone only until it is uploaded successfully (so no run is lost when offline).

### 4.2 Getting runs onto Strava (decided, revised)
Since June 2026 Strava only lets subscribers create API apps, so:
- **Default: Export (free).** The summary offers "Export file" (iPhone share
  menu, TCX with **one lap per step**, description copied) and a link to
  strava.com/upload. The run stays on the phone until you tap "Uploaded".
  The home screen lists runs not on Strava yet.
- **Optional: Automatic** (Settings, needs a Strava subscription and an own
  API app): uploads by itself, retries when offline, keychain storage.
- Either way the run is saved the moment the workout ends (also with the
  phone locked). Simulated runs and runs under 1 minute are not saved.
- Apple Health is not a way to Strava: Strava only imports Apple's own
  Workout app.
- See docs/strava-setup.md.

## 5. Not in scope (for now)
- Apple Watch app (not possible with Flutter alone).
- Android (project supports it, but not a focus).
- Accounts, server, social features.

## 6. Look & feel
- Light/dark **follows the iPhone setting** (decided).
- Big, high-contrast numbers on the run screen, readable while running.
- Step colors: warm-up/cool-down grey, fast orange, slow/jog green, rest blue.

## 7. Build order (milestones)
Each milestone ends with a build you install and try.
1. **Workout model + editor + templates.** Create and edit workouts, with the 8 templates.
2. **Run engine.** GPS distance, timer, step changes, voice + 3-2-1 beeps,
   screen locked, auto-pause, treadmill mode. *First real test run.*
3. **Summary + Strava upload.** Laps per step, auto upload, retry when offline.
4. **Calendar.** Today's run on the home screen, workout line + text parsing.
5. **Heart rate from AirPods.** Apple Health workout session (may fail with a
   free Apple ID; see 3.3).

## 8. Testing (without installing every step)
Claude tests on Windows; you only install on the iPhone at the marked checkpoints.

| What | How Claude tests it |
|---|---|
| Workout model, editor logic, templates, calendar text parsing | Automated tests (`flutter test`), also run in the cloud on every push |
| Run engine (step changes, distance, pace, auto-pause) | Automated tests that replay **recorded/simulated GPS tracks** at high speed |
| Screens and taps (editor, run screen, summary) | Web version of the app in the browser pane, clicked through and screenshotted at iPhone size |
| Running a whole workout on screen | **Simulator mode** in the app: a fake runner at a chosen pace, at 10× speed |
| Strava upload | Generated upload file checked by tests; one real test upload to your account |

Needs the real iPhone (cannot be tested on Windows): GPS outdoors, screen
locked, voice over music, calendar via EventKit, AirPods heart rate.
**iPhone checkpoints:** after milestone 2 (first test run), after 4 (calendar),
after 5 (heart rate). That is about 3 installs for the whole app.

## 9. Delivery
- Code on GitHub (private): `schneiderLukas/interval-runner`
- Every push to `main` builds an unsigned `.ipa` in GitHub Actions.
- Install with Sideloadly using your Apple ID (re-sign every 7 days),
  or later TestFlight with a paid Apple Developer account.
