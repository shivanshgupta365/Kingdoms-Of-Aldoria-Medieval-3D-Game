# Design and Creative Direction

## The promise

Kingdoms of Aldoria should feel like a believable inhabited medieval region, not a theme-park level and not a toy diorama. The player can pursue a consequential investigation or simply exist in the same place peacefully. The fantasy is grounded: muddy roads, timber and plaster, working routines, rain on travelled ground, horses that behave like companions, and buildings that are spaces rather than facades.

## Creative pillars

### A place with a daily rhythm

Kingsmead is organized around labor and dependency. The blacksmith, inn, stable, farms, households, roads, bridge, and forest routes exist because the settlement needs them. NPC schedules make those relationships visible over the day. Weather and danger can interrupt the rhythm; Free Roam lets the player observe it without forcing a quest timer.

### Two moods, one world

Adventure and Free Roam are not separate maps. Adventure adds pressure, danger, clues, combat, loot, and a moral outcome. Free Roam removes those pressures but preserves the world simulation. This makes peaceful play a first-class choice rather than a debug mode.

### Consequence without spectacle inflation

A Bell for Dawn begins with a missing supply cart, not an apocalypse. The conflict matters because food, work, trust, and local authority matter. The final Mercy or Justice decision is intentionally human-scale. The design favors readable local consequence over escalating fantasy spectacle.

### Realism through material and proportion

The zero-budget art strategy uses legal photogrammetry/PBR sources, MakeHuman/MPFB bases, retained free-license source topology, and original Blender-authored derivatives. Realism is pursued through proportion, silhouette, surface response, lighting, density, and animation—not through a low-poly style or exaggerated forms.

## World composition

The region is deliberately compact. A roughly 600 × 600 metre area is large enough for mounted travel but small enough for authored routes and recognizable landmarks. The village is the social center; farms open the view; forest compresses it; the river and bridge create a natural corridor; ruins and the bandit camp provide danger and history at the edges.

Five dedicated interiors—inn, blacksmith, farmhouse, stable, and cottage—are seamless extensions of that geography. They are intended to acquire the same material specificity and lived-in density as the exterior rather than functioning as menu rooms.

## Character and horse direction

Humans use realistic proportions, individual ages and roles, distinct clothing identities, readable faces, and restrained animation. The player silhouette must work both on foot and seated. Movement direction and visual facing are contract-tested to prevent moonwalking.

The Alder Courser and Grey Destrier are separate mounts, not palette swaps. Their body proportions, coat response, tack, gait feel, and role should be distinguishable. Mounted play keeps the rider visible and physically attached through pelvis, thigh, rein, and stirrup contact markers. The horse is transportation and companion—not a mode that makes the player disappear.

## Visual tone

- Natural overcast and broken-cloud skies rather than constant golden hour.
- Earth, wet timber, lime plaster, thatch, iron, leather, wool, and vegetation with physically readable roughness.
- Restrained color grading with warmth from fire and windows, not an orange global filter.
- Fog and rain used for depth and weather, not to hide missing assets.
- HUD surfaces use dark translucent panels, parchment-gold accents, and compact typography while protecting the playfield.

## Architectural rationale and tradeoffs

The project prioritizes one dense region because quality depends on authored density and repeated observation. Data-driven content lowers the cost of iteration and makes tests possible. One shared simulation for both modes prevents duplication. Separate saves prevent a peaceful session from mutating the Adventure quest. Offline play keeps the experience durable and avoids service dependencies for a game intended to remain downloadable years later.

The current development snapshot preserves the complete direction and systems, but it does not claim that all visuals meet the final bar. Character hair, horse presentation, interior furnishing, forest cards, village density, rain presentation, and combat imagery have been through several correction cycles; final visual approval remains a hard gate. That honest separation protects the intended standard rather than lowering it to match a premature build.
