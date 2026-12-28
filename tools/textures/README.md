# Textures

The game ships photo scans from Poly Haven (CC0) for the three surfaces: `python3 tools/textures/fetch_scans.py`.
`gen_pbr.py` makes the generated versions, and `puddle_noise.png`. **Running it overwrites the scans.**

Regenerate every set (about 10 s, needs `numpy` and `Pillow`; output is identical each run):

    python3 tools/textures/gen_pbr.py            # writes assets/textures/
    python3 tools/textures/gen_pbr.py /tmp/out   # or somewhere else

Sets: `asphalt` (road), `paving` (8 x 8 slabs), `concrete` (buildings, barriers), all 1024 px and tiling.

| File | Content |
|---|---|
| `<set>_albedo.png` | base colour, sRGB |
| `<set>_normal.png` | tangent normal, OpenGL (+Y) |
| `<set>_orm.png` | R = AO, G = roughness, B = metallic |
| `puddle_noise.png` | R / G / B = low / mid / high frequency height, used by `shaders/road.gdshader` |

Import settings: **mipmaps on** for all, normal map enabled for `*_normal`, lossless for `puddle_noise`.

Replacing a set with a Fab or ambientCG download: overwrite the three files, keep the names.
- Normal: ambientCG has `NormalGL`, use that. Fab/Unreal normals are usually DirectX, so invert the green channel.
- Pack ORM: `magick AO.png Roughness.png Metallic.png -combine asphalt_orm.png` (black if there is no metallic map).
- For asphalt, keep the mean linear albedo near 0.12 and set `uv_scale` to 1 / (tile size in metres).
- `gen_pbr.py` overwrites these files, so do not run it again after replacing a set.
