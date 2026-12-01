# To-Do List

To-Do List is a native, offline macOS planner. Open it from the menu bar or rest the pointer at the right edge of the screen. Expand the compact agenda to see the timeline and unscheduled tasks side by side.

## Install on this Mac

Build a locally signed zip on a Mac with Xcode or the compatible Command Line Tools.

```sh
./Scripts/test.sh
./Scripts/build.sh
```

Open `build/To-Do-List.zip`, move **To-Do List.app** to Applications and open it once. Use the checklist icon in the menu bar to open the planner. Choose **Open at Login** there or in Settings if you want it to start when you sign in. The standalone build targets the current Mac's processor and macOS 14 or newer.

A full Xcode installation can also build and run the shared **ToDoList** scheme in `ToDoList.xcodeproj`, including the XCTest targets. The command-line build uses a local ad-hoc signature by default. Set `PLANNER_SIGN_IDENTITY` to a stable local signing identity for subsequent builds if needed. These instructions are for building and running the app locally.

## Data and design

- Planner data stays in a sandboxed Core Data SQLite store on this Mac. Settings → **Reveal Data Folder** opens the location. Quit the app before copying the folder as a backup.
- [Technical specification and screen map](To-Do-List-Spec.md)
- [Mockup gallery](To-Do-List-Mockups.html). Download it from GitHub and open it in a browser to explore all 77 design states offline.

![Expanded planner design](mockups/To-Do-List-Expanded-Planner.png)

[Right-edge panel](mockups/To-Do-List-Edge-Panel.png) · [Schedule a task](mockups/To-Do-List-Schedule-Task.png) · [Settings](mockups/To-Do-List-Settings.png)
