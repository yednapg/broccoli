# How Broccoli should feel

Broccoli should feel like it belongs on the Mac: quick, quiet, precise, and familiar. It is a utility, not somewhere the user should have to spend time. It should appear, make the next action obvious, and get out of the way.

When a design choice is uncertain, start with the normal macOS answer. Use system controls, SF Pro, SF Symbols, semantic colors, familiar keyboard behavior, and Apple's wording. Custom work is welcome when Broccoli needs it, but it should still feel native rather than like a small website inside a Mac window.

Restraint matters. Good spacing and hierarchy are usually enough. Avoid decorative gradients, piles of cards, heavy borders, large shadows, and animation whose only job is to attract attention.

Broccoli supports macOS 26 and later. The visual treatment may adapt as macOS evolves, but the hierarchy, interaction, accessibility, and core character of the app should remain the same.

The current macOS 26 interface is the baseline. Preserve it unless the request is specifically about changing the design. Fixing a bug, adding backend behavior, changing the build, or adding an update mechanism does not permit an incidental redesign. When a task touches user-visible code, look at the existing interface before editing and compare the installed result with it afterward.

Broccoli intentionally uses both AppKit and SwiftUI. AppKit is the right owner for the launcher panel and its precise keyboard and window behavior. SwiftUI is the right owner for Settings. Do not rewrite either side merely to make the technology uniform.

Broccoli runs in the background. It has no Dock icon until Settings is open, and it does not add a menu bar icon. Opening Broccoli from Finder, Spotlight, or Launchpad while it is running opens Settings. Starting it by hand opens Settings; starting it at login does not. Command-Q closes the launcher, and in Settings it closes Settings. Neither quits Broccoli. Quit Broccoli is the launcher action and the Settings app menu item, which has no shortcut. Logging out, restarting, and Activity Monitor still quit Broccoli.

## The launcher

The launcher is the heart of the app. It is keyboard-first and intentionally compact. Opening it should feel immediate. Results should not make the window twitch, jump, or leave awkward empty space.

Keep its measurements in `LauncherThemeController.swift` instead of fixing spacing locally in several views. The real launcher and the preview in Settings should use the same measurements and rendering decisions. If one changes, check the other. Appearance's launcher design cards show each design in a close frame on the same desktop background, so the launcher fills the card. Selection chrome stays on the chosen thumbnail; it does not wrap the Launcher Design row.

The search field should stay optically aligned when the user starts typing. Liquid Glass keeps its magnifier at the field's leading edge. Minimal has no magnifier and no prompt in the collapsed bar. The caret uses the query line's height and sits where the typed letters begin. Files, Clipboard, and any other scope show their token at the leading edge, after the magnifier when one is present; the query, placeholder, caret, and inline text follow the token through the shared search geometry. The token's title is centered by layout, not by a fixed-height label. Result growth should happen in complete rows. Selection, focus, and inactive states should remain easy to read in Light and Dark appearances. Position the live launcher by dragging its chrome. AppKit hands that gesture to Window Server so the panel stays with the pointer; Broccoli stores the origin when the drag ends. Do not move the panel with a mouse-tracking setFrame loop. Opening from the keyboard restores the stored origin. A launcher whose center is within 20 points of the screen's horizontal center opens centered, and a drag that ends there saves it centered. Height changes keep that top edge and grow downward.

Appearance's Visible Results setting sizes the launcher viewport in complete rows (3 through 10). Search can retain additional matches up to an internal cap; those extra rows stay available by scrolling inside that viewport. The window still grows downward in complete rows with a fixed top edge. It does not grow to fit every match. A query keeps at most three System Settings rows, so matching applications and actions are not crowded out by every pane and topic that shares a word. Results of one kind stay together, both for a query and for recent items: the kind with the best match comes first, and each kind keeps its ranked order. Hidden index keywords are a fallback. When any entry of a kind matches by name, that kind's keyword-only matches are not shown, so “wallpaper” offers the Wallpaper pane and not an Appearance topic indexed under “wallpaper tint”. Names match the way Spotlight matches. The query starts a word, and several words may be typed with no space between them. An application name also matches when the query sits inside it, so “code” finds Xcode. A System Settings title or keyword does not match from the middle of a word, so “code” does not find a topic indexed under Unicode and “chr” does not find “speech recognition”. Actions, calculations, clipboard items, and files stay in Broccoli’s own catalog.

System Settings results use native pane artwork from installed Settings extensions. The catalog may resolve that artwork in the background after discovery, at utility priority with a small worker cap so warmup cannot spike CPU or RAM. Visible rows start immediately at a higher priority and are not queued behind the rest of the catalog. They replace empty slots as each source finishes. Do not paint an SF Symbol, custom tile, or border while that artwork is loading, and do not flatten the arrived pane art into a white SF Symbol when the row is selected. Pane results carry the System Settings application icon as a small badge at the artwork's bottom-right corner, so they stay distinguishable from applications while Liquid Glass hides subtitles. The badge appears only once the pane artwork has arrived and keeps its colors when selected; the System Settings application result itself has no badge.

Application and Settings artwork is materialized once per drawing context and then reused. Resolved bitmaps persist between launches, so a cold launch or a relaunch after quitting does not wait on the system icon service again. A visible row never starts a second materialization of artwork a warmup is already going to produce, and presenting the launcher does not re-sample artwork whose appearance, contrast, size and scale are unchanged. When the system answers with its generic placeholder instead of the real icon, that answer is shown but never persisted, and it is retried rather than left in place.

Typing should focus search. Each typed or erased character starts the selection on the new query's best match; only a refresh of the same query, such as streamed file matches, keeps the selected result. Arrow keys should move through the full result list and keep the selected row visible. Return should do the obvious thing. Tab enters the highlighted mode result, so it follows the selection instead of always using the first row. Escape backs out of Files or Clipboard, or closes the launcher from the main search. Command-Q closes the launcher too and never quits Broccoli: the launcher holds keyboard focus while another app stays frontmost, so the shortcut is easily meant for that app. In Settings, Command-Q closes Settings and leaves the launcher running. Quit Broccoli is the launcher action and the Settings app menu item without a shortcut. Backspace in an empty Files or Clipboard field returns to the main launcher. Do not add permanent buttons or labels for actions that are already clear from the keyboard or selected result.

Result rows, selection, and text commit immediately and nonanimated. While the panel is visible, height changes run as one short interruptible animation of the window frame and its content in a single transaction, keeping the top edge fixed (growth is downward only). Minimal settles that resize in 80 ms with an ease-out curve, and waits 50 ms before shrinking, so a search that changes the result count does not linger. Liquid Glass keeps the 180 ms ease-in-out and the 100 ms shrink wait. First presentation (hotkey) and dismissal remain nonanimated. Reduce Motion collapses every transition to the instant commit. Input and result delivery never wait for motion; a new query interrupts and retargets the transition instantly. Commit result rows, surface geometry, and the window size as one update before drawing when motion is disabled or interrupted. The launcher must not inherit animations from unrelated view updates. All listed result kinds use the theme's standard row height and result-container insets. Liquid Glass search and result rows share the same height. Center status symbols and text within that shared row; do not introduce status-specific heights or adjust them independently. When a main-launcher query matches nothing, Search's Web Search setting decides the presentation: Off shows “No results” beside the query and the launcher stays a single search band; Google or DuckDuckGo shows one selectable search row whose mark sits on an application-icon tile that is white in Light and dark in Dark. A number still being typed does not offer that row. A calculation that cannot be solved does. Return on the inline “No results” message does nothing. The query leaves the Mac only when the user chooses the web-search row, and it never reaches learned usage or recents. An empty file search shows only the field and its placeholder; do not add a row that repeats the prompt. Do not open the result area for a status message that cannot be selected, including an unfinished calculation and a file search with no matches. A collapse keeps the rows that are already showing and lets the shrinking window clip them, including the surplus when a shorter list replaces a longer one; clearing those rows first leaves an empty expanded surface. While the window grows or fully collapses, its rounded bottom edge is the only edge that reveals or clips the rows: the result viewport keeps its height instead of following the window, and the header rule fades in or out as that edge crosses the top result inset. A viewport pinned above the bottom inset cuts the rows along a second, straight edge, leaves a strip of empty glass to close after a collapse, and makes AppKit enlarge the compact bar to the insets' minimum before a growth begins, so the rule appears on an empty strip that then opens beneath it. The appearance-toggle action describes the opposite of the current system appearance, independently of a launcher appearance override; update its wording even when search work began before the system changed.

### Liquid Glass

Liquid Glass is the more expressive launcher style, but the material should never become the point of the design. The compact search capsule and expanded launcher use the same corner radius, derived from half the shared search-row height, with continuous corners. One glass clip inside the surface rounds the material and the content, and it is the only layer that antialiases the outline. The Dark rim is drawn once above that clip with the same corner geometry. A rim stroked inside the outline and clipped by it again loses part of its outer pixels along the arcs but not along the straight edges, so it thins abruptly where each arc begins. Expansion changes the surface's height, not its corner curvature or material configuration. Selection uses the macOS accent color in both appearances, with semantic selected text and the existing inset geometry. SF Symbol results, including actions, clipboard, and calculations, use the same rounded Settings plate as Minimal. The plate fills the 50-point icon column and the glyph stays centered on it.

In Light, one behind-window `NSVisualEffectView` with the `hudWindow` material is the whole surface, and the launcher content lives inside it so labels keep its vibrancy. Round it with the surface's glass clip, an ancestor layer, not by layer-backing the effect view or adding a mask image that antialiases the same edge a second time. Light query text, placeholder, magnifier, and cancel control share the magnifier's device black; the header rule uses that ink at 25% opacity.

In Dark, the surface is SwiftUI's `regularMaterial` darkened by 36% neutral black. Every AppKit material blends the wallpaper toward gray, which reads as a dusty veil over saturated wallpaper; Spotlight's dark surface instead stays neutral dark gray over white and deep in the wallpaper's own hue over color. Nothing in Dark adds a hue. The ink is opaque neutral gray composited with plus-lighter, so it brightens the surface beneath it: the placeholder and magnifier add 50%, the typed query 88%, the header rule 12%, and a one-point rim along the surface edge adds 12.5%, or 22% with Increase Contrast. Selection stays the solid accent color. Content moves above the SwiftUI backdrop when the appearance becomes Dark and back into the HUD for Light; move it before hiding the HUD, because hiding an ancestor of the first responder ends the edit and discards marked text. Keep the HUD in the window and set it inactive while Dark is showing. An active HUD under the SwiftUI material samples as well, so the surface draws the wallpaper and that second background together, and both resample on every height step. The SwiftUI backdrop fills its bounds and lives inside the glass clip, which gives it the capsule outline; do not give it its own shape clip or layer mask. SwiftUI adapts the Dark material to Reduce Transparency and Increase Contrast, as AppKit does for the HUD.

Configure both backdrops once; appearance is inherited from its panel or preview and selects which one samples. Draw `xmark.circle.fill` as a template so the X stays knocked out; a palette fill turns that control into a solid disc. Catalog colors over HUD wallpaper read brown. Do not stack a second active backdrop, tint, opacity, or blur layer on either material.

Do not reintroduce `NSGlassEffectView` here without measuring it again. It was tried and removed: at the capsule's 58-point height its lens contributes almost no readable blur, and because Liquid Glass samples in-window content as well as the desktop, placing any material beneath it destroys the lens and leaves a flat slab with a hard bright rim. A material layered under glass is not a fix for thin glass.

The borderless window must fit the surface exactly: do not inset it inside a larger transparent window, because the native window shadow then has a second boundary. Everything the surface draws stays inside its shared corner geometry, updating bounds without animation so rectangular corner pixels cannot extend beyond it; do not clip the window content a second time. Enable the floating panel's native window shadow and invalidate its shape after the capsule expands or collapses. Apart from the Dark plus-lighter rim, do not overlay a custom stroke on the material's edge. Use the same surface and selection in production and Settings previews. Do not substitute a separate Light material or a custom opaque Liquid Glass surface. Detached previews cannot reproduce the native window shadow or desktop blur.

### Minimal

Minimal should feel tighter and calmer, not like a scaled-down Liquid Glass theme. Its rows run edge to edge, selection may use a full-width accent, and the content should keep a steady leading edge. The panel is 550 points wide. The collapsed search bar stays 55 points. Each result row is 50 points tall; type and icon sizes stay as they are. Minimal does not show a search magnifier or a prompt in the collapsed bar. The query is the system font at Light 32. The caret runs from that font's ascender to its descender and sits on the same leading line as the typed query, and typing does not move it. The caret keeps one margin on its left, above, and below: the space the bar leaves around it, rounded to a Retina pixel, which is 8.5 points at this size. Derive that margin from the font and the bar height rather than setting it by hand. Shortcuts, the clear button, and the end of the header rule sit the same 12 points from the right edge. The caret is centered on the query's insertion line, where a text selection also begins; that line is 9.5 points from the left edge at this size. Every result icon is 34 points, and its visible edge sits on the same insertion line, so the query and the results share one leading edge while the empty caret keeps its equal margins. Result titles and subtitles begin 8 points after the icon, 51.5 points from the left edge. SF Symbol results, including actions and clipboard, sit on the same rounded plate as a Settings icon, with the glyph centered on that plate. Result titles use Regular 18, subtitles Regular 12, and shortcuts Regular 16. Subtitles and unselected shortcuts share one ink, the label color at 40%; Increase Contrast keeps the system's secondary label color. The query and each result's letters stay centered in that shared height.

Minimal has no hairline. The fill, including a selected row, runs to the window edge, and the corners use a 3-point circular radius. The window itself has that rounded shape, supplied to AppKit as a stretchable corner mask, because WindowServer clips the backdrop blur, the shadow, and the shadow's rim to the window's shape; rounded content inside a rectangular window leaves a square edge with blurred desktop in each corner. The floating panel keeps the system's borderless window shadow unchanged. Do not add a second layer shadow or a stroke. Dark is black at 216/255 opacity over WindowServer's blur of the desktop behind the panel, at a 15-point radius, so about 15% of the blurred desktop shows through. AppKit has no public control for that radius, so the blur is set through CoreGraphics at run time; when those functions are missing, Dark keeps the opaque pure black fill. The Settings preview draws the same fill but cannot blur the desktop. Dark's header rule is white at 10% opacity, or 18% with Increase Contrast, so the line sits just above that black. Only Light uses the material. Reduce Transparency or Increase Contrast replaces Light's material with the opaque Light fill and Dark's blur with opaque pure black.

Do not shrink type, icons, or controls simply because the shell is narrower. Share behavior between the two modes, but keep their visual differences deliberate. Do not create an accidental third theme from pieces of both.

## Settings

Settings should be quieter than the launcher. A person should be able to scan a pane, understand the groups, and change something without decoding a custom interface.

The approved Settings shell is the native SwiftUI `Settings` scene already in the app. It uses a balanced `NavigationSplitView`, a permanently visible source-list sidebar, and SwiftUI's sidebar search placement. Keep the normal macOS title bar and selection behavior. Do not replace the native search field with a handmade field, switch the shell to a different `TabView`, add a sidebar toggle, or rebuild Settings in AppKit without explicit approval.

`SettingsShellLayout` is the geometry source of truth. The content is 980 points wide and 680 points high; the declared sidebar width is 209 points and the remaining detail width is 771 points. Those values describe the source contract. Let the native macOS Settings scene perform its normal window and sidebar presentation rather than forcing saved divider frames with private defaults or delayed layout corrections.

Keep the sidebar in this order: General, Appearance, Search, Files, Calculator, Clipboard, Window Management, Actions, Permissions, About. Preserve the existing titles and SF Symbols unless the task calls for changing one of them. Search should find both sections and the focused destinations already listed in `SettingsSearch.swift`. Back and forward history should continue to work for those destinations.

Use the existing `SpotlightSettingsPane`, `SpotlightSettingsCard`, `SpotlightSettingsRow`, `SpotlightSettingsDivider`, and `SpotlightSettingsSearchField` components and the existing button styles. If a layout decision belongs everywhere, fix the shared component instead of nudging one pane until it looks right.

Group controls that belong together. Do not put every option in its own card. Keep borders and corner treatments subtle, align titles and trailing controls, and leave enough room for explanations to read naturally. Most rows do not need a leading icon; the card, typography, and sidebar already provide structure.

Prefer the native toggle, picker, slider, button, stepper, or text field unless it genuinely cannot express the interaction.

Each pane has a clear job:

- General owns the launcher shortcut, launch-at-login behavior, and shortcut recovery.
- Appearance owns launcher design, color mode, display, position, result presentation, and the launcher preview. Position is set by dragging the live launcher, not a slider.
- Search owns result sources, adaptive ranking, and the web-search fallback for queries that match nothing. The fallback is Off, Google, or DuckDuckGo. A number still being typed does not offer it; a calculation that cannot be solved does.
- Files owns explicit file search, its scope, and excluded locations.
- Calculator owns on-device calculations and formatting preferences. Currency rates are a dated snapshot downloaded in the background; the amount being converted never leaves the Mac.
- Clipboard owns encrypted history, retention, capture types, and ignored applications.
- Window Management owns its enablement, shortcuts, and Accessibility status.
- Actions owns the searchable built-in commands.
- Permissions owns privacy status, Automation, local-data actions, and diagnostics.
- About owns identity, version, privacy summary, update controls, the GitHub support link, and copyright.

Do not move a control to another pane as cleanup. New controls should join the pane and card that already own the behavior. If no pane clearly owns it, decide the information architecture before writing UI code.

General presents one Global Shortcut row; clicking the displayed shortcut starts recording, and registration status is that row’s subtitle. Shortcut troubleshooting is an error-only path. The Calculator Supported card keeps capabilities and the example in one padded child. Capability symbols share the leading edge of one column, so every title in a column starts on the same line. Grouped Settings surfaces clip to the 12-point rounded rect. The Clipboard History off banner is notice-only; the History toggle turns capture on and off directly. Power actions describe a second return in sentence case, and that warning is a footnote under the Power card. About shows identity, version, Local Only, diagnostics, and the copyright line without promotional taglines.

## Interaction and motion

Everything important should work without a pointer. Keep normal macOS focus behavior and normal Return and Escape semantics. Hover may help, but it cannot be the only way to discover or use something.

Motion should explain continuity or a change of state. Keep it short and interruptible, and never make input or action execution wait for it. Respect Reduce Motion.

For destructive or disruptive actions, explain what will happen before asking for confirmation. Do not rely on red alone to communicate danger.

## Accessibility

Accessibility is part of the interface, not a separate pass. Give controls useful labels and values, hide decorative symbols from VoiceOver, and keep traversal order sensible. State cannot depend only on color, blur, transparency, or motion.

Do not make controls too small in the name of density. When material or hierarchy changes, inspect Light, Dark, Reduce Transparency, and Increase Contrast. Use Accessibility Inspector for new interaction patterns when it is available.

## Privacy and permissions

Ask only for access Broccoli needs, at the moment the related feature is used. Explain why before or alongside the system prompt. Keep Not Requested, Allowed, Denied, and Unavailable states visibly distinct, and give denied states a clear route to the correct System Settings pane.

Do not design as though Broccoli can grant itself access. macOS keeps that decision with the user. Development machines may already have permissions for the installed app, but first-run and denied experiences still need to be coherent.

Be exact when talking about local data. Clipboard history is encrypted and stored only on this Mac. Explain retention clearly, and keep concealed data and password apps excluded.

Use short, direct language throughout the app. Avoid promotional copy and technical terms the user should not need to know.

## Before calling a UI change done

Look at the states that matter for the change, not only the best-looking state. That normally includes empty and populated content, selection, focus, disabled controls, errors, permission denial, resizing, and long text. Check the keyboard path and accessibility labels.

Compare the launcher with its Settings preview whenever either one changes. Add tests for geometry, presentation state, and regressions where they are useful. Record what you inspected and say plainly if visual inspection was not possible.

Apple's guidance is the reference when the project does not already have a clear answer:

- [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
- [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/)
- [Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles)
- [Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
- [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility/)

### Dock artwork

The adaptive `Support/Broccoli.icon` bundle asset owns the Dock icon in Light and Dark
appearances, whether the app is running or stopped. Do not override it with a flattened
`applicationIconImage`. The existing source PNGs include a 64-point export margin; the
Icon Composer layer transform removes that margin so the artwork fills the system mask
instead of sitting inside a second light/dark frame. Preserve the original brand PNGs.
