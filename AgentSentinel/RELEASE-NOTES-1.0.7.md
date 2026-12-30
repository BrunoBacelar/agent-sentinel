Agent Sentinel 1.0.7

A fix for Macs used at a desk with the lid closed. All features are free.

Closed-lid protection

- Fixed: with an external display and charger connected, the Mac slept and locked when the last agent finished, or after eight hours even with agents still working. macOS can report that a closed lid causes sleep in this situation too, so the app now also checks the charger and the display.
- With the lid closed and either the charger or the display missing, the service still asks macOS to sleep when protection ends, and the eight-hour safety limit still applies.
- "Prevent automatic locking while agents work" now also applies at a desk with the lid closed.

Updating from an earlier version

1. Quit the version that is running. Otherwise the new one closes without a message.
2. Replace Agent Sentinel in Applications and open it with the lid open.
3. macOS treats each update as a new app. Allow it in System Settings > General > Login Items & Extensions. Location and notifications may also be requested again.
4. Wait until the panel says the lid can be closed.

Requirements: macOS 14 or later, Apple Silicon. Locally signed, without Apple notarization.

Validation: 95 automated tests, release-signature verification, startup checks in three languages and the system-service self-test. On one Mac with the lid closed, connected to displays and power, the installed service recognised that the Mac was in use. Not yet proven: the end of work in that condition, displays unplugged with only the charger connected, displays asleep, and displays that do not use the Mac's own video output, such as DisplayLink. Do not put a closed, charging Mac in a bag before checking that it sleeps.
