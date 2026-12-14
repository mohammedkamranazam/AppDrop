# AppDrop

A native macOS 14+ background menu-bar organizer. Only a small dot is visible; clicking it opens a two-tab dropdown below the menu bar. No visible divider, Dock icon, network services, third-party dependencies, or private APIs.

## Build and run

Requires Xcode or the Swift command-line tools:

```sh
swift test
bash scripts/build-app.sh
open build/AppDrop.app
```

For a stable install location and launch at login, copy `build/AppDrop.app` to `/Applications` before granting permissions. To build a drag-and-drop installer, run `bash scripts/build-dmg.sh`, open `build/AppDrop.dmg`, and drag AppDrop onto Applications. The app, popover header, and installer all use the artwork in `Support/AppIcon.png`.

The local build is ad-hoc signed. Rebuilding may require removing and re-adding AppDrop in Accessibility settings. Public distribution requires your own Developer ID signing and notarization. Open `Package.swift` in Xcode to edit the project.

## Set up your menu bar

1. Enable **Accessibility** for AppDrop in System Settings → Privacy & Security.
2. Click the dot and **Refresh** to discover menu-bar items.
3. **Grouped**, the first tab, opens by default every time you click the dot. It shows large app icons for selected items and supports left-click, right-click, and modifier-click.
4. **Menu Bar Apps**, the second tab, always lists every discovered item, including selected ones. It is a selection-only list: check an app to add it to Grouped and hide its menu-bar icon; uncheck it to remove it from Grouped and keep it visible in the menu bar.
5. Selections are saved after macOS confirms the rearrangement. AppDrop automatically arranges an invisible spacer and moves unselected items outside the hidden region. Selected icons are hidden after the change completes, even while the second tab is open.

### Accessibility switched on, but no apps appear

AppDrop checks the actual macOS authorization for its running executable, not just the Settings switch. Local ad-hoc builds are authorized by a code hash; an older enabled entry may no longer authorize a rebuilt copy.

1. Quit AppDrop. In System Settings → Privacy & Security → Accessibility, remove the old AppDrop entry.
2. Add the exact `build/AppDrop.app` copy you are launching (or your installed `/Applications/AppDrop.app` copy). The permission panel's **Show app** button reveals the running copy.
3. Switch it on and relaunch that same copy.

The app now rechecks permissions every second and when switching applications. A newly recognized grant removes the permission panel and automatically refreshes menu-bar discovery. The button is neutral, not a blue enabled/disabled indicator; authorized state is explicitly labeled **Accessibility enabled**. If the hidden spacer cannot be positioned, discovered apps remain listed with an arrangement error instead of being replaced by a permission prompt.

Left-click a Grouped control to activate its real menu-bar item. Right-click and modifier-click are forwarded too. Only the clicked icon is shown from the group. Selecting a menu command, pressing Escape, or clicking away hides it again once the menu or panel closes. An action that opens no detectable menu hides the icon after about a second. Right-click the dot for Menu Bar Apps, Show all, and Quit. Quitting removes the hidden spacer and restores the menu bar.

Saved selections are restored on subsequent launches when Accessibility is available. App launches and exits trigger a delayed refresh without interrupting a forwarded menu interaction. Use Refresh if an app creates a menu extra later. Newly discovered, unselected apps remain in the menu bar. The popup's **…** options menu contains **Launch at login**, which uses macOS Login Items, and **Show all menu-bar items**.

Optional **Screen Recording** permission, requested through the **…** menu, lets AppDrop show actual status-icon snapshots in the selection list. Images remain in memory; they are never saved or uploaded. Grouped always uses large app icons. Without Screen Recording, app icons identify the selection-list controls too. Refresh updates the snapshots.

## Important limitations

- Inspired by [Dozer's documented divider behavior](https://github.com/Mortennn/Dozer); this is an independent implementation, not a fork.
- macOS provides no public API to reparent third-party menu-bar views into another app. Tray controls are proxies, **not embedded live views**. Menus and custom panels open at the selected icon’s temporary position in the menu bar.
- Only items exposed through Accessibility's extras menu bar can be discovered. Running apps without menu extras are not shown. Some apps and protected system controls do not support automation or dragging.
- Grouping is positional internally, as in Dozer, but the spacer has no visible glyph and no manual divider setup is required. Refreshing and changing the selection briefly reveal the menu bar while AppDrop performs Command-drags. If a move fails, the selection is not saved and icons are left visible rather than hiding unselected discovered items.
- Only Accessibility-discovered controls can be managed. Inaccessible items inside the hidden region can still be hidden by macOS; AppDrop cannot individually control them. Use Show all if an unsupported item disappears.
- A notch, a crowded menu bar, multiple displays, Spaces, full-screen apps, or automatic menu-bar hiding can prevent an item from being revealed or moved. Start with one display and a visible menu bar. An offscreen item produces an error instead of clicking an unrelated location.
- Snapshots are not continuously live. Duplicate, unlabeled extras are identified by their order within the owning app; an app changing that order or its Accessibility labels may require reselecting placement.
- Clicking a grouped icon keeps the spacer extended. AppDrop matches the selected Accessibility control to its status window, moves just that window to the visible edge of the group, and verifies the result before clicking. The other grouped icons stay offscreen. This uses no overlays or screenshots and needs only Accessibility.
- When the interaction ends, AppDrop moves the window back beside its previous neighbor. If the neighbor is gone, it returns the icon to the hidden side of the divider. If macOS refuses a move or AppDrop cannot identify the window reliably, use **Refresh** to restore the saved grouping or **Show all menu-bar items** for manual access.
- AppDrop watches the selected control and newly opened menu or floating panel windows. An app with a custom window that exposes neither signal may have its icon hidden while the window is still open.
- Do not run another divider-based menu organizer simultaneously.

## Validation

```sh
swift test
bash scripts/build-app.sh
build/AppDrop.app/Contents/MacOS/AppDrop --smoke-test
```

The smoke test creates the native status items, opens the real popover, verifies the invisible spacer, default first tab, and second-tab switching, and exits without requesting permissions or moving third-party items. Add `--preview-path /absolute/path/preview.png` to render both tabs for visual inspection (the second image has a `-menu-bar-apps` suffix; these are app-view renders, not screen captures). Full interaction testing requires granting Accessibility on your Mac and using real third-party menu extras.
