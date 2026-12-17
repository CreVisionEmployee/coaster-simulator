# Third-party assets

All assets below were verified on the official distribution page and in the
bundled license file before inclusion. Commercial use, modification, and
bundling in a sold game are permitted under each asset's license (CC0 1.0,
MIT, or SIL OFL 1.1 as noted). The MIT copyright notice for Rocketbox must
be retained in distributions. License texts: `third_party/licenses/`.

| Asset | Author | Source | License | Commercial | Credit | Acquired | Use / modification |
|---|---|---|---|---|---|---|---|
| Coaster Kit | Kenney | https://kenney.nl/assets/coaster-kit | CC0 1.0 | yes | not required | 2026-12-15 | Bench, queue/station props, wooden train reference parts; scaled/recoloured |
| Nature Kit | Kenney | https://kenney.nl/assets/nature-kit | CC0 1.0 | yes | not required | 2026-12-15 | Trees, bushes, rocks, grass, flowers; instanced/scattered |
| Fantasy Town Kit | Kenney | https://kenney.nl/assets/fantasy-town-kit | CC0 1.0 | yes | not required | 2026-12-15 | Lanterns, stone pillars, banners, trees, rocks |
| Survival Kit | Kenney | https://kenney.nl/assets/survival-kit | CC0 1.0 | yes | not required | 2026-12-15 | Barrels, signposts, rocks, trees |
| Castle Kit | Kenney | https://kenney.nl/assets/castle-kit | CC0 1.0 | yes | not required | 2026-12-15 | Stone pillars, rocks, trees, banners |
| Universal Base Characters [Standard] | Quaternius | https://quaternius.com/packs/universalbasecharacters.html | CC0 1.0 | yes | not required | 2026-12-16 | Guests/staff/avatar bodies + hairstyles; slim-scaled, clothed via custom shader/textures, hair merged onto body skeleton, ~+11% size |
| Universal Animation Library [Standard] | Quaternius | https://quaternius.com/packs/universalanimationlibrary.html | CC0 1.0 | yes | not required | 2026-12-16 | Walk/idle/sitting/driving clips only (GLB pruned 6.67MB -> 1.22MB); retargeted to body skeleton |
| Microsoft Rocketbox Avatar Library | Microsoft | https://github.com/microsoft/Microsoft-Rocketbox | MIT | yes | **required: Copyright (c) 2020 Microsoft** | 2026-12-16 | Guests/staff/avatar people (28 guests + Security staff) and idle/walk/sit/wave/talk animations; converted to GLB, textures resized to 512px (256px on Web), animation clips pruned |
| Stylized Nature MegaKit [Standard] | Quaternius | https://quaternius.com | CC0 1.0 | yes | not required | 2026-12-16 | Broadleaf/pine trees replacing procedural trees; scaled/scattered with overlap avoidance |
| Ground 103 / Paving Stones 138 / Paving Stones 128 / Gravel 043 (ground PBR) | ambientCG (Lennart Demes) | https://ambientcg.com/a/Ground103 , https://ambientcg.com/a/PavingStones138 , https://ambientcg.com/a/PavingStones128 , https://ambientcg.com/a/Gravel043 | CC0 1.0 | yes | not required | 2026-12-17 | Dirt / mossy cobble promenade / paving slabs / gravel: color+normalGL+roughness+AO maps, 2K JPG re-encoded (PC) + 1K set (Web/Android/low), world-space shader with macro anti-tiling blend |
| Grass 001 (grass PBR) | ambientCG (Lennart Demes) | https://ambientcg.com/a/Grass001 | CC0 1.0 | yes | not required | 2026-12-17 | Lawn base + translucent park patches: color+normalGL+roughness+AO maps, 2K JPG re-encoded (PC) + 1K set (Web/Android/low), world-space shader with macro anti-tiling blend and seasonal recolour |
| Leaf Set 005 / Leaf Set 001 / Foliage 001 / Pine Needles 001 (foliage atlases) | ambientCG (Lennart Demes) | https://ambientcg.com/a/LeafSet005 , https://ambientcg.com/a/LeafSet001 , https://ambientcg.com/a/Foliage001 , https://ambientcg.com/a/PineNeedles001 | CC0 1.0 | yes | not required | 2026-12-17 | Individual photographed leaves/needles composited into a seamless leaf-mass surface (hedges/bushes/topiary/palm fronds) and alpha cluster cards (broadleaf/pine canopies): color+derived normal+roughness, 1K (PC) + 512px set (Web/Android/low), seasonal recolour + backlight shader |
| Bark 014 (bark PBR) | ambientCG (Lennart Demes) | https://ambientcg.com/a/Bark014 | CC0 1.0 | yes | not required | 2026-12-17 | Tree/palm trunks, logs and fence posts: color+normalGL+roughness+AO maps, 2K JPG re-encoded (PC) + 1K set (Web/Android/low), cylinder-UV shader so grooves flow along the axis |
| Wood 051 / Planks 016 (wood PBR) | ambientCG (Lennart Demes) | https://ambientcg.com/a/Wood051 , https://ambientcg.com/a/Planks016 | CC0 1.0 | yes | not required | 2026-12-17 | Benches, sign frames, posts, trolley bodies, supports (Wood 051 grain) and alighting-platform decking / stair treads (Planks 016): color+normalGL+roughness+AO maps (wood AO derived from displacement), 2K JPG re-encoded (PC) + 1K set (Web/Android/low), grain along each part's long axis via metre UVs |
| Bricks 076A / Rock 030 (stone PBR) | ambientCG (Lennart Demes) | https://ambientcg.com/a/Bricks076A , https://ambientcg.com/a/Rock030 | CC0 1.0 | yes | not required | 2026-12-17 | Rough-hewn stone blocks for ruins/platform pillars/lanterns (Bricks 076A) and weathered rock slab for carved signs (Rock 030): color+normalGL+roughness+AO maps, 2K JPG re-encoded (PC) + 1K set (Web/Android/low), triplanar world-space shader with moss/dirt weathering |
| Noto Sans/Serif CJK JP (subset) | Google / Adobe | system fonts | SIL OFL 1.1 | yes | see LICENSE-OFL.txt | earlier | UI + carved signage fonts, subsetted |

Excluded candidates: Mixamo (not CC0/OSS, terms restrict redistribution),
MakeHuman/MPFB (asset license varies per asset),
third-party GitHub mirrors of Kenney packs (provenance not official;
official kenney.nl downloads used instead), paid packs (not purchased).

Removed 2026-12-16: Kenney Mini Characters (replaced by Quaternius people;
procedural fallback remains in code, so the 3.5MB of models were deleted).
