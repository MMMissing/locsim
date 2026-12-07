# Changelog

What changed in each version that testers received through TestFlight.

## 1.0 (14), 7 December 2026

New:

- Simplified Chinese
- What's New asks for translators, with a link to the discussion about translations
- Import Disk Image in Settings: the Developer Disk Image can come from a Mac with Xcode
  (the Restore folder in /Library/Developer/DeveloperDiskImages/iOS_DDI) instead of the
  download from GitHub; Remove Imported Disk Image goes back to the download. Shown only while
  no disk image is there
- When StosVPN or LocalDevVPN is connected, LocSim uses it instead of turning it off for its
  own VPN
- A survey before the App Store release: about two seconds after What's New, an invitation says
  what is sent and how long it is kept; Take Part opens the questions, one at a time, with the
  features rated by stars and a page for your own words after Something else, I needed help and
  More languages. It stays at the top of Settings until it is sent or ends on 31 January 2027.
  Every question is optional; the answers go to locsim.rockykln.com without a name, with the app
  version, iPhone model, iOS version and language, and are deleted within 90 days
- The website button opens locsim.rockykln.com directly, no longer through
  locsim-app.rockykln.com

Fixes:

- In mainland China, where Apple Maps shows places offset from their GPS position (GCJ-02),
  places picked on the map, found in search or in a route now land where the map shows them.
  LocSim finds out by itself whether the map is offset, by comparing where the map and the
  location fix put the iPhone; until it knows, nothing changes. GPX files are converted both
  ways, and Coordinates in China in Settings chooses whether typed, pasted and shown
  coordinates there are GPS or Chinese map coordinates
- On an iPhone in China, where Apple Maps finds routes only within mainland China, a route to
  or from elsewhere says so instead of only "No route found"; a failed route search is logged
  with its reason
- Favorites in iCloud: a device that turned it on before the others no longer undoes the first
  rename or deletion made on another device
- A Google Maps link with a place name and a map view (maps?q=Eiffel+Tower&ll=…) now finds
  the place instead of setting the middle of the map
- Set Coordinates in Shortcuts takes whole numbers without a space, such as 35,139
- Coordinates given to Set Location to Place in Shortcuts, and short Apple Maps links without
  a place name, are no longer saved as the place name, as with Set Coordinates: a named recent
  place there keeps its name, and a new coordinate format applies to them too
- Recent Locations take the new name of a renamed favorite instead of keeping the old one
- Play Track while a route runs ends that route and plays the track, also the same track again;
  before, nothing started and only the pin moved to the end of the track
- Resume right after Pause, while a point was still on its way, no longer makes the route
  stand for a few seconds and step back a little
- A route waiting for the device also pauses when Keep Location in Background is turned off,
  or LocSim goes to the background without it; before, it went on by itself once the device
  answered, stopped in the background and jumped ahead on return
- GPX tracks with several points a second, stamped in whole seconds, play at their recorded
  speeds; before, two points a second played at half speed, and three or more had no recorded
  speeds
- Tracks at their recorded speeds no longer update the Live Activity and write a log line on
  nearly every point; a new speed shows when it differs clearly, at most every 20 seconds
- A track played before LocSim has its VPN configuration plays once the notice about it is
  answered; before, Continue only set the track's first point
- A question that comes while a GPX file is open, e.g. about another VPN, shows once the file
  is closed instead of getting lost
- Set Location sets the place the pin had when it was tapped, also when a Shortcut moves the
  pin right after
- End Route counts as a Set of where the route ended, as arrival does: Set Last Location,
  Recents and the pin after a restart go there instead of back to the start
- Get Simulated Location in Shortcuts returns the GPS position the device reports, also in
  mainland China where the map is offset
- The button that shows the real location goes to where the map shows the iPhone, also in
  mainland China where the map is offset
- The message when the device does not accept the pairing file (LS-203) no longer says that an
  iOS update needs a new pairing file; clearing trusted computers does

## 1.0 (13), 4 December 2026

New:

- GPX files: LocSim opens them from Files, AirDrop and the share sheet, and with Import GPX
  File in Favorites. Their places can be added to Favorites (those already saved are marked,
  Undo takes them out again); a track or route plays like Move Here, from its first point,
  at its recorded speeds, 2× or 4× faster, or at a chosen speed, with the same limits
- What's New also lists the features of the page before for whoever did not see it

Fixes:

- LocSim no longer stays white at launch while iOS's notification service is slow to answer,
  e.g. right after a restart
- Favorites or Settings no longer open again after closing, when the other one was tapped while
  the first was still being swiped away

## 1.0 (12), 1 December 2026

New:

- Move Here for all testers, see build 11. Automatic reads road numbers by the country of
  the start, in many countries and scripts, and takes each stretch from the instruction
  that leads onto it; a route Apple Maps reports without highways has no motorway stretch.
  US streets such as "E 42nd St" no longer count as a motorway
- Notifications: LocSim asks once, then tells when the simulated location ended in the
  background, when a route pauses for its break and when it may go on
- What's New: a page that shows once after an update; in Settings at the top for the
  first sessions, then under About
- Settings sorted into Help (Support, Questions & Ideas), About and Legal

Fixes from a review of build 11:

- A location set from a widget, a Shortcut, Control Center or a Clear closes Move Here;
  a route only starts where its plan begins
- Keep Location in Background turned on in the Move Here sheet takes effect; without it a
  route pauses in the background and Resume waits for it
- Continue or Download on a question during a route lets the route go on
- Arrival counts as a Set (Set Last Location, the time in the Live Activity); the break
  after an hour holds across restarts, a Clear and clock changes; a reconnect no longer
  makes the route jump
- Choosing a place while following a route stops following; the map turns north after a
  route; the send time is hidden while the route moves
- VoiceOver announces the start, the end, the break and the route found; the route bar
  buttons drop their symbols or stack when the words need the room
- Live Activity: the bar no longer jumps back on Pause and stands still when outdated;
  the destination reads "Destination"
- Route points per second from the debug screen only apply in test builds
- Translations: shorter End Route, no plural verb before "1 min" in Spanish, Italian and
  Portuguese

## 1.0 (11), 30 November 2026

New:

- Move Here (first test, Early Access and Development only): moves the location from the
  simulated place to the pin with up to two points a second, in a straight line or along
  roads by car or on foot, at a preset or own speed. By car, Automatic takes the speed
  from the road numbers (motorway 120, other numbered roads 80, other roads 50 km/h); long
  stretches without a number count by their length. Pause, a new speed and End Route on
  the way; the map follows the moving point from the start, the location button turns that
  on and off, the pin button shows the destination; the bar shows the time left and the
  arrival, the Live Activity the progress, the arrival, the distance left and the speed.
  Up to 100 km and 200 km/h; after an hour of movement the location has to stand still for
  15 minutes or be the real one for 5 minutes. iOS gives simulated locations no speed, so
  apps that read it see no speed
- Settings > Units: kilometers or miles for routes, or by region
- TestFlight builds: seven quick taps on Commit in Settings show debug info (memory, CPU,
  connection, route) to copy, until LocSim ends
- Favorites as a GPX file: Export Favorites in the favorites list shares all of them,
  Share… in a favorite's menu shares one
- Questions & Ideas in Settings and Ask a Question on the setup screen open GitHub
  Discussions

Fixes from a review of build 10:

- The notice before LocSim adds its VPN configuration (LS-209) comes whenever the
  configuration is missing, also after it was deleted or the iOS prompt was declined
- Clear ends an open question; the status line offers the question only while it is
  open, otherwise the error details. A Shortcut that needs an answer says so
- An old copy of the pairing file in Files, even renamed, no longer replaces the current
  one, and the file the setup script just made is no longer offered for deletion
- After a Clear that did not finish, the Live Activity and the widget show the place as
  outdated after about two minutes
- A port that worked is kept after a failed attempt; the hints after a failed connection
  also show in Settings and Shortcuts; LS-202 names the Apple Devices app for Windows
- DDI images for other iOS versions are removed before a download; Delete DDI Files and
  Download are off while a download runs
- Pasting: names with a slash in links, links in typographic quotes, "Lat. 48.85",
  "GPS-Koordinaten:" and "48.13 / 11.57"
- A long swipe no longer removes a favorite without asking, editing favorites shows one
  Done, and renaming the simulated favorite renames it in the Live Activity and the widget
- "Hide Until Next Location" ends when a place in another time zone is set
- Copy Details adds the iOS build, the port setting and Mount Automatically
- Accessibility and wording fixes in all languages

## 1.0 (10), 26 November 2026

Same as build 9, for all testers. Build 9 went to Early Access only.

## 1.0 (9), 25 November 2026

Fixes for what came up with build 8:

- Before LocSim adds its VPN configuration for the first time, it explains it (LS-209)
- Removing a favorite with the star, clearing the recent places, turning off Recent
  Locations, deleting the DDI files and removing or replacing the pairing file ask first
- The pairing file is checked more thoroughly: an old lockdown pairing file is reported
  as the wrong file (LS-102), a full iPhone as Not enough storage (LS-901)
- After a Clear that did not finish, the Live Activity, the widget and the quick actions
  keep showing the place
- Continue or Download sets the place that asked; tapping the status line shows the
  question again
- A connection step that hangs reports its own code instead of LS-204
- Pasting: labels in longitude, latitude order split by a slash, OpenStreetMap
  directions links and ul.waze.com links
- A location set from a Shortcut keeps connecting when Shortcuts stops waiting
- A Live Activity older than six hours is replaced while LocSim is open
- VoiceOver announcements name the place; some buttons have larger tap targets
- Wording fixes in all languages

## 1.0 (8), 17 November 2026

Replaces the earlier builds, which Apple ended. Same features as build 6, plus:

- iCloud Sync for favorites: a new or restored device waits for the list from iCloud and
  only adds to it; favorites deleted before that stay deleted
- A Clear that did not finish is shown as such: Clear stays available, and the Shortcuts
  actions and the map no longer treat the location as real
- LocSim's local connection passes on TCP only, and stops trying ports after Clear
- Pasting: Google Maps links use the place instead of the map view; labeled coordinates,
  Wikipedia's coordinate block, Waze and OpenStreetMap links and degrees with decimal
  minutes followed by the letter are recognized; search terms like "7 11" stay names
- Widget taps and quick actions wait until an open sheet has closed
- Keep Alive in Background is now Keep Location in Background
- A warning when a copy of the pairing file is left in LocSim's folder in Files
- Setup scripts check their cached download on every run; the setup page shows their checksums

## 1.0 (6), 10 November 2026

- Portuguese (Brazil) and Dutch
- The medium widget lists your most used favorites or the ones you choose in its settings
- iCloud Sync for favorites, off unless turned on in Settings. Favorites that a change
  from another device removes can be restored in Settings
- A notice when the time zone follows the simulated place, with the setting that keeps
  the real one
- New Shortcuts actions: Is Location Simulated and Get Simulated Location
- The Live Activity's coordinates stay readable on dark wallpapers and in Always On
- A pairing file the device does not accept is reported as such (LS-203), not as an
  unreachable device
- Setup scripts: clearer messages for iPad and when no device can be listed

## 1.0 (5), 5 November 2026

- Widgets for the Home Screen and the Lock Screen: they show whether a location is
  simulated and where, and the medium widget sets one of your most used favorites with
  a tap
- Control Center on iOS 18 or later: set the last location again or clear it
- Quick actions: hold the LocSim icon to clear the location, set the last one, pick a
  favorite or search
- Landscape on iPhone, and a layout for the iPhone Duo, folded and unfolded
- New Shortcuts action Set Location to Place: a place name, an address, coordinates or
  a map link
- If iOS switches back to the real location while LocSim runs, LocSim sets the
  simulated one again right away
- The place name is kept after LocSim was closed
- VoiceOver reads coordinates in words
- Many smaller fixes for the connection, the setup steps and the layout

## 1.0 (4), 4 November 2026

- Recent locations: the last five places, one tap away
- Paste coordinates or Apple Maps and Google Maps links into the search field
- Live Activity on the Lock Screen and in the Dynamic Island, with a Clear button
- Shortcuts and Siri: set a favorite or coordinates, clear the location
- Download the Developer Disk Image in advance in Settings
- More reliable connection and clearer error messages
- French, Spanish and Italian
- Accessibility improvements

## 1.0 (3), 4 November 2026

The first public beta.

- Set any location by searching a place, entering coordinates or holding a finger on
  the map
- Favorites
- The location stays simulated in the background, also on cellular, until you clear it
- One-time setup with a script on a Mac, Windows or Linux computer, which copies the
  pairing file straight into LocSim
- No extra VPN app needed any more
- Try Without a Device: look around the app before the setup
- English and German
