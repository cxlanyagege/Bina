# Bina for macOS

Bina for macOS is a native toolbox for managing idle sleep, browsing installed applications, running automation rules, monitoring performance, and applying one-click fixes. The interface and built-in help use Simplified Chinese.

## Run locally

The app requires macOS 26.0 or later. Use Xcode 27.2 with the macOS SDK and Icon Composer. The signed build requires a valid Apple Development signing identity.

```sh
bash scripts/build-macos.sh release
```

The script builds the app and its embedded extension, verifies their signatures, and publishes the development-signed bundle at `.build/macos/Bina.app`. Copy it to `~/Applications/Bina.app` for daily use and open that copy to register its control. Quit Bina before updating the installed bundle. Set `BINA_MAC_DEVELOPMENT_TEAM` or select the same development team in Xcode for both the app and the extension to build with a different team.

In Control Center, choose Edit Controls and add the **Keep Display Awake** control (`保持常亮`) from Bina. Click it to toggle the display request. The control can start Bina in the background. The app uses the `cxlanyagege.Bina.Mac` bundle identifier and its extension uses `cxlanyagege.Bina.Mac.Controls`.

In the macOS menu bar, choose **Help > Bina Help** (`Bina 帮助`) to open the offline guide.

## Keep Awake

The tool opens selected in the sidebar. The window and Control menu offer the same switches.

- **Keep Display Awake** (`保持常亮`) keeps the display on and also prevents idle system sleep. It starts off.
- **Prevent Idle Sleep** keeps the Mac awake while allowing the display to sleep. It starts off.
- **Slow Refresh** (`缓慢刷新`) temporarily selects a 60 Hz mode on the main display. It starts off. The selected mode must match the current resolution, backing pixel size, pixel encoding, and display format. If a matching mode is unavailable, Bina leaves the display as it is and reports the failure.

Closing the window leaves these settings active for the current app session. Reopen Bina to show its window. Turning off Slow Refresh restores the display mode saved at activation. An intervening display mode change made outside Bina takes precedence. Quitting Bina releases both sleep assertions and ends the refresh-rate override. Manual sleep, lid closure, and system power or thermal policies are handled by macOS.

### Control Center and app lifetime

The app delegate owns independent IOKit assertions for the display and system. Turning Prevent Idle Sleep on acquires a system assertion even while the display assertion is active. The system assertion then continues protecting the Mac from idle sleep after the display assertion is released. [IOKit assertion types](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes)

The app and WidgetKit extension both compile `SetKeepAwakeIntent.swift`. The intent runs in the containing app with dynamic foreground support and uses the app-owned display session. The extension reads the live display assertion. The app asks Control Center to reload when the display request changes. Failed IOKit transitions preserve the previous state. macOS removes the app's assertions if the process exits unexpectedly. [App Intent runtime behavior](https://developer.apple.com/documentation/appintents/configuring-the-runtime-behavior-of-your-app-intents)

Slow Refresh uses an app-scoped Core Graphics configuration. The session records the display UUID and the exact original mode, including adaptive refresh modes. The app disallows mode switches in a mirroring set because a switch can affect other displays. macOS can end an app-scoped configuration when the process exits. [Core Graphics configuration scope](https://developer.apple.com/documentation/coregraphics/cgconfigureoption/forapponly)

## Application Management

Select Application Management in the tools sidebar to browse separately installed apps. Use the toolbar search field to filter by display name. Select a row to see its version, location, and bundle identifier on the App Details page. With the list focused, use the arrow keys to select a row and Return to open it. The toolbar Back button restores the search and list position.

The tool reads the shared and current user's application folders and supplements them with Spotlight results from local volumes. The catalog omits macOS system apps based on their bundle locations. Separately installed Apple apps are eligible for discovery. Discovery outside the standard folders depends on Spotlight indexing and the file access macOS grants to Bina.

The window caches the catalog and its update results for 15 minutes after a scan. Application Management scans on the first visit and on re-entry after the cache expires. After the first visit, the window watches the standard application folders for installs, removals, and bundle changes. Spotlight can report changes in other indexed locations. A burst of changes triggers one scan while Application Management is visible, including in App Details. Changes detected while another tool is open invalidate the cache for the next visit. The previous catalog remains visible during a scan, and each published catalog starts update checks automatically.

Click the up arrow to the left of the search field to open the update list. Available updates appear as checks finish, with the installed and available versions or the changed build numbers. The arrow becomes a spinner while scans or checks are running. In App Details, click the up arrow to the left of the trash icon for the same popover scoped to that copy. The detail popover shows its source and any available release or download page.

- Mac App Store checks use a local receipt and Spotlight store ID. Bina looks up the Mac listing by ID in Apple's public catalog using the App Store storefront or the system region when the storefront is unavailable. Choose Open App Store to confirm the update for your account when the catalog can't report it.
- Homebrew Cask checks use the installed inventory at the standard Homebrew prefixes. Bina uses the installed Caskroom link or the recorded application target to match a copy and reads Homebrew's `outdated` status. The inventory is loaded once per check request. Self-updating Casks and unversioned Casks can use an HTTPS Sparkle feed declared by the app. An unversioned Cask with no feed has no comparable release number.
- Sparkle checks use the bundle's HTTPS feed and compare numeric build numbers in the default channel. Bina uses the release's macOS, hardware, and minimum build requirements. For an app with a dynamically selected feed, a custom version format, or another update mechanism, use the app's updater.
- Curated sources cover direct installations by exact bundle identifier. Clash Verge Rev, Ollama, and OpenCode use official GitHub releases with matching Mac packages. OpenCode stays on the installed major release series. Visual Studio Code uses Microsoft's stable macOS feed, and AnythingLLM links to its official downloads for manual checks. Apps without a recognized source show Source Unconfirmed.

When macOS denies access to the user’s Cookies scan directory with `EPERM`, entering Application Management opens System Settings once per window session. If System Settings lands on the Privacy & Security overview, as it does in the macOS 27.3 beta, select Full Disk Access there. You can grant access, relaunch Bina if prompted, or continue browsing with the current permissions.

In App Details, click the trash icon to review the application and its related files. Bina automatically searches `~/Library`, `/Library`, and `/private/var/db/receipts`. The scanner checks standard Library locations and bounded subfolders, including nested application support, synced preferences, cookies, diagnostic reports, and recent document lists. Candidates can match bundle identifiers, app names, or variants such as shortened product identifiers and names prefixed by the vendor's identifier. The scanner also checks embedded components, app groups, and launch job references. Reports from embedded processes can match the executable path recorded in the report or an app-scoped component identifier and executable name. A single list shows the icon, name, path, and available size of the application and each related item. Paths in the current user's home directory use `~` in the review and move results. Directory permissions and system-service protections can limit the scan even when Full Disk Access is enabled.

Click a row to highlight it and double-click to reveal the item in Finder. The row context menu can also reveal the item or copy its path. Shared containers and their scripts start unchecked and can be selected for the same move to Trash. Other movable items start checked. Clear the checkbox for any item you want to keep. The footer shows the number of listed items, the number selected, and the combined size of the selection, including the application. If some selected sizes are unavailable, Bina shows a lower bound when calculable. Background services, plug-ins, installer receipts, and files associated with other installed copies are listed for separate review. When Bina finds a dedicated uninstaller, it offers to reveal it in Finder.

Choose Move to Trash to move the reviewed application and the selected related items. Bina validates each item again and moves the application before processing the related items. If a root-owned application in `/Applications` requires write access, macOS can prompt for administrator authorization to move the application into the current user's Trash on the same volume. Cancelling authorization stops the batch. The result lists each move and any failures. If the application move still fails, choose Show in Finder in the result and move the app to the Trash from Finder. Return to the same review and choose Continue Cleanup to process the selection after Bina confirms the app is gone from its original location. macOS may require App Management permission to move an application. See [Privacy & Security settings on Mac](https://support.apple.com/en-bw/guide/mac-help/mchl211c911f/mac).

## Automation

Select Automation (`自动任务`) in the tools sidebar and click the toolbar plus button. Use Add Condition to insert a time window, power condition, or running app condition. Select the weekdays for a time window and choose All Day or enter its start and end times. Overnight windows belong to the weekday on which they start. Bina uses the Mac's local time. During daylight saving transitions, a skipped boundary advances to the next valid time and a repeated boundary uses its first occurrence.

Select a Mac app or an app installed by PlayCover in the file picker. Bina matches its bundle identifier while any instance is running, including when the app is in the background or its windows are closed. [Apple's running applications API](https://developer.apple.com/documentation/appkit/nsworkspace/runningapplications)

Use Add Action to insert Bina switches or existing macOS shortcuts. Bina runs actions from top to bottom and continues after an individual failure. New rules start enabled and run when all their conditions become true. Launching Bina, enabling a rule, or changing its behavior establishes the current state as the starting point.

After a rule triggers automatically, its exit actions run when any condition becomes false. Choose Restore Bina Switches to release temporary changes to the switches that rule set, or choose Custom to configure a sequence of exit actions. Later manual changes take precedence over restoration. If temporary rules overlap, the most recently applied active change takes precedence. Editing a rule's behavior, disabling it, or removing it also releases its temporary settings. A pending exit waits for the current action sequence to finish.

Close the window to leave rules active in the Bina process. On wake or after a clock or time zone change, Bina checks the current conditions. Quitting Bina stops scheduling. The play button runs the entry actions once, including for a disabled rule. Each row uses icons to show which conditions must all match, the order of entry actions, and any configured exit actions. It also shows the latest run and any failed actions. Rules and results are kept in `~/Library/Application Support/cxlanyagege.Bina.Mac/AutomationRules.json`. Bina loads existing rule formats and upgrades the file on the next successful save.

Shortcuts are selected by identity. Set up any permissions and input handling in the Shortcuts app. Bina waits up to 60 seconds for the command to report its result. [Run shortcuts from the command line](https://support.apple.com/guide/shortcuts-mac/run-shortcuts-from-the-command-line-apd455c82f02/mac)

## Performance Monitor

Select Performance Monitor (`性能监测`) to see CPU, GPU, memory, disk, network, and the five processes using the most CPU in a three-column grid. The charts show utilization over the last 60 seconds on a 0–100% scale. Bina samples about once a second while this tool or its Picture in Picture window is open. A gap indicates that a reading was unavailable.

Click Enter Picture in Picture (`进入画中画`) in the upper-right toolbar to show the six cards in the system’s floating Picture in Picture window. It keeps updating when you switch tools or close the main window. Use the system window’s controls to close it or return to Performance Monitor. [AVKit Picture in Picture](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller)

- CPU shows overall utilization across logical cores. The process list uses 100% for one fully occupied logical core.
- GPU shows the highest utilization reported by the available graphics drivers. Memory shows the physical RAM used by anonymous, wired, and compressed pages, excluding purgeable pages. [Activity Monitor memory metrics](https://support.apple.com/guide/activity-monitor/-actmntr1004/mac)
- Disk estimates the busiest block device's utilization from the driver's cumulative read and write times. Concurrent I/O can make these times overlap, so the estimate is capped at 100%. [IOBlockStorageDriver](https://developer.apple.com/documentation/kernel/ioblockstoragedriver)
- Network compares the higher of the receive and transmit rates with the primary link's current rate. A physical link is used when the primary interface lacks a rate, such as some VPN interfaces. [Core WLAN transmit rate](https://developer.apple.com/documentation/corewlan/cwinterface/transmitrate%28%29)

## Troubleshooting

Select Troubleshooting (`疑难杂症`) in the tools sidebar and click **Rebuild Parallels Desktop Shared Applications Folder**. The button immediately and permanently deletes the direct child directories of `~/Applications (Parallels)` and their contents. The tool reports the number of directories deleted and any failures.

## Development

Open `Bina.xcodeproj` and select the shared `BinaMac` scheme. `BinaMac/Build.xcconfig` configures the macOS SDK, Swift language mode, and deployment target for the Mac targets.

- `BinaMac/App` owns the window, menu commands, help, and tool presentation. Add new tools under `App/Tools` and register them in `MainWindowContent`.
- `KeepAwakeCore` owns the session state and assertion contract. `KeepAwakePower` implements the contract and status queries with IOKit. Both build as static libraries.
- The Mac app is signed with hardened runtime for local use outside the Mac App Store. It runs outside App Sandbox, and the embedded `BinaMacControls` WidgetKit extension uses App Sandbox.
- `BinaMacTests` uses the Mac app as its host. `KeepAwakeTests` tests the libraries and live IOKit assertions.
- Performance Monitor's Picture in Picture player loops the bundled silent 960 × 672 track at four frames per second. Its video composition supplies the current dashboard image for each frame.

```sh
xcodebuild -project Bina.xcodeproj -scheme BinaMac -destination 'platform=macOS' test
bash scripts/tests/test_build_macos.sh
swift format lint --strict --recursive BinaMac
```

Quit the installed Mac app before running hosted tests with its bundle identifier. To run the tests while keeping it open, pass `BINA_MAC_BUNDLE_IDENTIFIER=cxlanyagege.Bina.Mac.EngineeringTests` to the Xcode build command.

The build script locks publication, checks the staged app signature, and restores the previous bundle if replacing it fails. The packaging tests exercise this workflow with disposable bundles.

The [Mac app icon notes](../../Design/MacAppIcon/README.md) describe the Icon Composer resources. For measurements of the earlier standalone tool, see the [Keep Awake performance baseline](performance-baseline.md).

## Migration verification

On November 21, 2026, all 16 macOS test runs and the packaging checks passed using Xcode 27.2 on macOS 27.3. The Release app and embedded extension passed signature verification. The initial local install in `~/Applications` included a compiled app icon and Simplified Chinese bundle metadata.

The Mac target's app icon subsequently changed to Bina's white feather headpiece on a light-to-dark purple gradient, using native Icon Composer enclosure and appearance effects. The updated Release bundle passed icon packaging and deep signature checks, and its default and dark icon previews were inspected. See the [Mac app icon notes](../../Design/MacAppIcon/README.md).

The installed app acquired separate display and idle system assertions. Turning off Keep Display Awake from the Control menu released the display assertion while retaining the system assertion. The system assertion survived closing and reopening the app window. Quitting removed it. The Help menu opened the offline guide.

Control Center recognized and added the Bina control. Turning it on after the app exited started the installed Bina in the background and acquired its display assertion. Turning the control off released the assertion. The localized control remained present after updating the installed app.

The signed visionOS 27.2 Simulator run passed all 277 tests. The generic visionOS Release build also passed with device signing disabled.
