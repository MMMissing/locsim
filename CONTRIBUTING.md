# Contributing

Thanks for helping with LocSim.

- Questions and ideas: [Discussions](https://github.com/Rockykln/locsim/discussions), in any language
- Bugs: [Issues](https://github.com/Rockykln/locsim/issues)
- Security problems: report them privately, see [SECURITY.md](SECURITY.md)
- Help with setup or an error code: the [support page](https://locsim.rockykln.com/support/)

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Scope

LocSim is a tool for developers and testers of location-based apps. Features meant for
games, or for misleading other people or services, will not be added. Data of users must
never get lost: anything that imports, syncs or overwrites needs a safe path.

## Translations

The app, the widgets and the website are in English, German, French, Spanish, Italian,
Portuguese (Brazil) and Dutch. A new language is only added once a native speaker has
checked it.

- Wrong or unnatural text: reply in
  [Help review translations](https://github.com/Rockykln/locsim/discussions/2), or open an
  issue with the screen and the text.
- A new language: say so in the same discussion.
- As a pull request: the texts per language are in `translations/<language>.json` on the
  `preview` branch. Change `translation`, keep placeholders such as `%@` and `%lld`.
  `python3 tools/l10n.py import <language>` shows what the file changes and refuses
  changed placeholders.

## Code

- Branch from `preview` and open the pull request against it. `main` is the released
  state; website-only changes (`site/`) go to `main`.
- Building: see [Building](README.md#building). Logic that needs neither UIKit nor the
  device goes into `Packages/LocSimCore`, with tests that also run on Linux:
  `swift test --package-path Packages/LocSimCore`.
- Every text the user sees exists in all languages. After adding texts in Xcode, run
  `python3 tools/l10n.py export`; CI checks that nothing is missing.
- Keep to the style of the app: native iOS controls, plain wording, short comments only
  where the code does not explain itself.
- Changes to the connection, the tunnel or the location need a test on a device; say in
  the pull request which iOS version you used.

## Privacy

Issues, discussions and pull requests are public. Do not post pairing files, UDIDs,
serial numbers, email addresses, your home location, or logs and paths that contain your
user name. The text from *Copy Details* in LocSim is fine to post.
