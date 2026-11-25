# iPhone test (everything at once)

What only a real iPhone can show: GPS outdoors, the locked screen, voice
over music, your calendar, and the AirPods heart rate. About 20 minutes.

## Before you go (at home)
1. Install the newest build with Sideloadly (same as before).
2. **Calendar:** ⚙ Settings → *Training calendar* → **Choose calendar**.
   Allow **Full Access** when the iPhone asks, then pick **Training**.
   - Calendar not in the list? On the iPhone: Settings → Apps → Calendar →
     Calendar Accounts → add your Google account, and turn on Calendars.
   - Check: the home screen shows today's run (or "No run planned today"
     and the next one). On a 🏃 day, the steps match the calendar text.
   - If it says "Couldn't read the steps of this plan", send Claude the
     event text: it shows the text and lets you pick a workout instead.
3. For a short test, use **6 × 400 m** from the templates with the repeat
   set to **2×** and warm-up / cool-down at **2:00**.
4. Music in Spotify / Apple Music, **AirPods Pro 3** in.

## During the run, check these
| # | Check | Expected |
|---|---|---|
| 1 | Start → *Start run* (Heart rate on) | First time: Apple Health asks; allow **Heart Rate** and **Workouts**. Then location: **While Using**, **Precise** on |
| 2 | Music when the run starts | keeps playing |
| 3 | "Starting 6 × 400 m. Warm-up, 2 minutes…" | music gets quieter while speaking, then comes back |
| 4 | **♥ bpm** on the run screen | shows a number within ~30 s (`––` until the first value) |
| 5 | **Lock the screen** and keep running | announcements continue |
| 6 | 3-2-1 beeps before each change | three short beeps, then a higher beep + announcement |
| 7 | 400 m | ends close to a known 400 m (track or a measured stretch) |
| 8 | Too slow / too fast in a 400 m | "Speed up" / "Slow down" after ~30 s |
| 9 | Pause / Resume | time stops while paused |
| 10 | End of workout | "Workout complete…", summary with **Avg ♥** and ♥ per step |
| 11 | Export to Strava (longer than 1 min) | the Strava activity has a heart rate graph |

## If the heart rate stays at `––`
- It needs **iOS 26** and **AirPods Pro 3** (or an Apple Watch) worn.
- iPhone Settings → Health → Data Access & Devices → **Interval Runner**:
  Heart Rate (read) and Workouts (write) on.
- If Interval Runner is missing there, the free Apple ID install probably
  dropped the Health permission. Tell Claude; the rest of the app works
  without it.

## Tell Claude afterwards
- Which checks failed, and what happened instead.
- A screenshot of the summary screen.
- Anything that felt annoying (too much talking, beeps too quiet, …).
