# Assets

| What | Source | Licence |
|---|---|---|
| Cars, landmarks, room pictures | `tools/blender/*.py` (Python module `bpy`) | original |
| Asphalt, paving, concrete | Poly Haven scans `asphalt_04`, `concrete_pavement`, `concrete_wall_008`, fetched by `tools/textures/fetch_scans.py` | CC0 |
| Puddle noise | `tools/textures/gen_pbr.py` | original |
| Sound effects, music, radio | `tools/audio/*.py`; voices from espeak-ng | original recordings of generated sound |
| Sky photos in `assets/sky` | Poly Haven, through the npm package `@pmndrs/assets` | CC0 |
| Barlow Condensed | `assets/fonts/OFL.txt` | SIL OFL 1.1 |

Car names and shapes are invented; no real makes are used.

## Use a Sketchfab car
1. Download the glTF. Check that its licence allows your use, and add the author here if it asks for credit.
2. In Blender join the car into one object **Body** without wheels, and one wheel into **Wheel** with its origin at the hub.
   The car faces +Y, 1 unit is 1 m, the ground is z = 0, the outer face of the wheel points to +X.
3. Name the paint material **Paint** so the garage colours and damage work.
4. Export as `assets/cars/<name>.glb` and set `"model": "<name>"` in `data/vehicles.json`. Correct `axles`, `track`, `radius`,
   `length` and `height` there too.

Real brands on a downloaded model may need the maker's permission for a commercial game, whatever the model's licence says.

## Use Fab or ambientCG textures
Overwrite the three files of a set in `assets/textures/`: see `tools/textures/README.md`. Fab normal maps are usually DirectX, so invert
the green channel.

## Match the sky to your own photo
Needs a 360 degree (2:1) panorama:

```bash
python3 tools/sky/match_sky.py lagos my_photo.exr
```
