# Contributing

Bug reports and pull requests are welcome. For a larger change, open an issue first so we can agree on the approach before you write it.

## Before you open a pull request

Run the tests and build the app:

```bash
./test.sh
```

```bash
./build.sh
```

CI runs both on every pull request. It cannot move a real mouse, so check a change to scrolling by hand on the built app:

- With Natural scrolling on and the wheel set to Classic, two fingers on the trackpad move the content with the fingers, and the wheel rolled toward you moves the page down.
- Turn Natural scrolling off in System Settings without touching Turvy: the trackpad switches, the wheel does not.
- Tilt and Shift+wheel scroll the same way as the vertical wheel.
- The toggle in the popover and quitting Turvy return the wheel to the system direction at once.

Ad-hoc builds from `build.sh` keep their Accessibility access across rebuilds, because the signature's requirement names only the bundle identifier.

## Scope

Turvy sets the wheel's direction apart from the trackpad's. Speed, acceleration and mouse buttons are out of scope.
