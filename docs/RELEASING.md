# Releasing to TestFlight

Builds are uploaded from Xcode on the Mac. The `testflight` workflow is kept for later
but not used: its environment exists but has no secrets (steps 2 and 4 below were never
done), so it cannot upload. It would archive with automatic, cloud-managed signing through the App
Store Connect API, so no certificates or provisioning profiles would be stored in the
repository or in secrets.

## Version and build number

Both come from `project.yml`; the workflow does not override them.

- `MARKETING_VERSION` is the version shown to testers. Raise it for a new release.
- `CURRENT_PROJECT_VERSION` is the build number. App Store Connect rejects an upload
  whose build number is not higher than every earlier upload of the same version, from
  Xcode or from the workflow. Raise it in `project.yml` and commit before every upload.

To upload from Xcode, run `xcodegen generate` after raising the numbers, then
*Product > Archive* and *Distribute App > App Store Connect*.

## One-time setup

1. **App record.** In [App Store Connect](https://appstoreconnect.apple.com), create
   a new iOS app named **LocSim: Location Simulator** with the bundle ID
   `com.rockykln.locsim`. The home screen keeps the short name *LocSim*. Privacy
   policy, support and beta pages: https://locsim.rockykln.com (source in `site/`). Register the bundle IDs
   under *Certificates, Identifiers & Profiles* first if they are not listed:

   | Bundle ID | Capabilities |
   | --- | --- |
   | `com.rockykln.locsim` | *Network Extensions*, *App Groups* (`group.com.rockykln.locsim`), *iCloud* (key-value storage only, no container) |
   | `com.rockykln.locsim.tunnel` | *Network Extensions* |
   | `com.rockykln.locsim.widgets` | *App Groups* (`group.com.rockykln.locsim`) |

   The widgets extension holds the Live Activity, the widgets and the Control Center
   controls. The app writes what the widgets show into the App Group, so both need it.
2. **API key.** Under *Users and Access > Integrations > App Store Connect API*,
   create a team key with the *Admin* role (required for cloud-managed signing).
   Download the `.p8` file; it can only be downloaded once.
3. **Environment.** Under *Settings > Environments*, create `testflight`. Add yourself
   as required reviewer and limit deployment branches and tags to `v*`. Store the
   secrets below in this environment, not as repository secrets, so a run only gets
   them after approval.
4. **Secrets** (in the `testflight` environment):

   | Secret | Value |
   | --- | --- |
   | `ASC_KEY_ID` | Key ID shown next to the key |
   | `ASC_ISSUER_ID` | Issuer ID shown above the key list |
   | `ASC_KEY_P8` | Full contents of the `.p8` file |
   | `TEAM_ID` | 10-character team ID of the paid developer account |

5. **Testers.** Under *TestFlight > Internal Testing*, create a group and add
   team members.
6. **Repository settings** (set on 4 November 2026): workflow runs from all outside
   contributors need approval (*Settings > Actions > General*), actions must be pinned
   to a full SHA, the `testflight` environment needs approval and allows only `v*` tags,
   and rulesets protect `main` and all `v*` tags: they cannot be deleted or force-pushed,
   so a tag cannot be moved to another commit. Admins can bypass the rulesets. Secret scanning with push protection and Dependabot alerts are on.

## Branches

Work happens on feature and fix branches. They are merged into `preview`, never rebased
onto it and never force-pushed; the Mac builds from `preview` (`git pull && xcodegen
generate`). `main` is the published state: a push to `main` puts the website live, so
`preview` is merged into `main` only when a build is released.

## Uploading a build

1. Raise `CURRENT_PROJECT_VERSION` in `project.yml` (and `MARKETING_VERSION` for a new
   release) on `preview` and commit.
2. Push `preview` and wait until the `build` workflow is green for that commit.
3. On the Mac: `git pull && xcodegen generate`, then *Product > Archive* and *Distribute
   App > App Store Connect*. The Mac links its local `Frameworks/IDevice.xcframework`: after
   the idevice pin in `.github/actions/prepare-ios/action.yml` was raised, replace that copy
   first, or the build ships the old library while CI is green.
4. Tag the commit with `v`, `MARKETING_VERSION`, a dash and `CURRENT_PROJECT_VERSION`,
   e.g. for version 1.0 build 5: `git tag -a v1.0-5 -m "Build 5" && git push origin v1.0-5`.
   Every build gets its tag, so patches can branch off the shipped state. Pushing a tag
   starts nothing (on commits before build 5 the old workflow still reacts to a tag; do
   not approve such a run).
5. When the build is released to all testers (not for a build that only goes to Early
   Access): merge the build's tag into `main`, e.g. `git merge v1.0-5` (website live), then
   point the setup guide at that commit (see *Setup guide* below).

Processing in App Store Connect takes a few minutes after the upload. The build
then appears for the internal group.

## What to Test

The notes for each build live in `docs/testflight/what-to-test.<lang>.txt` (en, de, fr, es,
it, pt-BR, nl; max. 4000 characters). Update them with the release and paste them into *TestFlight >
Build > Test Details* after processing. Add the build to `CHANGELOG.md` once testers
have it, in plain words without technical detail.

The app shows its own What's New page (`LocSim/Views/WhatsNewView.swift`) once after an
update, and from Settings. For a build that everyone should notice, update its rows and
raise `WhatsNew.version`: everyone sees the page once more. Builds run from Xcode (Debug)
show it on every launch.

## External testers

Requests for Early Access arrive at locsim@rockykln.com
(the website's beta dialog, locsim.rockykln.com/#beta, prepares the email). Inviting people outside the team requires external testing:

1. In App Store Connect, create an external group and fill in the beta app
   information (description, feedback email, privacy policy URL).
2. Submit the build for Beta App Review. Once approved, add testers by email.

## Survey

Build 14 brings a survey (`LocSim/Session/Survey.swift`, `LocSim/Views/SurveyInviteView.swift`,
`LocSim/Views/SurveyView.swift`). Its invitation shows once per installation, about two seconds
after What's New (or in a later session, once a location was set), and the survey stays at the
top of Settings until it is sent or ends on 31 January 2027. The answers go to the website's Worker (`site/src/survey.mjs`, path `/api/survey`), which
keeps them in the D1 database `locsim-survey`: without IP address, with the app version, model
identifier, iOS version, language and a hash of a random ID that allows one set of answers per
installation. An hourly cron in the same Worker deletes answers before they are 90 days old.

Builds run from Xcode invite on every launch and can send again. Their answers are marked as
test answers, do not set the iPhone's DeviceCheck bit and are left out of the report; delete
them with `npx wrangler@4 d1 execute locsim-survey --remote --command "DELETE FROM answers WHERE test = 1"`.

Once, before the build with the survey goes out (from the `site/` folder):

```
npx wrangler@4 d1 create locsim-survey --jurisdiction=eu --update-config=false   # database_id into wrangler.jsonc
npx wrangler@4 d1 execute locsim-survey --remote --file schema.sql
```

The Worker takes answers only with Apple's DeviceCheck: it confirms a real iPhone with an app of
the team and keeps one bit per iPhone ("sent"), so each iPhone sends once. Without the secrets
below it answers 503. In the developer account, under *Certificates, Identifiers & Profiles >
Keys*, create a key with *DeviceCheck* and download the `.p8` file (only once possible). Then,
from `site/`:

```
npx wrangler@4 secret put DEVICECHECK_KEY < AuthKey_XXXXXXXXXX.p8
npx wrangler@4 secret put DEVICECHECK_KEY_ID      # the 10 characters of the key ID
npx wrangler@4 secret put APPLE_TEAM_ID           # the team ID
```

These stay out of the repository. Answers from builds run from Xcode are checked against
Apple's development environment, all others against production. At most 2000 answers a day
are taken.

Then merge the site branch into `main`; Workers Builds deploys the Worker with the site.

To evaluate, outside the repository, and delete the copy afterwards:

```
out=$(mktemp -d)
npx wrangler@4 d1 execute locsim-survey --remote --json \
  --command "SELECT received, app, device, ios, language, test, answers FROM answers" > "$out/answers.json"
python3 tools/survey-report.py "$out/answers.json"   # --test for the test answers alone
rm -r "$out"
```

**Before the first App Store release** all answers are deleted (the privacy policy promises it):
`npx wrangler@4 d1 execute locsim-survey --remote --command "DELETE FROM answers"`, then
delete any local copies of the answers, remove the survey from the app, the `/api/survey` part, the cron and the D1 binding from the
Worker, the database itself (`npx wrangler@4 d1 delete locsim-survey`) and the survey section
of the privacy policy.

## Notes

- `ITSAppUsesNonExemptEncryption` is not set: with `true`, uploads fail without a compliance
  code (ITMS-90592), and `false` would be wrong because the idevice library ships its own
  standard encryption (rustls with aws-lc). Answer the encryption questions in App Store
  Connect for each build. Apple asks for documents only for distribution in France, so France
  is excluded from availability until a French declaration is filed.
- If the Developer Disk Image is missing, the app downloads it from a public GitHub
  repository and verifies it by SHA-256. Mention this in the review notes. Users can import
  their own copy (e.g. from Xcode) instead; it has no hash check, the device verifies its signature.
- Testers need the same prerequisites as for a source build: Developer Mode and their
  own pairing file.
- Build 5 and later need Xcode 27.1 or later (iOS 27.1 SDK), also on the CI runner. The
  Siri AI tools on `feature/siri-ai` need the iOS 27.3 SDK and are not part of any build yet.
- Before an App Store release: under *Pricing and Availability*, turn off availability on
  Apple silicon Macs and on Apple Vision Pro; in TestFlight, enable neither for any group.
  LocSim only works on the iPhone it runs on.
- The English usage descriptions are in `LocSim/Info.plist` and in
  `LocSim/InfoPlist.xcstrings`; change both together.
- Before each build, check for new idevice releases and RustSec advisories for rustls and
  aws-lc (watch releases on github.com/jkcoxson/idevice; Dependabot does not cover it).
- New error codes and changed error texts go on the support page in all languages with
  the release.
- The packet tunnel makes App Review treat LocSim as a possible VPN app (guideline 5.4,
  organization accounts only). The review notes must explain that it only reaches the
  device itself, and China should stay excluded from availability.
- Debug info (seven taps on Commit in Settings) only exists in TestFlight and Xcode builds;
  App Store customers cannot reach it (guideline 2.3.1). It is recognized by the sandbox
  receipt, which App Review's install may have too: say "TestFlight and Xcode builds", not
  "never in a build App Review sees". Say so in the TestFlight review notes.
- Move Here (routes): the review notes should say that it is a testing tool like a GPX
  file in Xcode, only in the app (no Shortcut or link starts it), at most 100 km and
  200 km/h, with a required rest after an hour of movement. The Live Activity shows it when
  Live Activities are on (the default), not in Try Without a Device; do not write "always".
  Name the new features of the build under "New" (guideline 2.3.1(a)). GPX tracks (build
  13) play the same way and under the same limits; they start from a file the person opens.
- Background location: say it as the review notes do: LocSim uses it only while a location
  is simulated, to notice when iOS resets the simulation and to set it again. Fixes are
  compared with the simulated location and not stored, and it can be turned off (Keep
  Location in Background). For routes, describe the feature, not the process: "During Move
  Here the simulated location itself keeps moving while the app under test is in front;
  routes cannot start or go on with Keep Location in Background off." Do not claim that fixes
  are compared during a route; they are not. Avoid "to keep running": that is the pattern
  guideline 2.5.4 rejects.
- Location for the map offset in mainland China (build 14), if the review notes need it: for
  up to 20 seconds after LocSim comes to the front, and after a Set in mainland China, LocSim
  compares where the map shows the iPhone with the location fix; only in the foreground and
  only with location access. Only whether the map is offset is kept. The debug screen can
  force the result (Map offset in China) to test outside China.
- The outline of mainland China (`ChinaOutline.swift` in LocSimCore) is made by
  `tools/china-outline.py` from Natural Earth (public domain); do not edit it by hand.

## Setup guide

The setup guide links the scripts at a fixed commit, not at `main`, so a later change
cannot reach users before it is part of a build. After merging a build into `main`,
point the links at the commit the build was made from. That commit must be on `origin/main`
(other branches may be deleted, which would break the links); the script refuses
anything else. Check the diff first, then write, commit and push:

    tools/pin-setup.sh -n <commit>
    tools/pin-setup.sh <commit>

The site goes live with the push to `main`.
