# Getting runs onto Strava

Every finished run is saved on the phone the moment the workout ends (even
with the screen locked). There are two ways to get it onto Strava. Both keep
**one lap per step**.

## A. Export (free, default)

Strava only allows automatic uploads from other apps with a paid Strava
subscription (since June 2026), so by default you upload the file yourself.
That takes about 30 seconds.

1. After the run, the summary shows **Put this run on Strava**.
2. Tap **Export file** → **Save to Files** (or AirDrop it to your computer).
   The description with your rep times is copied at the same time.
3. Tap **Open strava.com/upload**.
   - On the iPhone in Safari: tap **aA** → **Request Desktop Website**, then
     choose the file from Files.
   - On a computer: open <https://www.strava.com/upload/select> and pick
     the file.
4. On Strava, paste the description and save.
5. Back in the app, tap **Uploaded**. The run is then removed from the phone
   (Strava is your history).

Runs you haven't uploaded yet stay on the phone. The home screen shows
"1 run to put on Strava", and **Details** lists them with Export / Uploaded /
Delete.

## B. Automatic (needs a Strava subscription)

Settings ⚙ → Strava → **Automatic**, then:

1. Go to <https://www.strava.com/settings/api> and create an app:
   | Field | Value |
   |---|---|
   | Application Name | `Interval Runner` (anything) |
   | Category | Training |
   | Website | `https://github.com` (anything) |
   | **Authorization Callback Domain** | **`localhost`** |
2. Copy the **Client ID** and **Client Secret** into the app.
3. Tap **Connect with Strava** → **Authorize**. Keep "Upload your
   activities" ticked.

From then on every run uploads by itself, and is retried automatically when
you're offline. The ID, secret and login are stored only in the iPhone
keychain.

## Not uploaded
- Simulated test runs.
- Runs shorter than 1 minute.
