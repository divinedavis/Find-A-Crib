# Find A Crib — iOS

SwiftUI app (iOS 17+) over the same public dataset findacrib.com serves. The
UI follows StreetEasy's mobile app screen-for-screen: hero collage + search
form, results cards, map with price bubbles, building detail, My Activity,
Profile, floating pill tab bar.

## Layout
- `project.yml` — XcodeGen spec. Run `scripts/generate.sh` after adding files.
- `FindACrib/Design` — StreetEasy palette (`SE.*`), Source Sans 3 type, shared components.
- `FindACrib/Data` — `DataStore` (bundled seed + ETag refresh from findacrib.com), `Gunzip`, `SearchEngine`.
- `FindACrib/Services` — `Activity` (saves/searches/recents on disk), `ImageService` (Look Around snapshots, cached).
- `FindACrib/Features` — Search, Results (list + map + filters), Detail, Activity, Profile.
- `FindACrib/Resources/Data` — seed copies of `buildings.slim.json.gz`, `s8.json`, `fmr.json`, `hcr.json`, `featured.json` (no listing data — removed 2026-10-06). Refresh with `scripts/refresh_data.sh` before a ship.

## Build it from a fresh clone
You need a Mac with Xcode 27.1 or newer and XcodeGen (`brew install xcodegen`). No Apple
developer account is needed for the Simulator.

```sh
cd ios
cp Secrets.xcconfig.example Secrets.xcconfig   # then paste the publishable key:
curl -s https://findacrib.com/config.js | grep SUPABASE_ANON_KEY
curl -fsS https://findacrib.com/buildings.slim.json.gz -o FindACrib/Resources/Data/buildings.slim.json.gz   # gitignored seed
scripts/generate.sh
open FindACrib.xcodeproj     # pick an iPhone simulator, Run
```

The Supabase key is the public "publishable" one the website already serves.
Signing, TestFlight and App Store releases stay with the maintainer; never run
`scripts/ship.sh` or `scripts/daily_ship.sh`. For a UI pull request, attach
Simulator screenshots before and after.

## Data
No API key anywhere in the app. It reads the four JSON files nginx already
serves to the web app, conditionally (`If-None-Match`), and caches them in
Application Support. Photos are Apple Look Around snapshots (no Google key).

## Loop
```
scripts/generate.sh
scripts/smoke_test.sh        # build + cold simctl launch (ENABLE_DEBUG_DYLIB=NO)
scripts/run_tests.sh         # unit + UI tests
```
Launch arguments for screenshots / tests: `--route results|map|detail[:bbl]`, `--tab activity|profile`.

## Launch animation
`Design/LaunchPresentation.swift` adds a one-shot teal circle expansion and
logo-to-home fade (about one second). It reuses `BrandMark`, mounts the real
screen once underneath, and never waits for network requests. Only scale and
opacity animate; navigation and the inline Look Around panorama are unchanged.
Reduce Motion uses a short fade instead. Backgrounding cancels the intro without
replaying it on return, and animation completions cannot restart a finished intro.

Regression checks: `scripts/run_tests.sh FindACribTests/LaunchSequenceTests` and
`scripts/run_tests.sh FindACribUITests/LaunchAnimationTests`. Debug builds accept
`--reduce-launch-motion` to exercise the reduced-motion path. Verify cold launch
and interrupted launch on a physical iPhone too; simulator tests do not establish
device frame pacing.

## Sign-in
Profile and the results-list Alerts sign-in sheet share Apple and Google
buttons backed by the existing `AuthService` flows. The Alerts sheet also
keeps email/password, account creation, and password reset on the same screen;
it does not open the keyboard until the user selects an email field.
After successful authentication, alert preferences open only after sign-in
has dismissed. Cancelling returns to results without opening preferences.

TestFlight builds go out once a day, bundled (owner, 2026-10-21): merge finished iOS work to main and `scripts/daily_ship.sh` (launchd com.findacrib.daily-ship, 03:05, from the dedicated worktree ~/projects/dhcr-map-daily; install with `scripts/install_daily_ship.sh`) ships what main gained since the last `iOS: build N` commit. Run `scripts/ship.sh` (tests, simulator smoke launch, archive, TestFlight) by hand only for an urgent fix or an App Store submission the owner asks for.
