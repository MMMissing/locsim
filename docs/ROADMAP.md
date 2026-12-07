# Roadmap

Planned and proposed work. Only items marked *Approved* are scheduled. Finished work is
listed in [CHANGELOG.md](../CHANGELOG.md).

Effort: S = up to a day, M = a few days, L = a week or more.

| # | Item | Effort | Status |
| --- | --- | --- | --- |
| 5 | Route simulation | L | Partly done; routes drawn on the map proposed |
| 6 | GPX import | M | Done in build 13, in testing |
| 13 | iPad layout | M | Approved |
| 15 | More languages | S each | Approved |
| 18 | iPhone Duo screenshots | S | Approved |
| 23 | Siri AI tools | M | On branch, waiting for the SDK |

## Features

### 5. Route simulation

Move along a path at a chosen speed instead of jumping to one point, for testing
navigation and geofencing.

Done in build 11: Move Here, from the simulated place to the pin in a straight line or
along roads by car or on foot. Done in build 13: tracks from GPX files (see 6). Open: a
route drawn on the map, saved routes.

Note: the location service only takes latitude and longitude, so movement is
simulated by sending points in short intervals.

### 6. GPX import

Import waypoints and tracks as favorites or routes. The export of favorites is done
(build 11), the import in build 13: places go to Favorites, tracks and routes play like
Move Here. Open: keeping imported tracks to play them again later.

### 23. Siri AI tools

Tool intents and a skill for Siri. They need the iOS 27.3 SDK, so they are kept on the
branch `feature/siri-ai` until that SDK is final.

## Layout

### 13. iPad layout

Use the larger screen, e.g. favorites and settings in a sidebar next to the map, on top
of the sidebar layout the iPhone Duo already has.

### 18. iPhone Duo screenshots

The Duo layout is done, and the mockups already have the Duo sizes. Missing is a Duo size
in `tools/screenshots.sh`; check the orientation of the inner screen in the Duo simulator
before the first upload. App Store submissions built with the iOS 27.1 SDK need them from
April 2027.

## Distribution

### 15. More languages

Only languages whose translation can be verified. English, German, French, Spanish,
Italian, Portuguese (Brazil), Dutch and Simplified Chinese are done. Build 14 asks for
translators on the What's New page; offers and corrections go to
[Help review translations](https://github.com/Rockykln/locsim/discussions/2).
