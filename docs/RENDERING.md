# Rendering

## Reflections
![Comparison](img/reflections.jpg)

The same wet corner in each mode. Pick one under SETTINGS.

| Mode | Good | Bad |
|---|---|---|
| SSR | sharp, moving cars included | nothing from off screen |
| Probes | off-screen buildings | no cars, soft |
| SDFGI | bounce light, large shapes | blurred, no cars |
| **Hybrid** (default) | SSR first, probes and SDFGI where it misses | highest cost of these four |
| Planar | exact mirror | draws the scene twice |

Hybrid is the default because at driving height most of a puddle reflects things on screen, and the probes hide the gaps.

## Unreal feature to Godot equivalent
Lumen, Nanite, VSM, DLSS, UPROPERTY and `DefaultEngine.ini` exist only in Unreal. This is what does each job here.

| Unreal | Here | Where |
|---|---|---|
| Lumen GI | SDFGI, plus SSIL on ultra | `environment_rig.gd` |
| Lumen hardware RT | ray query compute pass: ambient occlusion and one bounce. Circuits only | `scripts/fx/ray_light.gd` |
| Virtual shadow maps | 4 cascades, up to 8192, PCSS-style soft edges, contact shadows | `environment_rig.gd`, `project.godot` |
| Nanite | automatic mesh LOD, instancing, interior mapping instead of modelled rooms | `game.gd`, `city_builder.gd` |
| TSR / DLSS | FSR2. Godot 4.8 has no built-in DLSS | `game.gd` `apply_video()` |
| World Partition | 204 m cells planned on worker threads, one attached per frame | `scripts/world/open_world.gd` |
| HLOD | merged blocks plus full-size towers, swapped in the same frame | `_build_hlod()` |
| Streaming pool | `rendering/textures/streaming/enabled` | `project.godot` |
| Data assets | `CarTuning` resources | `data/tuning/` |

| Console variable | Godot setting |
|---|---|
| `r.ScreenPercentage` | `Viewport.scaling_3d_scale` |
| `r.Shadow.Virtual.ResolutionLodBias` | `rendering/lights_and_shadows/directional_shadow/size` |
| `r.Shadow.DistanceScale` | `DirectionalLight3D.directional_shadow_max_distance` |
| `r.Nanite.MaxPixelsPerEdge`, `r.StaticMeshLODDistanceScale` | `Viewport.mesh_lod_threshold` |
| `r.SSR.Quality` | `Environment.ssr_max_steps`, `rendering/environment/ssr/half_size` |
| `r.Lumen.*` quality | `Environment.sdfgi_cascades`, `rendering/global_illumination/gi/use_half_resolution` |
| `r.VolumetricFog.GridPixelSize` | `rendering/environment/volumetric_fog/volume_size` |

## Aiming for 4K at 60
From 1600 lines up every preset uses FSR2 at 50 to 67% scale. **This has not been measured on a real GPU**: the project was
built on a machine without one. Use the Godot profiler (Debugger, Visual Profiler) on your card. Cheapest wins, in order:
quality HIGH instead of ULTRA, reflections SSR instead of HYBRID, ray tracing off.

## Open world
49 x 49 cells of 204 m: 10 x 10 km from downtown to beach, with hills and sea to 20 km. The ground under every land cell is always
solid, so nothing falls through while a cell streams. In the streaming test no neighbouring cell was ever late at 250 km/h.
The land is flat; hills begin at the border.

## Car paint
`shaders/car_paint.gdshader`, bottom to top:
1. base coat with metallic flakes and pearl;
2. clear coat (`clearcoat`, `clearcoat_gloss`, also in the garage);
3. road film: dirt grows with distance, rain beads and runs with speed;
4. damage: up to eight real impact points dent the mesh and wear through coat, primer and metal.

## Other effects
| Effect | Where |
|---|---|
| Puddles, ripples, normal maps, roughness, procedural noise | `shaders/road.gdshader` |
| Water simulation (tyres push puddles) | `scripts/fx/water_sim.gd`, `shaders/compute/water.glsl` |
| Motion blur | `scripts/fx/motion_blur.gd` |
| Photo-matched sky, volumetric clouds | `tools/sky/match_sky.py`, `shaders/sky.gdshader` |
| HDRI sky and reflections | `assets/sky/hdri/` |
| Colour grade (3D LUT per city) | `environment_rig.gd` `grade_lut()` |
| Lit rooms behind windows | `shaders/facade.gdshader` `interior()` |
| Leaf subsurface scattering | `city_builder.gd` `_tuned()` |
| Ambient occlusion near the camera | fades out from 35 to 110 m, `project.godot` |
| Spray, smoke, sparks, rain | `car_visual.gd`, `race.gd` |
