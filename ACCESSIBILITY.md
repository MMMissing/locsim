# Accessibility

LocSim should be usable with the accessibility features of iOS. This page says what is
supported, what is known not to work well, and how to report a barrier.

## Supported

- **VoiceOver:** controls have labels, and coordinates are read as words
  ("48.8566 degrees north") instead of symbols, also in the Live Activity and the
  widgets.
- **Actions instead of gestures:** *Drop Pin at Map Center* replaces the long press on
  the map, and *Copy Coordinates* and *Share…* are VoiceOver actions on favorites. A place
  can also be set by search or by typing coordinates.
- **Dynamic Type:** sheets and Settings use all sizes; on the map screen, text grows up to
  the second accessibility size so the map stays visible. At those sizes the buttons stack
  and long titles move into the content.
- **Reduce Motion:** the map jumps to a place instead of flying there.
- Light and dark appearance; haptic feedback can be turned off in Settings.
- English, German, French, Spanish, Italian, Portuguese (Brazil) and Dutch.

## Known limitations

- The map is drawn by MapKit; a pin at an exact spot is easiest with the map center
  action, search or typed coordinates.
- Setting up needs a computer and a script in a terminal, see the
  [setup guide](https://locsim.rockykln.com/setup/).
- Not yet tested with Voice Control and Switch Control.

## Report a barrier

Open an issue and say that it is about accessibility, or write to
[locsim@rockykln.com](mailto:locsim@rockykln.com). Please say what you tried, which
assistive technology and iOS version you use, and what happened.
