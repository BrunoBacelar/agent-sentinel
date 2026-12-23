Agent Sentinel 1.0.6

A reliability release. All features are free. No trial, subscription, activation key or Mac limit.

Closed-lid protection

- The menu bar icon and the panel now say plainly whether you can close the lid. Risks are shown with their reason and, when possible, a button to fix them.
- The system service is checked at launch, replaced after an update and registered again if macOS allows it but does not start it.
- With notifications allowed, a warning is sent when protection fails and, once the Mac wakes, if it slept while work was still open.
- The eight-hour safety limit only counts time with the lid closed, unless an external display and charger are connected. When protection ends with the lid closed, the service asks macOS to sleep.
- If the app closes unexpectedly, agent events open it again and running tasks are restored. If you quit it, it stays closed until you open it or restart the Mac.
- New: the app opens at login. You can turn this off in System Settings > General > Login Items & Extensions.

Agent activity

- Long tools, background tasks, subagents and near scheduled wakeups keep the Mac awake for up to 90 minutes without new events. Between tools, up to 30 minutes. If the agent's process cannot be identified, 15 minutes.
- Interruptions and failed tools reported by Claude Code are handled. A tool that ends no longer hides others still running.
- Time to answer a request: 30 minutes by default, adjustable up to 60.

Backup hotspot

- Fixed: the macOS Location request never appeared, so the app could not see Wi-Fi names and the backup hotspot could not work on new installations.
- The app returns to the previous Wi-Fi only if it made the switch itself. A hotspot you chose is left alone.
- Attempts continue while there is work. A weak home network no longer causes repeated switching, and attempts are spaced up to 10 minutes apart when neither network has Internet.
- Internet is checked at an Apple address and, if that fails, at a Cloudflare address, only with the backup hotspot enabled, while protection is active and without Ethernet.

Updating from an earlier version

1. Quit the version that is running. Otherwise the new one closes without a message.
2. Replace Agent Sentinel in Applications and open it with the lid open.
3. macOS treats each update as a new app. Allow it in System Settings > General > Login Items & Extensions, and allow notifications.
4. If you use the backup hotspot, allow Location and, if macOS asks for access to the saved Wi-Fi passwords, choose Always Allow.
5. Wait until the panel says the lid can be closed.

Requirements: macOS 14 or later, Apple Silicon. Locally signed, without Apple notarization.

Validation: 94 automated tests, release-signature verification, startup checks in three languages and the system-service self-test. On one Mac, connected to a display and power, the service started and held protection during agent work. Not yet proven with this version: a closed lid on battery without a display, sleep at the end of work in that condition, and an app-initiated switch to a phone hotspot. Cursor and other Macs remain under field validation. Do not rely on this version for unattended critical work before trying it on your Mac.
