# Connecting Strava (once, ~5 minutes)

The app uploads every finished run to Strava with **one lap per step**.
For that it needs your own free Strava "API app".

## 1. Create the Strava API app (on any computer or the iPhone)
1. Go to <https://www.strava.com/settings/api> and log in.
2. Fill in:
   | Field | Value |
   |---|---|
   | Application Name | `Interval Runner` (anything) |
   | Category | Training |
   | Website | `https://github.com` (anything) |
   | **Authorization Callback Domain** | **`localhost`** |
3. Accept the terms and create the app. You don't need to upload an icon.
4. You now see **Client ID** (a number) and **Client Secret** (tap "show").

## 2. Connect in the app
1. Open Interval Runner → ⚙ (top right) → **Strava**.
2. Enter **Client ID** and **Client Secret**.
3. Tap **Connect with Strava** → log in → tap **Authorize**.
   Keep "Upload your activities" ticked, otherwise uploads can't work.
4. Settings now shows **Connected as …**.

The ID, secret and login are stored only in the iPhone keychain.

## How uploads work
- When a workout ends, the run is saved on the phone immediately, even with
  the screen locked, and uploaded right away.
- No internet? It stays on the phone and is retried automatically (every few
  minutes and whenever you open the app). The home screen shows
  "1 run waiting for Strava upload".
- Once Strava has it, it is deleted from the phone (Strava is your history).
- Simulated test runs and runs shorter than 1 minute are **not** uploaded.

## Friends
A new Strava API app allows only very few connected athletes (often just
you). Each friend creates their own API app the same way (step 1) and enters
their own Client ID / Secret.

## If something goes wrong
- *"Strava rejected the login"*: the Client ID or Secret is wrong
  (copy them again), or the callback domain isn't `localhost`.
- *"Strava login expired"*: you removed the app's access on strava.com.
  Tap Connect again.
