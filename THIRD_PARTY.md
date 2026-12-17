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
| Noto Sans/Serif CJK JP (subset) | Google / Adobe | system fonts | SIL OFL 1.1 | yes | see LICENSE-OFL.txt | earlier | UI + carved signage fonts, subsetted |

Excluded candidates: Mixamo (not CC0/OSS, terms restrict redistribution),
MakeHuman/MPFB (asset license varies per asset),
third-party GitHub mirrors of Kenney packs (provenance not official;
official kenney.nl downloads used instead), paid packs (not purchased).

Removed 2026-12-16: Kenney Mini Characters (replaced by Quaternius people;
procedural fallback remains in code, so the 3.5MB of models were deleted).
