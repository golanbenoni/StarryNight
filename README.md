# Starry Night

A native Mac screensaver with nine animated scenes: Alpine Lake, Desert Dunes, Moonlit Coast, Legacy Starry Night, Starlight City, Starship · TNG, The Prancing Pony, Narnia · Lantern Waste, and Back to the Future · Hill Valley. The companion app provides a large live preview and settings.

**[Download Starry Night 1.13.0 for Mac](https://github.com/golanbenoni/StarryNight/releases/download/v1.13.0/StarryNight-1.13.0.zip)** · **[Website and scene gallery](https://www.benonionline.com/apps/starry-night/)** · [All releases](https://github.com/golanbenoni/StarryNight/releases)

![The Prancing Pony scene, rendered by Starry Night](docs/images/prancing-pony.jpg)

The scenery is drawn directly by Metal at the display’s full pixel resolution, including Retina displays. Procedural geometry, original material and tree atlases, animated weather, and lighting are combined on the GPU. There are no looping videos, and scenery assets are bundled for offline use.

## Install and use

Download and unzip the Mac release above. It contains both finished bundles; a fresh source checkout creates them in `build/` after running `./Scripts/build.sh`.

- **Starry Night.app** — open the app to view the scenery, change settings, or enter full screen with **⌘F**.
- **Starry Night.saver** — double-click to install through macOS, then choose **Starry Night** in **System Settings → Screen Saver**. The location may appear under **Wallpaper → Screen Saver** on some macOS versions.

The direct download supports Apple silicon and Intel Macs running macOS 13 or later with Metal graphics. It is signed locally and **has not been notarized by Apple**. macOS may ask you to review it in **System Settings → Privacy & Security** after your first attempt to open it. See [Apple’s instructions for downloaded apps](https://support.apple.com/en-us/102445).

To install both bundles for your Mac account from the project folder:

```sh
./Scripts/install.sh
```

The app goes in `~/Applications`; the screensaver goes in `~/Library/Screen Savers`. Existing installations are backed up under `~/Library/Application Support/Starry Night/Backups` before replacement. Installation does not change your selected screensaver or when it starts.

Choose a scene and adjust animation speed, star density, brightness, and frame rate. In The Prancing Pony and Hill Valley, the Stars control becomes Rain and changes rainfall density; Motion also controls the cinematic camera and animation pace. In Narnia it becomes Snowfall, while Motion changes the snow and camera pace. Aurora is available in Alpine Lake, and shooting stars are available in the landscapes and Starlight City. Settings are shared between the preview app and screensaver. Scroll the controls to reach every option. Lower the frame rate for less GPU work while keeping the display’s full resolution.

macOS displays one **Starry Night** tile for the collection. Select it and click **Options…** to choose any of the nine scenes, each shown with its own preview image. On macOS 27, open **System Settings → Wallpaper → Screen Saver… → Custom → Other → Show All** and scroll down if needed. The scene selected in Options or the companion app starts the next screen saver session. The bundled `thumbnail.png` and Retina `thumbnail@2x.png` provide the collection’s native grid image.

### Multiple displays

Choose **Starry Night for each display** in **System Settings → Wallpaper → Screen Saver**. macOS can retain different saver choices for individual displays and Spaces, so an external monitor may continue using its previously selected Apple saver until its own selection is changed.

Use **View → Full Screen on All Displays (⌘⇧F)** in the companion app to preview the scene on every connected display. **Esc** returns all displays to the normal desktop. Each screen gets a complete composition at its own backing pixel size, including Retina, portrait, and ultrawide layouts. This mode repeats the scene with consistent timing rather than stretching one camera across differently sized screens. The ordinary **⌘F** preview still uses one display.

Version 1.13 shares the animation and Display Care session across the separate saver instances macOS creates for multiple displays. Connecting another display joins the current sequence; stopping every instance starts a fresh sequence next time. The companion's all-display preview also responds to display changes. Mirrored desktop surfaces receive one presentation window. Windows moving between displays update their backing size and Metal device, and views on the same GPU reuse textures and rendering pipelines.

The implementation follows Apple's guidance on [the GPU driving a view's display](https://developer.apple.com/documentation/metal/getting-the-gpu-that-drives-a-views-display), [screen-change notifications](https://developer.apple.com/documentation/appkit/nswindow/didchangescreennotification), and [backing-coordinate conversion](https://developer.apple.com/documentation/appkit/nswindow/backingscalefactor).

If an older installation left a blue placeholder thumbnail, macOS 27 can keep that cached image after an update. Close System Settings, then run `xcrun swift Scripts/repair-thumbnail.swift` from the source project and reopen the picker. This tool backs up and replaces only Starry Night’s own thumbnail entry. It leaves the other screen savers and system services alone.

## Date, weather and calendar

**At a Glance** in Options or the app switches the date/time, local weather and upcoming events on or off separately. Open the companion app and choose **Use Current Location** and **Connect Calendars** to grant the native macOS permissions. Location is detected automatically. Calendar events come from the accounts already configured in the Mac’s Calendar app; the app reads upcoming events and never changes them. Event titles can be visible while the Mac is locked. Calendar titles can also appear in macOS previews, depending on how the host renders them. When information is enabled, the companion preview hides its decorative scene caption so moving information can use either lower corner without overlapping it. Upcoming timed meetings take priority over all-day or multiday background entries; duplicate all-day titles on the same dates are collapsed.

Weather data is provided by [Open-Meteo](https://open-meteo.com/), under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and refreshed about every 15 minutes. The app uses its [current conditions API](https://open-meteo.com/en/docs) and free noncommercial service. Coordinates are rounded to roughly one kilometre before requests to Open-Meteo for weather and Apple for the city name; event titles are never sent to either service. Saved information remains local to the Mac. Offline or old information is marked as stale, and unavailable or denied access is shown honestly. The screen saver uses the companion app for authorized refreshes and never requests permissions itself. The overlay moves gently and follows the same Display Care dimming, scene fades and final black output as the scenery.

The permission implementation follows Apple’s [one-shot location API](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestlocation()) and [EventKit access guidance](https://developer.apple.com/documentation/eventkit/accessing-the-event-store). macOS 14 and later calls calendar read access “Full Access”; Starry Night only reads events. The native scene picker uses Apple’s [configuration sheet API](https://developer.apple.com/documentation/screensaver/screensaverview/configuresheet).

Version 1.9.2 improves Bree performance without reducing render resolution. A spatial hierarchy skips town buildings a ray cannot reach, and the inn and props skip geometry hidden behind nearer surfaces. A dedicated Metal pipeline removes unrelated scene branches. Full-size Mac screen saver hosts now honor the selected 60 fps even when macOS mislabels them as small previews; genuine thumbnails remain capped at 30 fps. Actual frame rate still depends on display size, GPU load and camera angle.

In the preview app, **Advance Time (⌘T)** moves Starlight City forward by six simulated hours. **Jump to Warp (⌘G)** starts the starship’s next departure. These preview controls also work from the View menu in fullscreen. Both sequences run automatically in the screensaver.

## Display Care

Display Care is enabled by default in the actual screensaver and full-screen preview. The windowed app keeps the selected scene and its controls available for editing.

- Slow image movement and a small gradual zoom vary the positions of stationary scenery. Legacy Starry Night uses whole-pixel movement to preserve its crisp grid.
- Bree also has a continuous camera journey that changes perspective and reveals different buildings. It runs in the windowed preview as well as the screensaver, including when Display Care is disabled.
- Sustained highlight output is limited, and the scene gently dims between 45 seconds and three active minutes. This changes the rendered image; it does not set your monitor’s physical brightness.
- **Rotate scenes every 10 minutes** changes the scenery through a short fade to black. Ten minutes allows Starlight City to complete its eight-minute day/night cycle.
- **Fade to black after 20 minutes** gradually darkens the final minute, then keeps the output black. This option and scene rotation can be switched off separately.

These timers follow active presentation time, independently of Motion, frame rate, city time jumps, and warp. A new full-screen/saver session or a manual settings change restarts them. Pausing animation suspends the active timer. The timings are app defaults; the references do not establish a universally safe exposure limit.

Animated rain alone leaves windows, signs, and much of a building in fixed positions. Tiny pixel shifts alone can leave the interiors of large bright areas substantially unchanged. Display Care combines several measures to reduce prolonged fixed bright content; **software cannot guarantee against burn-in**. Configure macOS to turn the display off after a few idle minutes and retain your monitor’s built-in OLED care. Follow the monitor’s instructions for automatic maintenance. A black image is not the same as switching the display off. Starry Night does not request a display-sleep override or change your system sleep settings.

The manufacturer guidance distinguishes two effects: [Apple’s archived IPS/LCD guidance](https://support.apple.com/en-us/101373) describes temporary image persistence and recommends display sleep or changing imagery; [Apple’s OLED explanation](https://support.apple.com/en-us/119963) describes both temporary persistence and longer-term burn-in under prolonged bright, high-contrast use. The latter article concerns OLED iPads and does not identify a particular Mac or external monitor’s panel. [Dell’s OLED pixel-orbiter guidance](https://www.dell.com/support/kbdoc/en-us/000197755/alienware-34-curved-oled-monitor-aw3423dw-pixel-shift-pixel-orbiter) and [Samsung’s monitor panel-care guidance](https://www.samsung.com/in/support/displays/panel-care-functions-on-samsung-oled-monitors/) support movement and reducing fixed-image brightness. Hardware behavior and maintenance vary by monitor; these references do not establish a universal safe brightness or duration.

## Legacy Starry Night

The legacy scene recreates the early Macintosh After Dark look: a black sky, crisp star pixels, and dark buildings gradually revealed by tiny gold windows. It renders at the display’s native resolution with an integer pixel grid that preserves the classic appearance. Motion controls how quickly the lights build up; Stars controls the sky’s density.

Research used these references:

- [Jack Eastman’s interview about creating After Dark](https://lowendmac.com/2007/aggressively-stupid-the-story-behind-after-dark/) confirms that the original Macintosh release included Starry Night, used generated graphics, and deliberately kept its scenes dark.
- [Washington Apple Pi Journal, October 1989, page 31](https://www.wap.org/journal/showcase/washingtonapplepijournal1989v11no10oct89.pdf#page=31) identifies Starry Night as the default module and describes points of light accumulating over several minutes.
- [Original Macintosh SE/30 footage running After Dark 2.0](https://www.youtube.com/watch?v=SRQYFTPV2W4) and an [archived Macintosh screenshot](https://www.macintoshrepository.org/1859-after-dark-for-os-9) provide visual references for the pinpoints, skyline, and window pattern.

This is an independently written recreation of Berkeley Systems’ original concept. The skyline, random sequence, and timing are newly implemented; original program code and assets are not bundled.

## Two new interpretations

**Starlight City** now travels through a complete day and night in eight minutes at the default Motion speed. The scene starts around sunset and continues through night, dawn, daylight, and dusk, with a moving sun and moon, changing clouds, sunlight on building facades, and matching water reflections.

At night, individual rooms switch on and off and hold their state between events. Residential buildings have staggered evening arrivals, bedtimes, and a smaller morning rise. Offices follow working hours, with some late workers, cleaning activity, and persistent circulation or security lights. Exterior lights respond to dusk and dawn. This replaces the earlier gradual reveal and continuous brightness pulsing.

The lighting patterns draw on these sources:

- [NREL residential lighting measurements and modeled profiles](https://neep.org/sites/default/files/resources/EULP%2010-24-19%20Webinar%20PPT%20approved%20for%20posting%2075282.pdf) show an evening peak, overnight minimum, and morning rise.
- [ResStock’s technical reference, interior lighting](https://natlabrockies.github.io/ResStock.github.io/assets/trd/ResStockTechnicalReferenceGuide_2025_1.pdf) links lighting to varied household occupancy schedules.
- [NREL’s office operations manual](https://www1.eere.energy.gov/buildings/publications/pdfs/rsf/research_support_facility_energy_efficiency_manual.pdf) documents scheduled shutoff, local after-hours overrides, vacancy controls, and security lighting.
- [DOE guidance on lighting controls](https://www.energy.gov/sites/prod/files/2013/10/f3/light_controls.pdf) describes daylight-sensitive and independently controlled lighting zones.

The room choices, transition probabilities, and accelerated clock are an illustrative visual simulation, rather than measurements of a particular city or its individual windows.

**Starship · TNG** is a three-dimensional fan interpretation of the Enterprise-D from *Star Trek: The Next Generation*. Version 1.2 revises the saucer, connecting neck, tapered engineering hull, swept pylons, and flattened nacelles against original design drawings and filming-model references. Subtle hull panel variations, recessed windows, engine details, and directional lighting give the ship depth.

Version 1.3 refines the finish against the original six-foot television miniature: pale blue paint with pale green, interlocking “Aztec” panels; a satin surface; grouped narrow windows with lit and unlit openings; cream escape-pod hatches; muted phaser strips; and more restrained engine lighting. Directional key and fill lights show the curved surfaces and cast shadows. A slow camera move makes the bow markings visible before the warp departure.

Version 1.4 revises the underlying shape using Probert’s original plan, side, front, and bottom drawings, cross-checked against ILM’s workshop photographs of the six-foot television miniature. The saucer is longer from bow to stern, with a curved belly and rolled rim. A broad upper neck narrows into the throat and flares into the engineering hull. Separate upper and lower hull profiles form the shorter belly and thin aft tail; swept, curved pylons support rounded nacelles farther aft and higher. A low keyhole-shaped deckhouse replaces the earlier stacked bridge forms. Hull markings, windows, lights, and warp deformation follow the revised geometry. Drawing measurements guide the proportions; this remains an interpretation rather than a physical survey of the miniature.

The upper saucer carries the curved **U.S.S. ENTERPRISE** name and **NCC-1701-D** registry. The lower saucer has its own correctly oriented registry. The newly drawn lettering follows the wide, rounded-square production graphics, with very dark navy ink, a pale separator, and a thin red outer keyline. The markings are part of the lit hull surface, so they follow its perspective, shadow, and warp deformation. A filtered texture with smaller precomputed versions keeps distant lettering from shimmering.

The filming-model research distinguishes the original television finish from later versions. [ILM’s modelmakers describe the six-foot model’s repaint and additional detail for *Generations*](https://www.ilm.com/ilm-celebrates-60-years-star-trek-part-two/). [The Motion Picture Miniatures account of the original four-foot model’s restoration](https://www.motionpictureminiatures.com/paint-and-hull-graphics) includes Probert’s blue/green paint samples, original production decal evidence confirming navy rather than black lettering, and detailed photographs of the graphics, windows, and hatches. Its four-foot panel layout is not treated as an exact template for the six-foot miniature. The surface patterns and lettering here are independently reconstructed visual interpretations; photographs and production decal scans are not bundled.

A repeating 90-second sequence moves from a quiet cruise to nacelle charge, directional hull elongation, a short flash and rapid departure, warp travel, and return to cruise. The classic stretch-and-snap effect follows the original production accounts. Motion changes the pace; Stars changes the star field.

The TNG research focused on primary production sources:

- [Andrew Probert and Herman Zimmerman’s 1987 design-office interview](https://www.startrek.com/news/designing-a-new-era-of-technology-for-encounter-at-farpoint), published by StarTrek.com, explains the Enterprise-D’s design direction.
- [ILM’s account of its original TNG effects](https://www.ilm.com/ilm-celebrates-60-years-star-trek-part-two/) discusses ship photography, layered space effects, and warp visuals.
- [Official Enterprise-D imagery](https://www.startrek.com/news/enterprise-starfleets-finest-flagships) and [StarTrek.com’s description of the ship’s major sections and nacelle colors](https://www.startrek.com/news/unveiling-the-official-lego-enterprise-d) informed the silhouette and lighting.
- [Andrew Probert’s original design filing](https://patents.google.com/patent/USD307923S/en) and [the Roddenberry Archive’s original TNG Enterprise-D](https://roddenberry.x.io/2364-uss-enterprise-ncc-1701-d/) provide proportions and model references.
- [The American Society of Cinematographers’ original production account](https://theasc.com/article/star-trek-50-part-vii-next-generation-production/) describes the slit-scan stretching effect used for warp departures.

Ship geometry, animation, and scenery are newly generated by this project. Reference photographs, television footage, logos, and soundtrack recordings are not included.

## The Prancing Pony

A cold, dark, rain-soaked night outside the inn at Bree. Projecting timber bays, a recessed ground-floor arcade, sagging slate roofs, a large exterior chimney, and narrow windows frame the wet approach. Rain, broken lamplight reflections, mist, chimney smoke, and a hanging sign move continuously. Motion changes the pace of the camera, weather and swing; Rain changes the rainfall density.

Version 1.5 replaces the earlier broad, regular facade with forms closer to the film artists’ miniature: deep overhangs, oak supports, smaller framed windows, low rough-stone foundations, and the tall end chimney. Surface relief changes the lighting across chipped masonry, recessed mortar, worn slate, cracked plaster, and split timber. An original image-generated material atlas adds photographic grain to those surfaces; it is not a scene backdrop. Lanterns and windows provide local warmth against a restrained cold exterior; wet materials catch oblique highlights. The newly drawn sign has an arched top, lobed base, right-facing rearing pony, and curved lettering beneath it.

Version 1.6 extends the inn into a connected Bree streetscape. Staggered neighboring houses have complete walls, roof slopes, gables, doors, windows and grounded foundations. Raised stone edges, an uphill branch lane and retaining walls join the buildings to the terrain. Smaller rounded wet stones form the inn apron and pedestrian edges; mud, carriage ruts, puddles and shallow drainage bands break up the traveled road. Barrels and a spoked handcart provide grounded detail near the inn.

Version 1.7 adds a slow cinematic camera journey through that streetscape. The camera glides across the forecourt and into the adjoining lane, revealing the neighboring facades and changing the view of the inn. The path takes six minutes at 1× Motion, loops smoothly without a cut, keeps the horizon level, and changes the positions and perspective of bright windows and signs. Rain, smoke, cloud, mist and lamplight follow the moving viewpoint. The existing Display Care dimming, scene rotation and timed black output remain available; camera motion does not guarantee against burn-in.

Version 1.8 fills the wider town around that camera route. Seventy-two additional timber-and-stone houses bring the neighboring buildings to 86, arranged around winding streets, raised edges and planted margins. More distant buildings and wooded hills give the uphill view and the return toward the forecourt a continuous setting. Fenced garden plots, hedges and grass break up the wet paving. The six-minute camera path and existing Display Care settings remain unchanged.

The wider setting uses newly inspected [Bree street exteriors in the official film excerpt, around 4:51–5:00](https://www.youtube.com/watch?v=yHAyUrbI_xI&t=295s), [John Howe’s own Bree arrival design](https://www.john-howe.com/portfolio/gallery/details.php?image_id=4203), and [Paul Lasaine’s Bree matte-painting design](https://lasaineportfolio.blogspot.com/2007/11/lord-of-rings-illustrations.html). These corroborate enclosed lanes, overlapping timber buildings, muddy surfaces, small wet stones and raised edges. Exact neighboring footprints, drainage routes and prop positions are original reconstruction; no surveyed final street plan was established.

The expanded town also draws on the Bree painting and final composite reproduced with [matte artist Mark Sullivan’s firsthand production interview](https://nzpetesmatteshot.blogspot.com/2013/10/restless-at-night-conversation-with.html). The final view provides a stronger guide to the outer settlement than the more vertical early concepts: layered gabled cottages, a wet curving approach, timber fences, hedges, planted gaps and a low wooded hill receding into mist. Sullivan describes a traditional painting developed into a digital matte, with further changes at Wētā. This project translates that visual structure into original scenery around the moving camera; it does not claim an exact reconstruction of the film set’s unseen geography. Research images remain outside the app and screensaver bundles.

Rain occupies visible space between the camera and scenery, with perspective, varied drop sizes, wind, motion blur, and light-dependent brightness. Buildings and covered areas limit where drops appear. Wet-ground ripples, splashes, and reflections complement the falling rain. This is an original real-time visual approximation, rather than a measured weather simulation.

Research used primary production and graphics sources:

- [Wētā Workshop’s Prancing Pony miniature](https://www.wetanz.com/us/the-prancing-pony-inn), including four gallery views, provides the architectural and material reference. It was sculpted by Mary Maclachlan, who worked in the film miniatures department.
- [Wētā’s hand-painted sign collectible](https://www.wetanz.com/us/the-prancing-pony-sign-magnet) shows the shaped green frame, dark field, pale right-facing pony, and gold wording. The packaged artwork is independently drawn.
- [Cinematographer Andrew Lesnie’s production interview in *American Cinematographer*](https://theasc.com/article/lord-of-the-rings-fellowship-of-the-ring/) describes Bree’s foreboding contrast, subtle yellow-green treatment at the inn, and blue moonlight in the Wraith sequence. The scene draws on those principles without reproducing a specific shot.
- [Garg and Nayar’s rain-rendering research](https://doi.org/10.1145/1141911.1141985) and [Columbia’s accompanying project](https://www.cs.columbia.edu/CAVE/databases/rain_streak_db/rain_database.html) explain the importance of depth, viewing direction, lighting, motion blur, and varied streak brightness. The project uses its own procedural renderer; the paper’s texture database and code are not included.

The miniature supports a closer visual interpretation, not an exact survey of the filmed exterior. No movie frame, miniature photograph, or copied prop texture is packaged. The project retains the original generated surface atlas as `Resources/PonyMaterials.png` and its built-in image-generation prompt as `Resources/PonyMaterials-prompt.txt`.

## Narnia · Lantern Waste

Version 1.10 adds a winter woodland inspired by *The Lion, the Witch and the Wardrobe*. A solitary gaslamp lights the snow beneath layered, snow-covered trees. Falling flakes, restrained flame movement, drifting haze, and a slow camera move animate the scene. **Snowfall** adjusts the flakes; **Motion** changes the animation pace. The scene renders at native resolution and participates in Display Care, scene rotation, dimming, and the timed fade to black.

![Narnia: Lantern Waste, captured from the animated Metal scene](docs/images/narnia-lantern-waste.jpg)

The research distinguishes production evidence from creative choices:

- The [2005 Disney/Walden production notes, printed pages 37–38](https://scrapes.rocketprogrammer.me/go-60de6c82-be11-98e1-4d6c-c65a234eee95.disney.io/disneypictures/narnia/NARNIA_PressKit_FIN2.pdf#page=39) describe Roger Ford's London lamppost casting, authentic gas fitting, and spreading cast-iron roots. They document a woodland made with more than 225 trees to resemble Eastern European forests. The accompanying photograph informs the slender post, tapered lantern, cap and finial, branch snow, and cool forest lighting.
- [Lewis's own account of the story's beginnings](https://cslewisofficial.substack.com/p/it-all-began-with-a-picture), excerpted from *Of Other Worlds* by the official C.S. Lewis publication, identifies snowy woodland as part of his original inspiration.

The exact lamp dimensions, individual trees, glass construction, lighting values, weather timing, and camera route are artistic approximations. Original transparent tree artwork was created with the built-in image generator; [the generation prompt](Resources/NarniaTrees-prompt.txt) accompanies [the atlas](Resources/NarniaTrees.png). The forest layers are placed in world space and lit by the renderer; the lamp, ground, weather, and camera are animated code. This is an independently rendered fan interpretation; film stills, prop scans, original illustrations, footage, and music are not bundled.

## Back to the Future · Hill Valley

Version 1.11 adds a stormy night in 1955 Hill Valley, with the courthouse clock, neighboring storefronts, wet streets, and the DeLorean time machine. Rain, reflections, a moving viewpoint, and a repeating lightning-powered departure animate the scene. The car accelerates, disappears in an electrical flash, and leaves two fading fire trails. **Rain** changes rainfall density; **Motion** changes the animation pace. The scene renders at native resolution and participates in Display Care, scene rotation, dimming, and the timed fade to black.

Version 1.12 rebuilds the DeLorean and courthouse against closer production references. The car has a lower, softer-edged wedge body, separate front and rear wheel sizes, inset side glass with the smaller opening window, a gray headlight surround, black trim, and more detailed rear vents and reactor equipment. The courthouse uses four fluted columns with Corinthian capitals and broad bases, layered cornices, brick walls, recessed wing windows, and the clock within its triangular pediment. Separate steel, glass, painted fascia, stone, brick, and road materials respond differently to the scene lighting.

Version 1.13 adds rain at several depths that disappears behind solid scenery, warm headlight beams that illuminate both the rain and road, and expanding puddle ripples. A sagging pickup cable now reaches the DeLorean's conductor hook, with a brief traveling electrical discharge during the clock-tower departure. These effects use the same moving camera and native-resolution geometry as the buildings and car.

![Back to the Future: Hill Valley, captured from the animated Metal scene](docs/images/back-to-the-future.jpg)

![Close view of the rebuilt DeLorean with framed glass, interior, wheel arches, turbine wheels, and rear equipment](docs/images/delorean-detail.jpg)

The design draws on primary production references:

- The [original 1985 production notes](https://www.backtothefuture.com/movies/production-notes-1985) describe Lawrence G. Paull's grassy town square, small shops, turquoise malt shop, and period atmosphere. They also document the DeLorean's deliberately homemade equipment, nuclear reactor, vents, and side coils.
- [ILM's retrospective with cinematographer Dean Cundey](https://www.ilm.com/back-to-the-future-dean-cundey-interview-ilm-vfx/) identifies the clock-tower strike as 10:04 p.m. on November 12, 1955, and describes the brief, distinctive lightning shape. Its original film image informs the brick pediment, pale trim, Roman clock face, and column capitals.
- The [Petersen Automotive Museum's original DeLorean time machine](https://www.petersen.org/vehicle-spotlights/1981-delorean-back-to-the-future) provides the stainless steel body, low angular profile, four rectangular headlights, exterior wiring, and rear machinery reference. The scene follows the road-going original film configuration rather than adding the sequels' flying wheels or Mr. Fusion.
- The [original DMC owner's handbook, page 40](https://europartsinc.com/dmc/DMC-12_Owners_Manual.pdf#page=40) provides the stock car's 4,213 mm length, 1,856 mm width, 1,140 mm closed-door height, and 2,410 mm wheelbase as proportion guides. These are stock-car dimensions, not measured bounds of the modified film prop. The [Hagerty Drivers Foundation's original hero-car record and photographs](https://www.driversfoundation.org/registry/1981-de-lorean-dmc-12) distinguish its 14-inch front and 15-inch rear wheels, larger rear tires, gray interior, flux bands, and detailed rear equipment. That car was restored in 2012–13; the 1955 finale's tall conductor hook is checked against the original film rather than inferred from the museum configuration.
- [DMC's own wheel guide](https://support.delorean.com/kb/a82/delorean-wheels-the-many-differences.aspx) documents the cast-alloy wheel sizes and finishes. Its [fascia finish notes](https://support.delorean.com/kb/a80/paint-codes-for-fascias-updated.aspx) distinguish painted gray fascias and black urethane from the brushed stainless panels.
- [Andrew's firsthand 1985 set photographs](https://www.thestudiotour.com/movies/backtothefuture/onsetphotos.php), including [the 1955 courthouse frontage](https://www.thestudiotour.com/movies/backtothefuture/1955_1.jpg), guide the four-column portico, wing openings, entry surround, broad stairs, and facade proportions. They are used alongside the original night sequence, rather than treating the backlot's later facade dressings as the film's architecture.
- The [1985 *Official Collector's Edition* magazine, pages 30 and 36–37](https://www.knowitalljoe.com/wp-content/uploads/2014/09/Back-to-the-Future-Official-Collectors-Edition-Magazine.pdf#page=30) reproduces the lightning-night facade, practical fire-track effects, and Ron Cobb's earlier car drawings. The drawings are preproduction concepts; photographs of the finished prop take precedence where the designs differ.
- [Universal Pictures' official first time-travel excerpt](https://www.youtube.com/watch?v=FWG3Dfss3Jc) documents the 88 mph departure and flaming tire tracks.

The courthouse, car, street layout, lighting, and animated effects are independently constructed in code. Exact dimensions, shop placement, camera route, and the repeating sequence are artistic approximations rather than a survey or a shot-for-shot recreation. An original [Hill Valley material atlas](Resources/HillValleyMaterials.png), created with the built-in image generator, adds fine brick, limestone, brushed steel, and asphalt surface grain to the three-dimensional geometry. It is not a scene backdrop; its [exact prompt and provenance](Resources/HillValleyMaterials-prompt.txt) are included. Geometry and material shading supply the shapes, joints, reflections, and changing lighting. No film stills, production photographs, copied prop textures, footage, or soundtrack recordings are bundled with this scene.

## Build

Requires macOS 13 or later, a Metal-capable Mac, and Xcode with its Metal toolchain installed.

```sh
./Scripts/build.sh
```

The default build supports Apple silicon and Intel Macs. Use `./Scripts/build.sh --native` for only the current Mac’s architecture. Both bundles are signed locally with an ad-hoc signature. They are not Apple-notarized; distributing them to other Macs may require Developer ID signing and notarization for a normal Gatekeeper launch.

The reviewed sign and registry PNGs are bundled directly so a build does not depend on the host Mac’s font or PNG-encoder versions. Their drawing scripts remain in `Scripts/`. Maintainers can opt into byte-for-byte regeneration checks with `STARRY_NIGHT_VERIFY_GENERATED_ASSETS=1 ./Scripts/build.sh` on the asset-authoring environment.

To create a ZIP containing the universal app, screensaver, and this guide:

```sh
./Scripts/package.sh
```

The archive is written to `dist/StarryNight-1.13.0.zip`.

## Verify rendering

```sh
./Scripts/verify.sh
```

This renders all nine scenes offscreen at 3024 × 1986, checks that visible pixels change as time advances, and records GPU render times. It also checks the legacy scene’s light buildup and black background, samples several starship camera positions, checks Narnia's Snowfall control and long-running camera views, briefly opens a test window to load the actual screensaver bundle, checks its options and stop/resume behavior, and opens the companion app for a short startup check. Your selected screensaver is unchanged. PNG previews and a JSON report are written to `build/verification`. The timings measure GPU rendering rather than the screensaver host’s displayed frame rate. Pass `--width 3840 --height 2160` to check another resolution.

Additional phase checks cover the city’s dawn/day/dusk/night views, isolated household and office ON/OFF states, the starship’s charge, stretch, departure, warp, and return, and Hill Valley's lightning, fire trails, flash recovery, and loop continuity. They write PNGs and a JSON report under `build/verification/phases`. Add `--movies` to export a city time-lapse and a real-time warp-sequence preview when ffmpeg is installed; these movies are verification outputs and are not used by the screensaver.

Model inspection also produces parallel top, bottom, side, and front views at the same world scale, normal and lights-out renders, component masks, and a front-quarter view under `build/verification/model`. These check silhouette bounds, consistent proportions between views, the actual bundled registry texture, its generated smaller versions, and nonempty rendering; lettering placement and appearance are reviewed visually. Separate inn checks cover the sign’s swing, rainfall, and rain visibility limited by scene depth. Matched images and an animated preview support visual review of the materials, lighting, and weather. The inspection entry points remain in the test library and are excluded from the app and screensaver.

Hill Valley model inspection writes the DeLorean's front, rear, side, and overhead projections at a shared six-metre world scale, a front-quarter view, the courthouse frontage, and categorical material masks to `build/verification/bttf-model`. It calls the production geometry and material shader directly. Raster measurements check stock-body proportions against the DMC handbook, the wheelbase and differing tire sizes, visible arch clearance, four separate courthouse column shafts, and the clock's position above the entry. These checks detect geometry regressions; the captures still require visual review and do not establish an exact survey or a displayed frame rate.

Multi-display checks cover mixed backing scales, portrait and ultrawide sizes, session restart and crash recovery, and concurrent joins from eight separate processes. For an explicit simultaneous presentation measurement on connected hardware, compile `Sources/Tools/MeasureSaverPerformance.m` and add `--all-displays` to its usual saver-path and report-path arguments. The report distinguishes actual drawable presentation timestamps from GPU execution times; an occluded or locked session cannot establish displayed frame rate.

Bree camera checks sample the actual Metal path at 1,441 quarter-second positions across the full six-minute loop. They check building and ground clearance, steady camera speed and turns, a level horizon, the loop seam, changing viewpoints and the movement of fixed window/sign locations across the image. Keyframes every 15 scene seconds support visual review. Town checks cover the added houses' closed geometry and foundations, and sample the actual scene across the camera's lower horizon every five seconds to detect empty continuations. A frozen version 1.7 scene serves as a negative control for the previously open views. The independent `Sources/Tools/AuditBreeLayout.py` check also verifies street clearance, building intersections, roof visibility bounds and the camera envelope using the declared layout; its report is written to `build/verification/bree-layout-audit.json`. With `--movies`, the inn tool exports a 30-second preview at normal speed and a separately named 60-second overview of the complete path at 6× speed. The overview also accelerates weather; the app uses the selected Motion speed.

Display Care checks freeze scene animation while advancing only the independent care clock. They verify broad image movement, disabled byte-identical controls for all nine scenes, the actual output cap and dimming, scene-switch fades, the optional twenty-minute black output, whole-pixel legacy movement, presentation context, and clock pause/resume/reset behavior. These establish renderer behavior rather than physical burn-in prevention. Evidence is written under `build/verification/display-care`.

## Project layout

- `Sources/Shared` — Metal rendering, preferences, settings, and scenery.
- `Sources/Saver` — the macOS ScreenSaver module.
- `Sources/App` — the standalone preview app.
- `Scripts` — build, install, packaging, and app icon creation.

## Credits

Created by Golan Ben-Oni. The animated scenery, drawings, material atlas, and code are independently produced for this project. The Starship · TNG, Prancing Pony, Narnia, and Hill Valley scenes are unofficial fan interpretations; the project is not affiliated with or endorsed by the owners of *Star Trek*, *The Lord of the Rings*, *The Chronicles of Narnia*, or *Back to the Future*. Those names and underlying fictional designs remain with their respective owners. *Back to the Future* is a trademark and copyright of Universal City Studios LLC and Amblin Entertainment, Inc.

The scenery runs locally without an account or internet connection. Optional weather needs internet access; optional calendar information comes from the Mac’s Calendar store. Starry Night does not send calendar contents to a server; account syncing remains managed by macOS.
