# To-Do List

## 1. Product and release scope

To-Do List is a native macOS menu bar app for capturing tasks and planning a day. After the user enables **Open at Login**, it starts quietly when they sign in. Resting the pointer at the right edge reveals a compact planner. The menu bar also opens the planner and settings. Tasks, lists, recurring tasks, scheduled blocks and standalone calendar events work offline and persist on the Mac.

| Decision | Version 1 contract |
| --- | --- |
| Product name | To-Do List everywhere the user sees the app name. Use the standard macOS bundle icon and a monochrome SF Symbol checklist in the menu bar. |
| Platform | macOS 14.0 or later. Build with Xcode 16 or newer on a Mac eligible to run that Xcode version. Build locally for the host architecture. |
| UI | SwiftUI content in an AppKit shell. Default to Dark. Offer Dark, Light and System in Settings. |
| Calendar | An in-app calendar for person-created time blocks and standalone events. Apple Calendar, Reminders, notifications and sync are outside version 1. |
| Storage | Sandboxed SwiftData store in the user's Application Support directory. Zero account, server, analytics or network dependencies at runtime. |
| Delivery | A shared Xcode scheme and locally signed `To-Do List.app`. The installed bundle runs independently of Xcode. |

The wide reference contributes the sidebar, date strip, vertical timeline and task column grouped by priority. The compact references contribute the Today and Tasks views, rounded cards, and titled gaps between time blocks. Use an original layout within those conventions. The persistent interface contains functional labels and controls only.

## 2. Xcode project and application architecture

Create a macOS app target, a unit-test target and a UI-test target. Use the following names so the commands in §10 work as written.

| Setting | Value |
| --- | --- |
| Project and shared scheme | `ToDoList.xcodeproj`, `ToDoList` |
| Product and display name | `To-Do List` |
| Bundle identifier | Choose a private reverse-DNS identifier once, such as `local.example.todolist`, and retain it across builds and reinstallations. |
| Deployment target | `MACOSX_DEPLOYMENT_TARGET = 14.0` |
| Build and marketing version | Start at build `1`, version `1.0.0`. |
| Agent mode | Boolean `LSUIElement = YES`, via the generated Info.plist or a checked-in plist. |
| Signing and capabilities | Sign Debug and Release to run locally. Enable App Sandbox with only `com.apple.security.app-sandbox` set to true. |
| Dependencies | AppKit, SwiftUI, SwiftData, Foundation, ServiceManagement and OSLog from the system SDK. XCTest in test targets. |

Use a programmatic AppKit entry point that retains an `NSApplicationDelegate` and starts the AppKit event loop. Host SwiftUI views in `NSHostingView` for the planner and settings. The delegate creates the store and status item, then starts edge tracking if enabled. With the planner hidden on launch, a Finder or Spotlight reopen request while already running opens it in interactive mode. The status menu always has a Quit action.

| Source area | Responsibility |
| --- | --- |
| `App/` | Entry point, delegate, status item, settings window, app commands and login service |
| `Panel/` | Planner panel, screen geometry, edge state machine, timers and focus |
| `Planner/` | SwiftUI timeline, task list, sidebar, date navigation, accessible editors and shared session state |
| `Domain/` | Day keys, agenda layout, filtering, validation, recurrence and repository commands |
| `Persistence/` | Versioned SwiftData schema, store construction, migrations and error handling |
| `ToDoListTests/`, `ToDoListUITests/` | Domain, persistence, window state and user-flow coverage |

AppKit controllers, observable session state and the single write context are main-actor isolated. Date math, ordering, overlap layout and edge decisions should be pure functions with injected clocks or inputs. Views consume value snapshots and invoke repository commands by immutable ID. Keep SwiftData models and mutations inside the repository. Wrap screen, timer, clock and ServiceManagement access so tests can substitute fixed inputs. See [Apple's agent app key](https://developer.apple.com/documentation/bundleresources/user-interface) and [NSWindow](https://developer.apple.com/documentation/appkit/nswindow).

## 3. Menu bar, edge reveal and focus

### Menu bar and window controls

Create an `NSStatusItem` of variable length. Use the SF Symbol `checklist` as a template image with accessible name **To-Do List**. Primary click toggles the planner. Secondary click or Control-click opens a native menu containing **Open Planner**, **New Task**, **Settings…** and **Quit To-Do List**. Use explicit button actions for primary and secondary clicks. Add an accessible menu action equivalent to secondary click and keep Settings and Quit reachable from the planner header.

Use a single borderless floating `NSPanel` with the nonactivating style, a subclass that can become key, `hidesOnDeactivate = false` and no main-window role. Use `orderFrontRegardless()` for a passive reveal. A menu bar open, click in the panel, or explicit edit command can make the panel key. Configure the host to accept the initiating mouse click. For text input, explicitly make the panel key or activate the app before requesting SwiftUI field focus. Never activate or take keyboard focus just because the pointer hovered. Keep editor shortcuts in the app's responder chain.

**Keep Open** pins the visible panel for the current session. Closing or quitting clears the pin. An explicit close or menu bar toggle hides the panel even when pinned. Preserve the selected day, current section and scroll position while hidden within the same process. Use window ordering to hide it and do not leave a transparent input region on the desktop. See [NSPanel key behavior](https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded?changes=_4).

### Placement and input

- Sample `NSEvent.mouseLocation` at 15 Hz with a tolerant main-run-loop timer while edge reveal is enabled. Read `NSScreen.screens` and use AppKit points, including negative origins on external displays. A display change invalidates the current dwell and triggers repositioning.
- The trigger uses the last **3 points** of the current display's physical right edge, between `visibleFrame.minY + 24` and `visibleFrame.maxY - 24`. If another display's frame extends directly to the right at that pointer height, the shared boundary is ineligible. Reject the trigger when the right edge of the visible frame is inset more than 2 points from the physical edge, yielding to a right-side Dock or other system reservation. Keep menu bar access available.
- Use the display under the pointer for edge reveal. For a menu bar open, use the screen containing the status item's window when available, then the pointer's screen, then the primary screen. Anchor the panel flush to the right side of the current visible frame with an 8-point top and bottom margin. On monitor removal, close a passive panel and rehome an interactive or pinned panel.
- Default to 420 points wide, clamped to the available work area. **Expand planner** requests 1,096 points and uses three columns at 960 points or more, two columns at 720–959 points and the compact view below 720 points. Preserve the user's requested size when returning to a larger screen. The edge trigger starts compact on first launch.
- Use a 160 ms horizontal content slide with a subtle opacity transition. Place the actual window in its final position immediately and animate the hosted content inside it. Use an immediate transition when Reduce Motion is enabled. Clip animation to the panel and reserve no hidden interactive area.
- Join ordinary desktop Spaces using the panel collection behavior and respond to active-space changes through NSWorkspace. Dismiss a visible transient panel on Space changes and reset hover. Treat presentation over another app's native full-screen window as OS-dependent. The menu item remains the entry point wherever macOS displays the menu bar item. Stop hover processing when the user session resigns active or the Mac sleeps. Reset the trigger on return and require re-entry if the pointer is already in the strip.

See [NSEvent mouse location](https://developer.apple.com/documentation/appkit/nsevent/mouselocation) and [NSScreen visible frame](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe).

### State and timing

| State | Transition |
| --- | --- |
| Hidden | Eligible edge entry with no mouse button held starts dwell. Menu bar open goes directly to interactive mode. |
| Dwelling | Continuous eligibility on the same edge for 350 ms reveals the passive panel. Leaving the strip, pressing a mouse button, or a geometry/session change cancels dwell. Use monotonic elapsed time. |
| Passive | Keep visible while the pointer is in the panel or trigger strip. A 550 ms continuous exit hides it. Click promotes to interactive mode. |
| Interactive | The panel stays open during use. When it has lost key focus and the pointer stays outside for 550 ms, hide it unless the user pinned it or an editor, drag, menu or sheet is active. Pause dismissal while these interactions are active and restart the exit timer afterward. |
| Pinned | Ignore pointer exit or focus loss. Close explicitly or unpin to resume interactive behavior. |

After explicit dismissal, require the pointer to exit the trigger strip before dwell can restart. Use Escape to cancel a drag or dismiss the innermost editor first, then hide the panel. A dirty editor asks whether to discard changes and survives pointer exit. Disabling **Reveal at right edge** cancels sampling and pending dwell. It closes an already visible passive panel and leaves manually opened UI available.

### Launch at login

The first manual launch presents a one-time **Open at Login** choice in the planner the first time it is opened. **Enable** calls `SMAppService.mainApp.register()`. **Later** dismisses the choice and leaves the setting off until changed in Settings. Start quietly when launched at login, with only the status item present. Launch occurs at user sign-in after startup.

Use `SMAppService.mainApp.status` as the source of truth and refresh it when Settings opens, after changes and when the app next becomes active. Map `.enabled` to On, `.notRegistered` to Off, `.requiresApproval` to Approval required with a **Open Login Items Settings** button, and `.notFound` or an unknown status to Unavailable. Open System Settings using `SMAppService.openSystemSettingsLoginItems()`. Unregister when the user turns the setting off. After an error, re-read the status before reporting failure or accepting a retry. Install the bundle at a stable location before enabling this setting. See [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) and [registration status](https://developer.apple.com/documentation/servicemanagement/smappservice/status-swift.enum).

## 4. Screens and visual behavior

| View | Content and behavior |
| --- | --- |
| Compact planner | Header with date navigation, Today, Tasks and actions for adding an item, keeping the panel open, expanding, opening Settings and closing. Today shows the week strip and a scrollable agenda of cards with start/end, duration, name and completion for task blocks. Show free gaps of 15 minutes or more inside planning hours. Tasks shows list filter chips and priority groups. Use an overflow menu when width is constrained. |
| Expanded planner | Use a 176-point navigation sidebar, flexible timeline and at least a 280-point task column. Sidebar includes Today, Upcoming, Calendar, Inbox and local lists with available item counts. The date strip selects a day. The timeline and task column can scroll independently. In two-column mode, move the sidebar destinations into a header popover. |
| Upcoming | The next 14 local dates, including today, grouped by date. Show upcoming timeline entries and open due tasks. A dated task with a block on that date appears once with both indicators. For multiple blocks, keep each session visible and suppress the duplicate due-only row. |
| Calendar | A month grid with dates that have timeline entries marked by a neutral dot. Selecting a date returns to Today on that date. **Today** jumps to the current local date when used as a date action. |
| Inbox and lists | Inbox contains open tasks with no list. Selecting a list shows its open tasks with time chips for scheduled entries. Filter chips in the planning Tasks column work within that column's untimed queue. An optional **Show Completed** section is collapsed initially. |
| Settings | A standard closable window with Theme, Reveal at right edge, Open at Login and Reveal Data Folder. Theme changes apply immediately to both windows. Closing Settings returns focus to the planner if it is still open. |
| Editor | A compact sheet or in-panel form with native controls, inline validation, Save and Cancel. Use separate task, event and list forms. Format dates and hours using the system locale and 12/24-hour setting. |

Use system typography with 13–14 point body text, monospaced digits for times, 8–12 point card radii and 28-point minimum targets for icon buttons. Use 16-point outer padding, thin neutral dividers and understated shadows. Suggested dark tokens are `#000000` background, `#171717` surface, `#F5F5F5` primary text, `#ADADAD` secondary text and `#333333` divider. Light tokens are `#FFFFFF`, `#F3F3F3`, `#111111`, `#5F5F5F` and `#D4D4D4` respectively. Give the current-time line, focus rings, navigation and selection a grayscale treatment. Apply category hues to list dots, event or block leading rules, and optional low-opacity tints on timeline cards. Ship a fixed palette of blue, green, amber, violet, pink and cyan with light/dark variants. Represent priority and completion with text and symbols. Colors supplement visible list names and VoiceOver labels.

Use native accessibility roles for rows, buttons, pickers and editors. Read task name, list, priority, completion and time; read event name, category and interval. Preserve visible focus rings and a logical tab sequence. Support keyboard-only create, complete, schedule, move, resize through the editor, and delete. Support Escape, Return to save where appropriate, Command-N for New Task, Command-Shift-N for New Event, Command-comma for Settings and Command-Q for Quit while the app receives keyboard input. Scope destructive keyboard actions to selected rows and keep typing shortcuts available to text fields.

## 5. Data model and persistence

Use `SchemaV1` with a version identifier, local `ModelConfiguration` with an explicit URL and `cloudKitDatabase: .none`, and a migration plan as model versions are introduced. Resolve Application Support with `FileManager` in the user domain from the sandboxed process. Create a `To-Do List` subdirectory and place `Planner.store` there. Use store-managed sidecars and retain the whole directory when making a closed-app backup. Separate Preferences from planner data with app-domain `UserDefaults`.

| Entity | Persisted fields |
| --- | --- |
| `TaskList` | Unique `id: UUID`, `name: String`, `color: CategoryColor`, `position: Int`, `createdAt: Date`, `updatedAt: Date`. |
| `Task` | Unique `id`, optional `listID`, `title`, `notes`, `priority: high/medium/low`, optional `estimateMinutes`, optional `dueDay`, optional `completedAt`, optional `seriesID` and `occurrenceDay` as a pair, optional unique `occurrenceKey`, `createdAt`, `updatedAt`. |
| `TimelineEntry` | Unique `id`, `kind: taskBlock/event`, optional `taskID`, optional `listID`, optional `title` and `notes`, `startAt: Date`, `endAt: Date`, `createdAt`, `updatedAt`. |
| `RecurrenceSeries` | Unique `id`, `title`, `notes`, optional `listID`, `priority`, optional `estimateMinutes`, `startDay`, optional inclusive `endDay`, `frequency: daily/weekly`, `interval: Int`, optional `generatedThroughDay`, `createdAt`, `updatedAt`. |

Use stable raw values for enums. Store calendar days as validated Gregorian `YYYY-MM-DD` values. Store date instants as Foundation `Date`, with end exclusive. Use unique IDs in the schema and enforce referential rules inside single repository commands. Check for an existing occurrence key before insert so an automatic upsert cannot overwrite a completed or edited occurrence. For each generated task, `occurrenceKey` is `seriesID + "/" + occurrenceDay`. Use immutability for occurrence identity and preserve it across ordinary task edits.

- A task block requires an existing task and derives its title, list color and completion from it. Only a standalone event stores title, notes and optional list on the entry itself.
- Multiple blocks may refer to one task. Completing a task checks all its blocks and retains them on the timeline. Standalone events have no completion.
- Trim titles and list names. Require 1–120 characters for task/event titles, 1–48 for list names and at most 10,000 for notes. List names are unique after case- and diacritic-insensitive comparison. Default priority is Medium and the estimate is blank. Estimates and block/event durations use 5-minute increments, from 5 minutes to 24 hours.
- Use one write context with autosave off. Validate all affected rows, save explicitly once per command, roll back on failure, and publish the new snapshot after a successful save. An editor retains its input if a save fails. A store open or migration failure keeps the existing store in place and shows Retry and Reveal Data Folder actions.
- Seed no sample items. Inbox is calculated from a nil task list. Store theme, edge preference and the first-run login choice in Preferences. Enable edge reveal by default. Keep the actual login setting in ServiceManagement.
- Within the untimed queue, sort by High, Medium, Low, then earliest due day, then creation time and UUID. Undated tasks sort after dated tasks within a priority. Show an overdue text label when the incomplete task's due date is before today.

See [SwiftData local store configuration](https://developer.apple.com/documentation/swiftdata/modelconfiguration/init%28_%3Aschema%3Aurl%3Aallowssave%3Acloudkitdatabase%3A%29) and [VersionedSchema](https://developer.apple.com/documentation/swiftdata/versionedschema).

### Recurrence

A recurrence starts on a chosen day and repeats every 1–30 days or every 1–30 weeks on that start day's weekday. An optional end day is inclusive. Each generated task inherits the series fields, has a due day equal to its occurrence day and starts untimed. Completion is per occurrence.

Generate the first batch when saving a new repeating task, then advance from the stored cursor through the latest of the start day, today plus 30 calendar days and the furthest day currently displayed plus 30 days. Clamp to the end day if present. Refresh at launch, at local date rollover and on date navigation. Generate a bounded batch of at most 366 civil days per save and update the cursor in the same transaction. Continue batches if needed. Base increments on calendar arithmetic rather than elapsed seconds. This backfills missed occurrences after the app was closed and avoids recreating deleted occurrences behind the cursor.

The repeat editor offers **Edit this task** and **Edit series details**. Editing this task leaves the template unchanged. Editing series details updates title, notes, priority, estimate and list on the template and on future incomplete occurrences after today. The editor states the affected dates. To change cadence, end the old series and set up a new one. **End repeat** sets the series end to today and deletes future incomplete occurrences and their task blocks after confirmation, preserving completed occurrences and today's item. Removing a single occurrence does not change the other occurrences.

## 6. User flows and scheduling rules

1. **Capture or edit a task.** New Task focuses a title field. The form accepts a list, priority, notes, optional estimate and optional due day. When creating a repeating task, choose the repeat start and optional end instead of an independent due day. Save inserts into Inbox or the selected list. The planning task queue shows open, untimed one-off tasks regardless of due day, plus open, untimed recurring occurrences on or before the later of today and the selected day. List and Inbox open counts use that same recurrence cutoff; Upcoming surfaces future dated occurrences. Editing a scheduled task updates its linked timeline cards.
2. **Schedule a task.** In expanded mode, drag an untimed row onto the timeline. Transfer the local task UUID with a private drag type, validate it in the repository and show a snapped preview. Create a block with the estimate or 30 minutes. Compact mode and keyboard users can use **Schedule…** with date, time and duration. A scheduled task leaves the untimed queue after its first block. It remains in its list or Inbox. Use **Add another block…** for another session.
3. **Adjust or unschedule.** Drag a block to move it while preserving its duration. Drag a start or end handle to resize it. A native editor provides the same operations, including moving to a different date. **Unschedule block** removes that block. An open task reappears in the untimed queue when its final block is removed.
4. **Create or edit an event.** Choose New Event, or double-click an empty timeline interval and choose Event. Prefill the selected date and snapped time. Enter title, start, duration, optional notes and a list color by choosing a list. Events without a list are neutral. An event can be moved, resized and deleted independently.
5. **Complete or reopen.** Click a task's check control anywhere it appears. Save a completion instant and update every linked card. Hide completed tasks from open counts and the untimed queue. Timeline history remains visible. Reopening clears completion and restores the appropriate open placement.
6. **Manage lists and delete items.** Create, rename, recolor and reorder lists. Confirm list deletion and move its tasks and series templates to Inbox. Clear its association on standalone events. Confirm task deletion and delete linked blocks as part of the same write. Confirm event deletion from the event menu. Cancellation discards the action without changing the store.

### Day and timeline math

- The week strip uses the locale's first weekday. A date selection is a Gregorian civil day rendered in the current time zone. While following Today, advance the selected day at midnight. When the user navigates to a date, keep that date until they choose Today again. Due dates and recurrence dates preserve their calendar labels across travel. A scheduled entry preserves its actual start and end instants and displays at its new local time after a time-zone change.
- Query with `entry.startAt < dayEnd && entry.endAt > dayStart`. Clip a cross-midnight entry to each day's viewport and use its full interval in the editor. Show continuation indicators. Day boundaries come from `Calendar.dateInterval(of: .day, for:)` using the current zone. Render 23- and 25-hour days from elapsed time since the day's start and label repeated hours with zone or offset.
- Snap moves and resizes to 5-minute increments relative to the day start. Keep the moved duration unchanged. For a typed wall time in a skipped DST hour, show validation and require a valid time. When an hour repeats, default to the earlier occurrence and permit the second occurrence through an offset-aware time choice. For drag, the pointer determines which repeated hour is intended.
- Use a 56-point elapsed-hour scale in expanded mode. Initially scroll near now for today, or to the earlier of the first entry and 07:00 on other dates. The entire civil day is scrollable. Use 07:00–20:00 local time for compact free gaps and any planned-time summary. Compute busy duration from the union of intervals clipped to that planning window. Gaps are the complement of that union. Include completed blocks in scheduled duration. Draw the current-time line only for today and refresh it each visible minute.
- Allow overlaps. Lay out expanded cards in parallel lanes using interval start, then end, then UUID. A lane can be reused when the previous interval ends exactly as the next begins. Where an overlap cluster exceeds three simultaneous lanes, expose an accessible overlap list. Compact mode sorts cards by start and labels overlapping items. Cancelled drags and invalid drops leave data untouched.

## 7. Permissions, privacy and recovery

| System access | Expected behavior |
| --- | --- |
| Login Items | The only OS-controlled opt-in. macOS may require approval. The app remains usable with login launch off. |
| Accessibility, Input Monitoring and Screen Recording | No requests. Hover reads only the current pointer position. There are no global event taps, synthesized events or global keyboard bindings. |
| Calendar, Reminders, Contacts and Notifications | No entitlements or permission prompts. In-app events use the local planner database. |
| Files and network | The app writes its sandbox store and preferences. Leave both App Sandbox network checkboxes off. Use no iCloud, app-group, telemetry or update service. |

Log startup, migration and system errors with OSLog. Exclude task titles, notes and dates from logs. If the app cannot save, surface a message with Retry where appropriate and keep the dirty form. To back up the planner, quit the app and copy its entire Application Support subdirectory, including any store sidecars. Restore only while quit, preserve the existing directory first, and open with an installed build that supports the backup schema. Backup and restore are manual in version 1. See [Configuring macOS App Sandbox](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox).

## 8. Implementation order

1. Create the project, sandbox settings, agent entry point, status item and test targets. Verify a cold launch and Finder reopen.
2. Build the display geometry, panel state machine and login controls. Verify hover and focus with two displays and the supported macOS versions available for testing.
3. Implement storage, repository commands, preferences and test fixtures. Verify rollback, local relaunch and closed-app backup.
4. Build the compact planner first, then the expanded arrangement. Connect task and event editors, date navigation, lists and schedule commands.
5. Add recurrence, overlap layout, drag and accessible editing. Run the test matrix before copying the signed Release build to Applications.

## 9. Tests and acceptance criteria

Use injected monotonic time and screen geometry for edge tests. Use an in-memory store for model behavior and a temporary on-disk store for relaunch and migration tests. UI tests use isolated preferences and storage and open the planner via a test launch argument. Real menu bar, desktop edge and login tests use an installed build in an ordinary user session.

| ID | Test | Pass condition |
| --- | --- | --- |
| A01 | Install and cold launch | Finder opens the signed `.app`, one status item appears and no Dock icon or startup window opens. Reopening the running app through Finder opens the planner. Quit removes the status item. |
| A02 | Hover and focus | A pass under 350 ms produces no reveal. Under idle conditions, reveal within one sample period after 350 ms from the first eligible sample. Typed keys still go to the foreground app until explicit interaction. Over a verified 550 ms outside interval plus one sample period, a passive panel hides. |
| A03 | Edge geometry and lifecycle | Check built-in and external displays, a display positioned left or below, a partially adjacent display, right-side Dock, display disconnect, ordinary Spaces and sleep/wake. The eligible external edge opens on the intended display. Shared seams, OS-reserved edges and mouse-button drags do not trigger. Document observed full-screen behavior by OS version. |
| A04 | Menu, focus and dismissal | Mouse and VoiceOver can open the planner and reach Settings and Quit. An explicit click reaches the intended control or first text field. Pinned panel stays open, Escape dismisses in order, and a held cursor cannot immediately retrigger after closing. |
| A05 | Login item | From Applications, enable the setting, log out and back in, and observe a quiet launch. Disable it and repeat sign-in to verify it stays closed. Change the OS setting externally and verify the app reports the updated state. |
| A06 | Tasks and lists | Create, edit, organize, complete, reopen and delete tasks. Remove a list and verify its tasks return to Inbox, events become neutral and series remain usable. Quit and relaunch, then verify persisted data and preferences. |
| A07 | Schedule and events | Drag to create, move and resize a task block. Repeat the flow by keyboard using the editor. Verify snapping, duration, cancel behavior, standalone events, overlap lanes, cross-midnight continuation and that unscheduling one of multiple blocks preserves the others. |
| A08 | Date boundaries and recurrence | Test midnight rollover, month/year change, locale week start, time-zone change and spring/fall DST. Verify repeated hours, busy union and recurrence generation produce the correct dates, completion state and no duplicate or resurrected occurrences. |
| A09 | Failure and recovery | Simulate a failed save, bad store open and interrupted recurrence run. Existing records stay consistent, drafts survive save failure, and a retry continues without duplicates. Restore a backed-up temporary store and compare fixture IDs and values. |
| A10 | Appearance and accessibility | Check 420-, 720- and 960-point layouts, keyboard traversal, VoiceOver, Reduce Motion, light/dark theme and system theme updates. Task filters, date selection, completion and priority are understandable in grayscale. |
| A11 | Offline and privileges | Disable Wi-Fi and verify capture, editing, scheduling, recurrence and a restart. Verify only the sandbox entitlement is enabled and exercise core features without any privacy permission prompt. |

Record the macOS version, hardware architecture, build number, display configuration and pass/fail for each manual case. Run automated tests and the installed-bundle acceptance rows on the user's Mac before treating the release as complete.

## 10. Build, install and update on a MacBook

The build instructions apply after the Xcode project in §2 exists.

1. Install full Xcode and open it once to install its required components. In Xcode Settings → Locations, select an Xcode command-line tools version. From the project directory, verify that macOS is at least 14 and that `xcodebuild -version` points to the selected Xcode.
2. Open `ToDoList.xcodeproj`. In the app target's Signing & Capabilities, check the stable bundle identifier, App Sandbox and **Sign to Run Locally**. Select the shared `ToDoList` scheme and **My Mac**. Run using Product → Run for development. Use the copied Release build for login testing.
3. Build and test from Terminal when desired.

```bash
xcodebuild -version
xcodebuild -list -project ToDoList.xcodeproj

xcodebuild -project ToDoList.xcodeproj -scheme ToDoList \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath build test

xcodebuild -project ToDoList.xcodeproj -scheme ToDoList \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath build build

codesign --verify --strict --verbose=2 \
  'build/Build/Products/Release/To-Do List.app'
codesign -d --entitlements :- \
  'build/Build/Products/Release/To-Do List.app'
open 'build/Build/Products/Release'
```

4. Quit the development copy. In Finder, drag **To-Do List.app** from the Release folder into Applications. Use your user Applications folder if you lack permission to write to the system Applications folder. Open the installed app once, click the checklist icon and enable **Open at Login** from the first-run choice or Settings. If approval is required, use the app's Login Items Settings shortcut. If the installed copy stays off, check its stable path and signature, then repeat the registration test against that copy. If local signing does not preserve registration reliably across builds, test with a stable Apple Development identity in Xcode and keep that identity for subsequent installed updates.
5. For an update, quit the installed app, keep a closed-app store backup, and replace the complete bundle at the same path in Finder. Retain its bundle identifier and signing configuration. Launch once and check the release's schema migration and login status. If a rebuild changes the system's registration state, re-enable Open at Login from the installed copy.
6. To uninstall, turn off Open at Login, quit the app and move the installed bundle to Trash. Keep the data folder to preserve your planner. For a full reset, use **Reveal Data Folder** in Settings before quitting and remove the folder only after backing up anything you want to keep.

See [Xcode command-line tools](https://developer.apple.com/documentation/xcode/xcode-command-line-tool-reference).
